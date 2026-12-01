import XCTest
@testable import AIAutocompleteCore

final class DefaultAutocompleteClientTests: XCTestCase {

    // swiftlint:disable:next force_unwrapping
    private static let customEndpoint = URL(string: "https://api.example.com/api/suggest")!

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

    // MARK: - Request envelope

    func testSendsPostToConfiguredEndpoint() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, Self.customEndpoint)
        XCTAssertEqual(request.httpMethod, "POST")
    }

    func testFallsBackToDefaultEndpointWhenNoneConfigured() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: nil, apiKey: "mk_test")
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, DefaultAutocompleteClient.defaultEndpoint)
    }

    func testEncodesBodyAsSnakeCaseJSON() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")
        _ = try await client.suggest(makeRequest(rawQuery: "Send a {{TASK_1}}"))

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )

        let data = try XCTUnwrap(json["data"] as? [String: Any])
        XCTAssertEqual(data["raw_query"] as? String, "Send a {{TASK_1}}")
        XCTAssertNotNil(data["completed_params"])

        let meta = try XCTUnwrap(json["meta"] as? [String: Any])
        XCTAssertEqual(meta["session_id"] as? String, "session-1")
        XCTAssertNotNil(meta["request_id"])
        XCTAssertNotNil(meta["request_at"])
        XCTAssertEqual(meta["schema_version"] as? String, "1.0")
        XCTAssertNotNil(meta["client_version"])
        XCTAssertNotNil(meta["language"])
    }

    // MARK: - Auth headers

    func testAPIKeyBearerAuthHeader() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_live_abc", scheme: .bearer)
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer mk_live_abc")
    }

    func testAPIKeyBasicAuthHeader() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "user:pass", scheme: .basic)
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(header, "Basic \(Data("user:pass".utf8).base64EncodedString())")
    }

    func testAppIdentifierAndExtraHeadersPropagate() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let config = APIKeyConfig(
            endpoint: Self.customEndpoint,
            apiKey: "mk_test",
            appIdentifier: "tenant-a",
            extraHeaders: ["X-Trace": "abc-123"]
        )
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App-Identifier"), "tenant-a")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Trace"), "abc-123")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    // MARK: - Request timeout

    func testDefaultRequestTimeoutIs15Seconds() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.timeoutInterval, 15)
    }

    func testCustomRequestTimeoutPropagatesToURLRequest() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let config = APIKeyConfig(endpoint: Self.customEndpoint, apiKey: "mk_test")
        let client = DefaultAutocompleteClient(
            apiConfig: .apiKey(config),
            requestTimeout: 42,
            session: session
        )
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.timeoutInterval, 42)
    }

    // MARK: - Response decoding

    func testDecodesSuccessfulResponse() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")
        let response = try await client.suggest(makeRequest())

        XCTAssertEqual(response.meta.requestId, "fixture-initial")
        XCTAssertEqual(response.data.suggestions.count, 2)
    }

    // MARK: - HTTP errors

    func testHTTPErrorMapsTo500WithBody() async {
        URLProtocolStub.responder = { _ in
            .success(URLProtocolStub.Response(
                statusCode: 500,
                body: Data("boom".utf8),
                headers: [:]
            ))
        }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .http(let status, let message) = error else {
                return XCTFail("wrong case: \(error)")
            }
            XCTAssertEqual(status, 500)
            XCTAssertEqual(message, "boom")
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    func test401InAPIKeyModeDoesNotRetry() async {
        var requestCount = 0
        URLProtocolStub.responder = { _ in
            requestCount += 1
            return .success(.status(401))
        }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .http(let status, _) = error else {
                return XCTFail("wrong case: \(error)")
            }
            XCTAssertEqual(status, 401)
        } catch {
            XCTFail("wrong error type: \(error)")
        }

        XCTAssertEqual(requestCount, 1)
    }

    // MARK: - Network + decoding errors

    func testURLErrorWrapsAsNetwork() async {
        URLProtocolStub.responder = { _ in .failure(URLError(.notConnectedToInternet)) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .network(let urlError) = error else {
                return XCTFail("wrong case: \(error)")
            }
            XCTAssertEqual(urlError.code, .notConnectedToInternet)
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    func testCancelledURLErrorMapsToCancelled() async {
        URLProtocolStub.responder = { _ in .failure(URLError(.cancelled)) }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch AIAutocompleteError.cancelled {
            // expected
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    func testInvalidJSONMapsToDecodingError() async {
        URLProtocolStub.responder = { _ in
            .success(URLProtocolStub.Response(
                statusCode: 200,
                body: Data("not-json".utf8),
                headers: ["Content-Type": "application/json"]
            ))
        }

        let client = makeAPIKeyClient(endpoint: Self.customEndpoint, apiKey: "mk_test")

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .decoding = error else {
                return XCTFail("wrong case: \(error)")
            }
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    // MARK: - Access token mode

    func testAccessTokenSendsBearerHeader() async throws {
        URLProtocolStub.responder = { _ in .success(initialResponseStub()) }

        let client = makeAccessTokenClient(initial: "tok_initial", provider: { .fresh("tok_unused") })
        _ = try await client.suggest(makeRequest())

        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer tok_initial")
    }

    func test401InAccessTokenModeForceRefreshesAndRetriesOnce() async throws {
        var requestCount = 0
        URLProtocolStub.responder = { request in
            requestCount += 1
            let auth = request.value(forHTTPHeaderField: "Authorization")
            return auth == "Bearer tok_stale"
                ? .success(.status(401))
                : .success(initialResponseStub())
        }

        let client = makeAccessTokenClient(initial: "tok_stale", provider: { .fresh("tok_fresh") })
        let response = try await client.suggest(makeRequest())

        XCTAssertEqual(response.meta.requestId, "fixture-initial")
        XCTAssertEqual(requestCount, 2)

        let authHeaders = URLProtocolStub.observedRequests.map {
            $0.value(forHTTPHeaderField: "Authorization")
        }
        XCTAssertEqual(authHeaders, ["Bearer tok_stale", "Bearer tok_fresh"])
    }

    func test401TwiceInAccessTokenModeThrowsUnauthorized() async {
        URLProtocolStub.responder = { _ in .success(.status(401)) }

        let client = makeAccessTokenClient(initial: "tok_bad", provider: { .fresh("tok_still_bad") })

        do {
            _ = try await client.suggest(makeRequest())
            XCTFail("expected throw")
        } catch AIAutocompleteError.unauthorized {
            // expected
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    // MARK: - Helpers

    private func makeAPIKeyClient(
        endpoint: URL?,
        apiKey: String,
        scheme: AuthScheme = .bearer
    ) -> DefaultAutocompleteClient {
        let config = APIKeyConfig(endpoint: endpoint, apiKey: apiKey, authScheme: scheme)
        return DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
    }

    private func makeAccessTokenClient(
        initial: String?,
        provider: @escaping @Sendable () async throws -> AccessToken
    ) -> DefaultAutocompleteClient {
        let config = AccessTokenConfig(
            endpoint: Self.customEndpoint,
            accessToken: initial,
            getAccessToken: provider
        )
        return DefaultAutocompleteClient(apiConfig: .accessToken(config), session: session)
    }
}

// MARK: - Shared fixture builders

private func makeRequest(rawQuery: String = "") -> AutocompleteRequest {
    AutocompleteRequest(
        data: AutocompleteRequest.Body(rawQuery: rawQuery, completedParams: []),
        meta: AutocompleteRequest.Meta(
            requestId: "req-1",
            sessionId: "session-1",
            requestAt: "2026-05-28T00:00:00Z",
            language: "en-US",
            clientVersion: "0.0.1"
        )
    )
}

/// Returns the same JSON body the `initial-response.json` fixture wraps. Kept
/// inline so tests don't depend on the fixture loader to verify decoding.
private func initialResponseStub() -> URLProtocolStub.Response {
    let json = #"""
    {
        "data": {
            "raw_query": "",
            "input": [],
            "suggestions": [
                {"parameter": "placeholder", "text": "Create a", "required": true, "options": []},
                {"parameter": "task", "text": "[type]", "required": true, "options": [
                    {"parameter": "task", "text": "email", "is_tappable": true}
                ]}
            ],
            "is_ready": true
        },
        "meta": {"request_id": "fixture-initial", "request_at": "2026-05-28T12:00:00Z", "schema_version": "1.0"}
    }
    """#
    return .json(json)
}

private extension AccessToken {
    static func fresh(_ value: String) -> AccessToken {
        let oneHourMs = (Date().timeIntervalSince1970 + 3600) * 1000
        return AccessToken(accessToken: value, expiresAt: oneHourMs)
    }
}
