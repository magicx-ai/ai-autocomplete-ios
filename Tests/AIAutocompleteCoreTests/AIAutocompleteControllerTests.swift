import XCTest
@testable import AIAutocompleteCore

/// Lifecycle + fetch-pipeline coverage for `AIAutocompleteController` —
/// `init` / `start` / `stop` / `dismissError` / `clearNewParamID`, the
/// initial empty-query fetch, redundant-`start()` coalescing, and typed-error
/// mapping. User-interaction methods (`updateText`, `selectOption`, …) have
/// their own test files.
@MainActor
final class AIAutocompleteControllerTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        onError: (@MainActor (AIAutocompleteError) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            onError: onError
        )
    }

    private func makeUniqueResponse(rawQuery: String = "live") -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: rawQuery,
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    // MARK: - Initial state

    func testColdControllerExposesQuietDefaults() {
        let controller = AIAutocompleteController(
            configuration: makeConfig(),
            client: MockAutocompleteClient(default: .success(.empty))
        )
        XCTAssertEqual(controller.text, "")
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.suggestions, [])
        XCTAssertEqual(controller.segments, [])
        XCTAssertEqual(controller.activeIndex, -1)
        XCTAssertFalse(controller.isLoading)
        XCTAssertFalse(controller.isReady)
        XCTAssertNil(controller.error)
        XCTAssertNil(controller.newParamID)
        XCTAssertNil(controller.placeholder)
        XCTAssertNil(controller.editingParam)
    }

    // MARK: - start() / initial fetch

    func testStartFiresInitialEmptyFetchAndAppliesResponse() async {
        let mock = MockAutocompleteClient(default: .success(makeUniqueResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await drain(controller)

        XCTAssertEqual(controller.suggestions.map(\.parameter), ["task"])
        XCTAssertTrue(controller.isReady)
        XCTAssertFalse(controller.isLoading)
    }

    func testStartSendsEmptyRawQueryAndCarriedSessionID() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await drain(controller)

        let received = await mock.receivedRequests
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.data.rawQuery, "")
        XCTAssertEqual(received.first?.data.completedParams, [])
        // session_id must be a UUID string per tdb.md §4.5.
        XCTAssertNotNil(UUID(uuidString: received.first?.meta.sessionId ?? ""))
        XCTAssertEqual(received.first?.meta.clientVersion, AIAutocompleteController.sdkVersion)
    }

    func testStartIsIdempotentWhenSuggestionsAlreadyPresent() async {
        let mock = MockAutocompleteClient(default: .success(makeUniqueResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await drain(controller)
        controller.start()  // suggestions non-empty → no-op
        await drain(controller)

        let count = await mock.invocationCount
        XCTAssertEqual(count, 1)
    }

    func testStartReFiresAfterStopClearedTheInFlightFetch() async {
        // Race: start() → stop() before response lands → suggestions still
        // empty → next start() must re-fetch (tdb.md §6.4).
        let mock = MockAutocompleteClient(default: .success(makeUniqueResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        controller.stop()
        await drain(controller)
        XCTAssertEqual(controller.suggestions, [])  // first fetch cancelled

        controller.start()
        await drain(controller)
        XCTAssertEqual(controller.suggestions.map(\.parameter), ["task"])
    }

    // MARK: - stop()

    func testStopCancelsInFlightFetchAndClearsIsLoading() async {
        let mock = MockAutocompleteClient(default: .success(makeUniqueResponse()))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        XCTAssertTrue(controller.isLoading)
        controller.stop()
        await drain(controller)

        XCTAssertFalse(controller.isLoading)
        XCTAssertEqual(controller.suggestions, [], "Cancelled response must not be applied")
        XCTAssertNil(controller.error, "Cancellation must never surface as an error")
    }

    // MARK: - Redundant start() coalescing

    func testSecondStartWhileFetchInFlightIsIgnored() async {
        // The SwiftUI wrapper drives start() from both UIKit's didMoveToWindow
        // and SwiftUI's .onAppear, which both fire on first appear. start()
        // guards on currentTask (not just suggestions, which stays empty while
        // the async fetch is in flight), so the second call is a true no-op: the
        // in-flight fetch is neither cancelled nor superseded, only one request
        // fires, and its payload lands.
        let mock = MockAutocompleteClient(default: .success(.empty))
        await mock.enqueue(.success(makeUniqueResponse()))            // fetch 1 — the only one
        await mock.enqueue(.success(.empty))                          // would be fetch 2 — must not fire

        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()  // schedules fetch 1
        controller.start()  // currentTask != nil → no-op (no cancel/restart, no extra round-trip)
        await drain(controller)

        XCTAssertEqual(controller.suggestions.map(\.parameter), ["task"], "fetch 1's payload must stand")
        let count = await mock.invocationCount
        XCTAssertEqual(count, 1, "the redundant start() must not fire a second request")
    }

    // MARK: - Error mapping

    func testHTTPErrorIsAssignedToErrorAndForwardedToOnError() async {
        let mock = MockAutocompleteClient(
            default: .failure(.http(status: 500, message: "boom"))
        )
        let received = Box<AIAutocompleteError?>(nil)
        let controller = AIAutocompleteController(
            configuration: makeConfig(onError: { error in received.value = error }),
            client: mock
        )

        controller.start()
        await drain(controller)

        switch controller.error {
        case .http(let status, let message):
            XCTAssertEqual(status, 500)
            XCTAssertEqual(message, "boom")
        default:
            XCTFail("Expected .http error, got \(String(describing: controller.error))")
        }
        XCTAssertNotNil(received.value)
        XCTAssertFalse(controller.isLoading)
    }

    func testCancelledErrorIsNotSurfacedAsErrorOrToOnError() async {
        let mock = MockAutocompleteClient(default: .failure(.cancelled))
        let received = Box<AIAutocompleteError?>(nil)
        let controller = AIAutocompleteController(
            configuration: makeConfig(onError: { error in received.value = error }),
            client: mock
        )

        controller.start()
        await drain(controller)

        XCTAssertNil(controller.error, ".cancelled must never reach controller.error (tdb.md §5.5)")
        XCTAssertNil(received.value, ".cancelled must never reach onError")
    }

    func testNonAIAutocompleteErrorFromCustomClientIsWrappedInUnknown() async {
        struct CustomError: Error {}
        // Use an inline non-AIAutocomplete-throwing client to exercise the
        // wrap branch — production DefaultAutocompleteClient never throws
        // raw errors, but the protocol contract doesn't enforce it.
        let mock = ThrowingClient(error: CustomError())
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await drain(controller)

        switch controller.error {
        case .unknown:
            break  // ✓
        default:
            XCTFail("Expected .unknown, got \(String(describing: controller.error))")
        }
    }

    // MARK: - dismissError / clearNewParamID

    func testDismissErrorClearsErrorState() async {
        let mock = MockAutocompleteClient(
            default: .failure(.http(status: 500, message: nil))
        )
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain(controller)
        XCTAssertNotNil(controller.error)

        controller.dismissError()
        XCTAssertNil(controller.error)
    }

    func testClearNewParamIDOnNilStateIsNoOp() {
        let controller = AIAutocompleteController(
            configuration: makeConfig(),
            client: MockAutocompleteClient(default: .success(.empty))
        )
        controller.clearNewParamID()
        XCTAssertNil(controller.newParamID)
    }

    /// A stale failure must not outlive the fetch that replaced it: starting a
    /// fetch takes ownership of `error` along with `isLoading` (tdb.md §5.5).
    /// Nothing on the success path writes `error`, so without the clear at the
    /// start of the fetch a consumer's error banner would stay up forever after
    /// a single network blip.
    func testNextFetchClearsAStaleErrorFromAPreviousFailure() async {
        let mock = MockAutocompleteClient(default: .success(makeUniqueResponse()))
        await mock.enqueue(.failure(.http(status: 503, message: "blip")))

        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await drain(controller)
        XCTAssertNotNil(controller.error, "the failed fetch must surface first")

        // Empty text takes `attemptFetch`'s unconditional branch, so the fast
        // (100 ms) debounce tier fires the follow-up fetch. Poll for its
        // payload landing rather than sleeping a fixed margin past the
        // debounce — `Task.sleep` guarantees minimums, not ordering, so a
        // fixed wait races the fetch on a contended runner.
        controller.updateText("")
        await waitUntil { controller.suggestions.map(\.parameter) == ["task"] }

        XCTAssertNil(controller.error, "the follow-up fetch owns `error` and must have cleared it")
        XCTAssertFalse(controller.isLoading)
        XCTAssertEqual(controller.suggestions.map(\.parameter), ["task"], "the retry's payload must land")
    }

    // MARK: - isLoading ownership

    /// A superseded fetch must not clear the flag its successor now owns.
    ///
    /// This pins the version check inside `scheduleFetch`'s exit backstop.
    /// Drop that check and the backstop clears `isLoading` on behalf of a
    /// fetch that no longer owns it, so the skeleton blinks off while the
    /// replacement request is still on the wire.
    func testSupersededFetchLeavesTheLoadingFlagToItsSuccessor() async {
        // Fetch 1 is still in flight when the debounce fires fetch 2.
        // Cancelling fetch 1 makes its `Task.sleep` return early — `SlowClient`
        // swallows the `CancellationError` with `try?`, so `suggest` answers
        // `.empty` immediately and `scheduleFetch`'s `Task.isCancelled` guard
        // discards it. Fetch 1 therefore reaches its exit path *while fetch 2
        // is running* — precisely the window under test.
        let client = SlowClient(delays: [.milliseconds(600), .milliseconds(400)])
        let controller = AIAutocompleteController(configuration: makeConfig(), client: client)

        controller.start()
        XCTAssertTrue(controller.isLoading)

        // Empty text takes `attemptFetch`'s unconditional branch, so the fast
        // (100 ms) debounce tier reliably supersedes fetch 1.
        controller.updateText("")
        try? await Task.sleep(for: .milliseconds(250))

        XCTAssertTrue(
            controller.isLoading,
            "fetch 2 is in flight — the superseded fetch 1 must not clear its flag"
        )

        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(controller.isLoading, "fetch 2 must clear the flag it owns")
    }

    // MARK: - Helpers

    /// Lets the fetch task queue drain. The controller's Task body runs on
    /// the main actor after the current synchronous run yields; one
    /// `Task.yield()` plus a short sleep is enough to settle both the
    /// scheduling and any cancelled-task tail.
    private func drain(_ controller: AIAutocompleteController) async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls `condition` until it holds or the deadline passes — the pattern
    /// for "timer/debounce has fired" assertions (see lessons.md): two
    /// `Task.sleep`s guarantee only minimum durations, never cross-task
    /// ordering, so a fixed wait "past" a controller timer races it on a
    /// contended CI runner.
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

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Answers `.empty` after a per-call delay, so a test can hold one fetch in
/// flight while the next one is scheduled. The sleep is cancellation-aware,
/// but the `CancellationError` is swallowed here with `try?`: a superseded
/// call returns `.empty` as soon as its task is cancelled rather than
/// throwing, and the caller drops the result on its own `Task.isCancelled`
/// check. That early return is what lets a test observe the superseded and
/// current fetches overlapping.
private actor SlowClient: AutocompleteClient {
    private let delays: [Duration]
    private var callCount = 0

    /// - Parameter delays: delay for call *n*; the last entry repeats.
    init(delays: [Duration]) {
        self.delays = delays
    }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        let index = callCount
        callCount += 1
        let delay = index < delays.count ? delays[index] : (delays.last ?? .zero)
        try? await Task.sleep(for: delay)
        return .empty
    }
}

/// Always throws the supplied non-`AIAutocompleteError` error — verifies
/// the controller's wrap-in-`.unknown` fallback branch.
private struct ThrowingClient: AutocompleteClient {
    let error: Error
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        throw error
    }
}
