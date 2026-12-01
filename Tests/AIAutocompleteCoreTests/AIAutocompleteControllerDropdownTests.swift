import XCTest
@testable import AIAutocompleteCore

/// `setFocused` / `onFocus` / `onBlur` and the `isDropdownOpen` derivation
/// across trigger modes (§7, mirrors React `computeDropdownVisibility`).
@MainActor
final class AIAutocompleteControllerDropdownTests: XCTestCase {

    /// Mutable counter captured by the focus callbacks. Test + closures both
    /// run on the main actor, so a plain class is safe.
    private final class Calls {
        var focus = 0
        var blur = 0
    }

    private func makeConfig(
        dropdownTrigger: AIAutocompleteController.DropdownTrigger = .auto,
        closeDropdownOnBlur: Bool = true,
        calls: Calls? = nil
    ) -> AIAutocompleteController.Configuration {
        var config = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            dropdownTrigger: dropdownTrigger,
            closeDropdownOnBlur: closeDropdownOnBlur
        )
        if let calls {
            config.onFocus = { calls.focus += 1 }
            config.onBlur = { calls.blur += 1 }
        }
        return config
    }

    private func optionsResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    /// Like `optionsResponse()` but carrying a non-empty `rawQuery`, so these
    /// tests read as a plain "the server has been talked to" scenario. Since
    /// a JS SDK fix, the raw query no longer gates `currentFilterQuery()` — typing
    /// filters from an empty input too — so the distinction is descriptive
    /// rather than load-bearing here.
    private func filterableOptionsResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Create a",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    /// A response whose only suggestion is `suggestion`, so it becomes the
    /// active pill after `bootstrap`.
    private func response(with suggestion: Suggestion) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [suggestion],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func bootstrap(
        config: AIAutocompleteController.Configuration
    ) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(optionsResponse()))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await drain()
        return controller
    }

    private func bootstrap(
        config: AIAutocompleteController.Configuration,
        response: AutocompleteResponse
    ) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await drain()
        return controller
    }

    /// Drives a selection so the controller sits in a "one completed param"
    /// state, ready for `startEditingParam`. `options` becomes the source
    /// suggestion's option list and is what the promoted param caches — pass
    /// `nil` to cache an empty set. The selected option is supplied directly
    /// rather than read off the suggestion, so the `nil` case can still select.
    private func bootstrapWithOneCompletedParam(
        options: [SuggestionOption]?
    ) async -> (AIAutocompleteController, CompletedParamState) {
        let suggestion = Suggestion(parameter: "task", text: "[type]", required: true, options: options)
        let mock = MockAutocompleteClient(default: .success(
            AutocompleteResponse(
                data: AutocompleteResponse.Body(
                    rawQuery: "",
                    input: [],
                    suggestions: [
                        Suggestion(
                            parameter: "placeholder", text: "Create a", required: false, options: nil
                        ),
                        suggestion
                    ],
                    isReady: true
                ),
                meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
            )
        ))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        controller.selectOption(
            options?.first ?? SuggestionOption(text: "Email", isTappable: true),
            in: suggestion
        )
        try? await Task.sleep(for: .milliseconds(600)) // past the selection animation
        return (controller, controller.completedParams[0])
    }

    // MARK: - setFocused / onFocus / onBlur

    func testSetFocusedFiresCallbacksOnTransitionOnly() async {
        let calls = Calls()
        let controller = await bootstrap(config: makeConfig(calls: calls))

        controller.setFocused(true)
        XCTAssertTrue(controller.isFocused)
        XCTAssertEqual(calls.focus, 1)

        controller.setFocused(true) // idempotent
        XCTAssertEqual(calls.focus, 1)

        controller.setFocused(false)
        XCTAssertFalse(controller.isFocused)
        XCTAssertEqual(calls.blur, 1)

        controller.setFocused(false) // idempotent
        XCTAssertEqual(calls.blur, 1)
    }

    // MARK: - isDropdownOpen: auto

    func testAutoOpensWhenFocusedWithOptionsAtCaretEnd() async {
        let controller = await bootstrap(config: makeConfig())
        controller.setFocused(true)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testAutoClosedWhenBlurred() async {
        let controller = await bootstrap(config: makeConfig())
        // Never focused.
        XCTAssertFalse(controller.isDropdownOpen)
    }

    func testAutoIgnoresFocusWhenCloseOnBlurDisabled() async {
        let controller = await bootstrap(config: makeConfig(closeDropdownOnBlur: false))
        // Blurred, but the focus gate is disabled.
        XCTAssertFalse(controller.isFocused)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testAutoGatedByCaretAtEnd() async {
        let controller = await bootstrap(config: makeConfig())
        controller.setFocused(true)
        controller.updateText("Em") // filters to [Email] — options still present

        controller.handleCaretMove(offset: 0) // caret at start of 2-char text
        XCTAssertFalse(controller.isDropdownOpen)

        controller.handleCaretMove(offset: 2) // caret at end
        XCTAssertTrue(controller.isDropdownOpen)

        controller.stop() // cancel the pending debounced fetch
    }

    func testAutoStaysClosedDuringInitialLoadThenOpensWithOptions() async {
        let mock = MockAutocompleteClient(default: .success(optionsResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.setFocused(true)
        controller.start() // isLoading flips true synchronously, suggestions still empty

        XCTAssertTrue(controller.isLoading)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        // No initial loading state: until the first options arrive the dropdown
        // stays closed, so the cold-load skeleton never shows.
        XCTAssertFalse(controller.isDropdownOpen)

        await drain() // the initial options land

        XCTAssertFalse(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    // MARK: - isDropdownOpen: active pill with no options
    // (parity with the JS SDK — keep the dropdown
    // open when the active pill has no — or only non-tappable — options, so the
    // pill chip stays visible instead of the dropdown closing.)

    func testStaysOpenWhenActivePillHasNoOptionsAtAll() async {
        let controller = await bootstrap(
            config: makeConfig(),
            response: response(with:
                Suggestion(parameter: "topic", text: "[topic]", required: true, options: []))
        )
        controller.setFocused(true)
        // No options to render, but the pill genuinely has none — stays open.
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testClosesWhenActivePillHasEmptyText() async {
        // A not-ready / half-formed server response can carry an actionable
        // suggestion with empty text and no options. It doesn't render as a pill
        // (the pill bar drops empty-text suggestions), so holding the dropdown
        // open would surface an empty, tiny card under `.dropdown` placement. It
        // is not a real active pill, so the dropdown must stay closed.
        let controller = await bootstrap(
            config: makeConfig(),
            response: response(with:
                Suggestion(parameter: "topic", text: "  ", required: true, options: []))
        )
        controller.setFocused(true)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertFalse(controller.isDropdownOpen)
    }

    func testClosesWhenActivePillHasNoOptionsUnderInlinePlacement() async {
        // The no-options hold-open exists to keep the dropdown pill-bar chip
        // visible — under `.inline` placement the chip lives in the input, so
        // holding the dropdown open would render an empty box. It closes.
        var config = makeConfig()
        config.pillPlacement = .inline
        let controller = await bootstrap(
            config: config,
            response: response(with:
                Suggestion(parameter: "topic", text: "[topic]", required: true, options: []))
        )
        controller.setFocused(true)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertFalse(controller.isDropdownOpen)
    }

    func testStaysClosedWhenThereIsNoActivePill() async {
        let empty = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "", input: [], suggestions: [], isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
        let controller = await bootstrap(config: makeConfig(), response: empty)
        controller.setFocused(true)
        // No active pill at all → not the "empty options" case → stays closed.
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertFalse(controller.isDropdownOpen)
    }

    func testStaysOpenWhenActivePillOptionsAreAllNonTappableAndHidden() async {
        // The server returns a suggestion whose only option is a non-tappable
        // hint (e.g. "type anything"). With showNonTappableOptions off the
        // dropdown hides it, leaving nothing to render — but the pill chip must
        // still show, so the dropdown stays open.
        var config = makeConfig()
        config.showNonTappableOptions = false
        let controller = await bootstrap(
            config: config,
            response: response(with: Suggestion(
                parameter: "store", text: "[store]", required: true,
                options: [SuggestionOption(text: "parameter anything", isTappable: false)]
            ))
        )
        controller.setFocused(true)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testKeepsNonTappableHintAndStaysOpenWhenShown() async {
        var config = makeConfig()
        config.showNonTappableOptions = true
        let controller = await bootstrap(
            config: config,
            response: response(with: Suggestion(
                parameter: "store", text: "[store]", required: true,
                options: [SuggestionOption(text: "parameter anything", isTappable: false)]
            ))
        )
        controller.setFocused(true)
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["parameter anything"])
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testStaysOpenWhenOverrideGenuinelyHasNoOptions() async {
        // An override that returns [] for every query — the pill genuinely has
        // no options (the server's are stripped for an overridden parameter and
        // the consumer offers none), so the dropdown stays open.
        var config = makeConfig()
        config.optionOverrides = ["topic": { _, _ in [] }]
        let controller = await bootstrap(
            config: config,
            response: response(with: Suggestion(
                parameter: "topic", text: "[topic]", required: true,
                options: [SuggestionOption(text: "ignored", isTappable: true)]
            ))
        )
        controller.setFocused(true)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    // MARK: - isDropdownOpen: options filtered away still closes
    // (the negative half of the same parity change — `activePillHasNoOptions`
    // must stay false when the pill HAS options and the typed query simply
    // matched none of them. Mirrors JS `derive/dropdown.test.ts` "still closes
    // when options exist but were filtered away" and the `derive/state.test.ts`
    // unfiltered-override regression.)

    func testClosesWhenOptionsExistButWereFilteredAway() async {
        let controller = await bootstrap(
            config: makeConfig(),
            response: filterableOptionsResponse()
        )
        controller.setFocused(true)
        controller.updateText("zzz") // matches neither Email nor Slack

        // Options exist on the pill — they just didn't match — so this is NOT
        // the "pill has no options" case and the dropdown must close.
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertFalse(controller.isDropdownOpen)

        controller.stop() // cancel the pending debounced fetch
    }

    // MARK: - optionFilterQuery (live-match cue)

    func testOptionFilterQueryIsTheTypedTextWhileAPillIsActive() async {
        let controller = await bootstrap(
            config: makeConfig(),
            response: filterableOptionsResponse()
        )
        controller.setFocused(true)
        XCTAssertEqual(controller.optionFilterQuery, "")

        controller.updateText("Em")

        // The dropdown view highlights the option starting with this query.
        XCTAssertEqual(controller.optionFilterQuery, "Em")
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email"])

        controller.stop() // cancel the pending debounced fetch
    }

    func testOptionFilterQueryIsEmptyWhenReEditingBeforeTyping() async {
        let (controller, param) = await bootstrapWithOneCompletedParam(
            options: [
                SuggestionOption(text: "Email", isTappable: true),
                SuggestionOption(text: "Slack", isTappable: true)
            ]
        )
        controller.setFocused(true)
        controller.startEditingParam(param.id)

        XCTAssertEqual(controller.optionFilterQuery, "")

        controller.stop()
    }

    func testStaysOpenWhenTheOverrideHasNothingForTheTypedPhrase() async {
        // The consumer's answer IS the pill's option set: an override that
        // yields options for the empty query but none for "zzz" leaves the pill
        // with nothing to offer for what was typed — the "this pill has no
        // options" case, which keeps the chip (and so the dropdown) up, rather
        // than "options existed but didn't match", which closes it.
        var config = makeConfig()
        config.optionOverrides = ["task": { query, _ in
            query.isEmpty ? [SuggestionOption(text: "Email", isTappable: true)] : []
        }]
        let controller = await bootstrap(config: config, response: filterableOptionsResponse())
        controller.setFocused(true)
        await waitUntil { controller.filteredOptions.map(\.text) == ["Email"] }

        controller.updateText("zzz")
        // Filtered locally at once: the old answer has no match, so it closes…
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertFalse(controller.isDropdownOpen)
        // …until the debounce tick asks the consumer and its empty answer lands.
        await waitUntil { controller.activeSuggestion?.options?.isEmpty == true }
        XCTAssertTrue(controller.isDropdownOpen)

        controller.stop()
    }

    // MARK: - isDropdownOpen: edit mode

    func testEditModeExitsOnNoMatchRatherThanHoldingAClosedDropdown() async {
        let (controller, param) = await bootstrapWithOneCompletedParam(
            options: [
                SuggestionOption(text: "Email", isTappable: true),
                SuggestionOption(text: "Slack", isTappable: true)
            ]
        )
        controller.setFocused(true)
        controller.startEditingParam(param.id)
        XCTAssertTrue(controller.replaceEditingRange(with: "zzz"))

        // React parity (`maybeExitReEditOnNoMatch`): when no tappable cached
        // option matches the edit-range query, the controller *leaves* edit mode
        // and refetches — it never sits in edit mode with everything filtered
        // away. That's why the edit branch of `activePillHasNoOptions` is only
        // reachable with a genuinely empty cached option set (covered below):
        // a non-empty set either matches something (dropdown open on the match)
        // or triggers this exit.
        XCTAssertNil(controller.editingParam)
        XCTAssertNil(controller.editingAnchor)
        XCTAssertTrue(controller.completedParams.isEmpty)

        // Post-exit the pill is active again, so its full option list is back in
        // play — the dropdown stays open rather than collapsing on the way out.
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email", "Slack"])
        XCTAssertTrue(controller.isDropdownOpen)

        controller.stop()
    }

    func testEditModeStaysOpenWhenEditingParamHasNoCachedOptions() async {
        // A suggestion carrying no options at all caches `[]` onto the promoted
        // param, so re-editing it lands in edit mode with a genuinely empty
        // option set — the pill chip must stay visible.
        let (controller, param) = await bootstrapWithOneCompletedParam(options: nil)
        controller.setFocused(true)
        controller.startEditingParam(param.id)

        XCTAssertTrue(controller.editingParam?.options.isEmpty == true)
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)

        controller.stop()
    }

    // MARK: - isDropdownOpen: manual / hidden

    func testManualOpensOnlyAfterPillTap() async {
        let controller = await bootstrap(config: makeConfig(dropdownTrigger: .manual))
        controller.setFocused(true)
        XCTAssertFalse(controller.isDropdownOpen) // no pill tapped yet

        controller.setActivePill(0)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testHiddenNeverOpens() async {
        let controller = await bootstrap(config: makeConfig(dropdownTrigger: .hidden))
        controller.setFocused(true)
        XCTAssertFalse(controller.isDropdownOpen)
    }

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls `condition` on the main actor until it holds or `timeout` elapses
    /// — a consumer `optionOverrides` answer lands on its own task.
    private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
