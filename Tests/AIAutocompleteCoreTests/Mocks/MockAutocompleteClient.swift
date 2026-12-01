import Foundation
@testable import AIAutocompleteCore

/// Scriptable ``AutocompleteClient`` for tests. Conforms as an actor so test
/// setup (`enqueue(_:)`) and the controller-driven `suggest(_:)` call into a
/// single isolation domain — no need for locks or `@unchecked Sendable`.
///
/// Usage:
///
/// ```swift
/// let mock = MockAutocompleteClient(default: .success(.empty))
/// await mock.enqueue(.success(fixtureResponse))
/// let received = try await mock.suggest(request)   // returns the queued one
/// let again    = try await mock.suggest(request)   // returns the default
/// let log      = await mock.receivedRequests       // both requests captured
/// ```
actor MockAutocompleteClient: AutocompleteClient {

    /// One scripted outcome of a `suggest(_:)` call.
    enum Outcome: Sendable {
        case success(AutocompleteResponse)
        case failure(AIAutocompleteError)
    }

    private var queue: [Outcome] = []
    private let fallback: Outcome

    /// Every request that reached the mock, in call order. Use to assert on
    /// request envelope fields (sessionId, headers downstream, etc.).
    private(set) var receivedRequests: [AutocompleteRequest] = []

    /// Number of times `suggest(_:)` was invoked.
    private(set) var invocationCount: Int = 0

    /// Product ids `startingState(productId:language:)` was asked for, in call
    /// order.
    private(set) var startingStateRequests: [String] = []

    /// Languages `startingState(productId:language:)` was asked in, in call
    /// order — parallel to `startingStateRequests`.
    private(set) var startingStateLanguages: [String?] = []

    /// What `startingState(productId:language:)` answers. `nil` (the default) means it
    /// could not be read, so the controller falls back to `suggest(_:)`.
    private var startingStateResponse: AutocompleteResponse?

    /// - Parameter fallback: returned once the scripted queue is exhausted.
    ///   Pass `.success(.empty)` for the common "always succeed" case.
    init(default fallback: Outcome) {
        self.fallback = fallback
    }

    /// Push a single response onto the scripted queue (FIFO).
    func enqueue(_ outcome: Outcome) {
        queue.append(outcome)
    }

    /// Push multiple responses at once (FIFO).
    func enqueue(_ outcomes: [Outcome]) {
        queue.append(contentsOf: outcomes)
    }

    /// Script the starting-state answer (`nil` = unreadable).
    func setStartingState(_ response: AutocompleteResponse?) {
        startingStateResponse = response
    }

    func startingState(productId: String, language: String?) async -> AutocompleteResponse? {
        startingStateRequests.append(productId)
        startingStateLanguages.append(language)
        return startingStateResponse
    }

    /// One location search that reached the mock.
    struct LocationSearchCall: Sendable, Equatable {
        let endpoint: URL
        let query: String
        let sessionToken: String
    }

    /// Every location search that reached the mock, in call order.
    private(set) var locationSearches: [LocationSearchCall] = []

    /// What `locationPlaces` answers. Defaults to the protocol's "no such
    /// route" 404.
    private var locationOutcome: Result<[LocationPlace], AIAutocompleteError> = .failure(
        .http(status: 404, message: nil)
    )

    /// Script the location search answer.
    func setLocationOutcome(_ outcome: Result<[LocationPlace], AIAutocompleteError>) {
        locationOutcome = outcome
    }

    func locationPlaces(
        endpoint: URL,
        query: String,
        sessionToken: String,
        language: String
    ) async throws -> [LocationPlace] {
        locationSearches.append(
            LocationSearchCall(endpoint: endpoint, query: query, sessionToken: sessionToken)
        )
        return try locationOutcome.get()
    }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        invocationCount += 1
        receivedRequests.append(request)

        let outcome = queue.isEmpty ? fallback : queue.removeFirst()
        switch outcome {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

// MARK: - Convenience fixtures

extension AutocompleteResponse {
    /// Empty cold-start response. Useful as a `MockAutocompleteClient.Outcome`
    /// default when tests only care about call counts, not payload contents.
    static let empty = AutocompleteResponse(
        data: AutocompleteResponse.Body(
            rawQuery: "",
            input: [],
            suggestions: [],
            isReady: true
        ),
        meta: AutocompleteResponse.Meta(
            requestId: "test-request",
            requestAt: "2026-05-28T00:00:00Z"
        )
    )
}
