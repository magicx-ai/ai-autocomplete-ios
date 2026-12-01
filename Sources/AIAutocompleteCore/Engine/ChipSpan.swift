import Foundation

// Whole-chip removal from the input text — the seam rule, plus the offset
// rebase every caller needs afterwards. Mirrors React's `utils/chipSpan.ts`.
// All `Int` offsets here are UTF-16 code units, matching `UITextView` /
// `NSRange` (tdb.md §6.5).

enum ChipSpan {

    /// Outcome of removing a chip's span: the resulting text, and how many
    /// UTF-16 code units came out in total (the span itself plus the seam
    /// space, when one was dropped).
    struct Removal: Equatable {
        let text: String
        let removed: Int
    }

    /// Removes the UTF-16 span `[start, end)` a chip occupied, together with
    /// the separating space the chip leaves stranded.
    ///
    /// That space has nothing left to separate once the chip is gone:
    /// `"Send <chip> later"` would leave `"Send  later"`, and a *leading* chip
    /// would leave `" later"`. Dropping it matters beyond cosmetics — a
    /// stranded `" "` is non-empty text, so the server placeholder stays
    /// suppressed (the input renders `segments`, and a lone whitespace segment
    /// is still a segment) and the next request goes out as `raw_query: " "`
    /// instead of taking the empty-input restart in `attemptFetch`.
    ///
    /// A chip at offset 0 has no left-hand space to pair with, so its
    /// *trailing* space is the seam; a chip whose predecessor doesn't end in a
    /// space (or whose successor doesn't start with one) has no seam at all
    /// and only the span comes out.
    ///
    /// Shared by the two routes that delete a whole chip so they can't
    /// disagree about the result.
    ///
    /// - Returns: `nil` when the offsets don't describe a valid span of `text`
    ///   — out of range, inverted, or straddling a surrogate pair.
    static func remove(from text: String, start: Int, end: Int) -> Removal? {
        let utf16 = text.utf16
        guard start >= 0, start <= end, end <= utf16.count,
              let startIndex = utf16.index(utf16.startIndex, offsetBy: start).samePosition(in: text),
              let endIndex = utf16.index(utf16.startIndex, offsetBy: end).samePosition(in: text) else {
            return nil
        }

        let before = String(text[..<startIndex])
        var after = String(text[endIndex...])
        let dropsSeam = (before.isEmpty || before.hasSuffix(" ")) && after.hasPrefix(" ")
        if dropsSeam { after.removeFirst() }

        return Removal(text: before + after, removed: end - start + (dropsSeam ? 1 : 0))
    }

    /// Rebases an offset that lived in the pre-removal text onto the text
    /// `remove(from:start:end:)` produced.
    ///
    /// Shift, don't merely clamp: every offset past the chip moved left by
    /// `removed`. Clamping alone leaves an offset that pointed *after* the chip
    /// aimed at the wrong word — or at the end of the text, which reads as an
    /// empty filter query — until the next response resets it. Offsets at or
    /// before the chip's start didn't move.
    static func rebase(offset: Int, chipStart: Int, removed: Int, newLength: Int) -> Int {
        let shifted = offset > chipStart ? max(chipStart, offset - removed) : offset
        return min(shifted, newLength)
    }
}
