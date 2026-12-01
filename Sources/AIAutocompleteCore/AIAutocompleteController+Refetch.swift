import Foundation

// Post-selection request policy: every answered suggestion goes straight back
// to the server, plus the deferred suggestion-removal timer that decides how
// long the just-answered pill stays on screen while that request is in flight.
//
// Lives in its own file rather than in `AIAutocompleteController.swift` because
// that file is at the `file_length` limit; the two members here are the
// cohesive "what happens after a selection" slice.

extension AIAutocompleteController {

    // MARK: - Immediate fetch

    /// Fire a `/suggest` request immediately, bypassing both debounce tiers.
    ///
    /// Answering a suggestion is itself the signal the server conditions the
    /// next parameter on, so each selection sends its answer back rather than
    /// waiting for the typing scheduler. The scheduler cannot be the thing that
    /// issues it: it gates on a raw-query length delta (≥ 2 chars on the fast
    /// tier, ≥ 1 on the slow one), and a selection can move that length by less
    /// than that — `QueryBuilder` swaps the option's text for a `{{TYPE_N}}`
    /// token, so a long option can leave the query barely longer, or exactly
    /// the same length, as before.
    func fetchNow() {
        // Stand the debounced path down so this selection produces exactly one
        // request. `debounce.cancel()` is what actually accomplishes that: the
        // arms at the two selection call sites are defensive, not load-bearing.
        // MainActor serializes the whole path and there is no suspension point
        // between either arm and this call, so nothing can observe the flag set
        // in between.
        //
        // The CLEAR, by contrast, is load-bearing.
        // The JS core relies on its store draining subscribers synchronously,
        // so its scheduler has already seen the flag and stood down by the time
        // it calls `fetchNow`. There is no such drain here — after a selection
        // nothing re-enters `scheduleDebouncedFetch` before control returns to
        // the user (the input view suppresses its own change callback while
        // applying a model update, and both caret handlers early-return once
        // `editingParam` is nil). Left armed, the flag would therefore leak
        // past this selection and suppress the user's NEXT keystroke instead.
        //
        // The arms are kept rather than deleted. They are the flag's only
        // writers, so dropping them would leave `skipNextFetch` permanently
        // false and make `scheduleDebouncedFetch`'s consume branch dead code;
        // they also mirror the JS core, which arms it on the same paths, and
        // keep the suppression correct if a future edit ever introduces an
        // `await` between an arm and this call.
        debounce.cancel()
        skipNextFetch = false
        scheduleFetch()
    }

    // MARK: - Selection animation window

    /// Hold the ~170 ms selection window open. Purely visual: it keeps the
    /// just-selected suggestion on screen and withholds rendering the next
    /// pill / incoming response until it fades, and never gates the network
    /// call — the request fired by `fetchNow()` runs in parallel with it.
    func startSelectionAnimationTimer() {
        selectionAnimationTask?.cancel()
        selectionAnimationTask = Task { [weak self] in
            try? await Task.sleep(for: Self.selectionAnimationDuration)
            guard !Task.isCancelled, let self else { return }
            self.inSelectionAnimation = false
            self.selectionAnimationTask = nil
        }
    }

    // MARK: - Suggestion removal timer

    /// Decide how long the just-answered suggestion stays in `suggestions`.
    ///
    /// When `remaining > 0` a cached next-pill exists, so the consumed
    /// suggestion is dropped after the 170 ms selection window — that pill then
    /// becomes active and carries the loading state until the in-flight
    /// response replaces the whole set.
    ///
    /// When `remaining == 0` there is nothing cached to fall back to, so the
    /// consumed suggestion is deliberately left in place until the response
    /// lands: the input keeps showing it as the loading pill instead of falling
    /// back to a generic placeholder. (The dropdown no longer depends on this
    /// for its skeleton — `recordSkeletonMirror()` holds the answered rows
    /// across both cases; see `AIAutocompleteController+SkeletonMirror.swift`.)
    func scheduleSuggestionRemoval(consumed: Suggestion, remaining: Int) {
        suggestionRemovalTask?.cancel()
        suggestionRemovalTask = nil
        guard remaining > 0 else { return }

        let consumedType = consumed.parameter
        let consumedText = consumed.text
        let generation = responseGeneration
        suggestionRemovalTask = Task { [weak self] in
            try? await Task.sleep(for: Self.selectionAnimationDuration)
            guard !Task.isCancelled, let self else { return }
            self.suggestionRemovalTask = nil
            // A response landed while the streak was playing: it already
            // replaced `suggestions` wholesale, so there is nothing to prune.
            // This is now the COMMON path — a request fires on every selection,
            // and any response quicker than the 170 ms window gets here first.
            //
            // Bailing matters for correctness, not just for the redundant
            // mutation: the predicate below matches on `parameter`/`text`, and a
            // fresh set may legitimately contain a suggestion equal to the one
            // just consumed (a repeated param type, or the server re-offering
            // it). Removing that would delete a live server-supplied pill. The
            // JS core is protected here by object identity — `Suggestion` is a
            // value type, so this generation check is what carries the same
            // guarantee across.
            guard self.responseGeneration == generation else { return }
            self.suggestions.removeAll { $0.parameter == consumedType && $0.text == consumedText }
        }
    }
}
