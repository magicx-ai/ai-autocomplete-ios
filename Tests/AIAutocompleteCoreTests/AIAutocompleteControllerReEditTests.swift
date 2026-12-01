import XCTest
@testable import AIAutocompleteCore

/// Coverage for the re-edit lifecycle: enter / exit, `replaceEditingRange`,
/// caret-tracking handlers, in-edit option selection, and the in-range §7.3
/// exact-match promotion. Mirrors React's `ReEditManager` plus the
/// `promoteEdit` branch of `tryPromoteExactMatch`.
@MainActor
final class AIAutocompleteControllerReEditTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    /// Bootstrap with a single-pill response then drive a selection so the
    /// controller is in a "one completed param" state, ready for re-edit.
    /// Returns the controller and the just-promoted param.
    private func bootstrapWithOneCompletedParam() async -> (
        AIAutocompleteController,
        CompletedParamState
    ) {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        // swiftlint:disable force_unwrapping
        let active = controller.suggestions.first { $0.parameter == "task" }!
        let option = active.options!.first!
        // swiftlint:enable force_unwrapping
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))  // past selection animation
        return (controller, controller.completedParams[0])
    }

    // MARK: - startEditingParam / exitEditMode

    func testStartEditingParamSetsAnchorTailAndCaretToParamSpan() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        // text was "Create a Email " — param "Email" starts at UTF-16 9.
        controller.startEditingParam(param.id)
        XCTAssertEqual(controller.editingParam?.id, param.id)
        XCTAssertEqual(controller.editingAnchor, 9)
        XCTAssertEqual(controller.editingTail, 9 + 5)
        XCTAssertEqual(controller.caretOffset, 9 + 5)
    }

    func testStartEditingParamIsNoOpForUnknownID() async {
        let (controller, _) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(UUID())
        XCTAssertNil(controller.editingParam)
    }

    func testExitEditModeClearsEditingState() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        XCTAssertNotNil(controller.editingParam)

        controller.exitEditMode()
        XCTAssertNil(controller.editingParam)
        XCTAssertNil(controller.editingAnchor)
        XCTAssertNil(controller.editingTail)
    }

    // MARK: - replaceEditingRange

    func testReplaceEditingRangeSwapsTextAndDropsBoldParam() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)

        let applied = controller.replaceEditingRange(with: "Sla")
        XCTAssertTrue(applied)

        XCTAssertEqual(controller.text, "Create a Sla ")
        XCTAssertFalse(
            controller.completedParams.contains { $0.id == param.id },
            "Bold param must be dropped as soon as the user types over it"
        )
        XCTAssertEqual(controller.editingTail, 9 + 3)  // anchor + "Sla".utf16.count
        XCTAssertEqual(controller.caretOffset, 9 + 3)
    }

    func testReplaceEditingRangeReturnsFalseWhenNotEditing() async {
        let (controller, _) = await bootstrapWithOneCompletedParam()
        XCTAssertFalse(controller.replaceEditingRange(with: "x"))
    }

    // MARK: - Whole-chip deletion collapses the space seam

    func testRemoveEditingParamDropsTheSeamSpaceWithTheChip() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        // text is "Create a Email " — chip at [9, 14), one trailing space.
        controller.startEditingParam(param.id)

        XCTAssertTrue(controller.removeEditingParam())

        // Not "Create a  " — the space the chip left stranded goes with it.
        // A lone extra space is non-empty text, so it would keep the
        // placeholder suppressed and send `raw_query: " "` on the next fetch.
        XCTAssertEqual(controller.text, "Create a ")
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertNil(controller.editingParam)
        XCTAssertEqual(controller.caretOffset, 9)

        controller.stop()
    }

    func testDeletingAChipRebasesTheFilterBasePastIt() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        // After the selection, `filterBase` sits at the end of "Create a Email "
        // — i.e. past the chip. Removing 6 units must move it left by 6, not
        // merely clamp it to the new length (which here happens to be the same
        // number, so assert the invariant that matters: it still points at the
        // end of the surviving text).
        controller.startEditingParam(param.id)
        XCTAssertTrue(controller.removeEditingParam())

        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)
        XCTAssertEqual(controller.filterBase, 9)

        controller.stop()
    }

    func testReplaceEditingRangeWithEmptyStringTakesTheSameSeamRule() async {
        // The second route to a whole-chip delete: a selected chip replaced by
        // nothing. It must land on exactly the same text as
        // `removeEditingParam()`, not "Create a  ".
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)

        XCTAssertTrue(controller.replaceEditingRange(with: ""))

        XCTAssertEqual(controller.text, "Create a ")
        XCTAssertEqual(controller.caretOffset, 9)
        // Equivalence with `removeEditingParam()` covers the offsets too, not
        // just the text: `filterBase` is rebased past the removed chip rather
        // than left pointing into text that no longer exists.
        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)
        XCTAssertEqual(controller.filterBase, 9)
        XCTAssertTrue(controller.completedParams.isEmpty)

        controller.stop()
    }

    func testReplaceEditingRangeWithTextKeepsTheSeparator() async {
        // Negative half: a non-empty replacement still needs the separator.
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)

        XCTAssertTrue(controller.replaceEditingRange(with: "Sla"))

        XCTAssertEqual(controller.text, "Create a Sla ")

        controller.stop()
    }

    // MARK: - caret handlers

    func testHandleCaretAfterInputExtendsEditingTail() async throws {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        let initialTail = try XCTUnwrap(controller.editingTail)  // 14

        controller.handleCaretAfterInput(offset: initialTail + 2)
        XCTAssertEqual(controller.editingTail, initialTail + 2)
        XCTAssertEqual(controller.caretOffset, initialTail + 2)
    }

    func testHandleCaretAfterInputBackspacingPastAnchorExitsEditMode() async throws {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        let anchor = try XCTUnwrap(controller.editingAnchor)

        controller.handleCaretAfterInput(offset: anchor - 1)
        XCTAssertNil(controller.editingParam, "Caret crossed back past the anchor → exit")
    }

    func testHandleCaretMoveOutsideRangeExitsEditMode() async throws {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        let anchor = try XCTUnwrap(controller.editingAnchor)
        let tail = try XCTUnwrap(controller.editingTail)

        controller.handleCaretMove(offset: tail + 5)  // outside the range
        XCTAssertNil(controller.editingParam)

        // Re-enter, click inside the range — should stay in edit.
        controller.startEditingParam(param.id)
        controller.handleCaretMove(offset: anchor + 2)
        XCTAssertNotNil(controller.editingParam)
    }

    // MARK: - in-edit option selection

    func testSelectOptionInEditModeReplacesRangeAndInheritsMetadata() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)

        let slackOption = SuggestionOption(text: "Slack", isTappable: true)
        // Use any non-nil Suggestion — the controller routes through
        // edit mode based on editingParam, not the passed-in suggestion.
        controller.selectOption(slackOption, in: param.editingFixtureSuggestion())

        XCTAssertEqual(controller.text, "Create a Slack ")
        XCTAssertEqual(controller.completedParams.count, 1)
        XCTAssertEqual(controller.completedParams[0].text, "Slack")
        XCTAssertEqual(controller.completedParams[0].suggestionPlaceholder, param.suggestionPlaceholder)
        XCTAssertEqual(controller.completedParams[0].suggestionParameter, param.suggestionParameter)
        XCTAssertNil(controller.editingParam, "Edit mode must exit after selection")
        XCTAssertTrue(controller.inSelectionAnimation)
    }

    /// Replacing an answer in the middle of the text must not strand the caret
    /// there: the dropdown only opens with the caret at the end of the input
    /// (`isCaretAtEnd`), so a mid-text caret would close the options box right
    /// as the follow-up suggestions arrive. (JS parity: ReEditManager
    /// selectOption caret-to-end.)
    func testSelectOptionInEditModeParksCaretAtEndWhenParamIsMidText() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        // Extend the text past the param: "Email" now sits mid-text at [9, 14).
        controller.text = "Create a Email next week"
        controller.startEditingParam(param.id)

        controller.selectOption(
            SuggestionOption(text: "Slack", isTappable: true),
            in: param.editingFixtureSuggestion()
        )

        XCTAssertEqual(controller.text, "Create a Slack next week")
        XCTAssertEqual(controller.caretOffset, controller.text.utf16.count)
        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)
    }

    /// Typing the exact match commits the answer just like tapping it, so the
    /// promotion path takes the same caret rule. (JS parity: promoteEdit.)
    func testTypedPromotionParksCaretAtEndWhenParamIsMidText() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.text = "Create a Email next week"
        controller.startEditingParam(param.id)

        _ = controller.replaceEditingRange(with: "Slack")

        XCTAssertNil(controller.editingParam, "Exact-match promotion must exit edit mode")
        XCTAssertEqual(controller.text, "Create a Slack next week")
        XCTAssertEqual(controller.caretOffset, controller.text.utf16.count)
        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)
    }

    /// Changing an answer is answering: everything the server suggested after
    /// this param was conditioned on the value just replaced. Re-edit used to
    /// be the one answer path that sent nothing until the user typed again or
    /// submitted.
    func testSelectOptionInEditModeSendsTheReplacementBackToTheServer() async throws {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))

        let param = controller.completedParams[0]
        controller.startEditingParam(param.id)
        let beforeInvocations = await mock.invocationCount

        controller.selectOption(
            SuggestionOption(text: "Slack", isTappable: true),
            in: param.editingFixtureSuggestion()
        )

        // Undebounced, so the request is already in flight before control
        // returns — no timer to wait out and no length delta to clear.
        XCTAssertTrue(controller.isLoading)
        try? await Task.sleep(for: .milliseconds(400))
        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(
            afterInvocations,
            beforeInvocations + 1,
            "re-editing a completed param must refetch exactly once"
        )

        // `CompletedParam.text` is the optional wire field, hence `first?`.
        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.last?.data.completedParams.count, 1)
        XCTAssertEqual(requests.last?.data.completedParams.first?.text, "Slack")
    }

    // MARK: - Promote-back-to-bold (§7.3 inside edit)

    func testTypingExactMatchInsideEditRangeAutoPromotes() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)

        // User types "Slack" inside the range (replacing the bold "Email").
        _ = controller.replaceEditingRange(with: "Slack")

        XCTAssertNil(controller.editingParam, "Exact-match promotion must exit edit mode")
        XCTAssertEqual(controller.completedParams.count, 1)
        XCTAssertEqual(controller.completedParams[0].text, "Slack")
        XCTAssertEqual(controller.completedParams[0].suggestionParameter, "task")
    }

    func testTypingExactMatchInsideEditRangeSendsTheReplacementBackToTheServer() async throws {
        // Swapping one answer for another leaves the tokenized raw query
        // byte-identical (`Create a {{TASK_1}}` either way), so the debounced
        // path's length gate can never be what sends it: a typed replacement
        // has to refetch immediately, on the same terms as a tapped one.
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))

        controller.startEditingParam(controller.completedParams[0].id)
        let beforeInvocations = await mock.invocationCount

        _ = controller.replaceEditingRange(with: "Slack")

        XCTAssertNil(controller.editingParam)
        // Undebounced: in flight before control returns.
        XCTAssertTrue(controller.isLoading)
        try? await Task.sleep(for: .milliseconds(400))
        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(
            afterInvocations,
            beforeInvocations + 1,
            "a typed re-edit replacement must refetch exactly once"
        )
        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.last?.data.completedParams.first?.text, "Slack")
    }

    // MARK: - filteredOptions in edit mode

    func testFilteredOptionsShowsAllCachedOptionsWhileBoldStillPresent() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        // User just tapped — bold still in completedParams → editQuery
        // is forced empty so they can see the full list to pick from.
        XCTAssertEqual(
            controller.filteredOptions.map(\.text),
            ["Email", "Slack"]
        )
    }

    func testFilteredOptionsFiltersByEditQueryAfterTypingOverBold() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        _ = controller.replaceEditingRange(with: "Sla")
        // Bold dropped — editQuery = "Sla" → filtered to "Slack".
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Slack"])
    }

    // MARK: - dropdownPillSuggestions (dropdown pill bar)

    func testDropdownPillSuggestionsMirrorsSuggestionsWhenNotEditing() async {
        let (controller, _) = await bootstrapWithOneCompletedParam()
        // No re-edit in progress → the pill bar shows the live suggestions.
        XCTAssertEqual(controller.dropdownPillSuggestions, controller.suggestions)
    }

    func testDropdownPillSuggestionsShowsEditingParamWhileReEditing() async {
        let (controller, param) = await bootstrapWithOneCompletedParam()
        controller.startEditingParam(param.id)
        // While re-editing, the bar surfaces only the param being edited —
        // reconstructed as its source suggestion — not the upcoming pills.
        let bar = controller.dropdownPillSuggestions
        XCTAssertEqual(bar.count, 1)
        XCTAssertEqual(bar.first?.parameter, param.suggestionParameter)
        XCTAssertEqual(bar.first?.text, param.suggestionPlaceholder)
        XCTAssertEqual(bar.first?.options, param.options)
        // Matches React's synthetic re-edit pill (`dropdownPill`), which is
        // always `required: true` — the source flag isn't cached on the param.
        XCTAssertEqual(bar.first?.required, true)
    }

    // MARK: - Helpers

    private static func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    private func drain() async { await Self.drain() }
}

private extension CompletedParamState {
    /// Returns a `Suggestion`-shaped sentinel used by the in-edit
    /// selectOption test — the controller ignores the value and routes
    /// through edit mode whenever `editingParam` is non-nil, but the API
    /// still requires *something* to pass.
    func editingFixtureSuggestion() -> Suggestion {
        Suggestion(parameter: suggestionParameter, text: suggestionPlaceholder, required: true, options: options)
    }
}
