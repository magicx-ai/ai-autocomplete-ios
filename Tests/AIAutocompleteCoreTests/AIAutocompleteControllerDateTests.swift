import XCTest
@testable import AIAutocompleteCore

/// The controller's half of the datepicker: which pill answers with a
/// calendar, what `filteredOptions` becomes for it, paging, and the gates that
/// keep options the user cannot see from answering the pill on their behalf.
/// Mirrors the JS SDK's `tests/date/datepicker.test.ts` controller cases.
@MainActor
final class AIAutocompleteControllerDateTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    /// A date pill that still carries server options — the calendar has to
    /// ignore them, and no gate may let them answer the pill. Typed by the
    /// server: only a declared `type` makes a pill a date.
    private func dateSuggestion(parameter: String = "due_date") -> Suggestion {
        Suggestion(parameter: parameter, text: "[due]", required: true, options: [
            SuggestionOption(text: "Tomorrow", isTappable: true),
            SuggestionOption(text: "Next week", isTappable: true)
        ], type: .init(kind: "date"))
    }

    private func response(with suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: suggestions,
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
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

    /// Waits out the ~170ms selection animation as well, for the cases that
    /// assert on the suggestion set a selection leaves behind rather than on
    /// the param it commits.
    private func settleSelection() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(650))
    }

    // MARK: - The calendar replaces the options

    func testDatePillShowsTheMonthsCellsAndNotItsOptions() async throws {
        let controller = await bootstrap(with: [dateSuggestion()])

        XCTAssertEqual(controller.activeFormatType, .date)
        let view = try XCTUnwrap(controller.dateView)
        XCTAssertEqual(view, DateGrid.currentMonthView())
        XCTAssertEqual(controller.filteredOptions.map(\.text), DateGrid.options(for: view).map(\.text))
        XCTAssertFalse(controller.filteredOptions.contains { $0.text == "Tomorrow" })
    }

    /// The calendar's padding cells are non-tappable but structural, so they
    /// survive `showNonTappableOptions` being off (its default).
    func testPaddingCellsSurviveTheNonTappableFilter() async throws {
        let controller = await bootstrap(with: [dateSuggestion()])
        let view = try XCTUnwrap(controller.dateView)

        XCTAssertFalse(controller.configuration.showNonTappableOptions)
        XCTAssertEqual(controller.filteredOptions.count, DateGrid.options(for: view).count)
        XCTAssertTrue(controller.filteredOptions.count.isMultiple(of: DateGrid.columnCount))
    }

    func testOrdinaryPillIsUntouched() async {
        let suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true)
        ])
        let controller = await bootstrap(with: [suggestion])

        XCTAssertEqual(controller.activeFormatType, .options)
        XCTAssertNil(controller.dateView)
        XCTAssertNil(controller.selectedDateISO)
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email"])
    }

    /// A date-shaped name with date-shaped options is still an option list
    /// when the server declares no `type` — the SDK never guesses.
    func testUntypedDateLookingPillKeepsItsOptions() async {
        let suggestion = Suggestion(parameter: "due_date", text: "[due]", required: true, options: [
            SuggestionOption(text: "2026-03-05", isTappable: true),
            SuggestionOption(text: "March 6 2026", isTappable: true),
            SuggestionOption(text: "7 March 2026", isTappable: true)
        ])
        let controller = await bootstrap(with: [suggestion])

        XCTAssertEqual(controller.activeFormatType, .options)
        XCTAssertNil(controller.dateView)
        XCTAssertEqual(controller.filteredOptions.count, 3)
    }

    // MARK: - Paging

    func testPagingMovesTheVisibleMonthAndDropsTheHighlight() async throws {
        let controller = await bootstrap(with: [dateSuggestion()])
        let start = try XCTUnwrap(controller.dateView)
        controller.activeIndex = 4

        controller.showNextMonth()
        XCTAssertEqual(controller.dateView, DateGrid.monthView(start, addingMonths: 1))
        XCTAssertEqual(controller.activeIndex, -1)

        controller.showPreviousMonth()
        controller.showPreviousMonth()
        XCTAssertEqual(controller.dateView, DateGrid.monthView(start, addingMonths: -1))
        XCTAssertEqual(controller.filteredOptions.map(\.text),
                       DateGrid.options(for: DateGrid.monthView(start, addingMonths: -1)).map(\.text))
    }

    /// A paged month belongs to the pill it was paged for: moving to another
    /// date pill opens on that pill's own default month, with nothing having
    /// had to clear the stored view.
    func testPagedMonthIsScopedToItsPill() async throws {
        let controller = await bootstrap(with: [dateSuggestion(), dateSuggestion(parameter: "start_date")])
        let start = try XCTUnwrap(controller.dateView)

        controller.showNextMonth()
        XCTAssertEqual(controller.dateView, DateGrid.monthView(start, addingMonths: 1))

        controller.setActivePill(1)
        XCTAssertEqual(controller.dateView, start)
    }

    func testPagingIsANoOpWithoutADatePill() async {
        let suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true)
        ])
        let controller = await bootstrap(with: [suggestion])

        controller.showNextMonth()
        XCTAssertNil(controller.dateView)
        XCTAssertNil(controller.dateViewMonth)
    }

    // MARK: - Selection

    func testSelectingACellCommitsTheFullDate() async throws {
        let controller = await bootstrap(with: [dateSuggestion()])
        let cell = try XCTUnwrap(controller.filteredOptions.first { DateGrid.day(of: $0) == 15 })

        controller.selectOption(cell)
        await drain()

        XCTAssertEqual(controller.completedParams.map(\.text), [cell.text])
        XCTAssertEqual(controller.completedParams.first?.parameter, "due_date")
        XCTAssertTrue(controller.text.contains(cell.text))
    }

    // MARK: - Gates

    /// The server's options for a date pill are never on screen, so typing
    /// text that happens to equal one must not answer the pill with it.
    func testExactMatchPromotionIsSuppressedForADatePill() async {
        let controller = await bootstrap(with: [dateSuggestion()])

        controller.updateText("Tomorrow")

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertNil(controller.newParamID)
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "due_date" })
    }

    /// Same options, ordinary pill — the promotion the test above suppresses
    /// still has to happen, so the gate is proven to be the date check and not
    /// a broken fixture.
    func testExactMatchPromotionStillFiresForAnOrdinaryPill() async {
        let suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Tomorrow", isTappable: true)
        ])
        let controller = await bootstrap(with: [suggestion])

        controller.updateText("Tomorrow")

        XCTAssertEqual(controller.completedParams.map(\.text), ["Tomorrow"])
    }

    // MARK: - Re-edit

    func testReEditReopensTheCalendarOnTheMonthTheParamHolds() async throws {
        let controller = await bootstrap(with: [dateSuggestion()])
        let cell = try XCTUnwrap(controller.filteredOptions.first { DateGrid.day(of: $0) == 15 })
        controller.selectOption(cell)
        await drain()
        let param = try XCTUnwrap(controller.completedParams.first)

        controller.startEditingParam(param.id)

        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertEqual(controller.dateView, DateGrid.monthView(of: try XCTUnwrap(
            DateGrid.date(fromDisplayText: cell.text)
        )))
        XCTAssertEqual(controller.selectedDateISO, DateGrid.iso(of: cell))
        XCTAssertTrue(controller.filteredOptions.count.isMultiple(of: DateGrid.columnCount))
    }

    /// In re-edit the pill being *answered* and the pill whose options the
    /// promotion actually matches against are different suggestions. The gate
    /// has to ask the second one: here an ordinary param is re-opened while a
    /// date pill sits queued, so a format read off `editingParam` would report
    /// `.options`, skip the gate, and answer the date pill with an option that
    /// was never rendered.
    func testPromotionGateAsksTheQueuedPillNotTheParamBeingReEdited() async throws {
        let ordinary = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true)
        ])
        let mock = MockAutocompleteClient(default: .success(response(with: [dateSuggestion()])))
        await mock.enqueue(.success(response(with: [ordinary, dateSuggestion()])))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()

        // Answer the ordinary pill; the server leaves the date pill queued.
        let email = try XCTUnwrap(controller.filteredOptions.first { $0.text == "Email" })
        controller.selectOption(email)
        await settleSelection()
        XCTAssertEqual(controller.activeSuggestion?.parameter, "due_date")

        let param = try XCTUnwrap(controller.completedParams.first)
        controller.startEditingParam(param.id)
        XCTAssertEqual(controller.activeFormatType, .options, "the re-edited param is the ordinary one")

        controller.updateText(controller.text + "Tomorrow")
        // Pinned so the case can't pass merely because nothing was filtered.
        XCTAssertEqual(controller.rawFilterQuery(), "Tomorrow")

        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "due_date" })
    }

    /// A server-declared `type` has to outlive the round trip through a
    /// completed param — re-edit re-resolves the format from it alone.
    func testDeclaredFormatSurvivesReEdit() async throws {
        let declared = Suggestion(parameter: "task", text: "[when]", required: true, options: [
            SuggestionOption(text: "Tomorrow", isTappable: true)
        ], type: .init(kind: "date"))
        let controller = await bootstrap(with: [declared])
        XCTAssertEqual(controller.activeFormatType, .date)

        let cell = try XCTUnwrap(controller.filteredOptions.first { DateGrid.day(of: $0) == 15 })
        controller.selectOption(cell)
        await drain()

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.type?.kind, "date", "the declaration is cached on the completed param")

        controller.startEditingParam(param.id)
        // Only the cached declaration can keep the calendar open here.
        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertNotNil(controller.dateView)
    }

    // MARK: - Memoized format resolution

    /// A typed date parameter whose name says nothing about dates.
    private func typedDateSuggestion() -> Suggestion {
        Suggestion(parameter: "assignee", text: "[when]", required: true, options: [
            SuggestionOption(text: "2026-09-05", isTappable: true)
        ], type: .init(kind: "date"))
    }

    func testTheResolvedFormatIsComputedOncePerSuggestionSet() async {
        let controller = await bootstrap(with: [typedDateSuggestion()])
        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertEqual(controller.activeSuggestionFormat, .date)

        // Assigning the array is what drops the memo — the invariant the whole
        // cache rests on. The same value sits on both sides deliberately: it is
        // the assignment that has to invalidate, not the contents differing.
        controller.suggestions = controller.suggestions
        XCTAssertNil(controller.activeSuggestionFormat)

        // Reading fills it again, so the memo is genuinely in the path rather
        // than a field nothing ever populates.
        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertEqual(controller.activeSuggestionFormat, .date)
    }

    func testANewSuggestionSetIsReadAgainRatherThanAnsweredFromTheMemo() async {
        // The failure this memo has to not have: a stale answer outliving the
        // suggestion it was derived from. `parameter` and `text` are
        // deliberately identical across the swap, so only the declared TYPE
        // changing can be what moves the answer — nothing about the
        // suggestion's identity does.
        let controller = await bootstrap(with: [typedDateSuggestion()])
        XCTAssertEqual(controller.activeFormatType, .date)

        controller.suggestions = [
            Suggestion(parameter: "assignee", text: "[when]", required: true, options: [
                SuggestionOption(text: "Ada", isTappable: true)
            ])
        ]

        XCTAssertEqual(controller.activeFormatType, .options)

        // And back, so this cannot pass by the memo simply never being used.
        controller.suggestions = [typedDateSuggestion()]
        XCTAssertEqual(controller.activeFormatType, .date)

    }

    func testReorderingThePillsRereadsTheFormat() async {
        // `moveToFront` rewrites `suggestions` without a response landing. The
        // active pill changes, so the answer must too.
        let ordinary = Suggestion(parameter: "assignee", text: "[who]", required: true, options: [
            SuggestionOption(text: "Ada", isTappable: true)
        ])
        let controller = await bootstrap(with: [ordinary, dateSuggestion()])
        XCTAssertEqual(controller.activeFormatType, .options)

        controller.setActivePill(1)

        XCTAssertEqual(controller.activeFormatType, .date)

    }
}

extension AIAutocompleteControllerDateTests {
    func testDeclaredDateUsesTheRequestedFormatThroughReEdit() async throws {
        let descriptor = SuggestionType(kind: "date", dateFormat: "DD/MM/YYYY")
        let controller = await bootstrap(with: [
            .init(parameter: "arrival", text: "Arrival", required: true, options: [], type: descriptor)
        ])
        let date = try XCTUnwrap(DateGrid.calendar.date(from: DateComponents(year: 2028, month: 2, day: 29)))
        controller.selectOption(.init(text: "ignored", parameter: "arrival", isTappable: true,
            metadata: .object([DateGrid.isoMetadataKey: .string(DateGrid.isoString(from: date))])))
        let completed = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(completed.text, "29/02/2028")
        XCTAssertEqual(completed.type, descriptor)
        controller.startEditingParam(completed.id)
        XCTAssertEqual(controller.selectedDateISO, "2028-02-29")
        XCTAssertEqual(controller.dateView, .init(year: 2028, month: 2))
    }

    func testRangeCommitsOnlyAfterTwoPicksAndReopensBothEndpoints() async throws {
        let descriptor = SuggestionType(kind: "date_range", dateFormat: "DD/MM/YYYY", separator: " to ")
        let controller = await bootstrap(with: [
            .init(parameter: "travel", text: "Travel", required: true, options: [], type: descriptor)
        ])
        func option(_ iso: String) -> SuggestionOption {
            .init(text: iso, parameter: "travel", isTappable: true,
                  metadata: .object([DateGrid.isoMetadataKey: .string(iso)]))
        }
        controller.selectOption(option("2028-03-02"))
        XCTAssertTrue(controller.completedParams.isEmpty)
        XCTAssertEqual(controller.dateRangeStartISO, "2028-03-02")
        controller.showPreviousMonth()
        controller.selectOption(option("2028-02-29"))
        let completed = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(completed.text, "29/02/2028 to 02/03/2028")
        XCTAssertEqual(completed.type, descriptor)
        controller.startEditingParam(completed.id)
        XCTAssertEqual(controller.selectedDateISO, "2028-02-29")
        XCTAssertEqual(controller.selectedDateRangeEndISO, "2028-03-02")
        controller.exitEditMode()
        XCTAssertNil(controller.dateRangeStartISO)
    }

    func testExitingRangeReEditCancelsTheFirstPick() async throws {
        let descriptor = SuggestionType(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " - ")
        let controller = await bootstrap(with: [
            .init(parameter: "travel", text: "Travel", required: true, options: [], type: descriptor)
        ])
        controller.text = "2028-02-29 - 2028-03-02 "
        let completed = CompletedParamState(placeholder: "", parameter: "travel", text: "2028-02-29 - 2028-03-02",
            suggestionParameter: "travel", suggestionPlaceholder: "Travel", options: [], type: descriptor)
        controller.completedParams = [completed]
        controller.startEditingParam(completed.id)
        controller.selectOption(.init(text: "", isTappable: true,
            metadata: .object([DateGrid.isoMetadataKey: .string("2028-03-05")])))
        XCTAssertEqual(controller.dateRangeStartISO, "2028-03-05")
        controller.exitEditMode()
        controller.startEditingParam(completed.id)
        XCTAssertNil(controller.dateRangeStartISO)
        XCTAssertEqual(controller.completedParams.first?.text, completed.text)
    }
}

extension AIAutocompleteControllerDateTests {
    func testFirstRangePickDoesNotSendARequest() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.suggestions = [.init(parameter: "travel", text: "Travel", required: true, options: [],
            type: .init(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " to "))]
        controller.selectOption(.init(text: "", isTappable: true,
            metadata: .object([DateGrid.isoMetadataKey: .string("2028-02-29")])))
        await Task.yield()
        let count = await mock.invocationCount
        XCTAssertEqual(count, 0)
        XCTAssertTrue(controller.completedParams.isEmpty)
        XCTAssertFalse(controller.isLoading)
    }
}

// MARK: - Lead-in

extension AIAutocompleteControllerDateTests {
    private func leadInSuggestion(kind: String = "date", leadIn: String? = "from") -> Suggestion {
        .init(parameter: "arrival", text: "Arrival", required: true, options: [],
              type: SuggestionType(kind: kind, dateFormat: "DD/MM/YYYY", separator: " to "), leadIn: leadIn)
    }

    private func pick(_ iso: String) -> SuggestionOption {
        .init(text: iso, parameter: "arrival", isTappable: true,
              metadata: .object([DateGrid.isoMetadataKey: .string(iso)]))
    }

    func testPickedDateIsTypedAfterItsLeadIn() async throws {
        let controller = await bootstrap(with: [leadInSuggestion()])
        controller.text = "hotel in Tokyo "
        controller.filterBase = controller.text.utf16.count
        controller.selectOption(pick("2028-02-29"))
        XCTAssertEqual(controller.text, "hotel in Tokyo from 29/02/2028 ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["29/02/2028"])
    }

    func testLeadInIsNotRepeatedWhenTheTextAlreadyEndsWithIt() async throws {
        let controller = await bootstrap(with: [leadInSuggestion()])
        controller.text = "hotel in Tokyo From "
        controller.filterBase = controller.text.utf16.count
        controller.selectOption(pick("2028-02-29"))
        XCTAssertEqual(controller.text, "hotel in Tokyo From 29/02/2028 ")
    }

    func testRangePickTypesItsLeadInOnce() async throws {
        let controller = await bootstrap(with: [leadInSuggestion(kind: "date_range", leadIn: "  between ")])
        controller.text = "stay "
        controller.filterBase = controller.text.utf16.count
        controller.selectOption(pick("2028-03-02"))
        controller.selectOption(pick("2028-03-05"))
        XCTAssertEqual(controller.text, "stay between 02/03/2028 to 05/03/2028 ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["02/03/2028 to 05/03/2028"])
    }

    func testLeadInHelperSkipsWhenTheAnswerStartsWithIt() {
        XCTAssertEqual(AIAutocompleteController.leadInToType("from", prefix: "trip", optionText: "From today"), "")
        XCTAssertEqual(AIAutocompleteController.leadInToType(nil, prefix: "trip", optionText: "Nov 17"), "")
        XCTAssertEqual(AIAutocompleteController.leadInToType("from", prefix: "trip", optionText: "Nov 17"), "from ")
    }

    func testLeadInDecodesFromTheWire() throws {
        let json = #"{"parameter": "arrival", "text": "Arrival", "required": true, "lead_in": "until"}"#
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let suggestion = try decoder.decode(Suggestion.self, from: Data(json.utf8))
        XCTAssertEqual(suggestion.leadIn, "until")
    }
}

// MARK: - Reference days

extension AIAutocompleteControllerDateTests {
    private func returnSuggestion() -> Suggestion {
        .init(parameter: "return", text: "Return", required: true, options: [], type: .init(kind: "date"))
    }

    func testDatesOtherAnswersHoldAreReferences() async {
        let controller = await bootstrap(with: [returnSuggestion()])
        let range = SuggestionType(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " - ")
        controller.completedParams = [
            CompletedParamState(placeholder: "", parameter: "pickup", text: "anything",
                suggestionParameter: "pickup", suggestionPlaceholder: "Pickup", options: [],
                metadata: .object([DateGrid.isoMetadataKey: .string("2099-04-10")]), type: .init(kind: "date")),
            CompletedParamState(placeholder: "", parameter: "stay", text: "2099-05-01 - 2099-05-03",
                suggestionParameter: "stay", suggestionPlaceholder: "Stay", options: [], type: range),
            CompletedParamState(placeholder: "", parameter: "city", text: "Paris",
                suggestionParameter: "city", suggestionPlaceholder: "City", options: [])
        ]
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "event", text: "June 2", isoDate: "2099-06-02", type: .init(kind: "date"))
        ]

        XCTAssertEqual(controller.dateReferences, ["2099-04-10", "2099-05-01", "2099-05-03", "2099-06-02"])
        // The calendar opens where the earliest upcoming reference is, not today.
        XCTAssertEqual(controller.dateView, DateMonthView(year: 2099, month: 4))
    }

    func testTheDateBeingReEditedIsNotItsOwnReference() async {
        let controller = await bootstrap(with: [returnSuggestion()])
        let completed = CompletedParamState(placeholder: "", parameter: "return", text: "x",
            suggestionParameter: "return", suggestionPlaceholder: "Return", options: [],
            metadata: .object([DateGrid.isoMetadataKey: .string("2099-04-10")]), type: .init(kind: "date"))
        controller.text = "x "
        controller.completedParams = [completed]
        controller.startEditingParam(completed.id)

        XCTAssertEqual(controller.dateReferences, [])
    }

    func testNoReferencesWithoutACalendar() async {
        let controller = await bootstrap(with: [
            .init(parameter: "city", text: "City", required: true, options: [.init(text: "Paris", isTappable: true)])
        ])
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "event", text: "June 2", isoDate: "2099-06-02", type: .init(kind: "date"))
        ]

        XCTAssertEqual(controller.dateReferences, [])
    }
}
