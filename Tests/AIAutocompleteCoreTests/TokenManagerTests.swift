import XCTest
@testable import AIAutocompleteCore

final class TokenManagerTests: XCTestCase {

    // MARK: - Cold start

    func testReturnsPreSeededTokenWithoutCallingProvider() async throws {
        let provider = CountingProvider(stub: .success(.fresh(value: "tok_fetched")))
        let config = AccessTokenConfig(
            accessToken: "tok_initial",
            getAccessToken: provider.callable
        )
        let manager = TokenManager(config: config)

        let token = try await manager.getToken()

        XCTAssertEqual(token, "tok_initial")
        let calls = await provider.callCount
        XCTAssertEqual(calls, 0)
    }

    func testCallsProviderWhenNoInitialToken() async throws {
        let provider = CountingProvider(stub: .success(.fresh(value: "tok_fetched")))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        let token = try await manager.getToken()

        XCTAssertEqual(token, "tok_fetched")
        let calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    // MARK: - Caching

    func testReusesCachedTokenWhenNotExpired() async throws {
        let provider = CountingProvider(stub: .success(.fresh(value: "tok_fetched")))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        _ = try await manager.getToken()
        _ = try await manager.getToken()
        _ = try await manager.getToken()

        let calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    func testRefreshesWhenTokenIsWithinSkewWindow() async throws {
        // First call returns a token whose expiry is firmly inside the 30s
        // refresh window, so the second call must refetch.
        let provider = CountingProvider(stub: .sequence([
            .success(AccessToken(accessToken: "tok_first", expiresAt: 1)),         // ~epoch ms — already expired
            .success(.fresh(value: "tok_refreshed"))
        ]))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        let first = try await manager.getToken()
        let second = try await manager.getToken()

        XCTAssertEqual(first, "tok_first")
        XCTAssertEqual(second, "tok_refreshed")
        let calls = await provider.callCount
        XCTAssertEqual(calls, 2)
    }

    // MARK: - Force refresh

    func testForceRefreshBypassesCache() async throws {
        let provider = CountingProvider(stub: .sequence([
            .success(.fresh(value: "tok_a")),
            .success(.fresh(value: "tok_b"))
        ]))
        let config = AccessTokenConfig(
            accessToken: "tok_initial",
            getAccessToken: provider.callable
        )
        let manager = TokenManager(config: config)

        let cached = try await manager.getToken()
        XCTAssertEqual(cached, "tok_initial")

        let forced = try await manager.getToken(forceRefresh: true)
        XCTAssertEqual(forced, "tok_a")

        let forcedAgain = try await manager.getToken(forceRefresh: true)
        XCTAssertEqual(forcedAgain, "tok_b")

        let calls = await provider.callCount
        XCTAssertEqual(calls, 2)
    }

    // MARK: - Single-flight

    func testConcurrentCallsCoalesceIntoOneProviderInvocation() async throws {
        let gate = AsyncGate()
        let provider = CountingProvider(stub: .gated(
            gate: gate,
            token: .fresh(value: "tok_shared")
        ))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        async let t1 = manager.getToken()
        async let t2 = manager.getToken()
        async let t3 = manager.getToken()

        // Wait until the provider has been entered, then release it.
        try await provider.waitForEntry()
        await gate.open()

        let results = try await [t1, t2, t3]
        XCTAssertEqual(results, ["tok_shared", "tok_shared", "tok_shared"])

        let calls = await provider.callCount
        XCTAssertEqual(calls, 1)
    }

    // MARK: - Error mapping

    func testProviderFailureSurfacesAsTokenProviderError() async {
        struct Boom: Error, Equatable {}
        let provider = CountingProvider(stub: .failure(Boom()))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        do {
            _ = try await manager.getToken()
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .tokenProvider(let underlying) = error else {
                return XCTFail("wrong case: \(error)")
            }
            XCTAssertTrue(underlying is Boom)
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    func testForcedRefreshMidFlightDoesNotBreakSingleFlightForLaterCallers() async throws {
        // Scenario reproducing the inFlightRefresh-stomp race:
        //   1. Regular call A starts the first refresh (Task_A).
        //   2. Forced call B starts a second refresh (Task_B) while A is mid-flight.
        //   3. Task_A completes first.
        //   4. A new regular call C arrives.
        //
        // Without the identity guard, A's completion clears the slot that B
        // installed; C then sees an empty slot and spawns Task_C — spec-violating
        // double refresh. With the guard, A leaves the slot alone (it's B's
        // now), C coalesces onto Task_B, and only two provider calls total fire.
        let gateA = AsyncGate()
        let gateB = AsyncGate()
        let provider = CountingProvider(stub: .sequence([
            .gated(gate: gateA, token: AccessToken(accessToken: "tok_A", expiresAt: 0)),
            .gated(gate: gateB, token: AccessToken(accessToken: "tok_B", expiresAt: nil))
        ]))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        async let resultA = manager.getToken()
        // Pin the choreography BEFORE starting the forced call: A must own the
        // refresh slot and be parked inside the provider first. Starting A and
        // B as two async-lets and waiting for two calls deadlocked whenever the
        // scheduler ran B first — B installed Task_B, the regular A coalesced
        // onto it (single-flight working as designed), the provider was only
        // ever entered once, and waitForCalls(2) suspended forever (a 40-minute
        // CI hang until the job timeout).
        try await provider.waitForCalls(1)

        // The forced B always displaces the slot and enters the provider —
        // at this point Task_B is the slot owner and Task_A is displaced.
        async let resultB = manager.getToken(forceRefresh: true)
        try await provider.waitForCalls(2)

        // Release A first. Its completion must NOT clear the slot.
        await gateA.open()
        let tokenA = try await resultA
        XCTAssertEqual(tokenA, "tok_A")

        // A new caller arriving here should coalesce onto Task_B, not spawn
        // a third provider call.
        async let resultC = manager.getToken()

        await gateB.open()
        let tokenB = try await resultB
        let tokenC = try await resultC

        XCTAssertEqual(tokenB, "tok_B")
        XCTAssertEqual(tokenC, "tok_B")

        let calls = await provider.callCount
        XCTAssertEqual(calls, 2, "regression: C must coalesce on Task_B, not spawn a third refresh")
    }

    func testProviderFailureClearsInFlightSoNextCallRetries() async throws {
        struct Boom: Error {}
        let provider = CountingProvider(stub: .sequence([
            .failure(Boom()),
            .success(.fresh(value: "tok_after_retry"))
        ]))
        let config = AccessTokenConfig(getAccessToken: provider.callable)
        let manager = TokenManager(config: config)

        do {
            _ = try await manager.getToken()
            XCTFail("expected first call to throw")
        } catch {
            // expected
        }

        let token = try await manager.getToken()
        XCTAssertEqual(token, "tok_after_retry")

        let calls = await provider.callCount
        XCTAssertEqual(calls, 2)
    }
}

// MARK: - Test helpers

/// A `@Sendable` token producer that records call count and supports a few
/// scripted patterns. Lives in this file so the helpers stay close to the test
/// that uses them.
private actor CountingProvider {
    enum Stub {
        case success(AccessToken)
        case failure(Error)
        case sequence([Stub])
        case gated(gate: AsyncGate, token: AccessToken)
    }

    private(set) var callCount: Int = 0
    private var stub: Stub

    init(stub: Stub) {
        self.stub = stub
    }

    /// Thrown by ``waitForCalls(_:timeout:)`` when the target count never
    /// arrives. A waiter that can time out fails the test in seconds; the
    /// previous continuation-based waiter suspended forever on a choreography
    /// regression, wedging the whole suite until the CI job timeout.
    struct CallWaitTimeout: Error {}

    /// Sendable closure that proxies into the actor. Stored on
    /// `AccessTokenConfig.getAccessToken`.
    nonisolated var callable: @Sendable () async throws -> AccessToken {
        { [self] in try await self.call() }
    }

    /// Suspend until the provider has been entered at least once. Convenience
    /// wrapper for ``waitForCalls(_:timeout:)`` with `target: 1`.
    func waitForEntry() async throws {
        try await waitForCalls(1)
    }

    /// Suspend until ``callCount`` reaches `target`, throwing after `timeout`.
    /// Lets tests interleave multiple concurrent calls deterministically —
    /// e.g. "wait until the regular refresh is parked inside the provider,
    /// then start the forced one." Polls rather than parking a continuation:
    /// actor reentrancy lets `call()` interleave between sleeps, and there is
    /// no waiter to leak when the expected call never comes.
    func waitForCalls(_ target: Int, timeout: Duration = .seconds(5)) async throws {
        let deadline = ContinuousClock.now + timeout
        while callCount < target {
            guard ContinuousClock.now < deadline else { throw CallWaitTimeout() }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func call() async throws -> AccessToken {
        callCount += 1
        return try await resolve(stub)
    }

    private func resolve(_ stub: Stub) async throws -> AccessToken {
        switch stub {
        case .success(let token): return token
        case .failure(let error): throw error
        case .sequence(var items):
            let next = items.removeFirst()
            self.stub = .sequence(items)
            return try await resolve(next)
        case .gated(let gate, let token):
            await gate.wait()
            return token
        }
    }
}

/// One-shot async barrier. `wait()` suspends until `open()` is called once.
private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters.removeAll()
    }

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private extension AccessToken {
    /// Token that won't expire within the test horizon. Uses an `expiresAt`
    /// well outside the 30s skew window.
    static func fresh(value: String) -> AccessToken {
        let oneHourFromNowMs = (Date().timeIntervalSince1970 + 3600) * 1000
        return AccessToken(accessToken: value, expiresAt: oneHourFromNowMs)
    }
}
