import Foundation

// Dual-tier debounce timer. Each `schedule(...)` arms a fast and slow
// `Task`; whichever closure returns `true` cancels the sibling. Used by
// the controller to coalesce typing bursts into one fetch.

@MainActor
final class DebounceScheduler {
    /// `true` means "I took action — cancel the sibling timer"; `false`
    /// means "I no-op'd — let the other timer try."
    typealias Fire = @MainActor @Sendable () -> Bool

    let fastDelay: Duration
    let slowDelay: Duration

    private var fastTask: Task<Void, Never>?
    private var slowTask: Task<Void, Never>?

    init(
        fastDelay: Duration = .milliseconds(100),
        slowDelay: Duration = .milliseconds(300)
    ) {
        self.fastDelay = fastDelay
        self.slowDelay = slowDelay
    }

    /// Cancels pending timers and arms a fresh pair. Caller must call
    /// `cancel()` on teardown — there's no `deinit` cleanup because
    /// isolated `deinit` (SE-0371) needs Swift 6 and the package targets
    /// `swift-tools-version: 5.10`. Orphaned tasks self-terminate at the
    /// next `Task.sleep` boundary.
    func schedule(fast: @escaping Fire, slow: @escaping Fire) {
        cancel()
        let fastDelay = self.fastDelay
        let slowDelay = self.slowDelay

        fastTask = Task { [weak self] in
            try? await Task.sleep(for: fastDelay)
            guard !Task.isCancelled, let self else { return }
            if fast() {
                self.slowTask?.cancel()
                self.slowTask = nil
            }
        }

        slowTask = Task { [weak self] in
            try? await Task.sleep(for: slowDelay)
            guard !Task.isCancelled, self != nil else { return }
            _ = slow()
        }
    }

    /// Cancels both pending timers. Idempotent.
    func cancel() {
        fastTask?.cancel()
        slowTask?.cancel()
        fastTask = nil
        slowTask = nil
    }
}
