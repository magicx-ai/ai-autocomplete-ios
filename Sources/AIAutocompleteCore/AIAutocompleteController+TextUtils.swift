import Foundation

// UTF-16 string helpers shared by the controller and its extensions.
//
// Split out of `AIAutocompleteController.swift` verbatim to keep that file
// under the `file_length` limit; the bodies are unchanged, and the three that
// were `private` are now `internal` purely because they live across a file
// boundary. Everything here is a pure function of its arguments, bar
// `selectionOverlap`, which only reads `text` / `completedParams` — the state
// machine itself stays in the main file.
//
// UTF-16 offsets (rather than `String.Index`) are the currency throughout the
// SDK because `UITextView` selection ranges and the React SDK's string offsets
// are both UTF-16, so the ports agree unit for unit.
extension AIAutocompleteController {

    /// The UTF-16 offset range of the last (case-insensitive) occurrence of
    /// `needle` in `haystack`, or nil. The range spans the units the match
    /// actually covers in `haystack`, which can differ from `needle.utf16.count`
    /// under Unicode case folding (e.g. "ß" ↔ "SS") — so callers slice the real
    /// matched text rather than a needle-length approximation.
    static func utf16Range(ofLast needle: String, in haystack: String) -> Range<Int>? {
        guard let range = haystack.range(of: needle, options: [.backwards, .caseInsensitive]),
              let lowerInUTF16 = range.lowerBound.samePosition(in: haystack.utf16),
              let upperInUTF16 = range.upperBound.samePosition(in: haystack.utf16) else {
            return nil
        }
        let start = haystack.utf16.distance(from: haystack.utf16.startIndex, to: lowerInUTF16)
        let end = haystack.utf16.distance(from: haystack.utf16.startIndex, to: upperInUTF16)
        return start..<end
    }

    /// UTF-16 length of `source` after dropping trailing whitespace — the
    /// "caret at end" comparison length. Matches React's
    /// `text.replace(/\s+$/, "").length` (JS string length is UTF-16 units).
    static func trailingTrimmedUTF16Count(_ source: String) -> Int {
        var end = source.endIndex
        while end > source.startIndex {
            let prev = source.index(before: end)
            guard source[prev].isWhitespace else { break }
            end = prev
        }
        return source[source.startIndex..<end].utf16.count
    }

    /// Drops the last `count` UTF-16 code units. Returns `source` unchanged
    /// on out-of-range counts or surrogate-pair boundaries.
    static func dropTrailingUTF16(_ count: Int, from source: String) -> String {
        guard count > 0, count <= source.utf16.count else { return source }
        let utf16 = source.utf16
        let cutoff = utf16.index(utf16.endIndex, offsetBy: -count)
        guard let cutoffInString = cutoff.samePosition(in: source) else { return source }
        return String(source[..<cutoffInString])
    }

    /// Slices `length` UTF-16 code units starting at `start`. `nil` on
    /// out-of-range or surrogate-pair boundaries.
    static func substringUTF16(from source: String, start: Int, length: Int) -> String? {
        let utf16 = source.utf16
        guard start >= 0, length >= 0, start + length <= utf16.count else { return nil }
        let lower = utf16.index(utf16.startIndex, offsetBy: start)
        let upper = utf16.index(lower, offsetBy: length)
        guard let lowerS = lower.samePosition(in: source),
              let upperS = upper.samePosition(in: source) else { return nil }
        return String(source[lowerS..<upperS])
    }

    /// UTF-16 units to drop from the end of the selection `prefix` so it
    /// doesn't duplicate the start of `optionText` — `Filtering.findPrefixOverlap`
    /// restricted to the text AFTER the last completed param. A completed
    /// param is an earlier answer, not the start of this one: letting the
    /// overlap reach into it deleted a size "m" chip when "mesh" was picked,
    /// leaving the "m" of "mesh" as the size and "esh" as plain text. The
    /// overlap counts from the end, so it applies to the full prefix unchanged.
    /// Ports the `completedParamsEnd` guard in React's `SelectionFlow.ts`.
    func selectionOverlap(prefix: String, optionText: String) -> Int {
        let answeredEnd = min(
            Segments.completedParamsEnd(text: text, completedParams: completedParams),
            prefix.utf16.count
        )
        let unanswered = Self.substringUTF16(
            from: prefix, start: answeredEnd, length: prefix.utf16.count - answeredEnd
        ) ?? prefix
        return Filtering.findPrefixOverlap(prefix: unanswered, optionText: optionText)
    }

    /// UTF-16 units to drop from the end of the selection `prefix` because
    /// they name the picked place without spelling the start of its text
    /// ("sfo" for "San Francisco International Airport (SFO)", "malaga" for
    /// "Málaga"); like ``selectionOverlap(prefix:optionText:)``, only the text
    /// after the last completed param counts. JS `SelectionFlow`'s
    /// `placeNameOverlap` fallback.
    func placeNameOverlap(prefix: String, option: SuggestionOption) -> Int {
        let answeredEnd = min(
            Segments.completedParamsEnd(text: text, completedParams: completedParams),
            prefix.utf16.count
        )
        let unanswered = Self.substringUTF16(
            from: prefix, start: answeredEnd, length: prefix.utf16.count - answeredEnd
        ) ?? prefix
        return LocationSearch.placeNameOverlap(typed: unanswered, option: option)
    }

    /// UTF-16 code unit at `offset`, or `nil` when out of range.
    static func utf16CodeUnit(at offset: Int, in source: String) -> UInt16? {
        let utf16 = source.utf16
        guard offset >= 0, offset < utf16.count else { return nil }
        let idx = utf16.index(utf16.startIndex, offsetBy: offset)
        return utf16[idx]
    }

    /// The suggestion's lead-in followed by one space, ready to type before a
    /// picked date — or `""` when there is none, the typed text already ends
    /// with those words, or the option text starts with them. Words compare
    /// case-insensitively; the lead-in's inner whitespace collapses to single
    /// spaces. Mirrors the JS SDK's `leadInToType` in `SelectionFlow.ts`.
    static func leadInToType(_ leadIn: String?, prefix: String, optionText: String) -> String {
        func words(_ source: String) -> [String] {
            source.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        }
        let lead = words(leadIn ?? "")
        guard !lead.isEmpty else { return "" }
        if words(prefix).suffix(lead.count).elementsEqual(lead)
            || words(optionText).prefix(lead.count).elementsEqual(lead) {
            return ""
        }
        let joined = (leadIn ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return joined + " "
    }
}
