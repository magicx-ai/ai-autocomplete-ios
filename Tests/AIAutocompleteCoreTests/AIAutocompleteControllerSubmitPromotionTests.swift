import XCTest
@testable import AIAutocompleteCore

/// Coverage for submit-time promotion: a submit finishes the query, so an open
/// phrase that equals exactly one traditional autocomplete candidate becomes a
/// completed param before the result is built. Mirrors vanilla's
/// `tests/submitPromotesTraditionalAutocomplete.test.ts`.
@MainActor
final class AIAutocompleteControllerSubmitPromotionTests: XCTestCase {

    // MARK: - Fixtures

    private func completion(_ options: [SuggestionOption]) -> Suggestion {
        Suggestion(
            parameter: "",
            text: "",
            required: false,
            options: options,
            type: SuggestionType(kind: SuggestionType.traditionalAutocompleteKind)
        )
    }

    private func option(_ text: String, _ parameter: String? = "flavor", tappable: Bool = true) -> SuggestionOption {
        SuggestionOption(text: text, parameter: parameter, isTappable: tappable)
    }

    private func mount(
        options: [SuggestionOption],
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) async -> AIAutocompleteController {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [completion(options)],
                isReady: false
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-11T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(
            configuration: AIAutocompleteController.Configuration(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
                onSubmit: onSubmit
            ),
            client: mock
        )
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        return controller
    }

    // MARK: - Submit

    func testSubmitPromotesAnExactCandidateIntoTheResult() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let controller = await mount(options: [option("chocolate"), option("chocolate chip")]) {
            captured.value = $0
        }
        controller.updateText("Chocolate")

        controller.submit()

        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.completedParams.map(\.parameter), ["flavor"])
        XCTAssertEqual(result.completedParams.map(\.text), ["Chocolate"])
        XCTAssertEqual(controller.completedParams.map(\.text), ["Chocolate"])
        XCTAssertEqual(controller.completedParams.first?.suggestionParameter, "flavor")
        controller.stop()
    }

    func testSubmitLeavesAPartialWordAsPlainText() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let controller = await mount(options: [option("chocolate")]) { captured.value = $0 }
        controller.updateText("choc")

        controller.submit()

        let result = try XCTUnwrap(captured.value)
        XCTAssertTrue(result.completedParams.isEmpty)
        XCTAssertTrue(controller.completedParams.isEmpty)
        controller.stop()
    }

    // MARK: - prepareSubmit()

    func testPrepareSubmitPromotesTheTypedPhraseWithTrailingSpace() async {
        let controller = await mount(options: [option("greek yogurt")])
        controller.updateText("greek yogurt ")

        controller.prepareSubmit()

        XCTAssertEqual(controller.completedParams.map(\.text), ["greek yogurt"])
        XCTAssertEqual(controller.caretOffset, "greek yogurt ".utf16.count)
        XCTAssertFalse(controller.suggestions.contains(where: \.isTraditionalAutocomplete))
        controller.stop()
    }

    func testOnlyTheTextAfterTheLastCompletedParamIsMatched() async {
        let controller = await mount(options: [option("chocolate")])
        controller.completedParams = [CompletedParamState(
            placeholder: "",
            parameter: "brand",
            text: "milk",
            suggestionParameter: "brand",
            suggestionPlaceholder: "Brand",
            options: []
        )]
        controller.updateText("milk chocolate")

        controller.prepareSubmit()

        XCTAssertEqual(controller.completedParams.map(\.parameter), ["brand", "flavor"])
        XCTAssertEqual(controller.completedParams.last?.text, "chocolate")
        controller.stop()
    }

    func testEqualCandidatesAnsweringDifferentParametersAreAmbiguous() async {
        let controller = await mount(options: [option("blue", "color"), option("Blue", "brand")])
        controller.updateText("blue")

        controller.prepareSubmit()

        XCTAssertTrue(controller.completedParams.isEmpty)
        controller.stop()
    }

    func testANonTappableOrUnnamedCandidateIsNotPromoted() async {
        let controller = await mount(options: [option("chocolate", tappable: false), option("vanilla", nil)])

        controller.updateText("chocolate")
        controller.prepareSubmit()
        XCTAssertTrue(controller.completedParams.isEmpty)

        controller.updateText("vanilla")
        controller.prepareSubmit()
        XCTAssertTrue(controller.completedParams.isEmpty)
        controller.stop()
    }

    // MARK: - Helpers

    private func waitUntil(_ predicate: () async -> Bool) async {
        for _ in 0..<80 {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
