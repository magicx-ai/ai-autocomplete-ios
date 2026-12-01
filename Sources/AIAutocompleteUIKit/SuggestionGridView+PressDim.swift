import UIKit

// The grid's half of the option press effect: dimming the other options while
// one is pressed. Split out of `SuggestionGridView.swift` to keep that file
// under the length limit; the pending release task stays there as stored state.
extension SuggestionGridView {

    /// The sibling-dim half of the press effect: while one option is pressed,
    /// every other visible option steps back to 35% opacity, and stays there
    /// until the next options are laid in (`applyOptionsSnapshot` releases
    /// it), so the rows don't flash back to full strength just before they
    /// are swapped out. If no new options arrive, a safety release brings
    /// them back after ``pressDimSafetyRelease``. Cell-level alpha so it
    /// composes with the non-tappable dim (`contentView.alpha`); cells
    /// recycled mid-dim reset in `prepareForReuse`.
    /// (JS parity: the `[role="listbox"]:has(.pressed)` dim rule.)
    func dimSiblings(of pressed: SuggestionCell) {
        let siblings = collectionView.visibleCells.filter { $0 !== pressed }
        UIView.animate(withDuration: Self.pressDimFadeDuration) {
            siblings.forEach { $0.alpha = 0.35 }
            // A second press inside the window lands on a dimmed sibling.
            pressed.alpha = 1
        }
        pressDimRestoreTask?.cancel()
        pressDimRestoreTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.pressDimSafetyRelease))
            guard !Task.isCancelled, let self else { return }
            self.releasePressDim(animated: true)
        }
    }

    /// How long the sibling dim takes to fade in, and to fade back when it is
    /// released without a row swap. Derived from the press effect so the fade
    /// stays short (~60 ms). (JS parity: the dim rule's opacity transition.)
    static let pressDimFadeDuration: TimeInterval = SuggestionCell.pressEffectDuration * 0.35

    /// How long the sibling dim holds when a press brings no new options (a
    /// slow network, or a tap the host ignores) before it lets go on its own.
    /// (JS parity: `PRESS_DIM_SAFETY_MS`.)
    static let pressDimSafetyRelease: TimeInterval = 2

    /// Cancels a pending sibling-dim release and undims, at once or with the
    /// short fade. Called when new options are laid in (at once before a row
    /// swap, so the entering rows start from full strength) and when the grid
    /// leaves its window: cells that stay visible in a retained grid never
    /// pass through `prepareForReuse`, so a skipped release would leave them
    /// at 35% on the next attach.
    func releasePressDim(animated: Bool = false) {
        guard pressDimRestoreTask != nil else { return }
        pressDimRestoreTask?.cancel()
        pressDimRestoreTask = nil
        let cells = collectionView.visibleCells
        guard animated, window != nil, appearance.animationsEnabled else {
            cells.forEach { $0.alpha = 1 }
            return
        }
        UIView.animate(
            withDuration: Self.pressDimFadeDuration, delay: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            cells.forEach { $0.alpha = 1 }
        }
    }
}
