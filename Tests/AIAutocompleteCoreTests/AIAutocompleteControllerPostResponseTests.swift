import XCTest
@testable import AIAutocompleteCore

/// Coverage for the **post-response** half of §7.3's exact-match promotion.
/// The sync half (typed-match-against-current-options-on-`updateText`) is
/// exercised in `AIAutocompleteControllerUpdateTextTests`; this file
/// exercises the inside-`apply(response:)` half — where the user already
/// typed an exact match for an option that was *not* yet in the cached
/// suggestion list, so promotion has to wait until the fresh response
/// brings the matching option in.
@MainActor
final class AIAutocompleteControllerPostResponseTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    private func emptyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func makeFollowUpResponse(
        optionText: String,
        inProgress: String,
        suggestionParameter: String = "task"
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Send {{TASK_1}}",
                input: [InputItem(parameter: suggestionParameter, text: inProgress, state: .inProgress)],
                suggestions: [
                    Suggestion(parameter: suggestionParameter, text: "[type]", required: true, options: [
                        SuggestionOption(text: optionText, isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r2", requestAt: "2026-05-28T00:00:01Z")
        )
    }

    // MARK: - Promotion path

    func testPostResponseExactMatchPromotesUserTypedOption() async throws {
        // First fetch returns nothing → no active suggestion in state →
        // the sync exact-match path silently bails. Second fetch
        // (triggered by updateText) returns the matching option PLUS an
        // inProgress input item that pegs `filterBase` to where the user's
        // typed candidate starts in `text`. apply() should see the typed
        // text past filterBase exact-match a tappable option and promote.
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(makeFollowUpResponse(
            optionText: "Email",
            inProgress: "Email"
        )))

        let controller = AIAutocompleteController(
            configuration: makeConfig(),
            client: mock
        )
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(controller.suggestions, [])

        controller.updateText("Send Email")
        // Promotion lands synchronously inside apply(response:); poll for it
        // rather than racing a fixed sleep against the debounced fetch on CI.
        await waitUntil { !controller.completedParams.isEmpty }

        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        XCTAssertNotNil(controller.newParamID)
        XCTAssertFalse(
            controller.suggestions.contains { $0.parameter == "task" },
            "Consumed suggestion must be removed after post-response promotion"
        )
        XCTAssertEqual(
            controller.segments,
            [
                .text("Send "),
                .completed(value: "Email", param: controller.completedParams[0])
            ]
        )
    }

    // Regression, the response-time twin of the dropdown-filtering
    // fix: the mount fetch goes out with an empty `raw_query` against empty
    // text, so its response carries `raw_query: ""` and lands a `filterBase` of
    // 0. The "has server context" gate that used to guard this query keyed off
    // exactly those two values, so a user who typed an exact match *while the
    // mount fetch was in flight* never got it promoted when the options
    // arrived. Ungated, the match promotes like any other.
    func testPostResponsePromotesTextTypedDuringTheMountFetch() async throws {
        let mountResponse = AutocompleteResponse(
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
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-05-28T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(mountResponse))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        // Typed before the mount response lands: `suggestions` is still empty,
        // so the sync half of §7.3 has nothing to match against and bails.
        controller.updateText("Email")
        XCTAssertEqual(controller.completedParams, [])

        await waitUntil { !controller.completedParams.isEmpty }
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        controller.stop()
    }

    // MARK: - Negative cases (no promotion)

    func testPostResponseDoesNotPromoteWhenNoActiveSuggestion() async throws {
        // Both responses are placeholder-only — there's never a tappable
        // suggestion to match against. No promotion, no extra param.
        let placeholderOnly = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil)
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )

        let mock = MockAutocompleteClient(default: .success(placeholderOnly))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send Email")
        try? await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(controller.completedParams, [])
    }

    func testPostResponseDoesNotPromoteWhenFilterZoneIsEmpty() async throws {
        // No inProgress item in the response → `filterBase` lands at
        // `textAtRequest.utf16.count`, which (because the user typed all
        // of "Send Email" before the fetch went out) is the full text
        // length. Filter query is empty, exact-match search bails.
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        // No `input` items, but a matching option — the query-extraction
        // gate fails because filterBase == text.count.
        let r2 = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Send Email",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r2", requestAt: "2026-05-28T00:00:01Z")
        )
        await mock.enqueue(.success(r2))

        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send Email")
        try? await Task.sleep(for: .milliseconds(400))

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertTrue(
            controller.suggestions.contains { $0.parameter == "task" },
            "Without a filter zone, the suggestion stays available for the user to tap"
        )
    }

    func testPostResponseDoesNotPromoteServerOptionHiddenByOverride() async throws {
        // Regression: overrides used to be MERGED with server options in
        // stored state, so the post-response exact-match saw — and promoted —
        // server options the dropdown (which shows only the override's
        // options) never displayed. The response now strips the server's
        // options for an overridden parameter and the consumer answers into the
        // emptied pill, so the hidden server "Email" is never stored at all.
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(makeFollowUpResponse(
            optionText: "Email",
            inProgress: "Email"
        )))

        let configuration = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            optionOverrides: [
                "task": { _, _ in [SuggestionOption(text: "Newsletter", isTappable: true)] }
            ]
        )
        let controller = AIAutocompleteController(configuration: configuration, client: mock)
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send Email")
        await waitUntil { controller.suggestions.contains { $0.parameter == "task" } }
        // The consumer answers on its own task, just after the response.
        await waitUntil {
            controller.suggestions.first { $0.parameter == "task" }?.options?.isEmpty == false
        }

        XCTAssertEqual(
            controller.suggestions.first { $0.parameter == "task" }?.options?.map(\.text),
            ["Newsletter"],
            "Stored options must be the override's answer, never the server's"
        )
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(
            controller.completedParams, [],
            "The server's hidden Email option must not exact-match promote"
        )
    }

    // MARK: - Helpers

    /// Polls `condition` on the main actor until it holds or `timeout` elapses.
    /// Replaces a fixed `Task.sleep` after a debounced fetch: on a contended
    /// CI runner the debounce + `apply(response:)` cycle can wake hundreds of
    /// ms late, so a fixed wait races it. Returns as soon as the condition is
    /// met, and tolerates the slow case without slowing the fast one.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

extension AIAutocompleteControllerPostResponseTests {
    func testIncomingMixedBlockPromotionKeepsOptionParameterAndValue() async throws {
        let response = AutocompleteResponse(
            data: .init(rawQuery: "Shoes", input: [.init(parameter: "text", text: "Shoes", state: .inProgress)],
                suggestions: [.init(parameter: "browse", text: "Browse", required: true, options: [
                    .init(text: "Shoes", parameter: "category", value: "Women > Shoes", isTappable: true)
                ])]),
            meta: .init(requestId: "r", requestAt: "now")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.text = "Shoes"
        controller.start()
        await waitUntil { !controller.completedParams.isEmpty }
        let completed = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(completed.parameter, "category")
        XCTAssertEqual(completed.suggestionParameter, "browse")
        XCTAssertEqual(completed.value, "Women > Shoes")
    }

    // `meta.phrase_exact_match`: the response for "Pantalones" cut
    // that word, so after typing " de mujer" the filter query is only
    // "de mujer". With the switch on, the phrase from the cut word
    // ("Pantalones de mujer") is compared too and promotes; off, it doesn't.
    private func pantalonesResponse(phraseExactMatch: Bool?) -> AutocompleteResponse {
        AutocompleteResponse(
            data: .init(
                rawQuery: "Pantalones",
                input: [.init(parameter: "text", text: "Pantalones", state: .completed)],
                suggestions: [.init(parameter: "category", text: "[category]", required: true, options: [
                    .init(text: "Pantalones de mujer", isTappable: true),
                    .init(text: "Pantalones cortos", isTappable: true)
                ])],
                isReady: true
            ),
            meta: .init(requestId: "r", requestAt: "now", phraseExactMatch: phraseExactMatch)
        )
    }

    func testPhraseExactMatchPromotesThePhraseFromTheCutWord() async throws {
        let mock = MockAutocompleteClient(default: .success(pantalonesResponse(phraseExactMatch: true)))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.text = "Pantalones"
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }

        controller.updateText("Pantalones de mujer")

        XCTAssertEqual(controller.completedParams.map(\.text), ["Pantalones de mujer"])
        XCTAssertEqual(controller.completedParams.first?.suggestionParameter, "category")
    }

    func testWithoutPhraseExactMatchTheCutWordPhraseDoesNotPromote() async throws {
        let mock = MockAutocompleteClient(default: .success(pantalonesResponse(phraseExactMatch: nil)))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.text = "Pantalones"
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }

        controller.updateText("Pantalones de mujer")

        XCTAssertTrue(controller.completedParams.isEmpty)
    }
}
