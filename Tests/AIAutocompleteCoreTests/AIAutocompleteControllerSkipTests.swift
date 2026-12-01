import XCTest
@testable import AIAutocompleteCore

/// Coverage for `skipActivePill()`: the skip log, its dedupe-by-type rule, the
/// pill queue mutation, the two no-op guards, the immediate fetch when the last
/// cached pill is skipped, and the skip echo on requests and submit results.
/// Mirrors React's `skipActivePill` tests in `tests/AIAutocomplete.test.ts`.
///
/// The pure raced-skip filter is exercised in `SkippedParamsTests`; this file
/// covers the controller-side wiring of it.
@MainActor
final class AIAutocompleteControllerSkipTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            onSubmit: onSubmit
        )
    }

    /// One placeholder row + one tappable suggestion — skipping it consumes
    /// the last cached pill.
    private func makeSinglePillResponse() -> AutocompleteResponse {
        makeResponse(suggestions: [
            Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
            Suggestion(parameter: "task", text: "[type]", required: true, options: [
                SuggestionOption(text: "Email", isTappable: true)
            ])
        ])
    }

    /// Two tappable suggestions of different types — skipping the first
    /// leaves one cached pill, so no fetch should go out.
    private func makeMultiPillResponse() -> AutocompleteResponse {
        makeResponse(suggestions: [
            Suggestion(parameter: "task", text: "[type]", required: true, options: [
                SuggestionOption(text: "Email", isTappable: true)
            ]),
            Suggestion(parameter: "goal", text: "[goal]", required: true, options: [
                SuggestionOption(text: "grow revenue", isTappable: true)
            ])
        ])
    }

    /// Two tappable suggestions of the SAME type — skipping both must record
    /// a single entry, and filling the second must retire the skip.
    private func makeSameTypeResponse() -> AutocompleteResponse {
        makeResponse(suggestions: [
            Suggestion(parameter: "task", text: "[type]", required: true, options: [
                SuggestionOption(text: "Email", isTappable: true)
            ]),
            Suggestion(parameter: "task", text: "[another parameter]", required: true, options: [
                SuggestionOption(text: "Slack", isTappable: true)
            ])
        ])
    }

    private func makeResponse(suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: suggestions,
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func bootstrap(
        response: AutocompleteResponse,
        config: AIAutocompleteController.Configuration? = nil
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(
            configuration: config ?? makeConfig(),
            client: mock
        )
        controller.start()
        await drain()
        return (controller, mock)
    }

    // MARK: - Skip bookkeeping

    func testSkipRecordsTheSuggestionAndDropsItFromTheQueue() async {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())

        controller.skipActivePill()

        XCTAssertEqual(controller.skippedParams.map(\.parameter), ["task"])
        XCTAssertEqual(controller.skippedParams.first?.suggestionPlaceholder, "[type]")
        // The skipped pill is gone; the next one is now active.
        XCTAssertEqual(controller.suggestions.map(\.parameter), ["goal"])
        XCTAssertEqual(controller.activeSuggestion?.parameter, "goal")
        XCTAssertEqual(controller.activeIndex, -1)
        // Cached pills remain, so `.manual` mode keeps the dropdown available.
        XCTAssertTrue(controller.pillTapped)
    }

    func testSkippingTheLastPillClearsPillTapped() async {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())

        controller.skipActivePill()

        // Placeholder rows are not actionable and stay put.
        XCTAssertEqual(controller.suggestions.map(\.parameter), ["placeholder"])
        XCTAssertFalse(controller.pillTapped)
    }

    func testSkippingTheSameTypeTwiceRecordsOneEntry() async {
        let (controller, _) = await bootstrap(response: makeSameTypeResponse())

        controller.skipActivePill()
        controller.skipActivePill()

        XCTAssertEqual(controller.skippedParams.map(\.parameter), ["task"])
        XCTAssertEqual(controller.skippedParams.first?.suggestionPlaceholder, "[type]")
        XCTAssertTrue(controller.suggestions.isEmpty)
    }

    func testSkipWithNoActionableSuggestionIsNoOp() async {
        let (controller, mock) = await bootstrap(response: .empty)

        controller.skipActivePill()
        await drain()

        XCTAssertTrue(controller.skippedParams.isEmpty)
        let calls = await mock.invocationCount
        XCTAssertEqual(calls, 1)  // only the cold-start fetch
    }

    func testResetClearsSkippedParams() async {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        controller.skipActivePill()
        XCTAssertFalse(controller.skippedParams.isEmpty)

        controller.reset()

        XCTAssertTrue(controller.skippedParams.isEmpty)
    }

    // MARK: - No-op guards

    /// While a completed param is being re-edited the dropdown is driven by
    /// `editingParam`, not by `suggestions` — skipping would drop the head of
    /// the queued pills, which is not what the user is looking at.
    func testSkipDuringReEditIsNoOp() async throws {
        let (controller, mock) = await bootstrap(response: makeSameTypeResponse())
        let active = try XCTUnwrap(controller.activeSuggestion)
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await drain()

        let param = try XCTUnwrap(controller.completedParams.first)
        controller.startEditingParam(param.id)
        XCTAssertNotNil(controller.editingParam)
        let queuedBefore = controller.suggestions.map(\.text)
        let callsBefore = await mock.invocationCount

        controller.skipActivePill()
        await drain()

        XCTAssertTrue(controller.skippedParams.isEmpty)
        XCTAssertEqual(controller.suggestions.map(\.text), queuedBefore)
        XCTAssertNotNil(controller.editingParam)
        let callsAfter = await mock.invocationCount
        XCTAssertEqual(callsAfter, callsBefore)
    }

    /// For the ~170 ms selection window the answered suggestion is still at
    /// index 0 while the fetch it triggered is in flight. Skipping there would
    /// record the answer the user just *gave* as declined.
    func testSkipDuringTheSelectionWindowIsNoOp() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.activeSuggestion)
        let option = try XCTUnwrap(active.options?.first)

        // No drain: the selection window is armed synchronously, so this runs
        // inside it — exactly the window a fast double-tap would land in.
        controller.selectOption(option, in: active)
        XCTAssertTrue(controller.inSelectionAnimation)
        let queuedBefore = controller.suggestions.map(\.text)

        controller.skipActivePill()

        XCTAssertTrue(controller.skippedParams.isEmpty)
        XCTAssertEqual(controller.suggestions.map(\.text), queuedBefore)
    }

    // MARK: - Fetch behavior

    func testSkippingTheLastPillFetchesImmediatelyWithTheSkipEcho() async {
        let (controller, mock) = await bootstrap(response: makeSinglePillResponse())

        controller.skipActivePill()
        await drain()

        let calls = await mock.invocationCount
        XCTAssertEqual(calls, 2)  // cold start + the undebounced skip fetch
        let sent = await mock.receivedRequests.last?.data.completedParams
        XCTAssertEqual(sent?.map(\.parameter), ["task"])
        XCTAssertEqual(sent?.map(\.text), ["skipped"])
        XCTAssertEqual(sent?.first?.placeholder, "")
    }

    func testSkipWithCachedPillsRemainingDoesNotFetch() async {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())

        controller.skipActivePill()
        await drain()

        let calls = await mock.invocationCount
        XCTAssertEqual(calls, 1)  // the skip rides along on the next request
    }

    func testMaskedRequestStillCarriesTheSkipEcho() async {
        var config = makeConfig()
        config.maskCompletedText = true
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: config
        )

        controller.skipActivePill()
        await drain()

        let sent = await mock.receivedRequests.last?.data.completedParams
        XCTAssertEqual(sent?.map(\.text), ["skipped"])
    }

    /// The server wins on a skip the request actually carried: re-suggesting
    /// that type is the server refusing to drop a required param, not a stale
    /// response, so the pill legitimately comes back.
    func testResponseMayReSuggestATypeTheRequestReportedAsSkipped() async {
        let mock = MockAutocompleteClient(default: .success(makeSinglePillResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()

        // The skip consumes the last pill, so a fetch goes out carrying it —
        // and the default response offers "task" again.
        controller.skipActivePill()
        await drain()

        XCTAssertEqual(controller.skippedParams.map(\.parameter), ["task"])
        XCTAssertEqual(controller.actionableSuggestions.map(\.parameter), ["task"])
    }

    // MARK: - Submit result

    func testSubmitResultCarriesSkippedParams() async {
        let box = ResultBox()
        let config = makeConfig(onSubmit: { box.result = $0 })
        let (controller, _) = await bootstrap(response: makeMultiPillResponse(), config: config)

        controller.skipActivePill()
        controller.updateText("Email the team")
        controller.submit()

        let params = box.result?.completedParams ?? []
        XCTAssertEqual(params.map(\.parameter), ["task"])
        XCTAssertEqual(params.map(\.text), ["skipped"])
    }

    func testSkipIsWithheldOnceAParamOfThatTypeIsFilled() async throws {
        let box = ResultBox()
        let config = makeConfig(onSubmit: { box.result = $0 })
        let (controller, _) = await bootstrap(response: makeSameTypeResponse(), config: config)

        controller.skipActivePill()
        let active = try XCTUnwrap(controller.activeSuggestion)
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        controller.submit()

        // The skip survives in the log (it self-heals if the user deletes the
        // text) but is filtered out of the payload while the type is filled.
        XCTAssertEqual(controller.skippedParams.map(\.parameter), ["task"])
        let params = box.result?.completedParams ?? []
        XCTAssertEqual(params.map(\.text), ["Slack"])
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }
}

/// Captures the `onSubmit` payload out of the configuration closure. Mirrors
/// the `Box` helper the other controller test files use.
private final class ResultBox: @unchecked Sendable {
    var result: AutocompleteResult?
}
