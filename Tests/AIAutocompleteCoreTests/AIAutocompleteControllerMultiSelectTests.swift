import XCTest
@testable import AIAutocompleteCore

/// The controller's half of multi_select questions: rows toggle without
/// answering, Done commits every pick as one grouped chip in one request, and
/// the typing gates hold while the phrase still narrows the list. Mirrors the
/// JS SDK's `tests/multiSelect/multiSelect.test.ts` core cases.
@MainActor
final class AIAutocompleteControllerMultiSelectTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    private func colorsSuggestion() -> Suggestion {
        Suggestion(parameter: "colors", text: "[colors]", required: true, options: [
            SuggestionOption(text: "Red", parameter: "colors", value: "red", isTappable: true),
            SuggestionOption(text: "Blue", parameter: "colors", isTappable: true),
            SuggestionOption(text: "Green", parameter: "colors", isTappable: true),
            SuggestionOption(text: "Sold out", parameter: "colors", isTappable: false)
        ], type: .init(kind: SuggestionType.multiSelectKind))
    }

    private func response(with suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: suggestions,
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-12T00:00:00Z")
        )
    }

    private func bootstrap() async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response(with: [colorsSuggestion()])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        return (controller, mock)
    }

    private func drain(_ milliseconds: Int = 15) async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func option(_ text: String, in controller: AIAutocompleteController) throws -> SuggestionOption {
        try XCTUnwrap(controller.activeSuggestion?.options?.first { $0.text == text })
    }

    // MARK: - Toggling

    func testRowsToggleWithoutAnsweringOrFetching() async throws {
        let (controller, mock) = await bootstrap()
        let before = await mock.invocationCount
        XCTAssertEqual(controller.multiSelectView, MultiSelectView(picked: []))

        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Green", in: controller))
        controller.selectOption(try option("Blue", in: controller))
        controller.toggleMultiSelectOption(try option("Green", in: controller))
        controller.toggleMultiSelectOption(try option("Sold out", in: controller))
        await drain(400)

        XCTAssertEqual(controller.multiSelectView?.picked, ["Red", "Blue"], "pick order, non-tappable ignored")
        XCTAssertEqual(controller.completedParams, [])
        let after = await mock.invocationCount
        XCTAssertEqual(after, before, "a toggle sends nothing")
    }

    func testOrdinaryPillHasNoMultiSelectView() async {
        let mock = MockAutocompleteClient(default: .success(response(with: [
            Suggestion(parameter: "task", text: "[type]", required: true, options: [
                SuggestionOption(text: "Email", isTappable: true)
            ])
        ])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()

        XCTAssertNil(controller.multiSelectView)
        controller.commitMultiSelect()
        XCTAssertEqual(controller.completedParams, [])
    }

    // MARK: - Committing

    func testAnsweringWithARowCommitsItAndEarlierPicksWithoutDone() async throws {
        let (controller, mock) = await bootstrap()
        let before = await mock.invocationCount
        controller.toggleMultiSelectOption(try option("Red", in: controller))

        controller.answerMultiSelect(with: try option("Blue", in: controller))
        await drain(400)

        XCTAssertEqual(controller.completedParams.map(\.text), ["Red", "Blue"])
        XCTAssertNil(controller.multiSelectDraft)
        let after = await mock.invocationCount
        XCTAssertEqual(after, before + 1, "one request for the whole answer")
    }

    func testAnsweringWithAnAlreadyTickedRowKeepsItTicked() async throws {
        let (controller, _) = await bootstrap()
        controller.toggleMultiSelectOption(try option("Red", in: controller))

        controller.answerMultiSelect(with: try option("Red", in: controller))

        XCTAssertEqual(controller.completedParams.map(\.text), ["Red"])
    }

    func testAnsweringWithANonTappableRowDoesNothing() async throws {
        let (controller, _) = await bootstrap()

        controller.answerMultiSelect(with: try option("Sold out", in: controller))

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.multiSelectView?.picked, [])
    }

    func testDoneCommitsEveryPickAsOneGroupedChipInOneRequest() async throws {
        let (controller, mock) = await bootstrap()
        let before = await mock.invocationCount
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))
        controller.selectOption(try option("Green", in: controller))

        controller.commitMultiSelect()

        let joined = MultiSelectJoin.join(["Red", "Blue", "Green"])
        XCTAssertEqual(controller.text, "\(joined) ")
        let params = controller.completedParams
        XCTAssertEqual(params.map(\.text), ["Red", "Blue", "Green"])
        XCTAssertEqual(Set(params.map(\.parameter)), ["colors"])
        XCTAssertEqual(params.first?.value, "red")
        let group = try XCTUnwrap(params.first?.group)
        XCTAssertTrue(params.allSatisfy { $0.group == group })
        XCTAssertNil(controller.multiSelectDraft)

        let chips = controller.segments.filter {
            if case .completed = $0 { return true }
            return false
        }
        XCTAssertEqual(chips.count, 1, "the input shows one chip for the group")
        if case .completed(let value, _) = chips.first {
            XCTAssertEqual(value, joined)
        }

        await drain()
        let after = await mock.invocationCount
        XCTAssertEqual(after, before + 1, "one undebounced request")
        let requests = await mock.receivedRequests
        let sent = try XCTUnwrap(requests.last)
        let wireTexts = sent.data.completedParams.filter { $0.parameter == "colors" }.map(\.text)
        XCTAssertEqual(wireTexts, ["red", "Blue", "Green"], "one entry per value; value wins over the label")
        XCTAssertTrue(sent.data.rawQuery.hasPrefix("{{COLORS_1}}, {{COLORS_2}} "))
        XCTAssertTrue(sent.data.rawQuery.contains("{{COLORS_3}}"))
    }

    func testDoneTypesTheServersLeadInBeforeTheJoinedPicks() async throws {
        var colors = colorsSuggestion()
        colors = Suggestion(
            parameter: colors.parameter, text: colors.text, required: true,
            options: colors.options, type: colors.type, leadIn: "in"
        )
        let mock = MockAutocompleteClient(default: .success(response(with: [colors])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        controller.updateText("shoes ")
        await drain()

        controller.toggleMultiSelectOption(try option("Red", in: controller))
        controller.toggleMultiSelectOption(try option("Blue", in: controller))
        controller.commitMultiSelect()

        XCTAssertTrue(controller.text.hasPrefix("shoes in Red and Blue"), "got \(controller.text)")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Red", "Blue"], "the lead-in stays plain text")
    }

    func testSinglePickIsWrittenAlone() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Blue", in: controller))

        controller.commitMultiSelect()

        XCTAssertEqual(controller.text, "Blue ")
        XCTAssertEqual(controller.completedParams.count, 1)
        XCTAssertNotNil(controller.completedParams.first?.group)
    }

    func testDoneWithNoPicksSkipsTheQuestion() async {
        let (controller, _) = await bootstrap()

        controller.commitMultiSelect()

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertTrue(controller.skippedParams.contains { $0.parameter == "colors" })
    }

    // MARK: - Typing

    /// A phrase that still matches options narrows the list: it neither
    /// answers the question (even when exact) nor fetches.
    func testAMatchingPhraseFiltersWithoutAnsweringOrFetching() async throws {
        let (controller, mock) = await bootstrap()
        let before = await mock.invocationCount
        controller.selectOption(try option("Blue", in: controller))

        controller.updateText("Red")
        await drain(400)

        XCTAssertEqual(controller.completedParams, [], "an exact match does not commit")
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Red"])
        XCTAssertEqual(controller.multiSelectView?.picked, ["Blue"], "typing keeps the picks")
        let after = await mock.invocationCount
        XCTAssertEqual(after, before)
    }

    func testAnUnmatchedPhraseCommitsThePicksAndKeepsThePhrase() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))

        controller.updateText("tomorrow")

        XCTAssertEqual(controller.text, "\(MultiSelectJoin.join(["Red", "Blue"])) tomorrow")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Red", "Blue"])
    }

    func testAnUnmatchedPhraseWithNoPicksSkipsAndKeepsThePhrase() async {
        let (controller, _) = await bootstrap()

        controller.updateText("tomorrow")

        XCTAssertEqual(controller.text, "tomorrow")
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertTrue(controller.skippedParams.contains { $0.parameter == "colors" })
    }

    // MARK: - The group chip

    func testGroupChipNeverOpensForReEditAndIsRemovedWhole() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))
        controller.commitMultiSelect()
        let first = try XCTUnwrap(controller.completedParams.first)

        controller.startEditingParam(first.id)
        XCTAssertNil(controller.editingParam)

        let chipEnd = MultiSelectJoin.join(["Red", "Blue"]).utf16.count
        XCTAssertFalse(controller.removeGroupedParam(atCaret: chipEnd - 1))
        XCTAssertTrue(controller.removeGroupedParam(atCaret: chipEnd))
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertFalse(controller.text.contains("Red"))
        XCTAssertFalse(controller.text.contains("Blue"))
    }

    func testRemovingAGroupChipByItsIDTakesTheWholeGroup() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))
        controller.commitMultiSelect()
        let second = try XCTUnwrap(controller.completedParams.last)

        // The chip's "×" (`showChipRemove`) names any one of the group's values.
        XCTAssertTrue(controller.removeCompletedParam(second.id))

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertFalse(controller.text.contains("Red"))
        XCTAssertFalse(controller.text.contains("Blue"))
    }

    func testEditingAwayOneValueDropsTheWholeGroup() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))
        controller.commitMultiSelect()

        controller.updateText(controller.text.replacingOccurrences(of: "Blue", with: "Blu"))

        XCTAssertEqual(controller.completedParams, [])
    }

    func testRemoveLastParamRemovesTheWholeGroup() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Green", in: controller))
        controller.commitMultiSelect()

        controller.removeLastParam()

        XCTAssertEqual(controller.completedParams, [])
    }

    // MARK: - Scoping

    func testPicksAreDroppedWhenTheQuestionChanges() async throws {
        let (controller, _) = await bootstrap()
        controller.selectOption(try option("Red", in: controller))
        XCTAssertNotNil(controller.multiSelectDraft)

        controller.suggestions = []
        XCTAssertNil(controller.multiSelectDraft)

        controller.suggestions = [colorsSuggestion()]
        XCTAssertEqual(controller.multiSelectView?.picked, [])
    }

    // MARK: - Joining

    func testDoneJoinsThePicksInTheControllersLanguage() async throws {
        let (controller, _) = await bootstrap()
        controller.language = "es-MX"
        controller.selectOption(try option("Red", in: controller))
        controller.selectOption(try option("Blue", in: controller))

        controller.commitMultiSelect()

        XCTAssertTrue(controller.text.hasPrefix("Red y Blue"), "got \(controller.text)")
    }

    func testJoinUsesTheLanguagesWordForAnd() {
        XCTAssertEqual(MultiSelectJoin.join([], language: "en"), "")
        XCTAssertEqual(MultiSelectJoin.join(["Red"], language: "en"), "Red")
        XCTAssertEqual(MultiSelectJoin.join(["Red", "Blue"], language: "en-US"), "Red and Blue")
        XCTAssertEqual(MultiSelectJoin.join(["A", "B", "C"], language: "es-MX"), "A, B y C")
        XCTAssertEqual(MultiSelectJoin.join(["A", "B"], language: "pt"), "A e B")
        XCTAssertEqual(MultiSelectJoin.join(["A", "B"], language: "zh-Hant-TW"), "A 和 B")
        XCTAssertEqual(MultiSelectJoin.join(["A", "B"], language: "xx"), "A and B", "unknown languages read English")
    }
}
