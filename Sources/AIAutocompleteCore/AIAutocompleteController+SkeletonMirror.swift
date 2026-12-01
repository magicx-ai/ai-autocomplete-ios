import Foundation

// The loading skeleton's "mirror": when the user answers, the dropdown holds on
// to the options that were on screen and draws *those* as its skeleton bars
// while the answer's request is in flight.
//
// Why it exists. An answer that still has a cached next pill drops the answered
// suggestion once the ~170 ms selection window closes, which makes the next pill
// active — and `filteredOptions` advances with it. The skeleton appears at
// exactly that moment, so without the mirror it would size itself from a list
// the user has never seen: a different row count and different bar widths than
// the options they just tapped. The dropdown visibly reshuffles as it starts
// loading, and again when the response lands.
//
// Ports the JS SDK's `skeletonMirror` (`selection/SelectionFlow.ts`) and the
// `dropdownOptions` / `dropdownSuggestion` derivations it feeds
// (`derive/state.ts`). Split into its own file rather than folded into
// `AIAutocompleteController+Derived.swift`, which is documented as pure — the
// recorder below mutates.
extension AIAutocompleteController {

    // MARK: - Recording

    /// Record the options currently on screen as the loading skeleton's mirror.
    ///
    /// Every answer path that goes through a *tap* calls this immediately
    /// *before* it mutates state, while ``filteredOptions`` still reads the list
    /// the user was looking at. It records nothing — and drops any mirror a
    /// previous answer left behind — for a picker answer (calendar or time
    /// wheel), which has no rows and so no skeleton form, or when there was no
    /// list on screen to mirror. In both cases the grid falls back to its
    /// cold-load placeholder bars.
    ///
    /// One answer path deliberately does *not* record: exact-match promotion
    /// while typing (`tryPromoteEdit()`). The JS SDK draws the same line — its
    /// `promotion/promote.ts` never touches the mirror, and only the tap paths
    /// in `SelectionFlow.ts` and `ReEditManager.ts` spread `skeletonMirror()`
    /// into the patch. A promotion happens as the user types rather than at a
    /// discrete tap, so there is no press window to bridge and the cold-load
    /// bars are the intended appearance on both platforms.
    func recordSkeletonMirror() {
        let onScreen = filteredOptions
        guard !activeFormatType.isPicker, !onScreen.isEmpty else {
            clearSkeletonMirror()
            return
        }
        skeletonOptions = onScreen
        // The same question the dropdown's pill bar is showing, which is also
        // what the grid keys its rows by — re-edit resolves to the edited
        // param's own pill rather than the upcoming ones.
        skeletonSuggestion = dropdownPillSuggestions.first
    }

    /// Drop the mirror. Called when the answer's request settles (``isLoading``
    /// falling), on a calendar answer, and from `stop()` / `reset()`.
    ///
    /// Guarded so the common case — any fetch that no answer recorded a mirror
    /// for — leaves observation untouched instead of publishing a no-op write.
    func clearSkeletonMirror() {
        guard skeletonOptions != nil || skeletonSuggestion != nil else { return }
        skeletonOptions = nil
        skeletonSuggestion = nil
    }

    // MARK: - Derived

    /// Whether the dropdown is drawing the mirrored skeleton right now: a
    /// recorded mirror plus a load the dropdown is actually rendering.
    ///
    /// Gating on ``inlineLoading`` rather than `isLoading` is what keeps the
    /// mirror invisible outside its window — during the selection animation the
    /// real options are still on screen, and once the response lands the mirror
    /// is released. A mirror that somehow outlived its fetch can therefore never
    /// show through.
    public var drawsSkeletonMirror: Bool {
        inlineLoading && skeletonOptions != nil
    }

    /// The rows the dropdown renders: the mirrored ``skeletonOptions`` while the
    /// skeleton is drawn, otherwise ``filteredOptions``.
    ///
    /// Rows are only interactive when ``inlineLoading`` is false — and then this
    /// *is* ``filteredOptions`` — so the mirror can never be selected from.
    ///
    /// Mirrors the JS SDK's `CoreDerivedState.dropdownOptions`.
    public var dropdownOptions: [SuggestionOption] {
        guard drawsSkeletonMirror, let mirrored = skeletonOptions else {
            return filteredOptions
        }
        return mirrored
    }

    /// The question the dropdown's rows belong to: ``skeletonSuggestion`` while
    /// the mirror is drawn, otherwise the active (or re-edited) pill.
    ///
    /// Holding it steady through the load is what keeps the skeleton keyed to
    /// the question it came from. Letting it follow the active pill would read
    /// as a new group the moment the next cached pill takes over, which resets
    /// the user's scroll position under the bars and then again when the
    /// response lands.
    ///
    /// Mirrors the JS SDK's `CoreDerivedState.dropdownSuggestion`.
    public var dropdownSuggestion: Suggestion? {
        guard drawsSkeletonMirror, let question = skeletonSuggestion else {
            return dropdownPillSuggestions.first
        }
        return question
    }
}
