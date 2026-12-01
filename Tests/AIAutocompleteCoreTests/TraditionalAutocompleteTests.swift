import XCTest
@testable import AIAutocompleteCore

/// Coverage for the traditional autocomplete suggestion
/// (`type.kind == "traditional_autocomplete"`): it answers a response on its
/// own, is never a pill to tap, skip or promote from typed text, keeps all its
/// options while the word is typed, and a pick from it replaces the typed
/// fragment with a chip named after the option's parameter. Mirrors React's
/// `tests/traditionalAutocomplete.test.ts`.
@MainActor
final class TraditionalAutocompleteTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    private func completion(_ options: [SuggestionOption]) -> Suggestion {
        Suggestion(
            parameter: "",
            text: "",
            required: false,
            options: options,
            type: SuggestionType(kind: SuggestionType.traditionalAutocompleteKind)
        )
    }

    private func option(_ text: String, _ parameter: String? = "flavor") -> SuggestionOption {
        SuggestionOption(text: text, parameter: parameter, isTappable: true)
    }

    private func makeResponse(
        suggestions: [Suggestion],
        input: [InputItem] = []
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: input, suggestions: suggestions, isReady: false),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-10-27T00:00:00Z")
        )
    }

    /// Mounts a controller whose every response is `response`.
    private func mount(
        _ response: AutocompleteResponse
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        return (controller, mock)
    }

    private func mount(options: [SuggestionOption]) async -> (AIAutocompleteController, MockAutocompleteClient) {
        await mount(makeResponse(suggestions: [completion(options)]))
    }

    // MARK: - Response

    func testTheTraditionalAutocompleteSuggestionWinsOverOtherSuggestionsAndInput() async {
        let header = completion([option("chocolate")])
        let response = makeResponse(
            suggestions: [
                Suggestion(parameter: "size", text: "Size", required: true, options: [option("Large", "size")]),
                header
            ],
            input: [InputItem(parameter: "brand", text: "chobani", state: .completed, source: .identified)]
        )

        let (controller, _) = await mount(response)

        XCTAssertEqual(controller.suggestions, [header])
        XCTAssertTrue(controller.identifiedParams.isEmpty)
    }

    func testKeepsEveryOptionWhateverTheTypedTail() async {
        let options = [option("chocolate"), option("chocolate chip")]
        let (controller, _) = await mount(options: options)

        controller.updateText("zzz")

        XCTAssertEqual(controller.filteredOptions, options)
    }

    // MARK: - Guards

    func testSkipRefusesTheHeader() async {
        let (controller, mock) = await mount(options: [option("chocolate")])
        let before = controller.suggestions
        let calls = await mock.invocationCount

        controller.skipActivePill()
        await drain()

        XCTAssertTrue(controller.skippedParams.isEmpty)
        XCTAssertEqual(controller.suggestions, before)
        let callsAfter = await mock.invocationCount
        XCTAssertEqual(callsAfter, calls)
    }

    func testTappingTheHeaderSelectsNothing() async {
        let (controller, _) = await mount(options: [option("chocolate")])

        controller.setActivePill(0)

        XCTAssertFalse(controller.pillTapped)
    }

    func testTypedTextEqualToACandidateIsNotPromotedAndStillFetches() async {
        let (controller, mock) = await mount(options: [option("chocolate")])
        let calls = await mock.invocationCount

        controller.updateText("chocolate")
        await waitUntil { await mock.invocationCount > calls }

        XCTAssertTrue(controller.completedParams.isEmpty)
        let callsAfter = await mock.invocationCount
        XCTAssertGreaterThan(callsAfter, calls)
    }

    // MARK: - Selection

    /// Typed text, option text, text left in the input — React's selection table.
    func testAPickReplacesTheTypedFragment() async {
        let cases = [
            SelectionCase("choc", "chocolate", "Chocolate "),
            SelectionCase("greek yo", "greek yogurt", "Greek yogurt "),
            SelectionCase("Greek Yo", "greek yogurt", "Greek yogurt "),
            SelectionCase("greek yogurt", "greek yogurt", "Greek yogurt "),
            SelectionCase("chobani yo", "greek yogurt", "chobani greek yogurt "),
            SelectionCase("chobani yo", "blueberry greek yogurt", "chobani blueberry greek yogurt "),
            SelectionCase("xyz", "chocolate", "Chocolate "),
            SelectionCase("chocolate chip", "Peanut Butter Chocolate Chip", "Peanut Butter Chocolate Chip "),
            SelectionCase(
                "peanut butter chocolate ch",
                "Peanut Butter Chocolate Chip",
                "Peanut Butter Chocolate Chip "
            ),
            SelectionCase("Find chocol", "Chocolate", "Find Chocolate "),
            SelectionCase("Find chocolate chip", "Chocolate Chip", "Find Chocolate Chip "),
            SelectionCase("cafe mo", "Café Mocha", "Café Mocha "),
            SelectionCase("ch", "Chocolate Chip Chocolate", "Chocolate Chip Chocolate ")
        ]
        for testCase in cases {
            let picked = option(testCase.option)
            let (controller, _) = await mount(options: [picked])
            controller.updateText(testCase.typed)

            controller.selectOption(picked)

            let shown = String(testCase.expected.dropLast().suffix(testCase.option.count))
            XCTAssertEqual(controller.text, testCase.expected, testCase.typed)
            XCTAssertEqual(controller.completedParams.map(\.text), [shown], testCase.typed)
            XCTAssertEqual(controller.completedParams.first?.parameter, "flavor", testCase.typed)
            controller.stop()
        }
    }

    func testOnlyTheTextAfterTheLastCompletedParamIsConsidered() async {
        let picked = option("Milk Chocolate")
        let (controller, _) = await mount(options: [picked])
        controller.completedParams = [CompletedParamState(
            placeholder: "",
            parameter: "brand",
            text: "milk",
            suggestionParameter: "brand",
            suggestionPlaceholder: "Brand",
            options: []
        )]
        controller.updateText("milk milk choc")

        controller.selectOption(picked)

        XCTAssertEqual(controller.text, "milk Milk Chocolate ")
    }

    func testThePickIsNamedAfterTheOptionsParameter() async throws {
        let picked = option("chocolate", "flavor_note")
        let (controller, _) = await mount(options: [picked])
        controller.updateText("choc")

        controller.selectOption(picked)

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.parameter, "flavor_note")
        XCTAssertEqual(param.suggestionParameter, "flavor_note")
        XCTAssertEqual(param.suggestionPlaceholder, "flavor note")
    }

    func testAnOptionThatNamesNoParameterIsIgnored() async {
        let picked = option("chocolate", nil)
        let (controller, _) = await mount(options: [picked])
        controller.updateText("choc")

        controller.selectOption(picked)

        XCTAssertEqual(controller.text, "choc")
        XCTAssertTrue(controller.completedParams.isEmpty)
    }

    func testThePickIsSentAsACompletedParam() async throws {
        let picked = option("chocolate")
        let (controller, mock) = await mount(options: [picked])
        controller.updateText("choc")
        let calls = await mock.invocationCount

        controller.selectOption(picked)
        await waitUntil { await mock.invocationCount > calls }

        let requests = await mock.receivedRequests
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.data.completedParams.map(\.parameter), ["flavor"])
        XCTAssertEqual(request.data.completedParams.map(\.text), ["Chocolate"])
        XCTAssertTrue(request.data.acceptsTraditionalAutocomplete)
    }

    // MARK: - typedPhraseWordCount

    func testTypedPhraseWordCount() {
        func count(_ optionText: String, _ typedText: String) -> Int? {
            AIAutocompleteController.typedPhraseWordCount(optionText: optionText, typedText: typedText)
        }
        XCTAssertEqual(count("greek yogurt", "greek yo"), 2)
        XCTAssertEqual(count("greek yogurt", "chobani yo"), 1)
        XCTAssertEqual(count("Café Mocha", "CAFE m"), 2)
        XCTAssertNil(count("chocolate", "xyz"))
        // A trailing space means the word is finished, so nothing is being completed.
        XCTAssertNil(count("chocolate", "choc "))
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    private func waitUntil(_ predicate: () async -> Bool) async {
        for _ in 0..<80 {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// One row of React's selection table: typed text, option text, text left in the input.
private struct SelectionCase {
    let typed: String
    let option: String
    let expected: String

    init(_ typed: String, _ option: String, _ expected: String) {
        self.typed = typed
        self.option = option
        self.expected = expected
    }
}
