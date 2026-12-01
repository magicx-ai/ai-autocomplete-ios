import XCTest
@testable import AIAutocompleteCore

/// Behavioral wiring for the interaction-config fields that actually change
/// Core output: `maskCompletedText` (server-request masking),
/// `additionalContext` (the `additional_context` request field),
/// `language` (`meta.language`), `currency` (`meta.currency` / `currency_rate` / `country`),
/// `showNonTappableOptions` (`filteredOptions` filtering) and
/// `telemetrySource` (the `meta.source` request field).
@MainActor
final class AIAutocompleteControllerConfigTests: XCTestCase {

    private func makeConfig(
        maskCompletedText: Bool = false,
        additionalContext: JSONValue? = nil,
        language: String? = nil,
        currency: CurrencyOptions? = nil,
        showNonTappableOptions: Bool = true,
        telemetrySource: TelemetryEvent.Source = .headlessSDK
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            maskCompletedText: maskCompletedText,
            additionalContext: additionalContext,
            language: language,
            currency: currency,
            showNonTappableOptions: showNonTappableOptions,
            telemetrySource: telemetrySource
        )
    }

    /// One placeholder + one tappable suggestion — selecting the only
    /// actionable pill drives `remainingActionable` to 0 so the follow-up
    /// fetch fires (and carries the new completed param).
    private func makeSinglePillResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    private func bootstrap(
        response: AutocompleteResponse,
        config: AIAutocompleteController.Configuration
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await drain()
        return (controller, mock)
    }

    // MARK: - maskCompletedText

    func testMaskCompletedTextWithholdsTextFromRequest() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(maskCompletedText: true)
        )
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        // Wait for the follow-up fetch (request #2, carrying the completed
        // param) to land. Poll instead of a fixed sleep so a slow CI runner
        // that wakes the debounce late doesn't fail intermittently.
        await waitForRequests(2, on: mock)

        let masked = try await lastRequestWithParam(mock, parameter: "task")
        XCTAssertNil(masked.text, "text must be omitted when maskCompletedText is on")
        XCTAssertEqual(masked.placeholder, "{{TASK_1}}", "placeholder token + parameter still sent")
        XCTAssertEqual(masked.parameter, "task")
    }

    func testCompletedTextSentByDefault() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(maskCompletedText: false)
        )
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)
        await waitForRequests(2, on: mock)

        let sent = try await lastRequestWithParam(mock, parameter: "task")
        XCTAssertEqual(sent.text, "Email")
    }

    // MARK: - additionalContext

    func testAdditionalContextSeededFromConfigurationRidesEveryRequest() async throws {
        let profile: JSONValue = .object(["user": .object(["occupation": .string("dentist")])])
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(additionalContext: profile)
        )
        XCTAssertEqual(controller.additionalContext, profile, "controller property is seeded from the config")

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(2, on: mock)

        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.data.additionalContext), [profile, profile])
    }

    // MARK: - client_option_parameters

    func testRequestNamesTheParametersOptionOverridesSupply() async throws {
        var config = makeConfig()
        config.optionOverrides = [
            "Which video": { _, _ in [] },
            "Which audio": { _, _ in [] }
        ]
        let (_, mock) = await bootstrap(response: makeSinglePillResponse(), config: config)

        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.data.clientOptionParameters, ["Which audio", "Which video"])
    }

    func testRequestSendsNoClientOptionParametersWithoutOverrides() async throws {
        let (_, mock) = await bootstrap(response: makeSinglePillResponse(), config: makeConfig())

        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.data.clientOptionParameters, [])
    }

    func testAdditionalContextOmittedByDefault() async throws {
        let (_, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig()
        )
        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertNil(first.data.additionalContext)
    }

    func testMutatingAdditionalContextChangesOnlySubsequentRequestsAndDoesNotFetch() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig()
        )
        let countBefore = await mock.invocationCount

        let turnState: JSONValue = .object(["app": .object(["components": .array([.string("timer")])])])
        controller.additionalContext = turnState
        await drain()
        let countAfter = await mock.invocationCount
        XCTAssertEqual(countAfter, countBefore, "assigning context must not fire a request of its own")

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(countBefore + 1, on: mock)

        let requests = await mock.receivedRequests
        XCTAssertNil(requests[0].data.additionalContext, "the request before the assignment is unaffected")
        XCTAssertEqual(requests.last?.data.additionalContext, turnState)
    }

    func testAdditionalContextSurvivesReset() async {
        let profile: JSONValue = .object(["tier": .string("gold")])
        let (controller, _) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(additionalContext: profile)
        )
        controller.reset()
        XCTAssertEqual(controller.additionalContext, profile, "consumer-owned input is not session state")
    }

    // MARK: - language

    func testLanguageSeededFromConfigurationRidesEveryRequest() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(language: "es")
        )
        XCTAssertEqual(controller.language, "es", "controller property is seeded from the config")

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(2, on: mock)

        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.map(\.meta.language), ["es", "es"])
    }

    func testLanguageFallsBackToDeviceLocaleByDefault() async throws {
        let (_, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig()
        )
        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.meta.language, Locale.current.identifier(.bcp47))
    }

    func testMutatingLanguageChangesOnlySubsequentRequestsAndDoesNotFetch() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(language: "en-US")
        )
        let countBefore = await mock.invocationCount

        controller.language = "fr"
        await drain()
        let countAfter = await mock.invocationCount
        XCTAssertEqual(countAfter, countBefore, "assigning the language must not fire a request of its own")

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(countBefore + 1, on: mock)

        let requests = await mock.receivedRequests
        XCTAssertEqual(requests[0].meta.language, "en-US", "the request before the assignment is unaffected")
        XCTAssertEqual(requests.last?.meta.language, "fr")
    }

    func testLanguageSurvivesReset() async {
        let (controller, _) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(language: "es")
        )
        controller.reset()
        XCTAssertEqual(controller.language, "es", "consumer-owned input is not session state")
    }

    // MARK: - currency

    func testCurrencySeededFromConfigurationRidesTheRequestMeta() async throws {
        let cad = CurrencyOptions(code: "CAD", rate: 1.35, country: "CA")
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(currency: cad)
        )
        XCTAssertEqual(controller.currency, cad, "controller property is seeded from the config")
        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.meta.currency, "CAD")
        XCTAssertEqual(first.meta.currencyRate, 1.35)
        XCTAssertEqual(first.meta.country, "CA")
    }

    func testUpdatingAndRemovingCurrencyAppliesToTheNextRequestWithoutFetching() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(currency: CurrencyOptions(code: "USD", rate: 1, country: "US"))
        )
        let countBefore = await mock.invocationCount

        controller.currency = CurrencyOptions(code: "CAD", rate: 1.35, country: "CA")
        await drain()
        let countAfter = await mock.invocationCount
        XCTAssertEqual(countAfter, countBefore, "assigning the currency must not fire a request of its own")

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(countBefore + 1, on: mock)
        var requests = await mock.receivedRequests
        XCTAssertEqual(requests[0].meta.currency, "USD", "the request before the assignment is unaffected")
        XCTAssertEqual(requests.last?.meta.currency, "CAD")
        XCTAssertEqual(requests.last?.meta.currencyRate, 1.35)

        controller.currency = nil
        controller.reset()
        controller.start()
        await waitForRequests(countBefore + 2, on: mock)
        requests = await mock.receivedRequests
        XCTAssertNil(requests.last?.meta.currency)
        XCTAssertNil(requests.last?.meta.currencyRate)
        XCTAssertNil(requests.last?.meta.country)
    }

    func testCurrencySurvivesReset() async {
        let cad = CurrencyOptions(code: "CAD", rate: 1.35)
        let (controller, _) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(currency: cad)
        )
        controller.reset()
        XCTAssertEqual(controller.currency, cad, "consumer-owned input is not session state")
    }

    // MARK: - showNonTappableOptions

    func testNonTappableOptionsStrippedWhenDisabled() async {
        let response = makeMixedTappabilityResponse()
        let (controller, _) = await bootstrap(
            response: response,
            config: makeConfig(showNonTappableOptions: false)
        )
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Email", "Slack"])
    }

    func testNonTappableOptionsKeptByDefault() async {
        let response = makeMixedTappabilityResponse()
        let (controller, _) = await bootstrap(
            response: response,
            config: makeConfig(showNonTappableOptions: true)
        )
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Channels", "Email", "Slack"])
    }

    // MARK: - telemetrySource

    func testRequestsCarryTheHeadlessSurfaceTagByDefault() async throws {
        let (_, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig()
        )
        let requests = await mock.receivedRequests
        let first = try XCTUnwrap(requests.first)
        XCTAssertEqual(first.meta.source, .headlessSDK)
    }

    func testConfiguredSurfaceTagRidesEveryRequest() async throws {
        let (controller, mock) = await bootstrap(
            response: makeSinglePillResponse(),
            config: makeConfig(telemetrySource: .fullSDK)
        )

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        await waitForRequests(2, on: mock)

        let requests = await mock.receivedRequests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.map(\.meta.source), [.fullSDK, .fullSDK])
    }

    // MARK: - Helpers

    private func makeMixedTappabilityResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Channels", isTappable: false),
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    /// The completed param of `parameter` from the most recent request that carried
    /// one — skips the initial empty start() request.
    private func lastRequestWithParam(
        _ mock: MockAutocompleteClient,
        parameter: String
    ) async throws -> CompletedParam {
        let requests = await mock.receivedRequests
        let param = requests
            .reversed()
            .compactMap { $0.data.completedParams.first { $0.parameter == parameter } }
            .first
        return try XCTUnwrap(param, "no request carried a '\(parameter)' completed param")
    }

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls until the mock has received `count` requests or `timeout` elapses.
    /// Load-tolerant replacement for a fixed sleep after the debounced
    /// follow-up fetch: returns the instant the request lands, and survives a
    /// contended CI runner that wakes the debounce hundreds of ms late.
    private func waitForRequests(
        _ count: Int,
        on mock: MockAutocompleteClient,
        timeout: Duration = .seconds(2)
    ) async {
        let deadline = ContinuousClock.now + timeout
        while await mock.invocationCount < count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }
}
