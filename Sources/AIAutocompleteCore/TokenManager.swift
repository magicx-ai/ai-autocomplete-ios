import Foundation

/// Caches access tokens for ``AccessTokenConfig`` and coalesces concurrent
/// refreshes onto a single in-flight `Task`.
///
/// Refresh fires 30 seconds before the stated expiry to absorb clock drift.
public actor TokenManager {

    /// Refresh window before stated expiry, in milliseconds.
    private static let refreshSkewMs: Double = 30_000

    private let config: AccessTokenConfig
    private var current: String?
    private var expiresAtMs: Double?
    private var inFlightRefresh: Task<AccessToken, Error>?

    public init(config: AccessTokenConfig) {
        self.config = config
        self.current = config.accessToken
    }

    /// Returns a valid token, refreshing when necessary.
    ///
    /// - Parameter forceRefresh: bypasses the cache and any in-flight
    ///   refresh. Used by the 401 retry path.
    public func getToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let cached = current, !isExpired() {
            return cached
        }
        if !forceRefresh, let inFlight = inFlightRefresh {
            return try await inFlight.value.accessToken
        }

        let task = Task { [config] in
            try await Self.fetch(using: config)
        }
        inFlightRefresh = task

        // Only the task still in the `inFlightRefresh` slot publishes
        // results — guards against a stale refresh overwriting fresher state.
        do {
            let token = try await task.value
            if inFlightRefresh == task {
                current = token.accessToken
                expiresAtMs = token.expiresAt
                inFlightRefresh = nil
            }
            return token.accessToken
        } catch {
            if inFlightRefresh == task {
                inFlightRefresh = nil
            }
            throw error
        }
    }

    /// `true` when the cached token expires within the refresh skew. `false`
    /// when no expiry is set — token is treated as non-expiring.
    private func isExpired() -> Bool {
        guard let exp = expiresAtMs else { return false }
        let nowMs = Date().timeIntervalSince1970 * 1000
        return nowMs >= exp - Self.refreshSkewMs
    }

    /// Calls the provider and maps any thrown error into
    /// ``AIAutocompleteError/tokenProvider(_:)``.
    private static func fetch(using config: AccessTokenConfig) async throws -> AccessToken {
        do {
            return try await config.getAccessToken()
        } catch {
            throw AIAutocompleteError.tokenProvider(error)
        }
    }
}
