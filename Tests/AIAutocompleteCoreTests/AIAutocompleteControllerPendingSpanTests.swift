import XCTest
@testable import AIAutocompleteCore

/// Lifecycle coverage for the pending span: it opens on the first keystroke
/// past covered text, rides along as `recently_suggested` on every fetch
/// while open, and closes when the trailing text is resolved, consumed by a
/// selection, or cleared by `reset()`. Mirrors React's `pendingSpan` store
/// subscribers.
@MainActor
final class AIAutocompleteControllerPendingSpanTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    private func response(suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: suggestions,
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-07-29T00:00:00Z")
        )
    }

    private func taskSuggestion() -> Suggestion {
        Suggestion(
            parameter: "task",
            text: "[type]",
            required: true,
            options: [SuggestionOption(text: "Email", isTappable: true)]
        )
    }

    /// Controller that has one actionable suggestion on screen and nothing
    /// typed yet — the state a span opens out of.
    private func makeControllerWithSuggestion() async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response(suggestions: [taskSuggestion()])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        return (controller, mock)
    }

    // MARK: - Opening

    func testSpanOpensOnTextTypedPastCoveredText() async {
        let (controller, _) = await makeControllerWithSuggestion()

        controller.updateText("dinner")

        XCTAssertEqual(controller.pendingSpan?.anchor, 0)
        XCTAssertEqual(controller.pendingSpan?.snapshot.map(\.parameter), ["task"])
    }

    func testNoSpanOpensWithoutActionableSuggestions() async {
        let mock = MockAutocompleteClient(default: .success(response(suggestions: [])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { await mock.invocationCount > 0 }

        controller.updateText("dinner")

        XCTAssertNil(controller.pendingSpan)
    }

    func testWhitespaceOnlyTrailingTextDoesNotOpenASpan() async {
        let (controller, _) = await makeControllerWithSuggestion()

        controller.updateText("   ")

        XCTAssertNil(controller.pendingSpan)
    }

    func testSpanKeepsItsOriginalSnapshotAcrossFurtherTyping() async {
        let (controller, _) = await makeControllerWithSuggestion()
        controller.updateText("din")
        let opened = controller.pendingSpan

        controller.updateText("dinner")

        XCTAssertEqual(controller.pendingSpan?.anchor, opened?.anchor)
        XCTAssertEqual(controller.pendingSpan?.snapshot.map(\.parameter), ["task"])
    }

    // MARK: - Closing

    func testSpanClosesWhenTheTrailingTextIsDeleted() async {
        let (controller, _) = await makeControllerWithSuggestion()
        controller.updateText("dinner")
        XCTAssertNotNil(controller.pendingSpan)

        controller.updateText("")

        XCTAssertNil(controller.pendingSpan)
    }

    func testSpanClosesWhenASelectionConsumesTheTypedText() async {
        let (controller, _) = await makeControllerWithSuggestion()
        controller.updateText("Ema")
        XCTAssertNotNil(controller.pendingSpan)

        controller.selectOption(SuggestionOption(text: "Email", isTappable: true))

        XCTAssertNil(controller.pendingSpan)
    }

    func testResetClearsTheSpan() async {
        let (controller, _) = await makeControllerWithSuggestion()
        controller.updateText("dinner")

        controller.reset()

        XCTAssertNil(controller.pendingSpan)
    }

    // MARK: - Wire hint

    func testOpenSpanSendsRecentlySuggestedOnTheNextFetch() async {
        let (controller, mock) = await makeControllerWithSuggestion()
        let before = await mock.invocationCount

        controller.updateText("dinner")
        await waitUntil { await mock.invocationCount > before }

        let hint = await mock.receivedRequests.last?.data.recentlySuggested
        // The entry carries the tappable option texts shown for the question.
        XCTAssertEqual(hint, [RecentlySuggested(parameter: "task", text: "[type]", options: ["Email"])])
    }

    func testNoSpanMeansTheHintIsOmitted() async {
        let (_, mock) = await makeControllerWithSuggestion()

        let hint = await mock.receivedRequests.first?.data.recentlySuggested
        XCTAssertNil(hint, "No open span must omit the key, not send an empty array")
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
