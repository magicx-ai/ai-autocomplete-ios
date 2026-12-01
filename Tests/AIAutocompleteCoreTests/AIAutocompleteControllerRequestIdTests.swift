import XCTest
@testable import AIAutocompleteCore

/// `requestId` is the `meta.request_id` of the latest applied `/suggest`
/// request — the JS SDK's `getRequestId()`. It stays `nil` until a response
/// applies, keeps the previous ID while a request is in flight, ignores
/// failed requests, and clears on `reset()`.
@MainActor
final class AIAutocompleteControllerRequestIdTests: XCTestCase {

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    func testNilBeforeTheFirstResponseApplies() async {
        let client = RecordingSlowClient(delays: [.milliseconds(300)])
        let controller = AIAutocompleteController(configuration: makeConfig(), client: client)

        XCTAssertNil(controller.requestId)
        controller.start()
        XCTAssertTrue(controller.isLoading)
        XCTAssertNil(controller.requestId, "a pending request has not applied yet")
    }

    func testHoldsTheIdOfTheAppliedRequest() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { controller.requestId != nil }

        let received = await mock.receivedRequests
        let sent = try XCTUnwrap(received.last)
        XCTAssertEqual(controller.requestId, sent.meta.requestId)
    }

    func testKeepsThePreviousIdWhileTheNextRequestIsPending() async throws {
        let client = RecordingSlowClient(delays: [.zero, .milliseconds(500)])
        let controller = AIAutocompleteController(configuration: makeConfig(), client: client)

        controller.start()
        await waitUntil { controller.requestId != nil }
        let first = try XCTUnwrap(controller.requestId)

        // Empty text fetches on the fast debounce tier.
        controller.updateText("")
        await waitUntil { await client.requestIds.count == 2 }
        XCTAssertTrue(controller.isLoading)
        XCTAssertEqual(controller.requestId, first, "the pending request must not replace the applied ID")

        await waitUntil { !controller.isLoading }
        let recorded = await client.requestIds
        let second = try XCTUnwrap(recorded.last)
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(controller.requestId, second)
    }

    func testFailedRequestKeepsThePreviousId() async throws {
        let mock = MockAutocompleteClient(default: .failure(.http(status: 500, message: nil)))
        await mock.enqueue(.success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { controller.requestId != nil }
        let first = try XCTUnwrap(controller.requestId)

        controller.updateText("")
        await waitUntil { controller.error != nil }
        XCTAssertEqual(controller.requestId, first)
    }

    func testResetClearsTheId() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { controller.requestId != nil }
        XCTAssertNotNil(controller.requestId)

        controller.reset()
        XCTAssertNil(controller.requestId)
    }

    // MARK: - Helpers

    /// Polls `condition` until it holds or the deadline passes (see
    /// lessons.md: fixed sleeps race controller timers on a busy runner).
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

// MARK: - Test doubles

/// Answers `.empty` after a per-call delay and records each request's
/// `meta.request_id`, so a test can hold one request in flight and tell the
/// applied ID from the pending one.
private actor RecordingSlowClient: AutocompleteClient {
    private let delays: [Duration]
    private(set) var requestIds: [String] = []

    /// - Parameter delays: delay for call *n*; the last entry repeats.
    init(delays: [Duration]) {
        self.delays = delays
    }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        let index = requestIds.count
        requestIds.append(request.meta.requestId)
        let delay = index < delays.count ? delays[index] : (delays.last ?? .zero)
        try? await Task.sleep(for: delay)
        return .empty
    }
}
