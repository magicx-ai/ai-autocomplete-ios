import Foundation

/// Production ``AutocompleteClient`` backed by `URLSession`. One instance
/// per controller; `URLSession` is the underlying connection pool.
public final class DefaultAutocompleteClient: AutocompleteClient {

    /// Default suggest endpoint. Overridden by ``APIConfig/endpoint``.
    public static let defaultEndpoint: URL = {
        // Compile-time string literal; covered by DefaultAutocompleteClientTests.
        // swiftlint:disable:next force_unwrapping
        URL(string: "https://api.ai-autocomplete.com/api/suggest")!
    }()

    private let apiConfig: APIConfig
    private let requestTimeout: TimeInterval
    private let session: URLSession
    private let tokenManager: TokenManager?

    /// - Parameters:
    ///   - apiConfig: auth + transport configuration.
    ///   - requestTimeout: per-request timeout, applied to `/suggest` and
    ///     telemetry POSTs alike. Defaults to 15 seconds.
    ///   - session: custom session for tests. `nil` uses `URLSession.shared`
    ///     unless `apiConfig.endpoint` is set, in which case a per-instance
    ///     `.ephemeral` session is created.
    public init(
        apiConfig: APIConfig,
        requestTimeout: TimeInterval = 15,
        session: URLSession? = nil
    ) {
        self.apiConfig = apiConfig
        self.requestTimeout = requestTimeout

        if let session {
            self.session = session
        } else if apiConfig.endpoint != nil {
            self.session = URLSession(configuration: .ephemeral)
        } else {
            self.session = .shared
        }

        if case .accessToken(let tokenConfig) = apiConfig {
            self.tokenManager = TokenManager(config: tokenConfig)
        } else {
            self.tokenManager = nil
        }
    }

    public func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        let endpoint = apiConfig.endpoint ?? Self.defaultEndpoint
        let encoder = Self.makeEncoder()
        let decoder = Self.makeDecoder()

        do {
            let body = try encoder.encode(request)
            switch apiConfig {
            case .apiKey(let config):
                let urlRequest = makeURLRequest(
                    url: endpoint,
                    body: body,
                    authorization: Self.apiKeyAuthHeader(config)
                )
                return try await performAndDecode(urlRequest, decoder: decoder)

            case .accessToken:
                return try await performWithAccessToken(
                    endpoint: endpoint,
                    body: body,
                    decoder: decoder
                )
            }
        } catch let error as AIAutocompleteError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw AIAutocompleteError.cancelled
        } catch is CancellationError {
            throw AIAutocompleteError.cancelled
        } catch let error as URLError {
            throw AIAutocompleteError.network(error)
        } catch let error as EncodingError {
            throw AIAutocompleteError.encoding(error)
        } catch let error as DecodingError {
            throw AIAutocompleteError.decoding(error)
        } catch {
            throw AIAutocompleteError.unknown(error)
        }
    }

    // MARK: - Telemetry

    public func sendTelemetry(_ event: TelemetryEvent) async {
        // `telemetryEndpoint`, else beside the suggest endpoint; none (nothing
        // is sent) for a suggest endpoint not ending in `/suggest`.
        guard let endpoint = Self.telemetryEndpoint(for: apiConfig) else { return }
        do {
            let body = try Self.makeEncoder().encode(event)
            let authorization = try await resolveAuthHeader()
            let urlRequest = makeURLRequest(
                url: endpoint,
                body: body,
                authorization: authorization
            )
            _ = try await session.data(for: urlRequest)
        } catch {
            // Fire-and-forget per tdb.md §5.3.1: telemetry must never
            // disrupt UI or reach `onError`.
        }
    }

    /// Same auth resolution `/suggest` uses, shared with telemetry POSTs.
    private func resolveAuthHeader() async throws -> String? {
        switch apiConfig {
        case .apiKey(let config):
            return Self.apiKeyAuthHeader(config)
        case .accessToken:
            guard let manager = tokenManager else { return nil }
            let token = try await manager.getToken()
            return "Bearer \(token)"
        }
    }

    /// Where telemetry events go: ``APIConfig/telemetryEndpoint`` as given,
    /// else beside the suggest endpoint (``deriveTelemetryEndpoint(from:)``).
    /// `nil` — telemetry is not sent — when the suggest endpoint does not end
    /// in `/suggest` and no telemetry endpoint is set. Mirrors
    /// `telemetryEndpoint` in the JS SDK's `utils/endpoints.ts`.
    static func telemetryEndpoint(for apiConfig: APIConfig) -> URL? {
        if let override = apiConfig.telemetryEndpoint { return override }
        return deriveTelemetryEndpoint(from: apiConfig.endpoint ?? defaultEndpoint)
    }

    /// Rewrites `/suggest` to `/telemetry/events` while preserving origin,
    /// path-prefix, query, and fragment. `nil` when the path doesn't end in
    /// `/suggest`: an unfamiliar endpoint shape has no telemetry sibling, and
    /// telemetry is never posted to the suggest endpoint itself.
    static func deriveTelemetryEndpoint(from suggest: URL) -> URL? {
        let raw = suggest.absoluteString
        let suffixStart = raw.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? raw.endIndex
        var path = String(raw[raw.startIndex..<suffixStart])
        let suffix = String(raw[suffixStart...])

        guard path.hasSuffix("/suggest") else { return nil }
        path.removeLast("/suggest".count)
        path.append("/telemetry/events")
        return URL(string: path + suffix)
    }

    // MARK: - Starting state

    /// A plain `GET` with no `Authorization`, `X-App-Identifier`, extra
    /// headers or cookies: the URL is per product, not per visitor, so every
    /// visitor can share one cached copy. Any failure resolves to `nil`
    /// (tdb.md §5.3.2).
    func startingState(productId: String, language: String?) async -> AutocompleteResponse? {
        let url: URL?
        if let base = apiConfig.startingStateEndpoint {
            url = StartingState.endpoint(base: base, productId: productId, language: language)
        } else {
            url = StartingState.endpoint(
                from: apiConfig.endpoint ?? Self.defaultEndpoint,
                productId: productId,
                language: language
            )
        }
        guard let url else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = requestTimeout
        // A shared session would otherwise attach the host's cookies.
        request.httpShouldHandleCookies = false
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return nil
            }
            return StartingState.decode(data, using: Self.makeDecoder())
        } catch {
            return nil
        }
    }

    // MARK: - Location search

    /// `POST {query, session_token, language}` with the `/suggest` headers and
    /// auth (one forced token refresh on a 401, as `/suggest` does). Any
    /// non-2xx status throws ``AIAutocompleteError/http(status:message:)``.
    func locationPlaces(
        endpoint: URL,
        query: String,
        sessionToken: String,
        language: String
    ) async throws -> [LocationPlace] {
        let payload = LocationSearchRequest(query: query, sessionToken: sessionToken, language: language)
        let body = try Self.makeEncoder().encode(payload)
        let authorization = try await resolveAuthHeader()
        var request = makeURLRequest(url: endpoint, body: body, authorization: authorization)
        var (data, response) = try await session.data(for: request)
        var http = try Self.httpResponse(response)
        if http.statusCode == 401, let manager = tokenManager {
            let refreshed = try await manager.getToken(forceRefresh: true)
            request.setValue("Bearer \(refreshed)", forHTTPHeaderField: "Authorization")
            (data, response) = try await session.data(for: request)
            http = try Self.httpResponse(response)
        }
        guard (200...299).contains(http.statusCode) else {
            throw AIAutocompleteError.http(status: http.statusCode, message: nil)
        }
        return LocationSearch.places(from: data)
    }

    // MARK: - Access-token mode

    /// Initial fetch using the cached/fresh token. Hands off to
    /// `retryAfterTokenRefresh` on a 401.
    private func performWithAccessToken(
        endpoint: URL,
        body: Data,
        decoder: JSONDecoder
    ) async throws -> AutocompleteResponse {
        guard let manager = tokenManager else {
            throw AIAutocompleteError.invalidConfiguration(
                "TokenManager missing for .accessToken APIConfig"
            )
        }

        let token = try await manager.getToken()
        let urlRequest = makeURLRequest(url: endpoint, body: body, authorization: "Bearer \(token)")

        let (data, response) = try await session.data(for: urlRequest)
        let http = try Self.httpResponse(response)

        guard http.statusCode != 401 else {
            return try await retryAfterTokenRefresh(
                urlRequest: urlRequest,
                manager: manager,
                decoder: decoder
            )
        }

        return try decodeOrThrow(data: data, response: http, decoder: decoder)
    }

    /// Force-refresh the token and replay once. A second 401 surfaces as
    /// ``AIAutocompleteError/unauthorized``.
    private func retryAfterTokenRefresh(
        urlRequest: URLRequest,
        manager: TokenManager,
        decoder: JSONDecoder
    ) async throws -> AutocompleteResponse {
        let refreshed = try await manager.getToken(forceRefresh: true)
        var retryRequest = urlRequest
        retryRequest.setValue("Bearer \(refreshed)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: retryRequest)
        let http = try Self.httpResponse(response)

        guard http.statusCode != 401 else {
            throw AIAutocompleteError.unauthorized
        }
        return try decodeOrThrow(data: data, response: http, decoder: decoder)
    }

    // MARK: - API-key mode

    private func performAndDecode(
        _ urlRequest: URLRequest,
        decoder: JSONDecoder
    ) async throws -> AutocompleteResponse {
        let (data, response) = try await session.data(for: urlRequest)
        let http = try Self.httpResponse(response)
        return try decodeOrThrow(data: data, response: http, decoder: decoder)
    }

    // MARK: - Shared helpers

    private func decodeOrThrow(
        data: Data,
        response: HTTPURLResponse,
        decoder: JSONDecoder
    ) throws -> AutocompleteResponse {
        guard (200...299).contains(response.statusCode) else {
            let message = String(data: data, encoding: .utf8)
            throw AIAutocompleteError.http(status: response.statusCode, message: message)
        }
        return try decoder.decode(AutocompleteResponse.self, from: data)
    }

    /// The request-body encoder. `internal` (not `private`) so
    /// `JSONValue.compactUTF8ByteCount` can measure a payload with the exact
    /// encoder that puts it on the wire — the two must never drift, or the
    /// byte count stops predicting the server's `additional_context` cap.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func makeURLRequest(url: URL, body: Data, authorization: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.timeoutInterval = requestTimeout

        // Envelope first, extraHeaders second (consumers can override
        // Content-Type / X-App-Identifier), Authorization last so it wins.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let appIdentifier = apiConfig.appIdentifier {
            request.setValue(appIdentifier, forHTTPHeaderField: "X-App-Identifier")
        }
        for (name, value) in apiConfig.extraHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private static func httpResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else {
            throw AIAutocompleteError.network(URLError(.badServerResponse))
        }
        return http
    }

    private static func apiKeyAuthHeader(_ config: APIKeyConfig) -> String {
        switch config.authScheme {
        case .bearer:
            return "Bearer \(config.apiKey)"
        case .basic:
            let encoded = Data(config.apiKey.utf8).base64EncodedString()
            return "Basic \(encoded)"
        }
    }
}
