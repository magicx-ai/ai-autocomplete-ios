import XCTest
@testable import AIAutocompleteCore

/// Coverage for the response-time half of `optionOverrides`: an overridden
/// parameter lands with NO options, because the consumer — not the server —
/// says what that pill offers, and it answers later through
/// `OptionSourceController`. Mirrors the JS SDK's `utils/overrides.ts`.
final class OptionOverridesEngineTests: XCTestCase {

    // MARK: - Fixtures

    private func opt(_ text: String, tappable: Bool = true) -> SuggestionOption {
        SuggestionOption(text: text, isTappable: tappable)
    }

    private func sug(
        parameter: String,
        text: String = "[type]",
        required: Bool = true,
        options: [SuggestionOption]?
    ) -> Suggestion {
        Suggestion(parameter: parameter, text: text, required: required, options: options)
    }

    /// Answers nothing — the strip never calls it; only its presence matters.
    private func override() -> OptionOverride {
        { _, _ in [] }
    }

    // MARK: - strip

    func testReturnsSuggestionsUnchangedWhenOverridesEmpty() {
        let input = [sug(parameter: "task", options: [opt("Email")])]
        XCTAssertEqual(OptionOverridesEngine.strip(from: input, using: [:]), input)
    }

    func testLeavesSuggestionsWithoutAnOverrideUntouched() {
        let input = [
            sug(parameter: "task", options: [opt("Email")]),
            sug(parameter: "goal", options: [opt("Onboarding")])
        ]
        XCTAssertEqual(OptionOverridesEngine.strip(from: input, using: ["unrelated": override()]), input)
    }

    func testDropsTheServersOptionsForAnOverriddenParameter() {
        // The server's list must never reach the screen for an overridden
        // parameter — nor exact-match promotion, which reads the stored options.
        let input = [sug(parameter: "task", options: [opt("Email"), opt("Slack")])]
        let result = OptionOverridesEngine.strip(from: input, using: ["task": override()])
        XCTAssertEqual(result.first?.options, [])
    }

    func testStripsOnlyTheOverriddenParameterInAMixedSet() {
        let input = [
            sug(parameter: "task", options: [opt("Email")]),
            sug(parameter: "goal", options: [opt("Onboarding")])
        ]
        let result = OptionOverridesEngine.strip(from: input, using: ["task": override()])
        XCTAssertEqual(result[0].options, [])
        XCTAssertEqual(result[1].options?.map(\.text), ["Onboarding"])
    }

    func testKeepsEveryOtherFieldOfTheSuggestion() {
        // The old response-time rebuild dropped fields it didn't list; a
        // server-declared `type` (the calendar), `leadIn` and `completesWord`
        // must all survive the strip.
        let descriptor = SuggestionType(kind: "date", dateFormat: "DD/MM/YYYY")
        let source = Suggestion(
            parameter: "arrival", text: "[arrival]", required: false, options: [opt("Tomorrow")],
            type: descriptor, leadIn: "from", completesWord: true
        )
        let result = OptionOverridesEngine.strip(from: [source], using: ["arrival": override()])
        XCTAssertEqual(result, [source.replacingOptions([])])
        XCTAssertEqual(result.first?.type, descriptor)
        XCTAssertEqual(result.first?.leadIn, "from")
        XCTAssertEqual(result.first?.completesWord, true)
        XCTAssertEqual(result.first?.required, false)
    }
}
