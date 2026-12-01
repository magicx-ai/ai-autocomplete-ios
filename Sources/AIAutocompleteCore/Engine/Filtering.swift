import Foundation

// Pure client-side filtering helpers — option filter, exact-match, prefix
// overlap, filter-base / filter-query derivation. Mirrors React's
// `utils/filtering.ts`. All `Int` offsets here are UTF-16 code units,
// matching `UITextView` / `NSRange` (tdb.md §6.5).

enum Filtering {
    /// Returns the placeholder-aware filter base. When `filterBase` is 0
    /// and `text` starts with `placeholderText` (case-insensitive), the
    /// placeholder takes the filter-base role and its UTF-16 length is
    /// returned; otherwise `filterBase` passes through.
    static func effectiveFilterBase(
        text: String,
        filterBase: Int,
        placeholderText: String
    ) -> Int {
        if filterBase > 0 || placeholderText.isEmpty { return filterBase }
        if text.lowercased().hasPrefix(placeholderText.lowercased()) {
            return placeholderText.utf16.count
        }
        return filterBase
    }

    /// True while the user is still typing a prefix of the server-provided
    /// placeholder and hasn't completed a param yet.
    ///
    /// In that window the typed text is the user retyping the suggested
    /// lead-in ("Cre" of "Create a"), *not* a filter query — so the dropdown
    /// must not filter by it and the scheduler must not fetch on it. Shared by
    /// the dropdown's filter-query derivation (`currentFilterQuery`) and the
    /// fetch scheduler's smart suppression (`shouldSuppressFetch`) so the two
    /// cannot disagree about whether the user is filtering. Mirrors React's
    /// `isTypingPlaceholderPrefix`.
    static func isTypingPlaceholderPrefix(
        text: String,
        completedParamCount: Int,
        placeholderText: String
    ) -> Bool {
        completedParamCount == 0
            && !text.isEmpty
            && !placeholderText.isEmpty
            && placeholderText.lowercased().hasPrefix(text.lowercased())
    }

    /// Filter query in the region after `filterBase`.
    ///
    /// - `isInProgress == true`: full region (every keystroke counts).
    /// - `filterBase == 0` or prev char is a space: full region (clean
    ///   boundary).
    /// - Otherwise: skip until the first space to avoid filtering mid-word.
    ///
    /// Out-of-range / surrogate-straddling offsets return `""`.
    static func extractFilterQuery(
        text: String,
        filterBase: Int,
        isInProgress: Bool
    ) -> String {
        let utf16 = text.utf16
        guard filterBase >= 0, filterBase <= utf16.count else { return "" }

        let startUTF16 = utf16.index(utf16.startIndex, offsetBy: filterBase)
        guard let start = startUTF16.samePosition(in: text) else { return "" }
        let rawRegion = String(text[start...])

        let prevIsSpace: Bool = {
            guard filterBase > 0 else { return false }
            let prev = utf16.index(utf16.startIndex, offsetBy: filterBase - 1)
            return utf16[prev] == 32  // ASCII space; single UTF-16 code unit
        }()

        if isInProgress || filterBase == 0 || prevIsSpace {
            return rawRegion
        }

        guard let spaceRange = rawRegion.range(of: " ") else { return "" }
        return String(rawRegion[spaceRange.upperBound...])
    }

    /// Longest word-boundary-aligned suffix of `prefix` that matches a
    /// prefix of `optionText` (case-insensitive). Returns the UTF-16 code
    /// unit count to drop from the end of `prefix` to avoid duplication.
    /// Trailing whitespace is trimmed and internal whitespace runs are
    /// collapsed to single spaces before matching.
    static func findPrefixOverlap(prefix: String, optionText: String) -> Int {
        var trimmedEnd = prefix
        while let last = trimmedEnd.last, last.isWhitespace {
            trimmedEnd.removeLast()
        }
        let trimmed = trimmedEnd
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")

        if trimmed.isEmpty || optionText.isEmpty { return 0 }

        let words = trimmed.components(separatedBy: " ")
        let optionLower = optionText.lowercased()

        // Try the longest candidate first — greedy from the longest suffix.
        for start in 0..<words.count {
            let candidate = words[start...].joined(separator: " ")
            if optionLower.hasPrefix(candidate.lowercased()) {
                let suffixStartUTF16 = trimmed.utf16.count - candidate.utf16.count
                return prefix.utf16.count - suffixStartUTF16
            }
        }

        return 0
    }

    /// Case-insensitive substring filter. Non-tappable rows pass through
    /// unconditionally — they're display-only. Empty / whitespace-only
    /// queries return `options` unchanged.
    static func filter(
        _ options: [SuggestionOption],
        matching query: String
    ) -> [SuggestionOption] {
        var trimmed = query
        while let first = trimmed.first, first.isWhitespace {
            trimmed.removeFirst()
        }
        if trimmed.isEmpty { return options }
        let lower = trimmed.lowercased()
        return options.filter { !$0.isTappable || $0.text.lowercased().contains(lower) }
    }

    /// First tappable option whose text equals the trimmed `query`
    /// (case-insensitive), or `nil`. Drives exact-match promotion.
    static func findExactMatch(
        in options: [SuggestionOption],
        matching query: String
    ) -> SuggestionOption? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        let lower = trimmed.lowercased()
        return options.first { $0.isTappable && $0.text.lowercased() == lower }
    }

    /// The option the typed text matches exactly, or `nil`. Use it for the
    /// exact-match decision only (fetch suppression, response auto-match,
    /// sync promotion) — never to filter the option list.
    ///
    /// The filter query is compared first. With `phraseExactMatch` on (the
    /// latest response carried `meta.phrase_exact_match: true`), the phrase
    /// from the start of the word the response cut to the end of `text` is
    /// compared next. That second compare applies only when the user typed
    /// more after the cut word, so a lone first word never matches. Mirrors
    /// the JS SDK's `findTypedExactMatch`.
    static func findTypedExactMatch(
        in options: [SuggestionOption],
        text: String,
        filterBase: Int,
        isInProgress: Bool,
        phraseExactMatch: Bool
    ) -> SuggestionOption? {
        let query = extractFilterQuery(text: text, filterBase: filterBase, isInProgress: isInProgress)
        let match = findExactMatch(in: options, matching: query)
        if match != nil || !phraseExactMatch { return match }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }

        let utf16 = text.utf16
        guard filterBase > 0, filterBase <= utf16.count else { return nil }
        // No word was cut, so the phrase is the filter query itself.
        if query.utf16.count == utf16.count - filterBase { return nil }

        // Walk back from `filterBase` to the start of the word it sits in.
        var cutWordStart = utf16.index(utf16.startIndex, offsetBy: filterBase)
        while cutWordStart > utf16.startIndex {
            let prev = utf16.index(before: cutWordStart)
            if utf16[prev] == 32 { break }  // ASCII space; single UTF-16 code unit
            cutWordStart = prev
        }
        guard let start = cutWordStart.samePosition(in: text) else { return nil }
        return findExactMatch(in: options, matching: String(text[start...]))
    }
}
