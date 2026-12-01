import XCTest
@testable import AIAutocompleteCore

/// The controller's half of async `optionOverrides`: the server is
/// not asked while an override owns the pill on screen, an empty answer hands
/// the phrase to the server once, a slow answer shows the loading state, and
/// `reset()` / `stop()` / pickers / re-edit each treat the consumer the way the
/// JS SDK's `AIAutocomplete.optionOverrides.test.ts` pins.
@MainActor
final class AIAutocompleteControllerOptionSourceTests: XCTestCase {

    // MARK: - Fixtures

    /// Records what the consumer was asked, across the concurrency boundary.
    private actor Asks {
        private(set) var queries: [String] = []
        func record(_ query: String) { queries.append(query) }
    }

    private func option(_ text: String) -> SuggestionOption {
        SuggestionOption(text: text, isTappable: true)
    }

    private func response(
        _ pill: Suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true),
            SuggestionOption(text: "Slack", isTappable: true)
        ])
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    pill
                ],
                isReady: false
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-17T00:00:00Z")
        )
    }

    private func makeController(
        overrides: OptionOverrides,
        response: AutocompleteResponse? = nil
    ) -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response ?? self.response()))
        let config = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            optionOverrides: overrides
        )
        return (AIAutocompleteController(configuration: config, client: mock), mock)
    }

    private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func requestCount(_ mock: MockAutocompleteClient) async -> Int {
        await mock.receivedRequests.count
    }

    // MARK: - The consumer, not the server

    func testThePillIsAskedOnArrivalAndTheServersOptionsNeverShow() async {
        let asks = Asks()
        let (controller, _) = makeController(overrides: ["task": { query, _ in
            await asks.record(query)
            return [SuggestionOption(text: "Newsletter", isTappable: true)]
        }])

        controller.start()
        await waitUntil { controller.filteredOptions.map(\.text) == ["Newsletter"] }

        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Newsletter"])
        let asked = await asks.queries
        XCTAssertEqual(asked, [""], "A pill arriving is asked for its default list")
        controller.stop()
    }

    func testTypingAsksTheConsumerOnTheDebounceAndNotTheServer() async {
        let asks = Asks()
        let (controller, mock) = makeController(overrides: ["task": { query, _ in
            await asks.record(query)
            return [SuggestionOption(text: "News:\(query)", isTappable: true)]
        }])
        controller.start()
        await waitUntil { !controller.filteredOptions.isEmpty }
        let before = await requestCount(mock)

        controller.updateText("Create a Ne")
        await waitUntil { controller.filteredOptions.map(\.text) == ["News:Ne"] }
        try? await Task.sleep(for: .milliseconds(400))

        let after = await requestCount(mock)
        XCTAssertEqual(after, before, "While the override owns the pill the server is not asked")
        let asked = await asks.queries
        XCTAssertEqual(asked, ["", "Ne"])
        XCTAssertEqual(controller.optionQuery, "Ne")
        controller.stop()
    }

    func testAnEmptyAnswerHandsThePhraseToTheServerOnce() async {
        let asks = Asks()
        let (controller, mock) = makeController(overrides: ["task": { query, _ in
            await asks.record(query)
            return query.isEmpty ? [SuggestionOption(text: "Newsletter", isTappable: true)] : []
        }])
        controller.start()
        await waitUntil { !controller.filteredOptions.isEmpty }
        let before = await requestCount(mock)

        controller.updateText("Create a zz")
        for _ in 0..<200 where await requestCount(mock) == before {
            try? await Task.sleep(for: .milliseconds(10))
        }
        try? await Task.sleep(for: .milliseconds(400))

        let after = await requestCount(mock)
        XCTAssertEqual(after, before + 1, "The miss goes to the server exactly once")
        let lastRaw = await mock.receivedRequests.last?.data.rawQuery
        XCTAssertEqual(lastRaw?.hasSuffix("zz"), true)
        let asked = await asks.queries
        XCTAssertEqual(
            asked.filter { $0 == "zz" }.count, 1,
            "The server re-suggesting the same parameter must not re-ask the missed phrase"
        )
        controller.stop()
    }

    // MARK: - Loading state

    func testASlowAnswerShowsTheLoadingStateUntilItLands() async {
        let (controller, _) = makeController(overrides: ["task": { _, _ in
            try await Task.sleep(for: .milliseconds(250))
            return [SuggestionOption(text: "Newsletter", isTappable: true)]
        }])

        controller.start()
        await waitUntil { controller.isSearchingOptions }
        XCTAssertTrue(controller.isSearchingOptions)
        XCTAssertTrue(controller.inlineLoading, "The pill and the skeleton show the search as loading")

        await waitUntil { !controller.isSearchingOptions }
        XCTAssertFalse(controller.inlineLoading)
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Newsletter"])
        XCTAssertEqual(controller.optionSearch, OptionSearch(parameter: "task", query: "", isLoading: false))
        controller.stop()
    }

    func testASlowAskHoldsTheDropdownOpenOnceTheConsumerHasAnswered() async {
        // The response delivers the overridden pill empty, so it is the
        // consumer's first answer that lets a later pending ask hold the panel
        // open with its skeleton — otherwise typing a phrase the last answer
        // doesn't cover would close the dropdown until the next answer.
        let (controller, _) = makeController(overrides: ["task": { query, _ in
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(400)) }
            return [SuggestionOption(text: "Newsletter", isTappable: true)]
        }])
        controller.setFocused(true)
        controller.start()
        await waitUntil { controller.filteredOptions.map(\.text) == ["Newsletter"] }
        XCTAssertTrue(controller.hasDeliveredOptions)

        controller.updateText("Create a zz")
        await waitUntil { controller.isSearchingOptions }
        XCTAssertTrue(controller.filteredOptions.isEmpty, "the last answer has nothing for zz")
        XCTAssertTrue(controller.isDropdownOpen, "the pending ask holds the panel open")
        controller.stop()
    }

    func testResetAbandonsAnAskInFlight() async {
        let (controller, _) = makeController(overrides: ["task": { _, _ in
            try await Task.sleep(for: .milliseconds(250))
            return [SuggestionOption(text: "Newsletter", isTappable: true)]
        }])
        controller.start()
        await waitUntil { controller.isSearchingOptions }

        controller.reset()
        XCTAssertNil(controller.optionSearch)
        XCTAssertFalse(controller.isSearchingOptions)
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(controller.suggestions.isEmpty, "The abandoned answer writes nothing")
    }

    func testStopLeavesNoSkeletonBehind() async {
        let (controller, _) = makeController(overrides: ["task": { _, _ in
            try await Task.sleep(for: .seconds(5))
            return []
        }])
        controller.start()
        await waitUntil { controller.isSearchingOptions }

        controller.stop()
        XCTAssertFalse(controller.isSearchingOptions)
        XCTAssertFalse(controller.inlineLoading)
    }

    func testStartAfterStopAsksThePillAgain() async {
        // A view leaving the window calls `stop()`, which abandons the ask;
        // coming back calls `start()`, which has to ask again or the pill sits
        // with no options until the user types.
        let asks = Asks()
        let (controller, _) = makeController(overrides: ["task": { query, _ in
            await asks.record(query)
            if await asks.queries.count == 1 { try await Task.sleep(for: .seconds(5)) }
            return [SuggestionOption(text: "Newsletter", isTappable: true)]
        }])
        controller.start()
        await waitUntil { controller.isSearchingOptions }

        controller.stop()
        controller.start()
        await waitUntil { controller.filteredOptions.map(\.text) == ["Newsletter"] }

        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Newsletter"])
        let asked = await asks.queries
        XCTAssertEqual(asked.count, 2, "asked on arrival, then again on resume")
        controller.stop()
    }

    // MARK: - Pickers and re-edit

    func testADatePillIsNotAskedItIsAnsweredWithTheCalendar() async {
        let asks = Asks()
        let date = Suggestion(
            parameter: "when", text: "[when]", required: true, options: [],
            type: SuggestionType(kind: "date", dateFormat: "YYYY-MM-DD")
        )
        let (controller, _) = makeController(
            overrides: ["when": { query, _ in
                await asks.record(query)
                return []
            }],
            response: response(date)
        )

        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        try? await Task.sleep(for: .milliseconds(100))

        let asked = await asks.queries
        XCTAssertTrue(asked.isEmpty)
        XCTAssertNil(controller.optionSearch)
        controller.stop()
    }

    func testReEditingAnOverriddenParamAsksTheConsumerForItsList() async throws {
        let asks = Asks()
        let (controller, _) = makeController(overrides: ["task": { query, _ in
            await asks.record(query)
            return [
                SuggestionOption(text: "Newsletter", isTappable: true),
                SuggestionOption(text: "Digest", isTappable: true)
            ]
        }])
        controller.start()
        await waitUntil { controller.filteredOptions.count == 2 }
        let pick = try XCTUnwrap(controller.filteredOptions.first)
        controller.selectOption(pick)
        await waitUntil { controller.completedParams.count == 1 }
        let param = try XCTUnwrap(controller.completedParams.first)
        let asksBefore = await asks.queries.count

        controller.startEditingParam(param.id)
        await waitUntil { controller.optionSearch?.isLoading == false && controller.editingParam != nil }
        try? await Task.sleep(for: .milliseconds(50))

        let asksAfter = await asks.queries.count
        XCTAssertEqual(asksAfter, asksBefore + 1, "Entering a re-edit asks the consumer once")
        XCTAssertEqual(controller.editingParam?.options.map(\.text), ["Newsletter", "Digest"])
        controller.stop()
    }
}
