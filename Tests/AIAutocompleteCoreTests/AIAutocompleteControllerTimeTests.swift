import XCTest
@testable import AIAutocompleteCore

/// The controller's half of the time wheel: which pill answers with it, where
/// it opens, how it moves and commits, and the gates that keep options the user
/// cannot see from answering the pill. Mirrors the JS SDK's
/// `tests/time/timePicker.test.ts` core cases.
@MainActor
final class AIAutocompleteControllerTimeTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    /// A time pill that still carries server options — the wheel hides them,
    /// and they only choose where it opens.
    private func timeSuggestion() -> Suggestion {
        Suggestion(parameter: "reminder_time", text: "[time]", required: true, options: [
            SuggestionOption(text: "6 PM", isTappable: true),
            SuggestionOption(text: "7 PM", isTappable: true),
            SuggestionOption(text: "8 PM", isTappable: true)
        ], type: .init(kind: "time"))
    }

    private func response(with suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: suggestions,
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-11T00:00:00Z")
        )
    }

    private func bootstrap(with suggestions: [Suggestion]) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(response(with: suggestions)))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        return controller
    }

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    // MARK: - The wheel replaces the options

    func testTimePillShowsTheWheelAndNoOptions() async throws {
        let controller = await bootstrap(with: [timeSuggestion()])

        XCTAssertEqual(controller.activeFormatType, .time)
        XCTAssertNil(controller.dateView)
        XCTAssertEqual(controller.filteredOptions, [])
        let view = try XCTUnwrap(controller.timeView)
        XCTAssertEqual(view, TimeView(minutes: 19 * 60, isTouched: false), "the middle suggested time")
    }

    func testOrdinaryPillHasNoWheel() async {
        let suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true)
        ])
        let controller = await bootstrap(with: [suggestion])

        XCTAssertNil(controller.timeView)
        controller.stepTime(by: 5)
        controller.commitTime()
        XCTAssertEqual(controller.completedParams, [])
    }

    // MARK: - Moving

    func testSteppingMovesTheWheelAndMarksItTouched() async {
        let controller = await bootstrap(with: [timeSuggestion()])

        controller.stepTime(by: TimeOfDay.stepMinutes)
        XCTAssertEqual(controller.timeView, TimeView(minutes: 19 * 60 + 5, isTouched: true))

        controller.stepTime(by: -2 * TimeOfDay.stepMinutes)
        XCTAssertEqual(controller.timeView?.minutes, 18 * 60 + 55)
        XCTAssertEqual(controller.completedParams, [], "moving the wheel commits nothing")
    }

    func testSetTimeSnapsToTheStep() async {
        let controller = await bootstrap(with: [timeSuggestion()])

        controller.setTime(minutes: 9 * 60 + 42)
        XCTAssertEqual(controller.timeView?.minutes, 9 * 60 + 40)
    }

    func testResetPutsTheWheelBackOnItsSuggestion() async {
        let controller = await bootstrap(with: [timeSuggestion()])
        controller.stepTime(by: 30)

        controller.resetTime()
        XCTAssertEqual(controller.timeView, TimeView(minutes: 19 * 60, isTouched: false))
    }

    // MARK: - Committing

    func testCommitAnswersThePillWithTheTimeAndItsExactValue() async throws {
        let controller = await bootstrap(with: [timeSuggestion()])
        controller.stepTime(by: 30)

        controller.commitTime()

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "7:30 PM")
        XCTAssertEqual(param.parameter, "reminder_time")
        XCTAssertEqual(param.metadata?[TimeOfDay.metadataKey]?.stringValue, "19:30")
        XCTAssertEqual(param.type?.kind, "time")
        XCTAssertTrue(controller.text.contains("7:30 PM"))
        // The server may suggest the same parameter again, so the key never
        // changes — the commit itself has to drop the turn.
        XCTAssertNil(controller.timeDraft)
    }

    func testReEditReopensTheWheelOnTheCommittedTime() async throws {
        let controller = await bootstrap(with: [timeSuggestion()])
        controller.setTime(minutes: 21 * 60 + 40)
        controller.commitTime()
        await drain()
        let param = try XCTUnwrap(controller.completedParams.first)

        controller.startEditingParam(param.id)

        XCTAssertEqual(controller.activeFormatType, .time)
        XCTAssertEqual(controller.timeView, TimeView(minutes: 21 * 60 + 40, isTouched: false))
        XCTAssertEqual(controller.filteredOptions, [])
    }

    // MARK: - Gates

    /// The server's options for a time pill are never on screen, so typing
    /// text that happens to equal one must not answer the pill with it.
    func testExactMatchPromotionIsSuppressedForATimePill() async {
        let controller = await bootstrap(with: [timeSuggestion()])

        controller.updateText("7 PM")

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "reminder_time" })
    }

    /// A turn is scoped to its pill: once the pill being answered changes, the
    /// draft is dropped rather than left to resurrect when the key recurs.
    func testATurnIsDroppedWhenThePillChanges() async {
        let controller = await bootstrap(with: [timeSuggestion()])
        controller.stepTime(by: 30)
        XCTAssertNotNil(controller.timeDraft)

        controller.suggestions = []
        XCTAssertNil(controller.timeDraft)

        controller.suggestions = [timeSuggestion()]
        XCTAssertEqual(controller.timeView?.isTouched, false)
    }
}
