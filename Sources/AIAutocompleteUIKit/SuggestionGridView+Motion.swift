import AIAutocompleteCore
import UIKit

// The grid's typing-and-chip motion (spec steps 2 and 4): the live-match cue
// and the leave / staggered-enter row swap, split out of `SuggestionGridView`
// to keep it under the file-length limit.

extension SuggestionGridView {
    /// Live-match state for `option`: lifted when its text starts with the
    /// typed prefix, dimmed when it doesn't, resting when there's no prefix.
    func liveMatch(for option: SuggestionOption) -> Bool? {
        guard let liveMatchPrefix, option.isTappable else { return nil }
        return option.text.lowercased().hasPrefix(liveMatchPrefix)
    }

    /// Eases the on-screen rows into their live-match state (180 ms).
    func refreshVisibleLiveMatch() {
        for path in collectionView.indexPathsForVisibleItems {
            guard case .option(let option, _)? = dataSource.itemIdentifier(for: path),
                  let cell = collectionView.cellForItem(at: path) as? SuggestionCell else { continue }
            cell.setLiveMatch(liveMatch(for: option), animated: true)
        }
    }

    /// The outgoing rows leave: a snapshot of them fades out over 160 ms while
    /// lifting 4pt, so the new rows can be laid in underneath at once.
    func playRowsLeave() {
        guard let ghost = collectionView.snapshotView(afterScreenUpdates: false) else { return }
        ghost.frame = collectionView.frame
        ghost.isUserInteractionEnabled = false
        insertSubview(ghost, aboveSubview: collectionView)
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseInOut]) {
            ghost.alpha = 0
            ghost.transform = CGAffineTransform(translationX: 0, y: -4)
        } completion: { _ in ghost.removeFromSuperview() }
    }

    /// The incoming rows enter after a 120 ms delay (so the two sets never
    /// overlap), each rising 7pt from transparent over 340 ms on the spec's
    /// cubic-bezier(.2,.8,.2,1), staggered 40 ms per row from the input's side
    /// outward (`rowEnterDelay`). Presentation-only layer animations: the
    /// model stays at rest, so a relayout mid-flight can't strand a row
    /// half-faded.
    func playRowsEnter() {
        collectionView.layoutIfNeeded()
        let start = CACurrentMediaTime() + 0.12
        let columns = max(1, layoutColumns)
        let count = collectionView.numberOfSections > 0 ? collectionView.numberOfItems(inSection: 0) : 0
        for path in collectionView.indexPathsForVisibleItems {
            guard let cell = collectionView.cellForItem(at: path) else { continue }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            let rise = CABasicAnimation(keyPath: "transform.translation.y")
            rise.fromValue = 7
            rise.toValue = 0
            // Each child carries the duration and curve: a child without its
            // own would run the 0.25s default inside the group.
            for child in [fade, rise] {
                child.duration = 0.34
                child.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            }
            let enter = CAAnimationGroup()
            enter.animations = [fade, rise]
            enter.duration = 0.34
            enter.beginTime = start + Self.rowEnterDelay(
                item: path.item, columns: columns, count: count, placement: placement)
            enter.fillMode = .backwards
            cell.layer.add(enter, forKey: "aia.rowEnter")
        }
    }

    /// Seconds after the cascade starts that `item`'s row begins to enter
    /// (JS `optionEnterDelayMs`). Rows, not cells, are the unit, so the cells
    /// of one row share a start. The row against the input goes first: the
    /// top row below the input, the bottom row above it.
    static func rowEnterDelay(
        item: Int,
        columns: Int,
        count: Int,
        placement: AIAutocompleteController.OptionsPosition
    ) -> Double {
        let columns = max(1, columns)
        let row = max(0, item) / columns
        guard placement == .above else { return rowEnterStagger * Double(row) }
        let rows = max(1, (max(0, count) + columns - 1) / columns)
        return rowEnterStagger * Double(max(0, rows - 1 - row))
    }

    /// Gap between consecutive rows starting their entrance (JS
    /// `OPTION_ENTER_STAGGER_MS`).
    static let rowEnterStagger: Double = 0.04

    /// Lays the new options in: a new question's rows (or fresh rows replacing
    /// skeletons) play the spec's leave / staggered-enter; any other skeleton
    /// transition cross-dissolves; everything else takes the diffable update
    /// (`animate` decides whether that one animates).
    func applyOptionsSnapshot(animate: Bool, groupChanged: Bool, wasSkeleton: Bool, resettingScroll: Bool) {
        let swapsRows = hasRenderedContent && !showsSkeleton && !options.isEmpty
            && (groupChanged || wasSkeleton) && window != nil && appearance.animationsEnabled
        // Any other skeleton transition swaps every item identity at once, so the
        // diffable animation above stays off for it — but leaving it at that
        // makes the bars pop in and pop back out. Carry the swap with a short
        // cross-dissolve instead. `.allowUserInteraction` so a tap landing
        // inside the 100ms isn't swallowed, the same way the card's own open
        // fade allows them.
        let crossfadesSkeleton = !swapsRows && hasRenderedContent && wasSkeleton != showsSkeleton
            && window != nil && !resettingScroll && appearance.animationsEnabled
        // A press dims the other rows until the next options arrive. Before a
        // row swap let go at once, so the leaving snapshot and the entering
        // rows both read at full strength; otherwise fade back.
        releasePressDim(animated: !swapsRows)
        if swapsRows {
            if groupChanged { playRowsLeave() }
            applySnapshot(animated: false)
            playRowsEnter()
        } else if crossfadesSkeleton {
            UIView.transition(
                with: collectionView,
                duration: Self.skeletonFadeDuration,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) { [weak self] in
                self?.applySnapshot(animated: false)
            }
        } else {
            applySnapshot(animated: animate)
        }
    }
}
