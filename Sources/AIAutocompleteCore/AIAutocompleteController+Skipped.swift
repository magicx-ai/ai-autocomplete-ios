import Foundation

// The skip lifecycle: record a dismissed suggestion, drop it from the on-screen
// queue, and make sure the server hears about it. Split out of
// `AIAutocompleteController.swift` to keep that file under the `file_length`
// limit; mirrors React's `AIAutocomplete.skipActivePill()` plus
// `utils/skippedParams.ts`.
//
// The members here reach `internal` controller state (`suggestions`,
// `activeIndex`, `skippedParams`, `fetchNow()`) across the file boundary, same
// as the derived-state and refetch extensions.

extension AIAutocompleteController {

    /// Dismiss the active (unfilled) suggestion without filling it: it leaves
    /// the pill queue, the next pill becomes active, and the skip is recorded
    /// in ``skippedParams`` so every later request — and the submit result —
    /// carries it as a `completed_params` entry with `text: "skipped"`.
    /// Without that echo the server cannot tell the user declined the
    /// parameter and keeps suggesting it.
    ///
    /// Deduped by type: skipping the same type twice records one entry.
    ///
    /// Public because it is the headless skip affordance: the built-in UIs call
    /// it from the dropdown's skip button, and consumers rendering their own
    /// controls (Tier 2 / Tier 3) call it directly. Mirrors React's
    /// `skipActivePill()`, which the vanilla core exposes for the same reason.
    ///
    /// While cached pills remain no fetch is fired — the next pill is served
    /// from cache (the same rule ``selectOption(_:in:)`` follows) and the skip
    /// rides along on whatever request goes out next. When the skip consumes
    /// the last cached pill there is nothing left to show, so an immediate
    /// (undebounced) fetch goes out to ask the server for something else.
    /// Unlike a selection, which fetches on *every* answer so the next
    /// parameter is conditioned on it, a skip does not fetch on its own: a
    /// decline carries less signal than an answer, and skipping through several
    /// pills would otherwise cost a round-trip each.
    ///
    /// No-op when there is no actionable suggestion, and in two states where
    /// the head of `suggestions` is not what the user is looking at:
    ///
    /// - **Re-edit** (``editingParam`` non-nil) — the dropdown is driven by the
    ///   param being re-edited, not by `suggestions`, so skipping would
    ///   silently drop the head of the *queued* pills. An already answered
    ///   param isn't skippable.
    /// - **A calendar on a date the user wrote** (``editingIdentified``
    ///   non-nil) — the pill bar names that span's parameter, not the queued
    ///   head, so a skip would decline a question other than the one shown.
    /// - **The selection window** (``inSelectionAnimation``) — for ~170 ms
    ///   after a selection the answered suggestion is still at index 0 while
    ///   the fetch it triggered is in flight; skipping there would record the
    ///   answer the user just *gave* as declined.
    ///
    /// These guards live here rather than only in the views, so a consumer's
    /// custom skip control is safe too.
    public func skipActivePill() {
        dateRangeSelection = nil
        guard editingParam == nil, editingIdentified == nil, !inSelectionAnimation else { return }
        let actionable = actionableSuggestions
        // The traditional autocomplete header is not a question the user can decline.
        guard let skipped = actionable.first, !skipped.isTraditionalAutocomplete else { return }
        let remaining = actionable.count - 1

        // Remove the first match only: `removeAll` would also drop a later
        // duplicate of the same type + text, which is still the user's to skip.
        if let index = suggestions.firstIndex(where: {
            $0.parameter == skipped.parameter && $0.text == skipped.text
        }) {
            suggestions.remove(at: index)
        }
        // Matches React: the dropdown closes on its own once the last pill is
        // gone, and in `.manual` mode stays closed until the user taps again.
        pillTapped = remaining > 0
        activeIndex = -1

        if !skippedParams.contains(where: { $0.parameter == skipped.parameter }) {
            skippedParams.append(SkippedParamState(
                parameter: skipped.parameter,
                suggestionPlaceholder: skipped.text
            ))
        }

        if remaining == 0 { fetchNow() }
    }
}
