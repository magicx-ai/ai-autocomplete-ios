import XCTest
@testable import AIAutocompleteCore

/// Coverage for `DefaultAutocompleteClient.sendTelemetry(_:)` and its URL
/// derivation helper. Telemetry is fire-and-forget so the headline contract
/// — "never throw, never surface failures to the caller" — is checked
/// alongside the wire-format and auth-resolution behavior shared with
/// `/suggest`.
final class DefaultAutocompleteClientTelemetryTests: XCTestCase {

    // swiftlint:disable:next force_unwrapping
    private static let customSuggestEndpoint = URL(string: "https://api.example.com/api/suggest")!
    // swiftlint:disable:next force_unwrapping
    private static let expectedTelemetryURL = URL(string: "https://api.example.com/api/telemetry/events")!

    private var session: URLSession!

    override func setUp() {
        super.setUp()
        URLProtocolStub.reset()
        session = URLProtocolStub.makeEphemeralSession()
    }

    override func tearDown() {
        URLProtocolStub.reset()
        session = nil
        super.tearDown()
    }

    // MARK: - deriveTelemetryEndpoint (pure)

    func testDeriveStandardSuggestURL() {
        XCTAssertEqual(
            DefaultAutocompleteClient.deriveTelemetryEndpoint(from: Self.customSuggestEndpoint),
            Self.expectedTelemetryURL
        )
    }

    func testDerivePreservesCustomPathPrefix() {
        let input = URL(string: "https://x.com/ac/api/suggest")
        let expected = URL(string: "https://x.com/ac/api/telemetry/events")
        XCTAssertEqual(
            DefaultAutocompleteClient.deriveTelemetryEndpoint(from: XCTUnwrap_url(input)),
            XCTUnwrap_url(expected)
        )
    }

    func testDerivePreservesQueryString() {
        let input = URL(string: "https://x.com/api/suggest?v=1&t=abc")
        let expected = URL(string: "https://x.com/api/telemetry/events?v=1&t=abc")
        XCTAssertEqual(
            DefaultAutocompleteClient.deriveTelemetryEndpoint(from: XCTUnwrap_url(input)),
            XCTUnwrap_url(expected)
        )
    }

    func testDerivePreservesFragment() {
        let input = URL(string: "https://x.com/api/suggest#section")
        let expected = URL(string: "https://x.com/api/telemetry/events#section")
        XCTAssertEqual(
            DefaultAutocompleteClient.deriveTelemetryEndpoint(from: XCTUnwrap_url(input)),
            XCTUnwrap_url(expected)
        )
    }

    func testDeriveIsNilForAnUnknownPathShape() {
        // An endpoint that isn't `/suggest`-suffixed has no telemetry sibling:
        // we neither guess one nor post telemetry to the suggest endpoint
        // itself (JS SDK `utils/endpoints.ts`).
        let input = URL(string: "https://x.com/api/v2/completions")
        XCTAssertNil(DefaultAutocompleteClient.deriveTelemetryEndpoint(from: XCTUnwrap_url(input)))
    }

    func testTelemetryEndpointDefaultsBesideTheHostedSuggestEndpoint() {
        let config = APIConfig.apiKey(APIKeyConfig(apiKey: "mk_test"))
        XCTAssertEqual(
            DefaultAutocompleteClient.telemetryEndpoint(for: config),
            URL(string: "https://api.ai-autocomplete.com/api/telemetry/events")
        )
    }

    func testTelemetryEndpointOverrideWinsOverTheDerivedSibling() {
        let override = URL(string: "https://proxy.example.com/events")
        let config = APIConfig.apiKey(
            APIKeyConfig(endpoint: Self.customSuggestEndpoint, telemetryEndpoint: override, apiKey: "mk_test")
        )
        XCTAssertEqual(DefaultAutocompleteClient.telemetryEndpoint(for: config), override)
    }

    // MARK: - End-to-end via stubbed URLSession

    func testSendTelemetrySendsNothingForAnEndpointNotEndingInSuggest() async {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let config = APIKeyConfig(endpoint: URL(string: "https://x.com/api/v2/completions"), apiKey: "mk_test")
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
        await client.sendTelemetry(sampleEvent())
        XCTAssertTrue(URLProtocolStub.observedRequests.isEmpty)
    }

    func testSendTelemetryPOSTsToTheConfiguredTelemetryEndpoint() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let override = try XCTUnwrap(URL(string: "https://proxy.example.com/events?k=1"))
        let config = AccessTokenConfig(
            endpoint: URL(string: "https://proxy.example.com/complete"),
            telemetryEndpoint: override,
            accessToken: "seed-token",
            getAccessToken: { AccessToken(accessToken: "fresh", expiresAt: nil) }
        )
        let client = DefaultAutocompleteClient(apiConfig: .accessToken(config), session: session)
        await client.sendTelemetry(sampleEvent())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, override)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer seed-token")
    }

    func testSendTelemetryPOSTsToDerivedEndpoint() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let client = makeAPIKeyClient()
        await client.sendTelemetry(sampleEvent())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, Self.expectedTelemetryURL)
        XCTAssertEqual(request.httpMethod, "POST")
    }

    func testSendTelemetryEncodesPayloadAsSnakeCaseJSONWithISO8601Date() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let client = makeAPIKeyClient()
        let fixedDate = Date(timeIntervalSince1970: 1_748_995_200) // 2025-06-04T00:00:00Z
        let event = TelemetryEvent(
            source: .fullSDK,
            sessionId: "session-1",
            type: .option,
            at: fixedDate,
            queryData: .object([
                "option_text": .string("Email"),
                "suggestion_type": .string("task")
            ])
        )
        await client.sendTelemetry(event)

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])

        XCTAssertEqual(json["source"] as? String, "full-sdk")
        XCTAssertEqual(json["session_id"] as? String, "session-1")
        XCTAssertEqual(json["type"] as? String, "option")
        XCTAssertEqual(json["at"] as? String, "2025-06-04T00:00:00Z")

        let queryData = try XCTUnwrap(json["query_data"] as? [String: Any])
        XCTAssertEqual(queryData["option_text"] as? String, "Email")
        XCTAssertEqual(queryData["suggestion_type"] as? String, "task")
        XCTAssertNil(json["language"], "an event without a language omits the key")
    }

    func testSendTelemetryEncodesLanguage() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let client = makeAPIKeyClient()
        let event = TelemetryEvent(source: .fullSDK, sessionId: "session-1", type: .option, language: "es")
        await client.sendTelemetry(event)

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["language"] as? String, "es")
    }

    func testSendTelemetryAttachesAPIKeyBearerAuthHeader() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let client = makeAPIKeyClient(apiKey: "mk_live_xyz")
        await client.sendTelemetry(sampleEvent())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer mk_live_xyz")
    }

    func testSendTelemetryAttachesXAppIdentifier() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let config = APIKeyConfig(
            endpoint: Self.customSuggestEndpoint,
            apiKey: "mk_test",
            appIdentifier: "ios-host"
        )
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
        await client.sendTelemetry(sampleEvent())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App-Identifier"), "ios-host")
    }

    func testSendTelemetryUsesAccessTokenWhenInAccessTokenMode() async throws {
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let config = AccessTokenConfig(
            endpoint: Self.customSuggestEndpoint,
            accessToken: "seed-token",
            getAccessToken: { AccessToken(accessToken: "fresh", expiresAt: nil) }
        )
        let client = DefaultAutocompleteClient(apiConfig: .accessToken(config), session: session)
        await client.sendTelemetry(sampleEvent())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        // Seeded token is reused — no refresh needed for telemetry.
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer seed-token")
    }

    // MARK: - Failure suppression (the headline contract)

    func testSendTelemetrySwallowsServerErrors() async {
        URLProtocolStub.responder = { _ in .success(.status(500)) }
        let client = makeAPIKeyClient()
        // The fact that this `await` returns at all — without `try` — is the
        // assertion; `sendTelemetry` is declared non-throwing.
        await client.sendTelemetry(sampleEvent())
    }

    func testSendTelemetrySwallowsNetworkFailures() async {
        URLProtocolStub.responder = { _ in .failure(URLError(.notConnectedToInternet)) }
        let client = makeAPIKeyClient()
        await client.sendTelemetry(sampleEvent())
    }

    func testSendTelemetrySwallowsTokenProviderFailures() async {
        struct ProviderError: Error {}
        URLProtocolStub.responder = { _ in .success(.status(202)) }
        let config = AccessTokenConfig(
            endpoint: Self.customSuggestEndpoint,
            accessToken: nil,
            getAccessToken: { throw ProviderError() }
        )
        let client = DefaultAutocompleteClient(apiConfig: .accessToken(config), session: session)
        await client.sendTelemetry(sampleEvent())
        // No network call should have been issued — token resolution failed first.
        XCTAssertTrue(URLProtocolStub.observedRequests.isEmpty)
    }

    // MARK: - Helpers

    private func makeAPIKeyClient(apiKey: String = "mk_test") -> DefaultAutocompleteClient {
        let config = APIKeyConfig(endpoint: Self.customSuggestEndpoint, apiKey: apiKey)
        return DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
    }

    private func sampleEvent() -> TelemetryEvent {
        TelemetryEvent(
            source: .fullSDK,
            sessionId: "session-1",
            type: .pill,
            at: Date(timeIntervalSince1970: 0)
        )
    }

    /// `XCTUnwrap` is throwing and noisy inline; this tiny helper keeps the
    /// derive-helper tests one expression per case.
    private func XCTUnwrap_url(_ url: URL?, file: StaticString = #filePath, line: UInt = #line) -> URL {
        guard let url else {
            XCTFail("URL was nil", file: file, line: line)
            // swiftlint:disable:next force_unwrapping
            return URL(string: "https://fallback.invalid")!
        }
        return url
    }
}
