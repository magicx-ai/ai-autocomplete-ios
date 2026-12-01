import XCTest
@testable import AIAutocompleteCore

/// Behavior coverage for `DebounceScheduler`. Uses very short delays
/// (fast=10ms, slow=30ms) so the suite stays fast; assertions wait with
/// generous expectation timeouts to absorb CI scheduling jitter.
///
/// The shared mutable flags between the @Sendable closure and the test body
/// live on a small `@unchecked Sendable` `Box` — the closures only mutate
/// from `@MainActor` and the test reads after the closure has fired.
@MainActor
final class DebounceSchedulerTests: XCTestCase {

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    private let fast: Duration = .milliseconds(10)
    private let slow: Duration = .milliseconds(30)

    /// Polls `condition` until it returns `true` or `timeout` elapses.
    /// Lets "expect fired" assertions tolerate contended CI runners where
    /// a 10 ms `Task.sleep` can legitimately wake up seconds later. The
    /// inverse ("expect NOT fired") assertions still use a fixed sleep
    /// because there's no signal to poll for.
    private func waitFor(
        timeout: Duration = .seconds(5),
        condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - cancel()

    func testCancelPreventsBothTimersFromFiring() async {
        let scheduler = DebounceScheduler(fastDelay: fast, slowDelay: slow)
        let fastFired = Box(false)
        let slowFired = Box(false)

        scheduler.schedule(
            fast: { fastFired.value = true; return true },
            slow: { slowFired.value = true; return true }
        )
        scheduler.cancel()

        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(fastFired.value)
        XCTAssertFalse(slowFired.value)
    }

    func testCancelIsIdempotent() async {
        let scheduler = DebounceScheduler(fastDelay: fast, slowDelay: slow)
        scheduler.cancel()
        scheduler.cancel()  // must not crash / leak / throw
        XCTAssertTrue(true)
    }

    // MARK: - schedule()

    func testFastFiringWithTrueCancelsTheSlowTimer() async {
        let fast: Duration = .milliseconds(50)
        let slow: Duration = .milliseconds(500)
        let scheduler = DebounceScheduler(fastDelay: fast, slowDelay: slow)
        let fastFired = Box(false)
        let slowFired = Box(false)

        scheduler.schedule(
            fast: { fastFired.value = true; return true },   // "took action"
            slow: { slowFired.value = true; return true }
        )

        await waitFor { fastFired.value }
        XCTAssertTrue(fastFired.value, "Fast timer should have fired after \(fast)")

        // Let the slow window fully elapse; if cancellation held, it stays
        // silent. (Fast already consumed ~50 ms, so `slow` here clears 500 ms.)
        try? await Task.sleep(for: slow + .milliseconds(100))
        XCTAssertFalse(slowFired.value, "Slow timer should have been cancelled by fast(true)")
        scheduler.cancel()
    }

    func testFastFiringWithFalseLetsTheSlowTimerStillFire() async {
        let scheduler = DebounceScheduler(fastDelay: fast, slowDelay: slow)
        let fastFired = Box(false)
        let slowFired = Box(false)

        scheduler.schedule(
            fast: { fastFired.value = true; return false },  // "no-op'd"
            slow: { slowFired.value = true; return true }
        )

        await waitFor { fastFired.value && slowFired.value }
        XCTAssertTrue(fastFired.value)
        XCTAssertTrue(slowFired.value, "Slow timer should fire when fast returns false")
    }

    func testReschedulingCancelsThePriorTimers() async {
        let scheduler = DebounceScheduler(fastDelay: fast, slowDelay: slow)
        let firstFired = Box(false)
        let secondFired = Box(false)

        scheduler.schedule(
            fast: { firstFired.value = true; return true },
            slow: { firstFired.value = true; return true }
        )
        scheduler.schedule(
            fast: { secondFired.value = true; return true },
            slow: { secondFired.value = true; return true }
        )

        await waitFor { secondFired.value }
        XCTAssertFalse(firstFired.value, "First scheduled pair must have been cancelled")
        XCTAssertTrue(secondFired.value)
    }

    func testSlowTimerFiresAroundItsDelayWhenFastDoesNotPreempt() async {
        // Wide gap (30 ms vs 300 ms) so the fast timer reliably fires before
        // the slow one — this asserts ordering, so a tight gap could invert
        // under CI scheduling jitter just like the fast-cancels-slow case.
        let scheduler = DebounceScheduler(
            fastDelay: .milliseconds(30),
            slowDelay: .milliseconds(300)
        )
        let order = Box<[String]>([])

        scheduler.schedule(
            fast: { order.value.append("fast"); return false },
            slow: { order.value.append("slow"); return true }
        )

        await waitFor { order.value.count >= 2 }
        XCTAssertEqual(order.value, ["fast", "slow"])
    }
}
