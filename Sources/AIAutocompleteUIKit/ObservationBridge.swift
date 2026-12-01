import Observation

// Bridges the controller's `@Observable` state to imperative UIKit updates.
// `withObservationTracking` fires its `onChange` exactly once, so continuous
// tracking means re-arming after every change — this type owns that loop.
// SwiftUI needs no equivalent (its `body` re-runs automatically); only the
// UIKit views (PillTextView, dropdown, Tier 1 container) use this.

/// Runs a render closure under observation tracking and re-runs it on the main
/// actor whenever any property it read changes, until `cancel()`.
@MainActor
final class ObservationBridge {
    private var isActive = false
    private var render: (@MainActor () -> Void)?

    /// Runs `render` immediately under tracking, then re-runs it after each
    /// change to a property it accessed. Calling again while active swaps the
    /// closure without starting a second loop.
    func start(_ render: @escaping @MainActor () -> Void) {
        self.render = render
        guard !isActive else { return }
        isActive = true
        loop()
    }

    /// Stops the loop. The next change is ignored and `render` is released.
    func cancel() {
        isActive = false
        render = nil
    }

    private func loop() {
        guard isActive, let render else { return }
        withObservationTracking {
            render()
        } onChange: { [weak self] in
            // `onChange` runs synchronously just before the mutation commits,
            // off the main actor. Hop to the next main-actor turn so the re-run
            // reads post-mutation values, then re-arm tracking.
            Task { @MainActor [weak self] in
                self?.loop()
            }
        }
    }
}
