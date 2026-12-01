import Foundation
import Observation

// The controller's half of `optionOverrides`: which pill the consumer is being
// asked about, and what happens when it answers. The asking itself — cadence,
// cancellation, the miss memory — lives in `OptionSourceController`. Mirrors
// the JS SDK's `optionSourceController` wiring in `AIAutocomplete.ts` and the
// `optionSearch` half of `derive/state.ts`.

public extension AIAutocompleteController {

    /// The phrase the pill on screen's options are filtered by, trimmed — or,
    /// during a re-edit, the replacement typed so far. `""` when nothing has
    /// been typed for the pill yet. This is the query an ``OptionOverride`` is
    /// asked with. JS `optionQuery`.
    var optionQuery: String {
        optionFilterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True while the consumer's ``OptionOverride`` for the pill on screen has
    /// been asked and hasn't answered yet. The dropdown shows its loading
    /// skeleton for this exactly as it does for ``isLoading``; a custom UI
    /// should treat it the same way. Never true for a pill without an
    /// override, nor for one whose override answered within a couple of
    /// frames. JS `isSearchingOptions`.
    var isSearchingOptions: Bool {
        guard let search = optionSearch, search.isLoading else { return false }
        return search.parameter == optionSourceParameter
    }
}

extension AIAutocompleteController {

    // MARK: - Derived

    /// The parameter of the pill on screen — the re-edited param's, or the
    /// active suggestion's. Tells an `optionSearch` that describes the pill in
    /// front of the user from one left over from another.
    var optionSourceParameter: String? {
        if let editing = editingParam, editingAnchor != nil { return editing.suggestionParameter }
        return activeSuggestion?.parameter
    }

    /// The options the pill on screen offers before the typed phrase is
    /// applied.
    var optionSourceOptions: [SuggestionOption] {
        if let editing = editingParam, editingAnchor != nil { return editing.options }
        return activeSuggestion?.options ?? []
    }

    /// Whether the consumer answered for exactly the phrase on screen. Its
    /// answer was produced FOR that phrase, so re-filtering it by substring
    /// would drop a fuzzy or synonym match ("St Kilda" for "mel"). Any other
    /// phrase — the user typed on since — filters the last answer locally
    /// until the next one lands, so the list never sits stale for the length
    /// of a debounce window.
    var optionSourceAnsweredCurrentQuery: Bool {
        guard let search = optionSearch, !search.isLoading else { return false }
        return search.parameter == optionSourceParameter && search.query == optionQuery
    }

    // MARK: - Which pill is asked

    /// The pill the consumer is asked about, or `nil` when no override owns
    /// what's on screen.
    func optionSourceTarget() -> OptionSourceController.Target? {
        guard let pill = optionSourcePill() else { return nil }
        return OptionSourceController.Target(
            mode: pill.mode, key: pill.key, parameter: pill.parameter, suggestion: pill.suggestion, query: optionQuery
        )
    }

    /// The pill an override owns, without the typed phrase — what decides
    /// whether a new pill came on screen. Reads no text, so the observation
    /// loop below doesn't wake on every keystroke.
    private func optionSourcePill() -> OptionSourcePill? {
        guard !optionSource.isEmpty else { return nil }
        // An identified span being answered is not a pill and has no options.
        guard editingIdentified == nil else { return nil }
        // A date, a span, a time or an option-less location is answered with a
        // picker; the options, the consumer's or the server's, are never on
        // screen, so there is nothing to ask for. (An overridden location
        // already resolves to `.options`.)
        guard !activeFormatType.isPicker else { return nil }

        if let editing = editingParam, editingAnchor != nil {
            guard optionSource.hasOverride(editing.suggestionParameter) else { return nil }
            let suggestion = Suggestion(
                parameter: editing.suggestionParameter,
                text: editing.suggestionPlaceholder,
                required: true,
                options: editing.options,
                type: editing.type
            )
            return OptionSourcePill(
                mode: .edit, key: "edit:\(editing.id.uuidString)",
                parameter: editing.suggestionParameter, suggestion: suggestion
            )
        }

        guard let active = activeSuggestion, !active.isTraditionalAutocomplete,
              optionSource.hasOverride(active.parameter) else { return nil }
        // `Suggestion` is a value type, so the JS core's object identity has no
        // counterpart: the key identifies the pill instead. The response
        // generation moves whenever the whole set is replaced, and the count
        // moves when one is answered or skipped — together they separate "this
        // pill just became active" from "the same pill, with the consumer's
        // answer written into it".
        let key = "pill:\(responseGeneration):\(suggestions.count):\(active.parameter):\(active.text)"
        return OptionSourcePill(mode: .pill, key: key, parameter: active.parameter, suggestion: active)
    }

    // MARK: - Driving the source

    /// Wires the source to the controller and starts watching for pills.
    /// Called once from `init`; does nothing without overrides.
    func startOptionSource() {
        guard !optionSource.isEmpty else { return }
        optionSource.onCommit = { [weak self] target, answer in
            self?.applyOptionSourceAnswer(answer, for: target)
        }
        optionSource.onSearchChange = { [weak self] search in
            guard let self, self.optionSearch != search else { return }
            self.optionSearch = search
        }
        watchOptionSourcePill()
    }

    /// The JS core syncs from a store subscription, so every write that puts
    /// a new pill on screen asks at once. Here the pill's identity is tracked
    /// with `withObservationTracking` and re-armed after every change; the
    /// re-check runs on the next main-actor turn, once the change has
    /// committed. The hot paths (an applied response, a keystroke, entering or
    /// leaving a re-edit) also sync directly, so this is the catch-all for the
    /// rest: a skip, a selection's pill removal, a reorder, an identified-date
    /// pick.
    private func watchOptionSourcePill() {
        withObservationTracking {
            _ = optionSourcePill()?.key
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncOptionSource()
                self.watchOptionSourcePill()
            }
        }
    }

    /// Ask for the pill on screen if it just arrived, or release the previous
    /// one. Cheap and idempotent — an unchanged pill is not re-asked.
    func syncOptionSource() {
        guard !optionSource.isEmpty else { return }
        optionSource.sync(target: optionSourceTarget())
    }

    /// The consumer's half of a debounce tick: an override that owns the
    /// active pill is asked in place of the server, on this same tick.
    /// `true` when the tick was spent on an ask, `false` when the override owns
    /// the pill without asking again, `nil` when the server's gates decide.
    func optionSourceTickOutcome(minDiff: Int) -> Bool? {
        guard !optionSource.isEmpty else { return nil }
        switch optionSource.tick(target: optionSourceTarget(), minDiff: minDiff) {
        case .asked: return true
        case .owns: return false
        case .no: return nil
        }
    }

    /// Run the gates now, off-timer, with the slow tick's any-change rule.
    /// Used when a consumer override has just answered empty for the typed
    /// phrase: the server is the fallback for it, and the pending timers are
    /// dropped so they don't issue the same request twice.
    func attemptFetchNow() {
        debounce.cancel()
        // The same stand-down `scheduleDebouncedFetch` honours: a selection or
        // reset that set this flag issues its own request.
        if skipNextFetch {
            skipNextFetch = false
            return
        }
        _ = attemptFetch(minDiff: 1, anyChange: true)
    }

    /// Store an answer against the pill it was asked for, then follow it up:
    /// promotion when there is something to promote, the server when there
    /// isn't.
    func applyOptionSourceAnswer(_ answer: [SuggestionOption], for target: OptionSourceController.Target) {
        // The pill may have been answered, skipped or replaced while the
        // consumer was working; its answer belongs to the pill it was asked
        // about and nothing else.
        guard let live = optionSourceTarget(), live.key == target.key else { return }

        switch target.mode {
        case .edit:
            guard let editing = editingParam else { return }
            editingParam = editing.replacingOptions(answer)
        case .pill:
            guard let index = suggestions.firstIndex(where: {
                $0.parameter == target.parameter && $0.text == target.suggestion.text
            }) else { return }
            suggestions[index] = suggestions[index].replacingOptions(answer)
        }
        // A response delivers an overridden pill empty, so the consumer's first
        // answer is what has "delivered options": from then on a pending ask
        // holds the dropdown open with its skeleton, as a pending request does.
        if !hasDeliveredOptions, !filteredOptions.isEmpty {
            hasDeliveredOptions = true
        }

        followUpOptionSourceAnswer(isEmpty: answer.isEmpty, for: target)
    }

    /// Promotion when there is something to promote, the server when there
    /// isn't.
    private func followUpOptionSourceAnswer(isEmpty: Bool, for target: OptionSourceController.Target) {
        switch (target.mode, isEmpty) {
        // The user may have typed the whole option while the override was
        // answering; the keystroke path already ran and found nothing to
        // promote.
        case (.edit, false): tryPromoteEdit()
        case (.pill, false): promoteSyncExactMatchIfAny()
        // The override has nothing for the typed phrase, so the server gets it
        // — through the scheduler's own gates, which is what keeps an empty
        // default list ("" answered empty) from re-requesting what the server
        // just sent.
        case (.pill, true): if !target.query.isEmpty { attemptFetchNow() }
        // A re-edit's miss is the no-match exit's to judge: it leaves the edit
        // and fetches itself (JS runs it on every store change).
        case (.edit, true): maybeExitReEditOnNoMatch()
        }
    }
}

/// The pill an override owns, without the typed phrase.
struct OptionSourcePill {
    let mode: OptionSourceController.Mode
    let key: String
    let parameter: String
    let suggestion: Suggestion
}
