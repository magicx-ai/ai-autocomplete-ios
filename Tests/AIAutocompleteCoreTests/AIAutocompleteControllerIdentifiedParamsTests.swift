import XCTest
@testable import AIAutocompleteCore

/// Coverage for server-identified params: the response tokens tagged
/// `source: "identified"` become tentative client state, render as their own
/// segment, are echoed back on the next request, and are dropped the moment
/// their text stops locating in the input. Mirrors React's
/// `identifiedParams` contract (`utils/segments.ts` + `fetchController`).
@MainActor
final class AIAutocompleteControllerIdentifiedParamsTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(mask: Bool = false) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            maskCompletedText: mask
        )
    }

    private func emptyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-07-29T00:00:00Z")
        )
    }

    /// Response whose input carries one identified token — the shape the
    /// server returns once it recognizes a span of the user's text.
    private func identifiedResponse(
        parameter: String = "contact",
        text: String,
        rawQuery: String = "Send email to Bob"
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: rawQuery,
                input: [
                    InputItem(parameter: "text", text: "Send email to ", state: .completed, source: .selected),
                    InputItem(parameter: parameter, text: text, state: .completed, source: .identified)
                ],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-07-29T00:00:01Z")
        )
    }

    /// Drives the controller to the state where "Bob" is an identified param.
    private func makeControllerWithIdentifiedBob(
        mask: Bool = false
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse(text: "Bob")))

        let controller = AIAutocompleteController(configuration: makeConfig(mask: mask), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send email to Bob")
        await waitUntil { !controller.identifiedParams.isEmpty }
        return (controller, mock)
    }

    // MARK: - Response → state

    func testIdentifiedInputItemsBecomeIdentifiedParams() async {
        let (controller, _) = await makeControllerWithIdentifiedBob()

        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])
        XCTAssertEqual(controller.identifiedParams.map(\.parameter), ["contact"])
        // Completed params are untouched — identified state is separate.
        XCTAssertTrue(controller.completedParams.isEmpty)
    }

    func testIdentifiedParamRendersAsItsOwnSegment() async throws {
        let (controller, _) = await makeControllerWithIdentifiedBob()
        let identified = try XCTUnwrap(controller.identifiedParams.first)

        XCTAssertEqual(
            controller.segments,
            [
                .text("Send email to "),
                .identified(value: "Bob", param: identified)
            ]
        )
    }

    func testNonIdentifiedInputItemsAreIgnored() async {
        // The `selected` echo of the user's own text must not become an
        // identified param — only `source: "identified"` tokens do.
        let (controller, _) = await makeControllerWithIdentifiedBob()

        XCTAssertFalse(controller.identifiedParams.contains { $0.text == "Send email to " })
    }

    // MARK: - Reconciliation

    func testIdentifiedParamIsDroppedWhenItsTextIsEditedAway() async {
        let (controller, _) = await makeControllerWithIdentifiedBob()

        // Synchronous assertion: the drop happens in the same turn as the
        // edit, not when the next response lands.
        controller.updateText("Send email to Bo")

        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertEqual(controller.segments, [.text("Send email to Bo")])
    }

    func testIdentifiedParamSurvivesAnEditThatLeavesItsTextIntact() async {
        let (controller, _) = await makeControllerWithIdentifiedBob()

        controller.updateText("Send email to Bob now")

        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])
    }

    func testResetClearsIdentifiedParams() async {
        let (controller, _) = await makeControllerWithIdentifiedBob()

        controller.reset()

        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertTrue(controller.segments.isEmpty)
    }

    // MARK: - Atomic deletion

    /// Like `makeControllerWithIdentifiedBob`, but with a word *after* the
    /// chip so the space seam between them is observable.
    private func makeControllerWithIdentifiedBobMidSentence() async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse(
            text: "Bob",
            rawQuery: "Send email to Bob today"
        )))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send email to Bob today")
        await waitUntil { !controller.identifiedParams.isEmpty }
        return controller
    }

    func testRemoveIdentifiedParamDeletesTheWholeChipAndItsSeam() async {
        let controller = await makeControllerWithIdentifiedBobMidSentence()
        // "Send email to Bob today" — the chip spans [14, 17).
        XCTAssertTrue(controller.removeIdentifiedParam(atCaret: 17))

        // The whole chip goes, not one character, and the space it separated
        // goes with it — "Send email to  today" would be wrong.
        XCTAssertEqual(controller.text, "Send email to today")
        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertEqual(controller.segments, [.text("Send email to today")])
        // Caret parks where the chip began; it never enters the chip.
        XCTAssertEqual(controller.caretOffset, 14)
        // `filterBase` sat past the chip, so it shifts left with it rather
        // than merely clamping.
        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)

        controller.stop()
    }

    func testRemoveIdentifiedParamIgnoresACaretThatIsNotAtAChipsTrailingEdge() async {
        let controller = await makeControllerWithIdentifiedBobMidSentence()

        XCTAssertFalse(controller.removeIdentifiedParam(atCaret: 16))  // inside
        XCTAssertFalse(controller.removeIdentifiedParam(atCaret: 14))  // leading edge
        XCTAssertFalse(controller.removeIdentifiedParam(atCaret: 23))  // end of text
        XCTAssertEqual(controller.text, "Send email to Bob today")
        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])

        controller.stop()
    }

    func testRemoveIdentifiedParamDropsTheTrailingSpaceOfALeadingChip() async {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse(text: "Bob", rawQuery: "Bob today")))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))
        controller.updateText("Bob today")
        await waitUntil { !controller.identifiedParams.isEmpty }

        // A chip at offset 0 has no left-hand space to pair with, so the space
        // that follows it is the seam.
        XCTAssertTrue(controller.removeIdentifiedParam(atCaret: 3))
        XCTAssertEqual(controller.text, "today")

        controller.stop()
    }

    // MARK: - Wire echo

    func testIdentifiedParamsAreEchoedOnTheNextRequest() async {
        let (controller, mock) = await makeControllerWithIdentifiedBob()
        let before = await mock.invocationCount

        controller.updateText("Send email to Bob now")
        await waitUntil { await mock.invocationCount > before }

        let echoed = await mock.receivedRequests.last?.data.identifiedParams
        XCTAssertEqual(echoed, [IdentifiedParam(parameter: "contact", text: "Bob")])
    }

    func testNoIdentifiedParamsMeansTheFieldIsOmitted() async {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { await mock.invocationCount > 0 }

        let echoed = await mock.receivedRequests.first?.data.identifiedParams
        XCTAssertNil(echoed, "An empty identified set must be omitted from the body, not sent as []")
    }

    func testMaskCompletedTextWithholdsTheIdentifiedEcho() async {
        // Deliberate divergence from React (which always echoes): the echo is
        // the user's own text verbatim, so masking withholds it wholesale —
        // the same stance this SDK takes on telemetry option text.
        let (controller, mock) = await makeControllerWithIdentifiedBob(mask: true)
        let before = await mock.invocationCount
        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])

        controller.updateText("Send email to Bob now")
        await waitUntil { await mock.invocationCount > before }

        let echoed = await mock.receivedRequests.last?.data.identifiedParams
        XCTAssertNil(echoed)
    }

    // MARK: - Helpers

    /// Polls `condition` until it holds or the deadline passes — never assert
    /// on a fixed sleep against a debounced fetch on CI.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
