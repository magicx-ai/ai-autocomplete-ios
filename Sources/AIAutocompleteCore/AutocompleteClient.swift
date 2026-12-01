import Foundation

/// Network I/O abstraction the controller depends on. Production wires up
/// ``DefaultAutocompleteClient``; tests inject mocks. Internal — there's no
/// public API to inject a client, so this is a test seam, not a consumer
/// extension point.
protocol AutocompleteClient: Sendable {
    /// Resolve a single suggest request. Implementations should map
    /// transport and HTTP failures into ``AIAutocompleteError``.
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse

    /// Fire-and-forget telemetry POST. Default is a no-op; only
    /// ``DefaultAutocompleteClient`` provides a real implementation.
    /// Must never throw.
    func sendTelemetry(_ event: TelemetryEvent) async

    /// Reads a product's starting state from its cacheable, credential-free
    /// URL. `nil` whenever it cannot be read (no such URL for the configured
    /// endpoint, a transport or HTTP failure, a body that is not a starting
    /// state) — the caller then asks `/suggest` instead. Must never throw.
    /// `language` is the shopper language the request would send as
    /// `meta.language`; its primary subtag selects the per-language copy.
    func startingState(productId: String, language: String?) async -> AutocompleteResponse?

    /// Asks the server's location search at `endpoint` for places matching
    /// `query`, with the same auth as `/suggest`. Throws
    /// ``AIAutocompleteError/http(status:message:)`` on an HTTP error — a 404
    /// means the server has no location search — and on transport failures.
    /// `sessionToken` is one per search-then-pick, grouping those searches
    /// with the pick that ends them.
    func locationPlaces(
        endpoint: URL,
        query: String,
        sessionToken: String,
        language: String
    ) async throws -> [LocationPlace]
}

extension AutocompleteClient {
    /// Default no-op. The real client overrides; mocks opt in when asserting.
    func sendTelemetry(_ event: TelemetryEvent) async {}

    /// Default: no starting state, so every request goes to `suggest(_:)`.
    func startingState(productId: String, language: String?) async -> AutocompleteResponse? { nil }

    /// Default: the server has no location search (a 404), so a location
    /// pill's field takes typed text only.
    func locationPlaces(
        endpoint: URL,
        query: String,
        sessionToken: String,
        language: String
    ) async throws -> [LocationPlace] {
        throw AIAutocompleteError.http(status: 404, message: nil)
    }
}
