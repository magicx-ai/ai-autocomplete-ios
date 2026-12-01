import XCTest
@testable import AIAutocompleteCore

/// Coverage for `commitOnWordEnd`: while a word is still being typed it never
/// becomes a chip — neither a client exact match nor a server identified
/// param — and it does once the word ends (space, `endTypedWord()`,
/// `submit()`). Mirrors vanilla's `commitOnWordEnd.test.ts`.
@MainActor
final class AIAutocompleteControllerWordEndTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        commitOnWordEnd: Bool = true,
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            commitOnWordEnd: commitOnWordEnd,
            onSubmit: onSubmit
        )
    }

    /// A placeholder ("Create a") plus one tappable suggestion, so typing
    /// "Create a Email" reaches the sync exact-match path.
    private func makeBootstrapResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-10-15T00:00:00Z")
        )
    }

    private func emptyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-10-15T00:00:00Z")
        )
    }

    /// A response identifying "Bob" — the last word of "Send email to Bob".
    private func identifiedBobResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Send email to Bob",
                input: [
                    InputItem(parameter: "text", text: "Send email to ", state: .completed, source: .selected),
                    InputItem(parameter: "contact", text: "Bob", state: .completed, source: .identified)
                ],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-10-15T00:00:01Z")
        )
    }

    private func makeBootstrappedController(
        config: AIAutocompleteController.Configuration
    ) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(makeBootstrapResponse()))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty && !controller.isLoading }
        return controller
    }

    /// Drives "Send email to Bob" (no trailing space) through a response that
    /// identifies "Bob", and waits for that response to land.
    private func makeControllerAfterIdentifiedBob() async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedBobResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { await mock.invocationCount >= 1 && !controller.isLoading }

        controller.updateText("Send email to Bob")
        await waitUntil { await mock.invocationCount >= 2 && !controller.isLoading }
        return controller
    }

    // MARK: - Exact match

    func testOptionIsOffByDefault() {
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        XCTAssertFalse(config.commitOnWordEnd)
    }

    func testOpenWordDoesNotBecomeAChip() async {
        let controller = await makeBootstrappedController(config: makeConfig())

        controller.updateText("Create a Email")

        XCTAssertTrue(controller.completedParams.isEmpty)
    }

    func testSpaceEndsTheWordAndMakesTheChip() async {
        let controller = await makeBootstrappedController(config: makeConfig())

        controller.updateText("Create a Email")
        controller.updateText("Create a Email ")

        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
    }

    func testEndTypedWordMakesTheChip() async {
        let controller = await makeBootstrappedController(config: makeConfig())
        controller.updateText("Create a Email")

        XCTAssertTrue(controller.endTypedWord())
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        // The word has ended; a second call has nothing to do.
        XCTAssertFalse(controller.endTypedWord())
    }

    func testEndTypedWordThatMakesAChipFetchesTheNextSuggestions() async {
        let mock = MockAutocompleteClient(default: .success(makeBootstrapResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty && !controller.isLoading }
        controller.updateText("Create a Email")
        // Both debounce tiers fire and are suppressed: the open word is not
        // an exact match, and tappable options still match it.
        try? await Task.sleep(for: .milliseconds(450))
        let countBefore = await mock.invocationCount

        XCTAssertTrue(controller.endTypedWord())

        await waitUntil { await mock.invocationCount > countBefore }
        let countAfter = await mock.invocationCount
        XCTAssertEqual(countAfter, countBefore + 1)
    }

    func testEndTypedWordIsANoOpWhenTheOptionIsOff() async {
        let controller = await makeBootstrappedController(config: makeConfig(commitOnWordEnd: false))
        controller.updateText("Create a Ema")

        XCTAssertFalse(controller.endTypedWord())
    }

    func testSubmitEndsTheWordFirst() async {
        var submitted: AutocompleteResult?
        let controller = await makeBootstrappedController(config: makeConfig(onSubmit: { submitted = $0 }))
        controller.updateText("Create a Email")

        controller.submit()

        XCTAssertEqual(submitted?.completedParams.compactMap(\.text), ["Email"])
    }

    // MARK: - Identified params

    func testIdentifiedParamEndingTheOpenWordIsHeld() async {
        let controller = await makeControllerAfterIdentifiedBob()

        XCTAssertTrue(controller.identifiedParams.isEmpty)
    }

    func testHeldIdentifiedParamIsAdmittedWhenTheWordEnds() async {
        let controller = await makeControllerAfterIdentifiedBob()

        controller.updateText("Send email to Bob ")

        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])
    }

    func testHeldIdentifiedParamIsAdmittedByEndTypedWord() async {
        let controller = await makeControllerAfterIdentifiedBob()

        XCTAssertTrue(controller.endTypedWord())
        XCTAssertEqual(controller.identifiedParams.map(\.text), ["Bob"])
    }

    func testHeldIdentifiedParamIsDroppedWhenTheWordKeepsGoing() async {
        let controller = await makeControllerAfterIdentifiedBob()

        controller.updateText("Send email to Bobby")
        controller.updateText("Send email to Bobby ")

        XCTAssertTrue(controller.identifiedParams.isEmpty)
    }

    // MARK: - Helpers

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
