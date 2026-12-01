import Foundation

// Pure derivations over `AIAutocompleteController`'s reactive state — the
// values Tier 1 / Tier 2 views read via observation. Split out of
// `AIAutocompleteController.swift` to keep that file under the `file_length`
// limit; mirrors the React SDK's separate `derive/` module (`derive/state.ts`,
// `derive/dropdown.ts`), which is the canonical source for this logic.
//
// Nothing here mutates state. The members these derivations read are `internal`
// rather than `private` purely so this extension can reach them across the file
// boundary.
extension AIAutocompleteController {

    // MARK: - Derived state

    /// The unfilled-parameter pills to surface alongside the dropdown (the
    /// dropdown's pill bar under `pillPlacement == .dropdown`). Normally the
    /// server's unfilled `suggestions`; in re-edit mode it's the single param
    /// being re-edited, reconstructed as its source suggestion — so the bar
    /// shows the pill whose cached options `filteredOptions` is currently
    /// displaying, not the upcoming pills the user hasn't reached yet. While a
    /// calendar answers a span the user wrote themselves it is likewise the
    /// single synthetic pill for that identified param.
    public var dropdownPillSuggestions: [Suggestion] {
        if let editing = editingParam {
            // `required: true` mirrors React's synthetic re-edit pill
            // (useAIAutocomplete's `dropdownPill`): the source suggestion's
            // flag isn't cached on `CompletedParamState`, and the param being
            // re-edited is by definition the one being filled.
            return [Suggestion(
                parameter: editing.suggestionParameter,
                text: editing.suggestionPlaceholder,
                required: true,
                options: editing.options,
                type: editing.type
            )]
        }
        if let identified = editingIdentified {
            // Answering a span the user wrote themselves: the pill names the
            // parameter the server matched the span to, so the calendar isn't
            // labelled with whatever the user hasn't reached yet. There is no
            // source suggestion to borrow a phrase from — only the wire parameter —
            // so the parameter is read back into words rather than shown raw.
            //
            // `options: []` because a calendar, not a list, answers this param:
            // the visible month's cells come from `filteredOptions`, which
            // `dateView` already redirects to `DateGrid`.
            return [Suggestion(
                parameter: identified.parameter,
                text: Self.identifiedLabel(for: identified.parameter),
                required: true,
                options: []
            )]
        }
        return suggestions
    }

    /// Tappable-filtered options for the active suggestion (or, in
    /// re-edit mode, the editing param). Empty when neither is set.
    ///
    /// In re-edit mode: the full cached list is shown until the user
    /// starts typing (which drops the bold from `completedParams`); from
    /// that point the edit-range text becomes the filter query.
    public var filteredOptions: [SuggestionOption] {
        // A date pill answers with a calendar, so the options the server still
        // sends for it are replaced wholesale by the visible month's cells —
        // including the `showNonTappableOptions` filter below, which the
        // calendar deliberately ignores: its padding cells are non-tappable
        // but structural (they are what puts the 1st under the right weekday),
        // and honoring that option here would collapse the grid's alignment.
        // See `AIAutocompleteController+DateView.swift`.
        if let view = dateView {
            return DateGrid.options(for: view, parameter: calendarParameter, format: calendarType?.dateFormat)
        }
        // A time pill answers with the time wheel, which is not a list: its
        // options never reach the screen (they only pick where the wheel
        // opens — see `TimeOfDay.initial`), and it is moved and committed
        // through `stepTime` / `commitTime` rather than walked by index.
        // A location pill answers with the search field, whose results are
        // walked and committed through `moveLocationHighlight` / `commitLocation`.
        if activeFormatType == .time || activeFormatType == .location { return [] }

        let query = optionFilterQuery
        var result: [SuggestionOption]
        if let editing = editingParam, editingAnchor != nil {
            result = Filtering.filter(editing.options, matching: query)
        } else if let active = activeSuggestion, active.isTraditionalAutocomplete {
            // Completions already answer the typed word; the next response refreshes them.
            result = active.options ?? []
        } else if let active = activeSuggestion {
            // No consumer code runs from here: an `optionOverrides` entry
            // answers through `OptionSourceController`, which writes its result
            // into the suggestion's own `options`.
            result = Filtering.filter(active.options ?? [], matching: query)
        } else {
            result = []
        }

        // A consumer answer produced for exactly this phrase is shown as-is:
        // re-filtering it by substring would drop a fuzzy or synonym match.
        if optionSourceAnsweredCurrentQuery {
            result = optionSourceOptions
        }

        // Consumer-controlled visibility of non-tappable (header /
        // informational) options. Stripping them here keeps exact-match
        // promotion and dropdown rendering consistent (matches React's
        // `deriveAll`, which filters before anything downstream reads them).
        guard configuration.showNonTappableOptions else {
            return result.filter(\.isTappable)
        }
        return result
    }

    /// The text the dropdown's options are being filtered by right now — what
    /// ``filteredOptions`` matches against. In re-edit mode it's the text typed
    /// into the edit range (empty until the user starts typing); otherwise the
    /// typed text after the last completed param. Empty with no active pill.
    ///
    /// Views use it for the live-match cue: an option whose text *starts with*
    /// this query is the one the user is typing toward.
    public var optionFilterQuery: String {
        if let editing = editingParam, let anchor = editingAnchor {
            guard !completedParams.contains(where: { $0.id == editing.id }) else { return "" }
            let caret = caretOffset ?? anchor
            return Self.substringUTF16(from: text, start: anchor, length: max(0, caret - anchor)) ?? ""
        }
        return activeSuggestion == nil ? "" : currentFilterQuery()
    }

    /// Whether the dropdown should be visible right now. Pure derivation over
    /// the current state — the Tier 1 / Tier 2 views read it via observation.
    /// Mirrors the React SDK's `computeDropdownVisibility` contract:
    ///
    /// - **Re-edit:** open iff cached options match; focus-gated only when
    ///   `closeDropdownOnBlur` is on. The caret / manual gates don't apply.
    /// - **Focus gate:** `isFocused || isDropdownHeld`, so a dropdown held
    ///   through a keyboard dismissal stays open while the input is blurred.
    /// - **`.auto`:** open on focus when the caret is at the end of the input
    ///   (trailing whitespace ignored, so a just-selected option's trailing
    ///   space and word-boundary pauses keep it open). A load keeps it open
    ///   only *after* options have been delivered once (`hasDeliveredOptions`)
    ///   — there is no initial loading state, so the first load shows nothing
    ///   until options arrive.
    /// - **`.manual`:** open only after a pill tap.
    /// - **`.hidden`:** never.
    public var isDropdownOpen: Bool {
        let hasOptions = !filteredOptions.isEmpty
        // Keep the dropdown open when the active pill simply has no options (the
        // server returned a suggestion whose option set is empty, or whose only
        // options are non-tappable and hidden) so the pill chip stays visible —
        // as opposed to options that exist but were filtered away by the typed
        // query, which still closes the dropdown. Only under `.dropdown` pill
        // placement: the chip this keeps visible lives in the dropdown's pill
        // bar. With `.inline` pills the chip is already in the input, so holding
        // the dropdown open would render an empty box.
        //
        // The time wheel and the location search field are the pill's content:
        // they have no options by design, so they hold the panel open under
        // either placement.
        let hasPillContent = hasOptions || timeView != nil || locationView != nil ||
            (configuration.pillPlacement == .dropdown && activePillHasNoOptions)
        // Either half of the panel holds it open: options filtered to nothing
        // must not take the product strip down with them. Only the content test
        // widens — `.manual` still waits for a pill tap and `.hidden` still
        // never opens (JS `computeDropdownVisibility`).
        let hasContent = hasPillContent || !products.isEmpty
        // A fetch keeps the dropdown open only once options have been seen, so
        // the initial cold load doesn't surface an empty/skeleton-only dropdown.
        // A pending consumer search holds the panel open the way a pending
        // request does: the skeleton it shows needs somewhere to be.
        let loadingWithHistory = (isLoading || isSearchingOptions) && hasDeliveredOptions
        // A date pick gates like a re-edit. The caret is parked inside the
        // user's own words — mid-sentence for "fly to vegas on september 5th
        // and back friday" — so the caret-at-end rule below would close the
        // panel the instant the tap opened it, and the calendar would never
        // appear for any span that isn't the last thing in the input.
        let inEditMode = (editingParam != nil && editingAnchor != nil) || editingIdentified != nil

        // A held dropdown survives the blur of a keyboard dismissal;
        // see AIAutocompleteController+HoldOpen.swift.
        // The location field inside the dropdown counts as focus.
        let focusGate = configuration.closeDropdownOnBlur ? (isWidgetFocused || isDropdownHeld) : true

        if inEditMode {
            return hasContent && focusGate
        }

        switch configuration.dropdownTrigger {
        case .auto:
            return (hasContent || loadingWithHistory) && focusGate && isCaretAtEnd
        case .manual:
            return (hasContent || loadingWithHistory) && pillTapped
        case .hidden:
            return false
        }
    }

    /// Whether the active pill's underlying option set is genuinely empty — the
    /// server (or an override) returned a suggestion with no options to choose
    /// from — as opposed to options that exist but were filtered away by the
    /// typed query. Drives `hasPillContent` in `isDropdownOpen` so the dropdown
    /// stays open and the pill chip stays visible even when there's nothing to
    /// pick. Mirrors the React SDK's `deriveAll` `activePillHasNoOptions`.
    ///
    /// The pill's *effective* option set honors `showNonTappableOptions`: when
    /// it's off the dropdown hides non-tappable hint rows, so a pill whose only
    /// options are non-tappable has nothing to render and is treated as having
    /// none. The pill's stored (unfiltered) options are what's measured, so
    /// "nothing matched the query" (dropdown closes) stays distinct from "this
    /// pill has no options" (dropdown stays open). An override that answered
    /// empty for a typed phrase counts as the latter.
    private var activePillHasNoOptions: Bool {
        let hideNonTappable = !configuration.showNonTappableOptions
        func countsAsOption(_ option: SuggestionOption) -> Bool {
            hideNonTappable ? option.isTappable : true
        }

        if let editing = editingParam, editingAnchor != nil {
            return editing.options.allSatisfy { !countsAsOption($0) }
        }

        // An active suggestion with empty text is a not-ready / half-formed server
        // response. It doesn't render as a pill (the pill bar drops empty-text
        // suggestions — see `PillTextView.unfilledSuggestions`), so treating it as
        // "an active pill with no options" would hold the dropdown open with
        // nothing to show: an empty, tiny card under `.dropdown` pill placement.
        // It isn't a real active pill, so bail.
        guard let active = activeSuggestion,
              !active.text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        // An override that answered empty counts as "no options": the chip
        // staying up tells the user which parameter their text is going to.
        return (active.options ?? []).allSatisfy { !countsAsOption($0) }
    }

    /// True when `caretOffset` is unset or sits at/after the last
    /// non-whitespace character — the "caret at end" gate. Trailing
    /// whitespace is ignored to match React's `text.replace(/\s+$/, "")`.
    private var isCaretAtEnd: Bool {
        guard let caret = caretOffset else { return true }
        return caret >= Self.trailingTrimmedUTF16Count(text)
    }
}
