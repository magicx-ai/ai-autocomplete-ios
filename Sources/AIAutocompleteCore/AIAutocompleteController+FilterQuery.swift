import Foundation

// Filter-query derivation over `AIAutocompleteController`'s reactive state:
// what the dropdown filters its options by, and what fetch suppression /
// exact-match promotion measure. Split out of `AIAutocompleteController.swift`
// to keep that file under the `file_length` limit; mirrors the React SDK's
// `derive/state.ts` + `utils/filtering.ts` split, which is the canonical
// source for this logic.
//
// Nothing here mutates state. The members these derivations read are
// `internal` rather than `private` purely so this extension can reach them
// across the file boundary.
extension AIAutocompleteController {

    /// Filter query the **dropdown display** should match against.
    ///
    /// What the user typed *is* the filter query, with one exception: retyping
    /// the placeholder's own lead-in ("Cre" of "Create a") is not filtering.
    /// That's the same rule the fetch scheduler applies before it suppresses a
    /// request (tdb.md §7.1), shared through
    /// `Filtering.isTypingPlaceholderPrefix` so the two cannot disagree.
    ///
    /// There is deliberately no "has a response landed yet" gate here. It would
    /// be dead code — the query only ever reaches the active suggestion's
    /// options, so before any response there are no suggestions and nothing to
    /// filter either way. The gate that used to sit here keyed off a non-empty
    /// `lastRawQuery`, which the mount fetch's *empty* raw query could never
    /// satisfy, so from an empty input filtering never switched on at all and
    /// every option stayed on screen while the user typed a prefix of one.
    func currentFilterQuery() -> String {
        let typingPlaceholderPrefix = effectiveFilterBaseForQuery() == 0
            && Filtering.isTypingPlaceholderPrefix(
                text: text,
                completedParamCount: completedParams.count,
                placeholderText: placeholder ?? ""
            )
        if typingPlaceholderPrefix { return "" }
        return rawFilterQuery()
    }

    /// The phrase being typed for the pill on screen: the text after the last
    /// completed param, or the re-edited param's own phrase while re-editing.
    /// Not the filter query: a response moves `filterBase` to the end of the
    /// text, and the filter query then reads `""` while the same word is
    /// still being typed. JS `livePhraseOf`.
    var livePhrase: String {
        if editingParam != nil, editingAnchor != nil { return optionQuery }
        let end = Segments.completedParamsEnd(text: text, completedParams: completedParams)
        return Self.substringUTF16(from: text, start: end, length: text.utf16.count - end) ?? ""
    }

    /// Filter query used for **fetch suppression and exact-match promotion** —
    /// the same extraction as ``currentFilterQuery()`` but without the
    /// placeholder-prefix exception.
    ///
    /// Suppression applies that rule itself, as its own separate §7.1
    /// condition; promotion deliberately doesn't, so an exact match still
    /// promotes while the typed text happens to be a prefix of the
    /// placeholder. Mirrors React, where `fetchController` calls
    /// `extractFilterQuery` directly.
    func rawFilterQuery() -> String {
        Filtering.extractFilterQuery(
            text: text,
            filterBase: effectiveFilterBaseForQuery(),
            isInProgress: filterInProgress
        )
    }

    /// The option the typed text matches exactly, for **fetch suppression and
    /// exact-match promotion**: the ``rawFilterQuery()`` compare, widened to
    /// the phrase from the cut word while the latest response carried
    /// `meta.phrase_exact_match` (see `Filtering.findTypedExactMatch`). Never
    /// used to filter the option list.
    func typedExactMatch(in options: [SuggestionOption]) -> SuggestionOption? {
        Filtering.findTypedExactMatch(
            in: options,
            text: text,
            filterBase: effectiveFilterBaseForQuery(),
            isInProgress: filterInProgress,
            phraseExactMatch: phraseExactMatch
        )
    }

    /// `filterBase` clamped to the current text, then promoted to the
    /// placeholder's length when the input still leads with the placeholder.
    private func effectiveFilterBaseForQuery() -> Int {
        Filtering.effectiveFilterBase(
            text: text,
            filterBase: min(filterBase, text.utf16.count),
            placeholderText: placeholder ?? ""
        )
    }
}
