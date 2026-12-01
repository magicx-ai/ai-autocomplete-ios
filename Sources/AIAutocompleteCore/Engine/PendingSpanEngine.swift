import Foundation

// Pure helpers behind the pending span: where covered text ends, whether the
// trailing text has since been resolved, how an anchor survives an edit
// before it, and what the `recently_suggested` payload contains. All `Int`
// offsets are UTF-16 code units, matching the rest of the SDK (tdb.md §6.5).
// Ports React's `utils/pendingSpan.ts`.

enum PendingSpanEngine {

    /// Wire convention for non-fillable hint rows — excluded from the hint,
    /// since a placeholder row is never actionable.
    private static let placeholderSuggestionParameter = "placeholder"

    /// The last offset covered by server context or a pill: the maximum of
    /// `filterBase` (callers pass the clamped / effective value) and the end
    /// offset of the last completed or identified segment. Text past this
    /// offset is the unresolved trailing text a span tracks.
    static func coveredEnd(segments: [Segment], filterBase: Int) -> Int {
        var position = 0
        var covered = filterBase
        for segment in segments {
            position += length(of: segment)
            if !isText(segment) {
                covered = max(covered, position)
            }
        }
        return covered
    }

    /// True when every non-whitespace character at or after `anchor` sits
    /// inside a completed or identified segment — i.e. the span's trailing
    /// text has been fully resolved.
    static func isTrailingCovered(segments: [Segment], anchor: Int) -> Bool {
        var position = 0
        for segment in segments {
            let end = position + length(of: segment)
            if case .text(let value) = segment, end > anchor {
                let dropped = max(anchor - position, 0)
                let uncovered = dropped > 0
                    ? String(decoding: Array(value.utf16).dropFirst(dropped), as: UTF16.self)
                    : value
                if !uncovered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return false
                }
            }
            position = end
        }
        return true
    }

    /// Re-bases a span anchor across a single contiguous text splice (typing,
    /// re-edit replacement and Backspace-into-pill all splice one region):
    ///
    /// - edit at or after the anchor → anchor unchanged
    /// - edit entirely before the anchor → anchor shifted by the length delta
    /// - edit straddling the anchor → `nil`; the anchor can no longer be
    ///   located, so callers should close the span rather than track a stale
    ///   offset
    static func rebaseAnchor(from previous: String, to next: String, anchor: Int) -> Int? {
        if previous == next { return anchor }
        let previousUnits = Array(previous.utf16)
        let nextUnits = Array(next.utf16)
        let minLength = min(previousUnits.count, nextUnits.count)

        var prefix = 0
        while prefix < minLength, previousUnits[prefix] == nextUnits[prefix] {
            prefix += 1
        }
        if prefix >= anchor { return anchor }

        var suffix = 0
        while suffix < minLength - prefix,
              previousUnits[previousUnits.count - 1 - suffix] == nextUnits[nextUnits.count - 1 - suffix] {
            suffix += 1
        }
        // Edit region in the previous text: [prefix, previousUnits.count - suffix).
        if previousUnits.count - suffix <= anchor {
            return anchor + (nextUnits.count - previousUnits.count)
        }
        return nil
    }

    /// Builds the `recently_suggested` payload: span snapshot ∪ current
    /// on-screen suggestions, snapshot entries first, deduped by type.
    /// Placeholder rows are never actionable and are excluded from both sides.
    /// Each entry carries the tappable option texts both sides showed for it
    /// (first seen first, deduped), or no `options` when none were tappable.
    ///
    /// Deliberately uncapped: both sides are already bounded by what the
    /// server chose to send in one response, so the deduped union can't grow
    /// beyond two responses' worth. A client-side cap would only be a second
    /// copy of the server's limit — one that silently clips the hint the day
    /// the server raises it.
    static func buildRecentlySuggested(
        snapshot: [Suggestion],
        current: [Suggestion]
    ) -> [RecentlySuggested] {
        var order: [String] = []
        var labels: [String: String] = [:]
        var options: [String: [String]] = [:]
        for suggestion in snapshot + current {
            if suggestion.parameter == placeholderSuggestionParameter
                || suggestion.isTraditionalAutocomplete {
                continue
            }
            let parameter = suggestion.parameter
            if labels[parameter] == nil {
                labels[parameter] = suggestion.text
                order.append(parameter)
            }
            for option in suggestion.options ?? [] where option.isTappable {
                var texts = options[parameter] ?? []
                guard !texts.contains(option.text) else { continue }
                texts.append(option.text)
                options[parameter] = texts
            }
        }
        return order.map { parameter in
            RecentlySuggested(
                parameter: parameter,
                text: labels[parameter] ?? "",
                options: options[parameter]
            )
        }
    }

    // MARK: - Segment helpers

    /// UTF-16 length of a segment's rendered value.
    private static func length(of segment: Segment) -> Int {
        switch segment {
        case .text(let value): return value.utf16.count
        case .completed(let value, _): return value.utf16.count
        case .identified(let value, _): return value.utf16.count
        }
    }

    /// Whether a segment is plain text (i.e. covers nothing).
    private static func isText(_ segment: Segment) -> Bool {
        if case .text = segment { return true }
        return false
    }
}
