import XCTest
@testable import AIAutocompleteCore

/// The controller's half of the location search field: which pill answers
/// with it, how typing searches, how results land, move and commit, and the
/// focus the field holds. Mirrors the JS SDK's
/// `tests/location/locationPicker.test.ts` core cases.
@MainActor
final class AIAutocompleteControllerLocationTests: XCTestCase {

    // MARK: - Fixtures

    private let seattle = LocationPlace(id: "p-sea", name: "Seattle", secondary: "WA, USA")
    private let seaside = LocationPlace(id: "p-side", name: "Seaside", secondary: "OR, USA")

    private func locationSuggestion(
        options: [SuggestionOption] = [], leadIn: String? = "in"
    ) -> Suggestion {
        Suggestion(
            parameter: "destination",
            text: "[destination]",
            required: true,
            options: options,
            type: .init(kind: "location"),
            leadIn: leadIn
        )
    }

    private func response(with suggestions: [Suggestion]) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: suggestions, isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-11-13T00:00:00Z")
        )
    }

    private func bootstrap(
        _ suggestions: [Suggestion]? = nil,
        configure: (inout AIAutocompleteController.Configuration) -> Void = { _ in },
        places: Result<[LocationPlace], AIAutocompleteError>? = nil
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response(with: suggestions ?? [locationSuggestion()])))
        if let places { await mock.setLocationOutcome(places) }
        var config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        configure(&config)
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await settle(milliseconds: 15)
        controller.setFocused(true)
        return (controller, mock)
    }

    private func settle(milliseconds: Int = 400) async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - The field replaces the options

    func testLocationPillWithoutOptionsShowsTheField() async throws {
        let (controller, _) = await bootstrap()

        XCTAssertEqual(controller.activeFormatType, .location)
        XCTAssertEqual(controller.filteredOptions, [])
        let view = try XCTUnwrap(controller.locationView)
        XCTAssertEqual(view, LocationView(query: "", places: [], status: .idle, highlighted: -1))
        XCTAssertTrue(controller.isDropdownOpen, "the field holds the panel open with no options")
    }

    func testLocationPillWithOptionsStaysAList() async {
        let options = [SuggestionOption(text: "Seattle", parameter: "destination", isTappable: true)]
        let (controller, _) = await bootstrap([locationSuggestion(options: options)])

        XCTAssertEqual(controller.activeFormatType, .options)
        XCTAssertNil(controller.locationView)
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Seattle"])
    }

    func testAnOptionOverrideBeatsTheField() async {
        let (controller, _) = await bootstrap(configure: {
            $0.optionOverrides = ["destination": { _, _ in [SuggestionOption(text: "Home", isTappable: true)] }]
        })

        XCTAssertEqual(controller.activeFormatType, .options)
        XCTAssertNil(controller.locationView)
    }

    // MARK: - Typing in the input feeds the field

    func testTypingSearchesTheLastWord() async throws {
        let (controller, mock) = await bootstrap(places: .success([seattle, seaside]))

        controller.updateText("going to sea")
        XCTAssertEqual(controller.locationView?.query, "sea")
        await settle()

        XCTAssertEqual(controller.locationView?.places, [seattle, seaside])
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query).last, "sea")
    }

    func testTypingKeepsAPlaceStartWord() async {
        let (controller, _) = await bootstrap()

        controller.updateText("to san fran")

        XCTAssertEqual(controller.locationView?.query, "san fran")
    }

    func testTypingKeepsTheWordBeforeAPlaceEndWord() async {
        let (controller, _) = await bootstrap()

        controller.updateText("miami beach")

        XCTAssertEqual(controller.locationView?.query, "miami beach")
    }

    /// A keystroke as the input delivers it: the text, then the caret after it.
    private func type(_ text: String, into controller: AIAutocompleteController) {
        controller.updateText(text)
        controller.handleCaretAfterInput(offset: text.utf16.count)
    }

    func testThePlaceNameSurvivesASuggestResponseBetweenKeystrokes() async {
        let (controller, mock) = await bootstrap(places: .success([seattle]))
        let phrase = "going to paris"
        var queries: [String] = []
        var responses = 0
        for end in 1...phrase.count {
            let sent = await mock.invocationCount
            type(String(phrase.prefix(end)), into: controller)
            queries.append(controller.locationView?.query ?? "")
            // Let any /suggest this keystroke fired answer before the next one.
            await settle(milliseconds: 350)
            if await mock.invocationCount > sent { responses += 1 }
        }

        XCTAssertGreaterThan(responses, 1, "responses moved the filter base along with the text")
        XCTAssertEqual(queries.last, "paris")
        let searched = queries.drop { $0.isEmpty }
        XCTAssertFalse(searched.contains(""), "once a word was searched the field is never cleared: \(queries)")
        await settle()
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query).last, "paris")
    }

    func testThePlaceAlreadyTypedIsSearchedWhenTheQuestionArrivesAfterIt() async throws {
        let mock = MockAutocompleteClient(default: .success(response(with: [locationSuggestion()])))
        await mock.setLocationOutcome(.success([seattle]))
        let trip = Suggestion(
            parameter: "trip", text: "[trip]", required: true,
            options: [SuggestionOption(text: "Flights", parameter: "trip", isTappable: true)]
        )
        await mock.enqueue(.success(response(with: [trip])))
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await settle(milliseconds: 15)
        controller.setFocused(true)
        XCTAssertEqual(controller.activeFormatType, .options)

        type("going to paris", into: controller)
        XCTAssertNil(controller.locationView)
        await settle()

        XCTAssertEqual(controller.activeFormatType, .location)
        XCTAssertEqual(controller.locationView?.query, "paris")
        await settle()
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query), ["paris"])
    }

    private func identifiedResponse(
        typed: String, span: String, parameter: String
    ) -> AutocompleteResponse {
        let lead = String(typed.dropLast(span.count))
        return AutocompleteResponse(
            data: .init(
                rawQuery: typed,
                input: [
                    InputItem(parameter: "text", text: lead, state: .completed, source: .selected),
                    InputItem(parameter: parameter, text: span, state: .completed, source: .identified)
                ],
                suggestions: [locationSuggestion()],
                isReady: true),
            meta: .init(requestId: "r", requestAt: "2026-11-13T00:00:00Z"))
    }

    func testWordsRecognizedAsAnotherParameterAreNotSearched() async {
        let typed = "book a car on the 27th"
        let mock = MockAutocompleteClient(
            default: .success(identifiedResponse(typed: typed, span: "27th", parameter: "pickup_date")))
        await mock.setLocationOutcome(.success([seattle]))
        let trip = Suggestion(
            parameter: "trip", text: "[trip]", required: true,
            options: [SuggestionOption(text: "Cars", parameter: "trip", isTappable: true)]
        )
        await mock.enqueue(.success(response(with: [trip])))
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await settle(milliseconds: 15)
        controller.setFocused(true)
        XCTAssertEqual(controller.activeFormatType, .options)

        type(typed, into: controller)
        await settle()

        XCTAssertEqual(controller.activeFormatType, .location)
        XCTAssertEqual(controller.locationView?.query, "")
        let searches = await mock.locationSearches
        XCTAssertTrue(searches.isEmpty, "searched \(searches.map(\.query))")
    }

    func testAPlaceRecognizedAsTheAskedParameterIsStillSearched() async {
        let (controller, mock) = await bootstrap(places: .success([seattle]))
        let typed = "going to paris"
        await mock.enqueue(.success(identifiedResponse(typed: typed, span: "paris", parameter: "destination")))

        type(typed, into: controller)
        await settle()

        XCTAssertEqual(controller.locationView?.query, "paris")
        await settle()
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query).last, "paris")
    }

    func testAClosedPanelSearchesNothing() async {
        let (controller, mock) = await bootstrap(configure: { $0.dropdownTrigger = .manual })
        XCTAssertFalse(controller.isDropdownOpen)

        type("going to paris", into: controller)
        XCTAssertEqual(controller.locationView?.query, "")
        await settle()

        let searches = await mock.locationSearches
        XCTAssertTrue(searches.isEmpty)
    }

    func testAReopenedPanelKeepsASearchTypedInTheField() async {
        let (controller, _) = await bootstrap()
        type("going to paris", into: controller)
        controller.setLocationFieldFocused(true)
        controller.setLocationQuery("seattle")
        controller.setLocationFieldFocused(false)

        controller.handleCaretMove(offset: 0)
        XCTAssertFalse(controller.isDropdownOpen)
        await settle(milliseconds: 15)
        controller.handleCaretMove(offset: "going to paris".utf16.count)
        XCTAssertTrue(controller.isDropdownOpen)
        await settle(milliseconds: 15)

        XCTAssertEqual(controller.locationView?.query, "seattle")
    }

    func testDeletingTheWordsClearsTheSearchTheyPutInTheField() async {
        let (controller, mock) = await bootstrap(places: .success([seattle, seaside]))
        type("se", into: controller)
        await settle()
        XCTAssertEqual(controller.locationView?.places, [seattle, seaside])

        type("", into: controller)

        XCTAssertEqual(controller.locationView?.query, "")
        XCTAssertEqual(controller.locationView?.places, [])
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.count, 1)
    }

    func testShorteningTheWordsKeepsTheSearchTheyPutInTheField() async {
        let (controller, _) = await bootstrap()
        type("going to paris", into: controller)

        type("going to p", into: controller)

        XCTAssertEqual(controller.locationView?.query, "paris")
    }

    func testAShortOrEmptyPhraseNeverClearsTheField() async {
        let (controller, _) = await bootstrap()
        controller.setLocationFieldFocused(true)
        controller.setLocationQuery("seattle")
        controller.setLocationFieldFocused(false)

        type(" ", into: controller)
        XCTAssertEqual(controller.locationView?.query, "seattle")
        // One letter is too short to search, so it leaves the field alone too.
        type("p", into: controller)
        XCTAssertEqual(controller.locationView?.query, "seattle")
        await settle(milliseconds: 15)
        XCTAssertEqual(controller.locationView?.query, "seattle")
    }

    /// Typing over a location chip leaves the re-edit (its cached options are
    /// empty) and the question comes back as a new field on the same text, so
    /// this goes through the word rule, as in JS.
    func testARetypedAnswerIsSearchedWholeWhenTheQuestionComesBack() async throws {
        let (controller, mock) = await bootstrap(places: .success([seattle]))
        controller.setLocationQuery("sea")
        await settle()
        controller.commitLocation()
        await settle()
        let param = try XCTUnwrap(controller.completedParams.first)
        let start = try XCTUnwrap(controller.text.range(of: param.text))

        controller.startEditingParam(param.id)
        type(controller.text.replacingCharacters(in: start, with: "New York City"), into: controller)
        await settle()

        XCTAssertEqual(controller.activeFormatType, .location)
        XCTAssertEqual(controller.locationView?.query, "New York City")
        await settle()
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query).last, "New York City")
    }

    func testTheInputsWordsAnswerWithThePlaceTheyFound() async throws {
        let (controller, _) = await bootstrap(places: .success([seattle]))

        type("going to sea", into: controller)
        await settle()
        controller.commitLocation()

        XCTAssertEqual(controller.completedParams.first?.text, "Seattle, WA")
    }

    func testTypingLeavesTheFieldAloneWhileItHasFocus() async {
        let (controller, _) = await bootstrap()
        controller.setLocationFieldFocused(true)
        controller.setLocationQuery("seattle")

        controller.updateText("going to paris")

        XCTAssertEqual(controller.locationView?.query, "seattle")
    }

    // MARK: - Searching

    // MARK: - A space after an exact match picks the top place

    private func typedThenDone(_ controller: AIAutocompleteController, _ text: String) async {
        controller.updateText(text)
        await settle()
    }

    func testASpaceAfterTheTopPlacesNamePicksIt() async {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        await typedThenDone(controller, "going to seattle")
        XCTAssertEqual(controller.locationView?.status, .done)

        controller.updateText("going to seattle ")

        XCTAssertEqual(controller.completedParams.first?.text, "Seattle, WA")
    }

    func testASpacePickLeavesTheCaretAfterThePlaceAsATapDoes() async {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        await typedThenDone(controller, "going to seattle")

        // The text view reports the caret where the space went, after the change.
        controller.updateText("going to seattle ")
        controller.handleCaretAfterInput(offset: ("going to seattle " as NSString).length)

        XCTAssertEqual(controller.completedParams.first?.text, "Seattle, WA")
        XCTAssertEqual(controller.caretOffset, (controller.text as NSString).length)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testASpacePickIgnoresCapitalsAndAccents() async {
        let malaga = LocationPlace(id: "p-mal", name: "Málaga", secondary: "Spain")
        let (controller, _) = await bootstrap([locationSuggestion(leadIn: nil)], places: .success([malaga]))
        await typedThenDone(controller, "to MALAGA")

        controller.updateText("to MALAGA ")

        XCTAssertEqual(controller.completedParams.first?.text, "Málaga, Spain")
        // The words that named it go, as a tap's would.
        XCTAssertEqual(controller.text, "to Málaga, Spain ")
    }

    func testASpaceAfterWhatTheBracketsHoldPicksThePlace() async {
        let airport = LocationPlace(
            id: "p-sfo", name: "San Francisco International Airport (SFO)", secondary: "CA, USA"
        )
        let sforza = LocationPlace(id: "p-sforza", name: "Sforzacosta", secondary: "Italy")
        let (controller, _) = await bootstrap(
            [locationSuggestion(leadIn: nil)], places: .success([airport, sforza])
        )
        await typedThenDone(controller, "car to sfo")

        controller.updateText("car to sfo ")

        XCTAssertEqual(
            controller.completedParams.first?.text, "San Francisco International Airport (SFO), CA"
        )
        XCTAssertEqual(controller.text, "car to San Francisco International Airport (SFO), CA ")
    }

    func testASpaceAfterAPrefixKeepsTyping() async {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        await typedThenDone(controller, "going to sea")

        controller.updateText("going to sea ")

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.text, "going to sea ")
    }

    func testASpaceAfterCuttingBackFromTheAnsweredWordsKeepsTyping() async {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        await typedThenDone(controller, "seattle")

        controller.updateText("s")
        controller.updateText("s ")

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.text, "s ")
    }

    func testASpaceWhileTheSearchIsLoadingKeepsTyping() async {
        let (controller, _) = await bootstrap(places: .success([seattle]))
        controller.updateText("going to seattle")

        controller.updateText("going to seattle ")

        XCTAssertEqual(controller.completedParams, [])
    }

    func testAShortPhraseSearchesNothing() async throws {
        let (controller, mock) = await bootstrap(places: .success([seattle]))

        controller.setLocationQuery("s")
        await settle()

        XCTAssertEqual(controller.locationView?.status, .idle)
        let searches = await mock.locationSearches
        XCTAssertTrue(searches.isEmpty)
    }

    func testAPhraseSearchesAfterThePauseAndHighlightsTheFirstPlace() async throws {
        let (controller, mock) = await bootstrap(places: .success([seattle, seaside]))

        controller.setLocationQuery("sea ")
        XCTAssertEqual(controller.locationView?.status, .loading)
        await settle()

        let view = try XCTUnwrap(controller.locationView)
        XCTAssertEqual(view.status, .done)
        XCTAssertEqual(view.places, [seattle, seaside])
        XCTAssertEqual(view.highlighted, 0)
        XCTAssertEqual(view.query, "sea ", "the field keeps what was typed")
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query), ["sea"], "the phrase is sent trimmed")
        XCTAssertEqual(
            searches.first?.endpoint.absoluteString,
            "https://api.ai-autocomplete.com/api/locations/autocomplete"
        )
    }

    func testANewPhraseCancelsTheSearchBeforeIt() async {
        let (controller, mock) = await bootstrap(places: .success([seattle]))

        controller.setLocationQuery("se")
        controller.setLocationQuery("sea")
        controller.setLocationQuery("seat")
        await settle()

        let searches = await mock.locationSearches
        XCTAssertEqual(searches.map(\.query), ["seat"])
    }

    func testSearchesForOnePillShareOneSession() async {
        let (controller, mock) = await bootstrap(places: .success([seattle]))

        controller.setLocationQuery("sea")
        await settle()
        controller.setLocationQuery("seattle")
        await settle()

        let tokens = await mock.locationSearches.map(\.sessionToken)
        XCTAssertEqual(tokens.count, 2)
        XCTAssertEqual(Set(tokens).count, 1)
    }

    func testA404TurnsTheSearchOffForGood() async {
        let (controller, mock) = await bootstrap(places: .failure(.http(status: 404, message: nil)))

        controller.setLocationQuery("sea")
        await settle()
        XCTAssertEqual(controller.locationView?.status, .unavailable)

        controller.setLocationQuery("seattle")
        await settle()
        XCTAssertEqual(controller.locationView?.status, .unavailable)
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.count, 1, "no second request after the route answered 404")
    }

    func testResetMidSearchCancelsItAndDropsTheDraftAndSession() async {
        let (controller, mock) = await bootstrap(places: .success([seattle]))

        controller.setLocationQuery("sea")
        controller.reset()
        await settle()

        let searches = await mock.locationSearches
        XCTAssertTrue(searches.isEmpty, "the pending search never goes out")
        XCTAssertNil(controller.locationDraft)
        XCTAssertNil(controller.locationLookup.task)
        XCTAssertNil(controller.locationLookup.sessionKey)
        XCTAssertNil(controller.locationLookup.sessionToken)
    }

    func testAnyOtherFailureFailsThatSearchOnly() async {
        let (controller, mock) = await bootstrap(places: .failure(.http(status: 503, message: nil)))

        controller.setLocationQuery("sea")
        await settle()
        XCTAssertEqual(controller.locationView?.status, .error)

        controller.setLocationQuery("seattle")
        await settle()
        let searches = await mock.locationSearches
        XCTAssertEqual(searches.count, 2)
    }

    func testSwitchingTheSearchOffKeepsTheFieldForTypedText() async {
        let (controller, mock) = await bootstrap(configure: { $0.locationSearch = false }, places: .success([seattle]))

        XCTAssertEqual(controller.locationView?.status, .unavailable)
        controller.setLocationQuery("seattle")
        await settle()

        XCTAssertEqual(controller.locationView?.status, .unavailable)
        let searches = await mock.locationSearches
        XCTAssertTrue(searches.isEmpty)
    }

    // MARK: - Moving and committing

    func testTheHighlightWrapsAround() async {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        controller.setLocationQuery("sea")
        await settle()

        controller.moveLocationHighlight(by: 1)
        XCTAssertEqual(controller.locationView?.highlighted, 1)
        controller.moveLocationHighlight(by: 1)
        XCTAssertEqual(controller.locationView?.highlighted, 0)
        controller.moveLocationHighlight(by: -1)
        XCTAssertEqual(controller.locationView?.highlighted, 1)
    }

    func testCommittingAnswersWithThePlaceAndItsID() async throws {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        controller.setLocationQuery("sea")
        await settle()

        controller.commitLocation()

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "Seattle, WA")
        XCTAssertEqual(param.parameter, "destination")
        XCTAssertEqual(param.metadata?[LocationSearch.metadataKey]?["id"]?.stringValue, "p-sea")
        XCTAssertEqual(param.metadata?[LocationSearch.metadataKey]?["name"]?.stringValue, "Seattle")
        XCTAssertTrue(
            controller.text.lowercased().hasPrefix("in seattle, wa"),
            "the lead-in is typed before a picked place"
        )
        XCTAssertNil(controller.locationDraft)
    }

    func testCommittingATappedRowAnswersWithThatRow() async throws {
        let (controller, _) = await bootstrap(places: .success([seattle, seaside]))
        controller.setLocationQuery("sea")
        await settle()

        controller.commitLocation(at: 1)

        XCTAssertEqual(controller.completedParams.first?.text, "Seaside, OR")
    }

    func testWithNoPlaceTheTypedTextIsTheAnswer() async throws {
        let (controller, _) = await bootstrap(configure: { $0.locationSearch = false })
        controller.setLocationQuery("  my cabin ")

        controller.commitLocation()

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "my cabin")
        XCTAssertNil(param.metadata)
    }

    func testAnEmptyFieldCommitsNothing() async {
        let (controller, _) = await bootstrap()

        controller.commitLocation()

        XCTAssertTrue(controller.completedParams.isEmpty)
    }

    // MARK: - Focus

    func testTheFieldsFocusKeepsThePanelOpenAndFiresNoBlur() async {
        let events = FocusEvents()
        let (controller, _) = await bootstrap(configure: { config in
            config.onFocus = { events.focus += 1 }
            config.onBlur = { events.blur += 1 }
        })
        let focusesBefore = events.focus

        controller.setLocationFieldFocused(true)
        controller.setFocused(false)

        XCTAssertTrue(controller.isDropdownOpen)
        XCTAssertEqual(events.blur, 0)
        XCTAssertEqual(events.focus, focusesBefore)

        controller.setLocationFieldFocused(false)
        XCTAssertEqual(events.blur, 1)
        XCTAssertFalse(controller.isDropdownOpen)
    }

    func testTheCoreLetsGoOfTheFieldsFocusWhenItsPillLeaves() async {
        let (controller, _) = await bootstrap()
        controller.setLocationFieldFocused(true)

        controller.suggestions = []

        XCTAssertFalse(controller.isLocationFieldFocused)
    }
}

/// Counts focus callbacks. `@MainActor` makes it `Sendable`, which the
/// configuration's `@Sendable` closures require.
@MainActor
private final class FocusEvents {
    var focus = 0
    var blur = 0
}
