import XCTest
@testable import AIAutocompleteCore

/// Tapping a date the user wrote in their own words — "september 5th" in "fly
/// to vegas on september 5th" — opens the calendar on it.
///
/// The server marks the span and returns the literal text, with no normalized
/// value, so the month it opens on is whatever that text could be read as. The
/// UI needs no part in any of this: the dropdown already swaps in the calendar
/// whenever `dateView` is non-nil.
///
/// Mirrors the JS SDK's `tests/date/identifiedDate.test.ts`.
@MainActor
final class AIAutocompleteControllerIdentifiedDateTests: XCTestCase {

    func testSwitchingToAnIdentifiedDateCancelsThePendingRangeStart() {
        let controller = AIAutocompleteController(
            configuration: makeConfig(), client: MockAutocompleteClient(default: .success(emptyResponse()))
        )
        controller.suggestions = [.init(
            parameter: "travel", text: "Travel", required: true, options: [],
            type: .init(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " to ")
        )]
        controller.text = "September 5 2028"
        let identified = IdentifiedParamState(
            parameter: "departure_date", text: controller.text, type: .init(kind: "date")
        )
        controller.identifiedParams = [identified]
        controller.refreshSegments()
        let first = SuggestionOption(
            text: "", parameter: "travel", isTappable: true,
            metadata: .object([DateGrid.isoMetadataKey: .string("2028-09-01")])
        )
        controller.selectOption(first)
        XCTAssertEqual(controller.dateRangeStartISO, "2028-09-01")

        XCTAssertTrue(controller.startEditingIdentified(identified.id))
        controller.exitEditingIdentified()

        XCTAssertNil(controller.dateRangeStartISO)
        controller.selectOption(first)
        XCTAssertTrue(controller.completedParams.isEmpty, "Returning to the range must start a fresh selection")
        XCTAssertEqual(controller.dateRangeStartISO, "2028-09-01")
        controller.stop()
    }

    private static let span = "september 5th"

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    private func emptyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: .init(rawQuery: "", input: [], suggestions: [], isReady: false),
            meta: .init(requestId: "r0", requestAt: "2026-08-25T00:00:00Z"))
    }

    /// The shape the server returns: the span marked identified, its text
    /// exactly as the user typed it, and its value `type` when it has one.
    private func identifiedResponse(
        span: String,
        parameter: String = "travel_date",
        type: SuggestionType? = SuggestionType(kind: "date", dateFormat: "YYYY-MM-DD"),
        suggestions: [Suggestion] = [],
        isoDate: String? = nil
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: .init(
                rawQuery: "Fly to vegas on \(span)",
                input: [
                    InputItem(parameter: "text", text: "Fly to vegas on ", state: .completed, source: .selected),
                    InputItem(
                        parameter: parameter, text: span, state: .completed, source: .identified,
                        isoDate: isoDate, type: type
                    )
                ],
                suggestions: suggestions,
                isReady: true),
            meta: .init(requestId: "r1", requestAt: "2026-08-25T00:00:01Z"))
    }

    private func mount(
        span: String = AIAutocompleteControllerIdentifiedDateTests.span,
        parameter: String = "travel_date",
        type: SuggestionType? = SuggestionType(kind: "date", dateFormat: "YYYY-MM-DD"),
        suggestions: [Suggestion] = [],
        isoDate: String? = nil
    ) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse(
            span: span, parameter: parameter, type: type, suggestions: suggestions, isoDate: isoDate
        )))

        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))
        controller.setFocused(true)
        controller.updateText("Fly to vegas on \(span)")
        await waitUntil { !controller.identifiedParams.isEmpty }
        return controller
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0..<80 where !predicate() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Opening

    func testTappingOpensTheCalendarOnTheMonthTheSpanNames() async {
        let controller = await mount()
        let param = controller.identifiedParams[0]

        XCTAssertTrue(controller.startEditingIdentified(param.id))

        XCTAssertEqual(controller.activeFormatType, .date)
        // September of the next occurrence — the span carries no year.
        XCTAssertEqual(controller.dateView?.month, 9)
        XCTAssertEqual(controller.selectedDateISO?.hasSuffix("-09-05"), true)
    }

    func testACarriedDateMarksARelativePhrase() async {
        // The SDK's own parser refuses "this Saturday"; the date the response
        // carries for the span places and marks the calendar instead.
        let controller = await mount(span: "this Saturday", isoDate: "2026-11-21")
        let param = controller.identifiedParams[0]

        XCTAssertEqual(param.isoDate, "2026-11-21")
        XCTAssertTrue(controller.startEditingIdentified(param.id))

        XCTAssertEqual(controller.dateView?.month, 11)
        XCTAssertEqual(controller.selectedDateISO, "2026-11-21")
    }

    func testAnUnreadableSpanStillOpensJustUnmarked() async {
        // The whole point: failing to read the words costs the pre-selection,
        // not the feature. The user can still pick a date.
        let controller = await mount(span: "sometime next week")
        let param = controller.identifiedParams[0]

        XCTAssertTrue(controller.startEditingIdentified(param.id))

        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertNil(controller.selectedDateISO)
        XCTAssertNotNil(controller.dateView)
    }

    func testASpanThatIsNotADateStaysInert() async {
        // Unchanged behaviour for every other identified span: tapping does
        // nothing, which is what it did before this existed.
        let controller = await mount(span: "vegas", parameter: "destination", type: nil)
        let param = controller.identifiedParams[0]

        XCTAssertFalse(controller.startEditingIdentified(param.id))
        XCTAssertNil(controller.editingIdentified)
        XCTAssertEqual(controller.activeFormatType, .options)
    }

    func testAnUntypedSpanStaysInertHoweverDateLikeItReads() async {
        // The server types every date it identifies. A span without a type is
        // not one, whatever its parameter is called or its words say.
        let controller = await mount(type: nil)
        let param = controller.identifiedParams[0]
        XCTAssertNil(param.type)

        XCTAssertFalse(controller.startEditingIdentified(param.id))
        XCTAssertNil(controller.editingIdentified)
    }

    func testANonDateTypedSpanStaysInert() async {
        let controller = await mount(type: SuggestionType(kind: "string"))

        XCTAssertFalse(controller.startEditingIdentified(controller.identifiedParams[0].id))
    }

    func testTheSpansTypeIsReadOffItsInputItem() async {
        let controller = await mount()

        XCTAssertEqual(controller.identifiedParams.first?.type?.kind, "date")
    }

    func testInputItemTypeDecodesFromTheWire() throws {
        let json = Data("""
        {"parameter":"travel_date","text":"sep 5","state":"completed","source":"identified",
         "type":{"kind":"date","date_format":"YYYY-MM-DD"}}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let item = try decoder.decode(InputItem.self, from: json)
        XCTAssertEqual(item.type, SuggestionType(kind: "date", dateFormat: "YYYY-MM-DD"))
    }

    // MARK: - Committing

    func testPickingADayReplacesTheUsersWordsWithTheCanonicalDate() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView else { return XCTFail("no calendar") }
        let cells = DateGrid.options(for: view)
        guard let fifth = cells.first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no 5th in the month")
        }

        controller.selectOption(fifth)

        XCTAssertEqual(controller.text, "Fly to vegas on \(fifth.text) ")
        XCTAssertEqual(controller.completedParams.map(\.text), [fifth.text])
        // It inherits the parameter the server matched the span to, so the
        // answer reaches the server as that parameter, not as loose text.
        XCTAssertEqual(controller.completedParams.map(\.parameter), ["travel_date"])
        // The span is gone: its text no longer exists in the input.
        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertNil(controller.editingIdentified)
    }

    func testADifferentDayThanTheOneWrittenCanBePicked() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView else { return XCTFail("no calendar") }
        guard let twelfth = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 12 }) else {
            return XCTFail("no 12th")
        }

        controller.selectOption(twelfth)

        XCTAssertEqual(controller.text, "Fly to vegas on \(twelfth.text) ")
    }

    /// Committing a date for a span that sits mid-text parks the caret at the
    /// END of the input — same rule as the other answer paths: `fetchNow` asks
    /// for the next suggestion, and the dropdown only opens with the caret at
    /// the end of the text, so a caret stranded after the replacement would
    /// close the options box on the answer that was just given.
    func testPickingADayMidTextParksTheCaretAtTheEnd() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView else { return XCTFail("no calendar") }
        guard let fifth = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no 5th in the month")
        }
        // Extend the text past the span. The span's own characters and offsets
        // are untouched, so the open pick's captured anchors stay valid —
        // direct assignment, as `updateText` would end the pick (typing).
        controller.text = "Fly to vegas on \(Self.span) to gamble"

        controller.selectOption(fifth)

        XCTAssertEqual(controller.text, "Fly to vegas on \(fifth.text) to gamble")
        XCTAssertEqual(controller.caretOffset, controller.text.utf16.count)
        XCTAssertEqual(controller.filterBase, controller.text.utf16.count)
    }

    // MARK: - Abandoning

    func testMovingTheCaretOutOfTheSpanEndsThePick() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        XCTAssertNotNil(controller.editingIdentified)

        controller.handleCaretMove(offset: 0)

        XCTAssertNil(controller.editingIdentified)
        XCTAssertEqual(controller.activeFormatType, .options)
    }

    func testTypingOverTheSpanEndsThePick() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)

        controller.updateText("Fly to vegas on september 5thx")

        XCTAssertNil(controller.editingIdentified)
    }

    func testAResponseLandingMidPickKeepsThePickOnItsSpan() async {
        // Every response mints fresh ids for the identified set, so the open
        // pick's id is orphaned even when the span is untouched. Abandoning on
        // a missing id would close the calendar under the user on every
        // debounced fetch — it re-binds instead.
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        let anchor = controller.editingIdentified?.anchor

        controller.identifiedParams = controller.identifiedParams.map {
            IdentifiedParamState(parameter: $0.parameter, text: $0.text, type: $0.type)
        }
        controller.refreshSegments()

        XCTAssertNotNil(controller.editingIdentified)
        XCTAssertEqual(controller.editingIdentified?.anchor, anchor)
        // Whatever id it now holds names a param that actually exists.
        XCTAssertTrue(
            controller.identifiedParams.contains { $0.id == controller.editingIdentified?.id })
    }

    func testLosingTheSpanEndsThePick() async {
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)

        controller.identifiedParams = []
        controller.refreshSegments()

        XCTAssertNil(controller.editingIdentified)
        XCTAssertEqual(controller.activeFormatType, .options)
    }

    func testEnteringAReEditEndsThePick() async {
        // The two edit modes must never both be live: a pick outranks
        // `editingParam` when the calendar's month is derived, so the panel
        // would answer the wrong span — and committing would splice text at the
        // other span's offsets.
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView,
              let day = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no calendar")
        }
        controller.selectOption(day)
        await waitUntil { !controller.completedParams.isEmpty }

        controller.startEditingIdentified(controller.identifiedParams.first?.id ?? UUID())
        controller.startEditingParam(controller.completedParams[0].id)

        XCTAssertNil(controller.editingIdentified)
        XCTAssertNotNil(controller.editingParam)
    }

    // MARK: - Parity with the other answer paths

    func testCommittingArmsTheSelectionWindowLikeEveryOtherAnswer() async {
        // `selectOption` and `selectOptionInEditMode` both set this before
        // starting the timer; the timer only clears it. Missing it here made
        // the loading skeleton flash over the just-picked date, and let a skip
        // land inside the window that every other answer closes.
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView,
              let day = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no calendar")
        }

        controller.selectOption(day)

        XCTAssertTrue(controller.inSelectionAnimation)
        // What the flag is for: the fetch it just sent doesn't take the input
        // over while the pick is still animating.
        XCTAssertFalse(controller.inlineLoading)
    }

    func testTheCommittedParamCarriesAReadableLabel() async {
        // Re-editing it puts this string in the dropdown's pill bar. A span the
        // user wrote has no source suggestion to borrow a label from, so the
        // wire type is read back into words rather than shown raw.
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView,
              let day = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no calendar")
        }
        controller.selectOption(day)
        await waitUntil { !controller.completedParams.isEmpty }

        XCTAssertEqual(controller.completedParams[0].suggestionPlaceholder, "travel date")

        controller.startEditingParam(controller.completedParams[0].id)
        XCTAssertEqual(controller.dropdownPillSuggestions.map(\.text), ["travel date"])
    }

    func testTheOpenCalendarNamesTheParameterItIsAnswering() async {
        // The label the user sees *first* — for as long as the calendar is open,
        // before anything is committed. Until now the bar kept showing whatever
        // the server still had unfilled, so a calendar answering "travel date"
        // was captioned "Destination".
        let controller = await mount(suggestions: [
            Suggestion(parameter: "destination", text: "Destination", required: true, options: [])
        ])
        XCTAssertEqual(controller.dropdownPillSuggestions.map(\.text), ["Destination"])

        controller.startEditingIdentified(controller.identifiedParams[0].id)

        XCTAssertNotNil(controller.dateView)
        // Read back into words: the span has no source suggestion to borrow a
        // phrase from, and the raw `travel_date` must never reach the screen.
        XCTAssertEqual(controller.dropdownPillSuggestions.map(\.text), ["travel date"])
        // The parameter is still the wire name — only the label is humanised.
        XCTAssertEqual(controller.dropdownPillSuggestions.map(\.parameter), ["travel_date"])

        // Closing the calendar hands the bar back to the server's own pills.
        controller.exitEditingIdentified()
        XCTAssertEqual(controller.dropdownPillSuggestions.map(\.text), ["Destination"])
    }

    func testSkipIsANoOpWhileTheCalendarAnswersAWrittenDate() async {
        // The bar names the written span's parameter, so a skip there would
        // decline the queued "Destination" instead — a question not on screen.
        let controller = await mount(suggestions: [
            Suggestion(parameter: "destination", text: "Destination", required: true, options: [])
        ])
        controller.startEditingIdentified(controller.identifiedParams[0].id)

        controller.skipActivePill()

        XCTAssertEqual(controller.suggestions.map(\.parameter), ["destination"])
        XCTAssertTrue(controller.skippedParams.isEmpty)
    }

    func testALabelWithNothingToReadFallsBackToTheParameter() async {
        // `FormatType.tokenize` keeps ASCII alphanumerics only, so a parameter it
    }

    func testReEditingACommittedSpanReopensTheCalendar() async {
        // Re-edit picks its picker from the completed param's `type` alone, so
        // the commit has to carry the date kind across.
        let controller = await mount()
        controller.startEditingIdentified(controller.identifiedParams[0].id)
        guard let view = controller.dateView,
              let day = DateGrid.options(for: view).first(where: { DateGrid.day(of: $0) == 5 }) else {
            return XCTFail("no calendar")
        }
        controller.selectOption(day)
        await waitUntil { !controller.completedParams.isEmpty }
        XCTAssertEqual(controller.completedParams[0].type?.kind, "date")

        controller.startEditingParam(controller.completedParams[0].id)

        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertNotNil(controller.dateView)
    }

    func testALabelWithNothingToReadFallsBackToTheType() async {
        // `FormatType.tokenize` keeps ASCII alphanumerics only, so a type it
        // can find no words in must not collapse the pill bar to a blank.
        XCTAssertEqual(AIAutocompleteController.identifiedLabel(for: "travel_date"), "travel date")
        XCTAssertEqual(AIAutocompleteController.identifiedLabel(for: "travelDate"), "travel date")
        XCTAssertEqual(AIAutocompleteController.identifiedLabel(for: "日付"), "日付")
    }
}
