import XCTest
@testable import AIAutocompleteCore

/// Coverage for the loading skeleton's mirror — `recordSkeletonMirror()` and the
/// `dropdownOptions` / `dropdownSuggestion` derivations it feeds. The behaviour
/// under test: while an answer's request is in flight the dropdown keeps drawing
/// the rows the user answered, even once the next cached pill has taken over as
/// the active suggestion.
@MainActor
final class AIAutocompleteControllerSkeletonMirrorTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    /// Two tappable pills, with different option counts so a mirror of the
    /// first is unmistakably distinguishable from the second's list.
    private func makeMultiPillResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack message", isTappable: true),
                        SuggestionOption(text: "Push notification", isTappable: true)
                    ]),
                    Suggestion(parameter: "audience", text: "[audience]", required: true, options: [
                        SuggestionOption(text: "vip users", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    /// A single date-format pill, answered by a calendar rather than a list.
    private func makeDatePillResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(
                        parameter: "due",
                        text: "[due]",
                        required: true,
                        options: [SuggestionOption(text: "2026-05-28", isTappable: true)],
                        type: SuggestionType(kind: "date")
                    )
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func bootstrap(
        response: AutocompleteResponse
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        return (controller, mock)
    }

    // MARK: - Recording

    func testAnsweringRecordsTheOnScreenOptionsAndTheirQuestion() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        let onScreen = controller.filteredOptions
        XCTAssertEqual(onScreen.count, 3)

        controller.selectOption(option, in: active)

        XCTAssertEqual(controller.skeletonOptions, onScreen)
        XCTAssertEqual(controller.skeletonSuggestion?.parameter, "task")
    }

    func testCalendarAnswerRecordsNoMirror() async throws {
        let (controller, _) = await bootstrap(response: makeDatePillResponse())
        XCTAssertEqual(controller.activeFormatType, .date)

        // Driven directly rather than through a day tap: the clause under test
        // is the recorder's calendar guard, and a calendar pick reaches it by
        // several routes. Day cells have no skeleton form, so the grid falls
        // back to its cold-load placeholder bars rather than mirroring a month.
        controller.recordSkeletonMirror()

        XCTAssertNil(controller.skeletonOptions)
        XCTAssertNil(controller.skeletonSuggestion)
    }

    func testRecordingDropsAnyEarlierMirrorWhenThereIsNothingOnScreen() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        XCTAssertNotNil(controller.skeletonOptions)

        // No suggestions left means no list on screen to mirror — the previous
        // answer's rows must not leak into the next load.
        controller.suggestions = []
        controller.recordSkeletonMirror()

        XCTAssertNil(controller.skeletonOptions)
        XCTAssertNil(controller.skeletonSuggestion)
    }

    // MARK: - What the dropdown draws

    func testMirrorHoldsTheAnsweredRowsOnceTheNextCachedPillTakesOver() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        let answered = controller.filteredOptions

        controller.selectOption(option, in: active)

        // Stand in for the ~170 ms selection window closing while the answer's
        // request is still in flight: the removal timer has dropped the
        // answered pill, so the cached `[audience]` pill is now active.
        controller.suggestions.removeAll { $0.parameter == "task" }
        controller.inSelectionAnimation = false

        XCTAssertTrue(controller.inlineLoading)
        XCTAssertTrue(controller.drawsSkeletonMirror)
        // The active pill really has advanced...
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["vip users"])
        // ...but the skeleton still draws the three rows the user answered,
        // rather than resizing to the one row of a list they never saw.
        XCTAssertEqual(controller.dropdownOptions, answered)
        XCTAssertEqual(controller.dropdownSuggestion?.parameter, "task")
    }

    func testMirrorIsInvisibleDuringTheSelectionAnimation() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)

        // The just-tapped options are still on screen for their press animation;
        // no skeleton is drawn yet, so the mirror must not divert rendering.
        XCTAssertTrue(controller.inSelectionAnimation)
        XCTAssertFalse(controller.inlineLoading)
        XCTAssertFalse(controller.drawsSkeletonMirror)
        XCTAssertEqual(controller.dropdownOptions, controller.filteredOptions)
    }

    func testDropdownOptionsFallBackToFilteredOptionsWhenIdle() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())

        XCTAssertFalse(controller.isLoading)
        XCTAssertNil(controller.skeletonOptions)
        XCTAssertEqual(controller.dropdownOptions, controller.filteredOptions)
        XCTAssertEqual(controller.dropdownSuggestion?.parameter, "task")
    }

    // MARK: - Release

    func testMirrorIsReleasedWhenTheAnswersRequestSettles() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        XCTAssertNotNil(controller.skeletonOptions)

        await waitUntil { !controller.isLoading }

        XCTAssertNil(controller.skeletonOptions)
        XCTAssertNil(controller.skeletonSuggestion)
    }

    func testResetReleasesTheMirror() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        XCTAssertNotNil(controller.skeletonOptions)

        controller.reset()

        XCTAssertNil(controller.skeletonOptions)
        XCTAssertNil(controller.skeletonSuggestion)
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls `condition` on the main actor until it holds or `timeout` elapses.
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
