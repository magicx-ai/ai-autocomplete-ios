import Foundation

// Where a param's text sits in the input — whole-word occurrences first.
// Ports React's `utils/locateParamText.ts`.
//
// Every walk that pins a completed or identified param to the text
// (`Segments`, `QueryBuilder`, the re-edit anchor and edit-mode insertion
// index) goes through here, so a short answer like a size "m" lands on the
// standalone "m" rather than the "m" of an earlier "Women's" — in the rendered
// chip and in the `{{SIZE_1}}` token sent to the server alike.

enum ParamTextLocator {
    /// First occurrence of `needle` in `text` at or after `from`, preferring a
    /// whole-word occurrence; falls back to the first occurrence of any kind,
    /// or `nil` when there is none. `accept` rejects occurrences the caller
    /// can't use (e.g. ones overlapping an existing chip or placeholder).
    ///
    /// The fallback keeps text with no word breaks (Chinese, Japanese) and an
    /// answer typed straight against other text locating exactly as before.
    /// Matching is case-sensitive, like the search it replaces.
    static func range(
        of needle: String,
        in text: String,
        from start: String.Index,
        accept: (Range<String.Index>) -> Bool = { _ in true }
    ) -> Range<String.Index>? {
        guard !needle.isEmpty, start <= text.endIndex else { return nil }
        var fallback: Range<String.Index>?
        var search = start
        while let candidate = text.range(of: needle, range: search..<text.endIndex) {
            if accept(candidate) {
                if isWholeWord(candidate, in: text, needle: needle) { return candidate }
                if fallback == nil { fallback = candidate }
            }
            guard candidate.lowerBound < text.endIndex else { break }
            search = text.index(after: candidate.lowerBound)
        }
        return fallback
    }

    /// A letter or digit — the characters a word is made of.
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// Joins the letters either side of it into one word: "Women's", "t-shirt".
    private static func isJoiner(_ character: Character) -> Bool {
        character == "'" || character == "\u{2019}" || character == "-"
    }

    /// True when `range` does not cut a word: a needle edge that is a letter
    /// or digit must not continue into the word outside the match. An edge
    /// that is itself punctuation or space ("$50", "-shirt") imposes nothing.
    private static func isWholeWord(
        _ range: Range<String.Index>,
        in text: String,
        needle: String
    ) -> Bool {
        if let first = needle.first, isWordCharacter(first),
           continuesWordBefore(range.lowerBound, in: text) {
            return false
        }
        if let last = needle.last, isWordCharacter(last),
           continuesWordAfter(range.upperBound, in: text) {
            return false
        }
        return true
    }

    /// Whether the character just before `index` continues the word the match
    /// starts in: a letter or digit, or a joiner with a letter or digit before
    /// it. So the "s" after the apostrophe of "Women's" is inside a word,
    /// while the "m" of "(m)" is not.
    private static func continuesWordBefore(_ index: String.Index, in text: String) -> Bool {
        guard index > text.startIndex else { return false }
        let previous = text.index(before: index)
        let character = text[previous]
        if isWordCharacter(character) { return true }
        guard isJoiner(character), previous > text.startIndex else { return false }
        return isWordCharacter(text[text.index(before: previous)])
    }

    /// Whether the character at `index` (just past the match) continues the
    /// word the match ends in: a letter or digit, or a joiner with a letter or
    /// digit after it.
    private static func continuesWordAfter(_ index: String.Index, in text: String) -> Bool {
        guard index < text.endIndex else { return false }
        let character = text[index]
        if isWordCharacter(character) { return true }
        let beyond = text.index(after: index)
        guard isJoiner(character), beyond < text.endIndex else { return false }
        return isWordCharacter(text[beyond])
    }
}
