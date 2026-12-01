import Foundation

// The pending-span lifecycle: open it on the first keystroke past covered
// text, keep its anchor valid across edits, close it once the trailing text
// is resolved, and turn it into the `recently_suggested` request hint.
// Split out of `AIAutocompleteController.swift` to keep that file under the
// `file_length` limit; mirrors React's `utils/pendingSpan.ts` plus the two
// store subscribers in `AIAutocomplete.ts` that drive it.
//
// The members here reach `internal` controller state (`filterBase`,
// `pendingSpan`, …) across the file boundary, same as the derived-state
// extension.
extension AIAutocompleteController {

    /// Opens the pending span on the first keystroke past covered text: there
    /// is unresolved trailing text beyond the covered offset (the filter base
    /// or the last pill's end, whichever is further), actionable suggestions
    /// are on screen, and no span is already open.
    ///
    /// The span snapshots those suggestions so `recently_suggested` can carry
    /// them even after later responses replace what the user sees.
    func maybeOpenPendingSpan() {
        guard pendingSpan == nil else { return }
        let actionable = actionableSuggestions
        guard !actionable.isEmpty else { return }

        let base = Filtering.effectiveFilterBase(
            text: text,
            filterBase: min(filterBase, text.utf16.count),
            placeholderText: placeholder ?? ""
        )
        let anchor = PendingSpanEngine.coveredEnd(segments: segments, filterBase: base)
        guard hasUnresolvedText(from: anchor) else { return }

        pendingSpan = PendingSpan(anchor: anchor, snapshot: actionable)
    }

    /// Re-validates an open span after a text / params mutation.
    ///
    /// The anchor is a raw offset, so an edit *before* it (a re-edit
    /// replacement, Backspace into a pill) shifts the trailing text and the
    /// anchor has to be re-based across the splice first; a splice straddling
    /// the anchor makes it untrackable, and the span closes rather than
    /// evaluating a stale offset. The span then closes when its trailing text
    /// has been deleted back to the anchor or covered by a completed /
    /// identified param.
    func updatePendingSpan(previousText: String) {
        guard let span = pendingSpan else { return }

        var anchor = span.anchor
        if text != previousText {
            guard let rebased = PendingSpanEngine.rebaseAnchor(
                from: previousText,
                to: text,
                anchor: anchor
            ) else {
                pendingSpan = nil
                return
            }
            anchor = rebased
        }

        if !hasUnresolvedText(from: anchor)
            || PendingSpanEngine.isTrailingCovered(segments: segments, anchor: anchor) {
            pendingSpan = nil
        } else if anchor != span.anchor {
            pendingSpan = PendingSpan(anchor: anchor, snapshot: span.snapshot)
        }
    }

    /// The `recently_suggested` hint for the request being built: the open
    /// span's snapshot unioned with what's on screen now, or `nil` when no
    /// span is open (or the union is empty), so the field is omitted.
    ///
    /// Not withheld by `maskCompletedText`: these are the server's own
    /// suggestion labels, never user-entered text — the same reasoning that
    /// keeps pill telemetry unmasked.
    var recentlySuggestedHint: [RecentlySuggested]? {
        guard let span = pendingSpan else { return nil }
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: span.snapshot,
            current: actionableSuggestions
        )
        return hint.isEmpty ? nil : hint
    }

    /// Whether any non-whitespace text remains at or after `anchor`.
    private func hasUnresolvedText(from anchor: Int) -> Bool {
        let total = text.utf16.count
        guard anchor >= 0, anchor <= total else { return false }
        let trailing = Self.substringUTF16(from: text, start: anchor, length: total - anchor) ?? ""
        return !trailing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
