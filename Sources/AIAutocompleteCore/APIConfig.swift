import Foundation

/// Authentication scheme for ``APIKeyConfig``.
public enum AuthScheme: String, Sendable {
    /// Sends `Authorization: Bearer <apiKey>`. Default.
    case bearer
    /// Sends `Authorization: Basic <base64(apiKey)>`.
    case basic
}

/// An access token retrieved from ``AccessTokenConfig/getAccessToken``.
public struct AccessToken: Sendable, Equatable {
    /// The token value sent as `Authorization: Bearer <accessToken>`.
    public let accessToken: String

    /// Expiry as a UNIX timestamp in **milliseconds**. `nil` disables
    /// proactive refresh (token treated as non-expiring, re-fetched only
    /// on a 401 retry).
    ///
    /// Typed `Double`, not `TimeInterval`, because `TimeInterval` carries
    /// a seconds-based convention and the wire format is ms. Compare
    /// against `Date().timeIntervalSince1970 * 1000`.
    public let expiresAt: Double?

    public init(accessToken: String, expiresAt: Double? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
    }
}

/// Static API-key authentication.
public struct APIKeyConfig: Sendable {
    /// Suggest endpoint override. `nil` uses the default
    /// `https://api.ai-autocomplete.com/api/suggest`.
    public let endpoint: URL?

    /// Location search endpoint override. `nil` uses the suggest endpoint's
    /// sibling `…/locations/autocomplete` (`/api/suggest` →
    /// `/api/locations/autocomplete`). Set it when ``endpoint`` points at a
    /// proxy with its own path.
    public let locationEndpoint: URL?

    /// The API key. Inject from a secrets store, don't commit.
    public let apiKey: String

    /// `bearer` (default) or `basic`.
    public let authScheme: AuthScheme

    /// Identifier sent as the `X-App-Identifier` header on every request.
    public let appIdentifier: String?

    /// Extra request headers merged into every call. `Authorization` is
    /// overwritten by the SDK.
    public let extraHeaders: [String: String]

    public init(
        endpoint: URL? = nil,
        locationEndpoint: URL? = nil,
        apiKey: String,
        authScheme: AuthScheme = .bearer,
        appIdentifier: String? = nil,
        extraHeaders: [String: String] = [:]
    ) {
        self.endpoint = endpoint
        self.locationEndpoint = locationEndpoint
        self.apiKey = apiKey
        self.authScheme = authScheme
        self.appIdentifier = appIdentifier
        self.extraHeaders = extraHeaders
    }
}

/// Access-token authentication. The SDK calls ``getAccessToken`` on cold
/// start, 30 s before expiry, and on 401.
public struct AccessTokenConfig: Sendable {
    /// Suggest endpoint override. `nil` uses the default
    /// `https://api.ai-autocomplete.com/api/suggest`.
    public let endpoint: URL?

    /// Location search endpoint override. `nil` uses the suggest endpoint's
    /// sibling `…/locations/autocomplete` (`/api/suggest` →
    /// `/api/locations/autocomplete`). Set it when ``endpoint`` points at a
    /// proxy with its own path.
    public let locationEndpoint: URL?

    /// Identifier echoed in `X-App-Identifier`.
    public let appIdentifier: String?

    /// Extra request headers merged into every call. `Authorization` is
    /// overwritten by the SDK.
    public let extraHeaders: [String: String]

    /// Pre-seeded token used until expiry / 401. Skips the cold-start
    /// fetch when the caller already has a fresh token.
    public let accessToken: String?

    /// Async token producer. Concurrent calls are coalesced by
    /// ``TokenManager``.
    public let getAccessToken: @Sendable () async throws -> AccessToken

    public init(
        endpoint: URL? = nil,
        locationEndpoint: URL? = nil,
        appIdentifier: String? = nil,
        extraHeaders: [String: String] = [:],
        accessToken: String? = nil,
        getAccessToken: @escaping @Sendable () async throws -> AccessToken
    ) {
        self.endpoint = endpoint
        self.locationEndpoint = locationEndpoint
        self.appIdentifier = appIdentifier
        self.extraHeaders = extraHeaders
        self.accessToken = accessToken
        self.getAccessToken = getAccessToken
    }
}

/// Supported auth modes. Modeled as an enum so the compiler enforces
/// handling both cases.
public enum APIConfig: Sendable {
    case apiKey(APIKeyConfig)
    case accessToken(AccessTokenConfig)

    /// Endpoint override shared across both modes.
    public var endpoint: URL? {
        switch self {
        case .apiKey(let config): return config.endpoint
        case .accessToken(let config): return config.endpoint
        }
    }

    /// Location search endpoint override shared across both modes.
    public var locationEndpoint: URL? {
        switch self {
        case .apiKey(let config): return config.locationEndpoint
        case .accessToken(let config): return config.locationEndpoint
        }
    }

    public var appIdentifier: String? {
        switch self {
        case .apiKey(let config): return config.appIdentifier
        case .accessToken(let config): return config.appIdentifier
        }
    }

    public var extraHeaders: [String: String] {
        switch self {
        case .apiKey(let config): return config.extraHeaders
        case .accessToken(let config): return config.extraHeaders
        }
    }
}
