import XCTest
@testable import AIAutocompleteCore

/// Behavior coverage for the `updateText` pipeline: text state mutation,
/// reconcile-driven invalid-param cleanup, derived `segments` and
/// `filteredOptions`, the three §7.1 smart-suppression conditions, and
/// the §7.3 synchronous exact-match promotion.
///
/// Debounce *timing* is exercised by `DebounceSchedulerTests`; here we
/// exercise the controller's *integration* of the pipeline. Tests that
/// expect a fetch wait long enough for the slow timer (300 ms default)
/// to fire; tests that expect suppression assert the post-suppression
/// state without timing-sensitive checks.
@MainActor
final class AIAutocompleteControllerUpdateTextTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        optionOverrides: OptionOverrides = [:]
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            optionOverrides: optionOverrides
        )
    }

    /// Initial response with a `"placeholder"` suggestion ("Create a") so
    /// `effectiveFilterBase` can promote on typed-prefix, plus one tappable
    /// suggestion with two options. Lets tests reach the sync exact-match
    /// path without staging multiple fetches.
    private func makeBootstrapResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true),
                        SuggestionOption(text: "Section", isTappable: false)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func makeBootstrappedController(
        config: AIAutocompleteController.Configuration? = nil
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(makeBootstrapResponse()))
        let controller = AIAutocompleteController(
            configuration: config ?? makeConfig(),
            client: mock
        )
        controller.start()
        await drain(controller)
        return (controller, mock)
    }

    // MARK: - Basic text update

    func testUpdateTextSetsTextAndDerivesSegments() {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.updateText("hello world")

        XCTAssertEqual(controller.text, "hello world")
        XCTAssertEqual(controller.segments, [.text("hello world")])
    }

    func testUpdateTextRemovesCompletedParamsThatLostTheirAnchor() async {
        // Seed via sync exact-match: type a query that matches "Email"
        // exactly to promote it into completedParams. Then erase the text
        // and verify reconcile drops the now-orphaned param.
        let (controller, _) = await makeBootstrappedController()
        controller.updateText("Create a Email")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])

        controller.updateText("")
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.segments, [])
    }

    // MARK: - Sync exact-match promotion (tdb.md §7.3 first call site)

    func testTypingPlaceholderPrefixThenExactMatchSynthesizesCompletedParam() async throws {
        let (controller, _) = await makeBootstrappedController()
        XCTAssertEqual(controller.placeholder, "Create a")

        controller.updateText("Create a Email")

        XCTAssertEqual(controller.completedParams.count, 1)
        let promoted = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(promoted.text, "Email")
        XCTAssertEqual(promoted.parameter, "task")
        XCTAssertEqual(promoted.suggestionPlaceholder, "[type]")
        XCTAssertEqual(controller.newParamID, promoted.id)
        XCTAssertFalse(
            controller.suggestions.contains { $0.parameter == "task" && $0.text == "[type]" },
            "The active suggestion must be consumed once it promoted into a param"
        )
    }

    func testTypingNonExactPrefixDoesNotPromote() async {
        let (controller, _) = await makeBootstrappedController()
        controller.updateText("Create a Ema")  // partial — substring, not exact
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertNil(controller.newParamID)
    }

    // MARK: - filteredOptions derived

    func testFilteredOptionsReflectsActiveSuggestionAndQuery() async {
        // Opt into non-tappable visibility (hidden by default) so the test
        // exercises the passthrough alongside substring filtering; the
        // strip-by-default path is covered by AIAutocompleteControllerConfigTests.
        var config = makeConfig()
        config.showNonTappableOptions = true
        let (controller, _) = await makeBootstrappedController(config: config)

        // No active filter zone yet — full tappable list (plus non-tappable
        // passthrough).
        XCTAssertEqual(
            controller.filteredOptions.map(\.text),
            ["Email", "Slack", "Section"]
        )

        // After typing past the placeholder, query = "Em" (effective base
        // is the placeholder length, in-progress=false but boundary clean).
        controller.updateText("Create a Em")
        XCTAssertEqual(
            controller.filteredOptions.map(\.text),
            ["Email", "Section"]
        )
    }

    func testFilteredOptionsShowTheOverridesAnswerForTheTypedPhrase() async {
        let override: OptionOverride = { query, _ in
            // The override returns a single dynamic option whose text echoes
            // the query — verifying both that the phrase is threaded through
            // and that the answer is listed as-is, never re-filtered by the
            // phrase it was produced for.
            [SuggestionOption(text: "Override:\(query)", isTappable: true)]
        }
        let (controller, _) = await makeBootstrappedController(
            config: makeConfig(optionOverrides: ["task": override])
        )
        // The pill arriving is asked at once, for its default list.
        await waitUntil { controller.filteredOptions.map(\.text) == ["Override:"] }

        controller.updateText("Create a Em")
        // The debounce tick hands the new phrase to the consumer, not the
        // server; "Override:Em" would not survive being filtered by "Em".
        await waitUntil { controller.filteredOptions.map(\.text) == ["Override:Em"] }

        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Override:Em"])
        controller.stop()
    }

    // Regression: the mount fetch sends an empty `raw_query`, so
    // `lastRawQuery` is still "" once its response lands. Gating "is there
    // server context yet" on that left client-side filtering switched off
    // entirely from an empty input — every option stayed on screen while the
    // user typed a prefix of one. Suggestions on screen ARE the server context.
    func testFiltersTypedTextAgainstTheMountResponseAtFilterBaseZero() async {
        let (controller, _) = await makeBootstrappedController()
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email", "Slack"])

        controller.updateText("Ema")   // filterBase still 0, lastRawQuery still ""

        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email"])
        controller.stop()              // cancel the pending debounced fetch
    }

    // The one thing standing between free-form typing and an emptied dropdown
    // at filterBase 0: retyping the server's own lead-in isn't filtering. Same
    // predicate the fetch scheduler uses before it suppresses a request.
    func testDoesNotFilterWhileTypedTextIsAPlaceholderPrefix() async {
        let (controller, _) = await makeBootstrappedController()

        controller.updateText("Cre")   // prefix of the "Create a" placeholder

        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email", "Slack"])
        controller.stop()
    }

    func testResumesFilteringOnceTheTextDeviatesFromThePlaceholder() async {
        let (controller, _) = await makeBootstrappedController()

        controller.updateText("Cre")
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email", "Slack"])

        controller.updateText("Cra")   // no longer a prefix of "Create a"
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        controller.stop()
    }

    func testFilteredOptionsIsEmptyWithoutActiveSuggestion() {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        XCTAssertEqual(controller.filteredOptions, [])
    }

    // MARK: - Smart suppression (tdb.md §7.1)

    func testSkipNextFetchOneShotSuppressesAndClears() async {
        let (controller, mock) = await makeBootstrappedController()
        let baseInvocations = await mock.invocationCount

        controller.skipNextFetch = true
        controller.updateText("Create a x")
        await drainPastDebounce()

        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(
            afterInvocations, baseInvocations,
            "skipNextFetch must short-circuit the entire attempt"
        )
        XCTAssertFalse(
            controller.skipNextFetch,
            "the one-shot flag must be cleared even when the attempt was suppressed"
        )
    }

    func testPlaceholderPrefixTypingSuppressesFetch() async {
        let (controller, mock) = await makeBootstrappedController()
        let baseInvocations = await mock.invocationCount

        // "Crea" is a strict prefix of "Create a" → don't bother the server.
        controller.updateText("Crea")
        await drainPastDebounce()

        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(afterInvocations, baseInvocations)
    }

    func testTappableFilterMatchesWithoutExactMatchSuppressesFetch() async {
        let (controller, mock) = await makeBootstrappedController()
        let baseInvocations = await mock.invocationCount

        // "Em" matches "Email" as a tappable substring but is not an exact
        // match — §7.1 condition 2 should suppress the fetch.
        controller.updateText("Create a Em")
        await drainPastDebounce()

        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(afterInvocations, baseInvocations)
    }

    // MARK: - Helpers

    /// Waits for the controller's in-flight fetch to complete by polling
    /// `isLoading`. Robust against CI runner contention — `Task.sleep(15ms)`
    /// can miss the window under load, but a polled wait scales with whatever
    /// time the task actually needs.
    private func drain(
        _ controller: AIAutocompleteController,
        timeout: Duration = .seconds(1)
    ) async {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while controller.isLoading {
            if ContinuousClock.now >= deadline {
                XCTFail("drain timed out waiting for isLoading == false")
                return
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Sleeps long enough for the slow debounce tier (300 ms default) plus
    /// a fetch round-trip through the mock. Suppression tests use this to
    /// give a fetch every chance to fire before asserting that it didn't.
    private func drainPastDebounce() async {
        try? await Task.sleep(for: .milliseconds(400))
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
