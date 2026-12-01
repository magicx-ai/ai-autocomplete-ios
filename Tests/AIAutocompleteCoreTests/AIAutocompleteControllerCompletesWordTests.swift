import XCTest
@testable import AIAutocompleteCore

/// Coverage for the server's `completes_word` flag on a suggestion, which
/// decides how a picked option joins the typed text: `true` replaces the last
/// typed word, `false` appends without removing overlap, and absent keeps the
/// overlap removal. Mirrors React's
/// `tests/selection/SelectionFlow.completesWord.test.ts`.
@MainActor
final class AIAutocompleteControllerCompletesWordTests: XCTestCase {

    // MARK: - Fixtures

    private let seoul = CompletedParamState(
        placeholder: "",
        parameter: "origin",
        text: "Seoul",
        suggestionParameter: "origin",
        suggestionPlaceholder: "From",
        options: []
    )

    private func suggestion(_ picked: SuggestionOption, completesWord: Bool?) -> Suggestion {
        Suggestion(
            parameter: "destination",
            text: "To",
            required: true,
            options: [picked],
            completesWord: completesWord
        )
    }

    private func option(_ text: String) -> SuggestionOption {
        SuggestionOption(text: text, parameter: "destination", isTappable: true)
    }

    /// Mounts a controller whose every response carries `suggestion`, then
    /// types `text` and makes the whole of it the filter base, as when the
    /// response answered all of it.
    private func mount(
        _ suggestion: Suggestion,
        typing text: String,
        completedParams: [CompletedParamState] = []
    ) async -> AIAutocompleteController {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [suggestion], isReady: false),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-11T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(
            configuration: AIAutocompleteController.Configuration(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
            ),
            client: mock
        )
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        controller.completedParams = completedParams
        controller.updateText(text)
        controller.filterBase = text.utf16.count
        return controller
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0..<80 where !predicate() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Decoding

    func testDecodesCompletesWordAndLeavesItNilWhenAbsent() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let flagged = Data(#"{"parameter":"a","text":"A","required":true,"completes_word":true}"#.utf8)
        let plain = Data(#"{"parameter":"a","text":"A","required":true}"#.utf8)

        XCTAssertEqual(try decoder.decode(Suggestion.self, from: flagged).completesWord, true)
        XCTAssertNil(try decoder.decode(Suggestion.self, from: plain).completesWord)
    }

    // MARK: - Joining

    func testCompletesWordTrueReplacesTheLastTypedWordAfterACompletedParam() async {
        for typedWord in ["Istanb", "airport"] {
            let picked = option("Istanbul Airport")
            let controller = await mount(
                suggestion(picked, completesWord: true),
                typing: "flight from Seoul to \(typedWord)",
                completedParams: [seoul]
            )

            controller.selectOption(picked)

            XCTAssertEqual(controller.text, "flight from Seoul to Istanbul Airport ", typedWord)
            XCTAssertEqual(controller.completedParams.map(\.text), ["Seoul", "Istanbul Airport"], typedWord)
            XCTAssertEqual(controller.completedParams.last?.parameter, "destination", typedWord)
            controller.stop()
        }
    }

    /// A trailing space does not end the replaced word: JS takes the last
    /// `/\S+/` match after the completed params whatever follows it, so the
    /// finished "to" is replaced too. Pins parity with `computeSelectionPatch`.
    func testCompletesWordTrueReplacesTheLastWordEvenAfterATrailingSpace() async {
        let picked = option("Istanbul Airport")
        let controller = await mount(
            suggestion(picked, completesWord: true),
            typing: "flight from Seoul to ",
            completedParams: [seoul]
        )

        controller.selectOption(picked)

        XCTAssertEqual(controller.text, "flight from Seoul Istanbul Airport ")
        controller.stop()
    }

    func testCompletesWordFalseAppendsWithoutRemovingOverlap() async {
        for typed in ["flights to", "flights to "] {
            let picked = option("Tokyo")
            let controller = await mount(suggestion(picked, completesWord: false), typing: typed)

            controller.selectOption(picked)

            XCTAssertEqual(controller.text, "flights to Tokyo ", typed)
            XCTAssertEqual(controller.completedParams.map(\.text), ["Tokyo"], typed)
            controller.stop()
        }
    }

    func testAbsentCompletesWordKeepsOverlapRemoval() async {
        let picked = option("red dress")
        let controller = await mount(suggestion(picked, completesWord: nil), typing: "red")

        controller.selectOption(picked)

        XCTAssertEqual(controller.text, "red dress ")
        controller.stop()
    }
}
