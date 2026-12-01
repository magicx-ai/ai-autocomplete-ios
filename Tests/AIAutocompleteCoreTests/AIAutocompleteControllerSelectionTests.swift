import XCTest
@testable import AIAutocompleteCore

/// Coverage for `selectOption`, `setActivePill`, `removeLastParam`, the
/// 170 ms `inSelectionAnimation` window, the suggestion-removal timer,
/// and the every-answered-suggestion refetch rule. Lifecycle and the
/// `updateText` pipeline are exercised in their own test files; this one
/// stays focused on the selection-path state mutations.
@MainActor
final class AIAutocompleteControllerSelectionTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    /// One placeholder suggestion + one tappable suggestion. Used as the
    /// "single pill remaining" base case so the consumed suggestion is the
    /// last actionable one and `remainingActionable` goes to 0.
    private func makeSinglePillResponse() -> AutocompleteResponse {
        AutocompleteResponse(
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
    }

    /// The set a server conditioned on the first answer would plausibly
    /// return: the task pill is gone, only the audience one remains.
    private func makeAudienceOnlyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "audience", text: "[audience]", required: true, options: [
                        SuggestionOption(text: "vip users", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r2", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    /// Two tappable suggestions so consuming the first leaves
    /// `remainingActionable == 1` — exercises the deferred
    /// suggestion-removal timer path.
    private func makeMultiPillResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true)
                    ]),
                    Suggestion(parameter: "audience", text: "[audience]", required: true, options: [
                        SuggestionOption(text: "vip users", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func bootstrap(
        response: AutocompleteResponse,
        config: AIAutocompleteController.Configuration? = nil
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(
            configuration: config ?? makeConfig(),
            client: mock
        )
        controller.start()
        await drain()
        return (controller, mock)
    }

    // MARK: - The picked option's picture

    /// One pill whose first option carries a catalog picture.
    private func makePicturedOptionResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "product", text: "[product]", required: true, options: [
                        SuggestionOption(
                            text: "Air Max 90",
                            imageURL: "https://cdn.example/air_max_90.jpg",
                            isTappable: true),
                        SuggestionOption(text: "Pegasus 40", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    func testSelectOptionCarriesThePicturesURLOntoTheCompletedParam() async throws {
        let (controller, _) = await bootstrap(response: makePicturedOptionResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "product" })
        let pictured = try XCTUnwrap(active.options?.first)

        controller.selectOption(pictured, in: active)

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.imageURL, "https://cdn.example/air_max_90.jpg")
    }

    func testSelectOptionWithoutAPictureLeavesTheParamsPictureNil() async throws {
        let (controller, _) = await bootstrap(response: makePicturedOptionResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "product" })
        let plain = try XCTUnwrap(active.options?.last)

        controller.selectOption(plain, in: active)

        XCTAssertNil(try XCTUnwrap(controller.completedParams.first).imageURL)
    }

    // MARK: - selectOption text assembly

    func testSelectOptionFromEmptyTextSynthesizesPlaceholderPrefixWithCapitalization() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)

        // Empty input + "Create a" placeholder → "Create a Email " with
        // trailing space and the first character upper-cased.
        XCTAssertEqual(controller.text, "Create a Email ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        XCTAssertEqual(controller.completedParams.first?.parameter, "task")
        XCTAssertEqual(controller.completedParams.first?.suggestionPlaceholder, "[type]")
        XCTAssertEqual(controller.newParamID, controller.completedParams.first?.id)
        // Segments must locate the pill text in the (now capitalized) input.
        // The trailing space appended by `selectOption` becomes its own
        // `.text` segment after the pill so the caret can rest there.
        XCTAssertEqual(
            controller.segments,
            [
                .text("Create a "),
                .completed(value: "Email", param: controller.completedParams[0]),
                .text(" ")
            ]
        )
    }

    func testSelectOptionConvenienceResolvesActiveSuggestion() async throws {
        // The no-suggestion overload (used by the dropdown view) resolves the
        // active suggestion itself and produces the same result.
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option)

        XCTAssertEqual(controller.text, "Create a Email ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
    }

    func testSelectOptionFromPlaceholderPrefixDropsTypedPrefixAndCapitalizes() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        controller.updateText("Crea")
        XCTAssertEqual(controller.text, "Crea")  // placeholder prefix → no fetch fired

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        // The typed "Crea" is replaced by the full placeholder followed by
        // the option, capitalized — same behavior as starting from empty.
        XCTAssertEqual(controller.text, "Create a Email ")
    }

    func testConsecutiveSelectOptionsChainProperly() async throws {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())
        // The first selection now fetches, so script what comes back rather
        // than letting the mock's fallback re-serve the task pill.
        await mock.enqueue(.success(makeAudienceOnlyResponse()))

        let firstActive = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let firstOption = try XCTUnwrap(firstActive.options?.first)
        controller.selectOption(firstOption, in: firstActive)

        // The task pill leaves either way — dropped by the removal timer at
        // 170 ms, or sooner when the response above replaces the whole set.
        await waitUntil { !controller.suggestions.contains { $0.parameter == "task" } }

        // The audience pill is now the active one; answering it chains.
        let secondActive = try XCTUnwrap(controller.suggestions.first { $0.parameter == "audience" })
        let secondOption = try XCTUnwrap(secondActive.options?.first)
        controller.selectOption(secondOption, in: secondActive)

        XCTAssertEqual(controller.completedParams.map(\.text), ["Email", "vip users"])
    }

    // MARK: - selectOption flags + animation

    func testSelectOptionSetsInSelectionAnimationAndClearsAfterTimeout() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        XCTAssertTrue(controller.inSelectionAnimation)

        await waitUntil { !controller.inSelectionAnimation }
        XCTAssertFalse(controller.inSelectionAnimation)
    }

    /// Previously this asserted the opposite — a selection with cached pills
    /// remaining fired no request, so every pill after the first was answered
    /// against suggestions computed before the server knew any of the answers.
    func testSelectOptionSendsTheAnswerBackEvenWithACachedPillRemaining() async throws {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())
        let baseInvocations = await mock.invocationCount

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        await waitUntil { await mock.invocationCount == baseInvocations + 1 }
        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(
            afterInvocations,
            baseInvocations + 1,
            "every answered suggestion must reach the server, not just the last one"
        )

        // And it carries the answer, so the server can condition on it.
        // (`CompletedParam.text` is the optional wire field, hence `first?`.)
        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.last?.data.completedParams.count, 1)
        XCTAssertEqual(requests.last?.data.completedParams.first?.text, "Email")
    }

    func testSelectOptionDoesNotWaitForTheDebounceCharCountGate() async throws {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())
        let baseInvocations = await mock.invocationCount

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        // The request is undebounced: `isLoading` is already set before
        // control returns, with no timer armed and no raw-query length delta
        // to clear. Under the old rule this stayed false.
        XCTAssertTrue(controller.isLoading)
        await waitUntil { await mock.invocationCount > baseInvocations }
    }

    func testSelectOptionIssuesExactlyOneRequest() async throws {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())
        let baseInvocations = await mock.invocationCount

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        // The immediate request must not be joined by a second one from the
        // debounced scheduler. Wait past both tiers (100 ms / 300 ms).
        try? await Task.sleep(for: .milliseconds(400))
        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(
            afterInvocations,
            baseInvocations + 1,
            "`skipNextFetch` must keep the debounced scheduler from adding a second request"
        )
    }

    /// `fetchNow()` consumes `skipNextFetch` rather than leaving it armed —
    /// otherwise the flag would outlive the selection and swallow the fetch
    /// for the user's next keystroke.
    func testSelectionDoesNotLeaveSkipNextFetchArmedForTheNextKeystroke() async throws {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        XCTAssertFalse(
            controller.skipNextFetch,
            "the flag must be consumed by `fetchNow()`, not left armed past the selection"
        )
    }

    func testSelectOptionWithLastActionableTriggersAFollowUpFetch() async throws {
        let (controller, mock) = await bootstrap(response: makeSinglePillResponse())
        let baseInvocations = await mock.invocationCount

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        await waitUntil { await mock.invocationCount == baseInvocations + 1 }
        let afterInvocations = await mock.invocationCount
        XCTAssertEqual(afterInvocations, baseInvocations + 1)
    }

    /// The removal timer matches on `parameter`/`text`, so it must not run once a
    /// response has replaced the suggestion set — a fresh set may legitimately
    /// contain a suggestion equal to the one just consumed, and pruning it
    /// would delete a live server-supplied pill.
    func testSuggestionRemovalTimerLeavesAFreshResponseAlone() async throws {
        // The mock's fallback re-serves the same set, so the response to the
        // selection's own request re-offers the task pill the user just
        // answered — the case value-matching would wrongly prune.
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let generationBefore = controller.responseGeneration

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        // Let that response land, then wait out the 170 ms removal window.
        await waitUntil { controller.responseGeneration > generationBefore }
        try? await Task.sleep(for: .milliseconds(700))

        XCTAssertTrue(
            controller.suggestions.contains { $0.parameter == "task" },
            "the removal timer must not prune a suggestion the newest response supplied"
        )
    }

    func testSelectOptionFromUnrelatedSuggestionIsNoOp() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let stranger = Suggestion(parameter: "unknown", text: "[stranger]", required: true, options: [
            SuggestionOption(text: "x", isTappable: true)
        ])
        // swiftlint:disable:next force_unwrapping
        let option = stranger.options!.first!

        controller.selectOption(option, in: stranger)
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.text, "")
    }

    func testSelectOptionWithNoActiveSuggestionIsNoOp() async throws {
        // Bootstrap with an empty response so `activeSuggestion` is nil —
        // covers the first arm of the `selectOption` guard.
        let (controller, _) = await bootstrap(response: .empty)
        let stranger = Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(text: "Email", isTappable: true)
        ])
        // swiftlint:disable:next force_unwrapping
        let option = stranger.options!.first!

        controller.selectOption(option, in: stranger)
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.text, "")
        XCTAssertFalse(controller.inSelectionAnimation)
    }

    // MARK: - Suggestion removal timer

    /// The streak timer only gets to do the removal while no response has
    /// replaced the suggestion set — once one lands it has already swapped the
    /// whole set and the timer stands down (see the sibling test below). Fail
    /// the selection's own request so this pins the timer itself, rather than
    /// racing it against a response that would drop the pill for a different
    /// reason and let the test pass without exercising the timer at all.
    func testRemainingActionableSuggestionIsRemovedAfterAnimationWindow() async throws {
        let (controller, mock) = await bootstrap(response: makeMultiPillResponse())
        await mock.enqueue(.failure(.http(status: 503, message: "blip")))

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        // Immediately after select: the consumed suggestion still occupies
        // its slot so the streak animation plays on it.
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "task" })

        await waitUntil { !controller.suggestions.contains { $0.parameter == "task" } }
        XCTAssertFalse(
            controller.suggestions.contains { $0.parameter == "task" },
            "Consumed suggestion must be removed once the 170ms streak window closes"
        )
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "audience" })
    }

    func testLastActionableSuggestionStaysUntilNextResponseOverwrites() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))
        // No removal timer was scheduled because remaining == 0; the
        // consumed suggestion is left in place to serve as a loading
        // skeleton until the next response lands.
        XCTAssertTrue(controller.suggestions.contains { $0.parameter == "task" })
    }

    // MARK: - setActivePill

    func testSetActivePillReordersActionableSuggestionsAndKeepsPlaceholderUpFront() async throws {
        let (controller, _) = await bootstrap(response: AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "P", required: false, options: nil),
                    Suggestion(parameter: "a", text: "[a]", required: true, options: []),
                    Suggestion(parameter: "b", text: "[b]", required: true, options: []),
                    Suggestion(parameter: "c", text: "[c]", required: true, options: [])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        ))

        controller.setActivePill(1)  // moves the "b" actionable to the front
        XCTAssertEqual(
            controller.suggestions.map(\.parameter),
            ["placeholder", "b", "a", "c"]
        )
    }

    func testSetActivePillOnOutOfRangeIndexIsNoOp() async {
        let (controller, _) = await bootstrap(response: makeMultiPillResponse())
        let before = controller.suggestions
        controller.setActivePill(99)
        controller.setActivePill(-1)
        XCTAssertEqual(controller.suggestions, before)
    }

    // MARK: - removeLastParam

    func testRemoveLastParamDropsTheMostRecentlyCompletedPill() async throws {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        XCTAssertEqual(controller.completedParams.count, 1)

        controller.removeLastParam()
        XCTAssertEqual(controller.completedParams, [])
    }

    func testRemoveLastParamOnEmptyIsNoOp() async {
        let (controller, _) = await bootstrap(response: makeSinglePillResponse())
        controller.removeLastParam()
        XCTAssertEqual(controller.completedParams, [])
    }

    // MARK: - Answers that share text (ported from the React SDK)

    /// The server asks for a material next; the size "m" is already answered.
    private func makeMaterialResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "material", text: "[material]", required: true, options: [
                        SuggestionOption(text: "mesh", isTappable: true),
                        SuggestionOption(text: "wool", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-09-30T00:00:00Z")
        )
    }

    private func sizeParam() -> CompletedParamState {
        CompletedParamState(
            id: UUID(),
            placeholder: "",
            parameter: "size",
            text: "m",
            suggestionParameter: "size",
            suggestionPlaceholder: "[size]",
            options: [SuggestionOption(text: "m", isTappable: true)]
        )
    }

    func testSelectOptionNeverConsumesACompletedParamAsPrefixOverlap() async throws {
        // Regression: with a size "m" chip ending the text, picking the
        // material "mesh" treated the chip's "m" as the start of "mesh" and
        // deleted it — the "m" of "mesh" then located as the size chip.
        let (controller, _) = await bootstrap(response: makeMaterialResponse())
        let size = sizeParam()
        controller.text = "Hiking shoes m "
        controller.completedParams = [size]
        controller.filterBase = 15
        let active = try XCTUnwrap(controller.activeSuggestion)
        let mesh = try XCTUnwrap(active.options?.first)

        controller.selectOption(mesh, in: active)

        XCTAssertEqual(controller.text, "Hiking shoes m mesh ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["m", "mesh"])
        XCTAssertEqual(
            controller.segments,
            [
                .text("Hiking shoes "),
                .completed(value: "m", param: controller.completedParams[0]),
                .text(" "),
                .completed(value: "mesh", param: controller.completedParams[1]),
                .text(" ")
            ]
        )
    }

    func testSelectOptionStillOverlapsTypedTextAfterACompletedParam() async throws {
        let (controller, _) = await bootstrap(response: makeMaterialResponse())
        controller.text = "Shoes m in me"
        controller.completedParams = [sizeParam()]
        controller.filterBase = 13
        let active = try XCTUnwrap(controller.activeSuggestion)
        let mesh = try XCTUnwrap(active.options?.first)

        controller.selectOption(mesh, in: active)

        XCTAssertEqual(controller.text, "Shoes m in mesh ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["m", "mesh"])
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls `condition` on the main actor until it holds or `timeout` elapses.
    /// Replaces a fixed sleep past the 170 ms selection-animation window: on a
    /// contended CI runner the controller's timer task can wake later than the
    /// test's own sleep, so a fixed wait races it. The inverse ("expect NOT
    /// fired") assertions still use a fixed sleep because there's no signal
    /// to poll for.
    ///
    /// `condition` is `async` so callers can poll actor-isolated state (the
    /// mock's `invocationCount`); a plain synchronous closure still converts.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

extension AIAutocompleteControllerSelectionTests {
    func testMixedBlockSelectionSendsOptionParameterAndCatalogValue() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        let green = SuggestionOption(text: "Green", parameter: "color", value: "Forest Green", isTappable: true)
        controller.suggestions = [.init(parameter: "browse", text: "Browse", required: true, options: [green])]

        controller.selectOption(green)
        let completed = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(completed.parameter, "color")
        XCTAssertEqual(completed.suggestionParameter, "browse")
        XCTAssertEqual(completed.text, "Green")
        XCTAssertEqual(completed.value, "Forest Green")
        await waitUntil { await mock.invocationCount == 1 }
        let requests = await mock.receivedRequests
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(request.meta.schemaVersion, "1.0")
        XCTAssertEqual(request.data.rawQuery, "{{COLOR_1}} ")
        XCTAssertEqual(request.data.completedParams.first?.parameter, "color")
        XCTAssertEqual(request.data.completedParams.first?.text, "Forest Green")
    }

    func testReEditCanSelectAnotherParameterFromTheSameBlock() throws {
        let controller = AIAutocompleteController(
            configuration: makeConfig(), client: MockAutocompleteClient(default: .success(.empty))
        )
        let green = SuggestionOption(text: "Green", parameter: "color", isTappable: true)
        let shoes = SuggestionOption(text: "Shoes", parameter: "category", value: "Women > Shoes", isTappable: true)
        controller.suggestions = [.init(parameter: "browse", text: "Browse", required: true, options: [green, shoes])]
        controller.selectOption(green)
        let first = try XCTUnwrap(controller.completedParams.first)
        controller.startEditingParam(first.id)
        controller.selectOption(shoes)
        let replacement = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(replacement.parameter, "category")
        XCTAssertEqual(replacement.suggestionParameter, "browse")
        XCTAssertEqual(replacement.value, "Women > Shoes")
        XCTAssertEqual(QueryBuilder.build(text: controller.text, completedParams: controller.completedParams)
            .rawQuery, "{{CATEGORY_1}} ")
    }

    func testExactMatchPromotionUsesTheOptionsParameterAndValue() throws {
        let controller = AIAutocompleteController(
            configuration: makeConfig(), client: MockAutocompleteClient(default: .success(.empty))
        )
        controller.suggestions = [.init(parameter: "browse", text: "Browse", required: true, options: [
            .init(text: "Green", parameter: "color", value: "Forest Green", isTappable: true)
        ])]
        controller.updateText("green")
        let completed = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(completed.parameter, "color")
        XCTAssertEqual(completed.text, "green")
        XCTAssertEqual(completed.value, "Forest Green")
    }
}

extension AIAutocompleteControllerSelectionTests {
    func testMaskedSelectionWithholdsTheCanonicalValue() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))
        var config = makeConfig()
        config.maskCompletedText = true
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.suggestions = [.init(parameter: "browse", text: "Browse", required: true, options: [
            .init(text: "Shoes", parameter: "category", value: "Women > Shoes", isTappable: true)
        ])]
        controller.selectOption(try XCTUnwrap(controller.filteredOptions.first))
        await waitUntil { await mock.invocationCount == 1 }
        let requests = await mock.receivedRequests
        let completed = try XCTUnwrap(requests.last?.data.completedParams.first)
        XCTAssertEqual(completed.parameter, "category")
        XCTAssertNil(completed.text)
        XCTAssertEqual(controller.completedParams.first?.value, "Women > Shoes")
    }
}
