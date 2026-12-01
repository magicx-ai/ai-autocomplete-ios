import Foundation

// `commitOnWordEnd`: while the option is on, a word the user is still typing
// never becomes a chip — neither a client exact match nor a server identified
// param. The word becomes a chip when it ends: a space, Return (submit), or a
// hardware-keyboard Tab. Split out of `AIAutocompleteController.swift` to keep
// that file under the `file_length` limit; mirrors vanilla's `isWordOpen`,
// `endTypedWord`, and `admitIdentified` in `AIAutocomplete.ts`.

extension AIAutocompleteController {

    /// Identified params held back because the word they end was still open,
    /// tagged with the text they were identified against.
    struct HeldIdentified {
        let text: String
        let candidates: [IdentifiedParamState]
    }

    /// True while `commitOnWordEnd` is on and the user is still typing the
    /// last word: the text is exactly what the last keystroke left, and it
    /// ends in a non-whitespace character.
    var isWordOpen: Bool {
        configuration.commitOnWordEnd && openWordText == text
    }

    /// Ends the word the user is typing: promotes an exact match for it and
    /// admits the identified params held back for it. Returns `true` when that
    /// made a chip or admitted an identified param.
    ///
    /// A no-op returning `false` unless
    /// ``Configuration/commitOnWordEnd`` is on and a word is open. The built-in
    /// views call it on a hardware-keyboard Tab, and ``submit()`` calls it
    /// first. Headless consumers that end a word some other way (their own key
    /// handling) call it directly.
    ///
    /// When it makes a chip it arms the typing debounce, as a keystroke that
    /// promotes would, so the next suggestions are fetched even though the
    /// text did not change.
    @discardableResult
    public func endTypedWord() -> Bool {
        guard isWordOpen else { return false }
        let held = heldIdentified
        heldIdentified = nil
        openWordText = nil
        let completedBefore = completedParams.map(\.id)
        let identifiedBefore = identifiedParams.map(\.id)
        promoteSyncExactMatchIfAny()
        if let held, held.text == text {
            admitIdentified(held.candidates)
        }
        refreshSegments()
        syncLocationMirror()
        let madeChip = completedParams.map(\.id) != completedBefore
        // Vanilla's fetch controller schedules a debounced fetch on every
        // `completedParams` change; `updateText` arms the same scheduler.
        if madeChip, editingParam == nil {
            scheduleDebouncedFetch()
        }
        return madeChip || identifiedParams.map(\.id) != identifiedBefore
    }

    /// Admits held identified params once the word they end has ended with
    /// whitespace — `newValue` is the held text plus only whitespace.
    func admitHeldIdentifiedIfWordEnded(_ held: HeldIdentified?, newValue: String) {
        guard let held, newValue.hasPrefix(held.text) else { return }
        let rest = newValue.dropFirst(held.text.count)
        guard !rest.isEmpty, rest.allSatisfy(\.isWhitespace) else { return }
        admitIdentified(held.candidates)
    }

    /// The identified candidates in a response's input, split: those the open
    /// word ends with are held until the word ends, the rest are returned to
    /// be admitted now. With no open word every candidate is returned.
    func admittingIdentified(
        from input: [InputItem],
        wordOpen: Bool
    ) -> [IdentifiedParamState] {
        let candidates = input
            .filter { $0.source == .identified && $0.state != .needConfirmation }
            .map { IdentifiedParamState(identified: $0) }
        guard wordOpen else { return candidates }
        let textNow = text.lowercased()
        let isHeldBack: (IdentifiedParamState) -> Bool = { textNow.hasSuffix($0.text.lowercased()) }
        heldIdentified = HeldIdentified(text: text, candidates: candidates.filter(isHeldBack))
        return candidates.filter { !isHeldBack($0) }
    }

    /// Appends the candidates that still locate cleanly in the current text.
    func admitIdentified(_ candidates: [IdentifiedParamState]) {
        let valid = Segments.reconcileIdentified(
            text: text,
            completedParams: completedParams,
            identifiedParams: candidates
        ).valid
        guard !valid.isEmpty else { return }
        identifiedParams.append(contentsOf: valid)
    }
}
