import AIAutocompleteCore
import UIKit

// Keyboard navigation over the options: moving, selecting and clearing the
// highlight. Split out of `SuggestionGridView.swift` to keep that file under
// the length limit; `setHighlight` and the highlight state stay there.
extension SuggestionGridView {

    /// Moves the highlight to the next/previous tappable option, wrapping at the
    /// ends. No-op while showing skeletons or with no tappable options.
    func moveHighlight(by delta: Int) {
        guard !showsSkeleton, !options.isEmpty else { return }
        let tappableIndices = options.indices.filter { options[$0].isTappable }
        guard !tappableIndices.isEmpty else { return }

        let currentSlot = highlightedIndex.flatMap { tappableIndices.firstIndex(of: $0) }
        let nextSlot: Int
        if let currentSlot {
            // Swift's `%` keeps the sign of the dividend, so adding a single
            // `count` only wraps `delta >= -count`. Normalize into [0, count)
            // so any delta is safe.
            let raw = (currentSlot + delta) % tappableIndices.count
            nextSlot = raw < 0 ? raw + tappableIndices.count : raw
        } else {
            nextSlot = delta >= 0 ? 0 : tappableIndices.count - 1
        }
        setHighlight(tappableIndices[nextSlot])
    }

    /// Selects the currently highlighted option, if any. Returns whether a
    /// selection fired.
    @discardableResult
    func selectHighlighted() -> Bool {
        guard let index = highlightedIndex, index < options.count, options[index].isTappable else {
            return false
        }
        onSelectOption?(options[index])
        return true
    }

    /// Clears the keyboard highlight.
    func clearHighlight() {
        setHighlight(nil)
    }
}
