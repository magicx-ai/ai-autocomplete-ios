import Foundation

// The typing path's request gate: the dual-tier debounce and the smart
// suppression that decide whether a keystroke reaches the server (tdb.md §7.1).
//
// Lives in its own file rather than in `AIAutocompleteController.swift` because
// that file is at the `file_length` limit; the three members here are the
// cohesive "should typing fetch?" slice. Requests that are not typing — a
// selection, a re-edit, the last skip — bypass this gate through `fetchNow()`
// (see `AIAutocompleteController+Refetch.swift`).

extension AIAutocompleteController {

    /// Handles `skipNextFetch` at the schedule gate so it suppresses both
    /// debounce tiers atomically — putting it inside the per-tier attempt
    /// would let the slow timer find the flag already cleared by fast.
    /// `internal` so controller extensions that mutate `text` can schedule
    /// through the same gate.
    func scheduleDebouncedFetch() {
        debounce.cancel()
        // Every path that changes the text lands here, so a pill that just came
        // on screen (or left) reaches the consumer without waiting a turn.
        syncOptionSource()
        if skipNextFetch {
            skipNextFetch = false
            return
        }
        debounce.schedule(
            fast: { [weak self] in self?.attemptFetch(minDiff: 2) ?? false },
            slow: { [weak self] in self?.attemptFetch(minDiff: 1, anyChange: true, refreshProducts: true) ?? false }
        )
    }

    /// Bound to a debounce tier. Returns `true` when a fetch goes out —
    /// `DebounceScheduler` uses that to cancel the sibling timer.
    ///
    /// `anyChange` (the slow tier) relaxes the length-delta rule to "the raw
    /// query differs from what the server last saw", so a same-length
    /// replacement — a paste or select-all-and-type, `"merino"` → `"size m"` —
    /// still reaches the server. Mirrors the JS SDK's slow debounce tick.
    ///
    /// `refreshProducts` (also the slow tier) lets the request out past the
    /// filter-zone hold while the product strip has cards, so the cards narrow
    /// to what is being typed instead of standing for an older query.
    func attemptFetch(minDiff: Int, anyChange: Bool = false, refreshProducts: Bool = false) -> Bool {
        // Empty input still wants a refresh round-trip — there's no
        // char-diff to evaluate but the cold-start suggestions need to land.
        if text.isEmpty, completedParams.isEmpty {
            scheduleFetch()
            return true
        }

        // A consumer override that owns the active pill is asked in place of
        // the server, on this same tick (JS `consumerTick`). Owning it without
        // a new ask leaves the slow timer to re-check, as a sub-threshold delta
        // does for the server.
        if let spent = optionSourceTickOutcome(minDiff: minDiff) { return spent }

        if shouldSuppressFetch(refreshingProducts: refreshProducts && !products.isEmpty) { return false }

        let built = QueryBuilder.build(text: text, completedParams: completedParams)
        let nextRawLen = built.rawQuery.utf16.count
        let lastRawLen = lastRawQuery.utf16.count
        let isDeleting = nextRawLen < lastRawLen
        let charDiff = abs(nextRawLen - lastRawLen)
        let changed = anyChange && built.rawQuery != lastRawQuery

        guard isDeleting || charDiff >= minDiff || changed else { return false }
        scheduleFetch()
        return true
    }

    /// Two smart-suppression conditions (the third, `skipNextFetch`, lives
    /// at the schedule site): typing along with the server placeholder, or
    /// tappable matches exist with no exact match. `refreshingProducts` lifts
    /// the second one (JS `shouldRefreshProducts`); an open multi_select
    /// question still waits.
    func shouldSuppressFetch(refreshingProducts: Bool = false) -> Bool {
        // Same predicate the dropdown's `currentFilterQuery()` uses to decide
        // the typed text isn't a filter query, so the two can't disagree.
        if Filtering.isTypingPlaceholderPrefix(
            text: text,
            completedParamCount: completedParams.count,
            placeholderText: placeholder ?? ""
        ) {
            return true
        }

        // Completions refresh while the word is typed, so they never gate a request.
        guard let active = activeSuggestion, !active.isTraditionalAutocomplete else { return false }
        // A picker pill (a calendar or the time wheel) shows the picker, so
        // typing filters nothing: the
        // options this gate consults never reach the screen, and letting them
        // suppress the request would strand the user with no round-trip at all.
        //
        // Resolved from `active` — the suggestion whose options are consulted
        // below — and NOT from `activeFormatType`, which switches to the param
        // being re-edited. A debounce armed just before the user taps a
        // completed param fires with both set, and the two can name different
        // pills. Same rule as the §7.3 post-response check.
        guard !FormatType.resolve(active).isPicker else { return false }
        let query = rawFilterQuery()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let activeOptions = active.options ?? []
        // An open multi_select question waits while the phrase still matches
        // any option, exact or not: an exact match narrows the list to pick
        // from, it does not answer the question (Done does).
        if multiSelectView != nil { return !Filtering.filter(activeOptions, matching: query).isEmpty }
        let tappableFiltered = Filtering.filter(activeOptions, matching: query)
            .filter(\.isTappable)
        // An open word can't become a chip yet, so it isn't an exact match.
        let hasExactMatch = !isWordOpen && typedExactMatch(in: activeOptions) != nil
        return !tappableFiltered.isEmpty && !hasExactMatch && !refreshingProducts
    }
}
