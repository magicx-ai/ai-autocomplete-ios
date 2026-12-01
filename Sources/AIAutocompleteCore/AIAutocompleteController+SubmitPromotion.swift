import Foundation

// Submit-time promotion of a traditional autocomplete candidate.
//
// A submit means the query is finished, the same as a space after the last
// word. So when the open phrase — the text after the last completed param —
// equals exactly one traditional autocomplete candidate, submitting turns it
// into a completed param before the result is built. Typing, space and Tab do
// not change: a completion is still never promoted from typed text alone.
// Mirrors vanilla's `endTypedWord(true)` / `prepareSubmit()` and the
// `"submit"` mode of `promotion/promote.ts`.

extension AIAutocompleteController {

    /// Call before you build a submit result from your own submit affordance.
    ///
    /// A typed phrase that equals exactly one traditional autocomplete
    /// candidate becomes a completed param, the same as `submit()` and
    /// `submitAndReset()` do on their own. Read the updated `text` and
    /// `completedParams` afterwards to build the result. No-op when nothing
    /// matches.
    ///
    /// A typed value the last response returned with no pill yet
    /// (`state: "need_confirmation"`) joins `identifiedParams` here, if the
    /// text has not changed since that response. It is in no earlier state
    /// read, so a submit built without this call leaves it out.
    public func prepareSubmit() {
        promoteSubmitMatchIfAny()
        admitWaitingIdentifiedForSubmit()
    }

    /// Promotes the open phrase when it equals exactly one tappable option of
    /// the traditional autocomplete suggestion. Matching is whole-phrase,
    /// trimmed and case-insensitive; options that equal it but answer
    /// different parameters are ambiguous, so nothing is promoted.
    func promoteSubmitMatchIfAny() {
        // A re-edit commits through its own path; a submit doesn't reach into it.
        guard editingParam == nil, editingIdentified == nil else { return }
        guard !activeFormatType.isPicker else { return }
        guard let match = submitMatch() else { return }
        let suggestion = match.suggestion
        let option = match.option

        guard let range = Self.utf16Range(ofLast: match.phrase, in: text),
              let typed = Self.substringUTF16(from: text, start: range.lowerBound, length: range.count) else {
            return
        }
        let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery

        // A completion's chip is named after the parameter its option answers,
        // exactly as when the option is picked from the dropdown.
        let newParam = CompletedParamState(
            id: UUID(),
            placeholder: "",
            parameter: match.parameter,
            text: typed,
            suggestionParameter: match.parameter,
            suggestionPlaceholder: Self.identifiedLabel(for: match.parameter),
            options: suggestion.options ?? [],
            metadata: option.metadata,
            type: suggestion.type,
            value: option.value,
            icon: option.icon,
            iconSvg: option.iconSvg,
            imageURL: option.imageURL
        )

        let hasTrailingSpace = Self.utf16CodeUnit(at: range.upperBound, in: text) == UInt16(UInt8(ascii: " "))
        let caret = range.upperBound + (hasTrailingSpace ? 1 : 0)

        completedParams.append(newParam)
        newParamID = newParam.id
        suggestions.removeAll { $0 == suggestion }
        filterBase = caret
        caretOffset = caret
        activeIndex = -1
        pendingSpan = nil
        refreshSegments()

        // An exact match the user typed, promoted at submit (JS `chip_origin: "typed"`).
        fireOptionTelemetry(chipOrigin: .typed, optionEventData(
            selectedText: option.text,
            otherTexts: (suggestion.options ?? []).filter { $0.text != option.text }.map(\.text),
            rawQuery: rawQueryBefore,
            key: match.parameter,
            serverOptions: suggestion.options ?? []
        ))
        // Vanilla refetches on any completed-param change; Swift paths that
        // change params outside `updateText` schedule it themselves.
        scheduleDebouncedFetch()
    }

    /// The traditional autocomplete candidate the open phrase equals, or `nil`
    /// when there is none or the equal candidates answer different parameters.
    private func submitMatch() -> SubmitMatch? {
        guard let suggestion = suggestions.first(where: \.isTraditionalAutocomplete),
              let options = suggestion.options else {
            return nil
        }
        let answeredEnd = min(
            Segments.completedParamsEnd(text: text, completedParams: completedParams),
            text.utf16.count
        )
        let tail = Self.substringUTF16(from: text, start: answeredEnd, length: text.utf16.count - answeredEnd) ?? ""
        let phrase = tail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return nil }
        let folded = phrase.lowercased()

        let matching = options.filter {
            $0.isTappable && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == folded
        }
        let answered = Set(matching.map { $0.parameter ?? suggestion.parameter })
        guard answered.count == 1,
              let parameter = answered.first, !parameter.isEmpty,
              let option = matching.first else {
            return nil
        }
        return SubmitMatch(suggestion: suggestion, option: option, parameter: parameter, phrase: phrase)
    }
}

/// A traditional autocomplete candidate the open phrase equals on submit.
private struct SubmitMatch {
    let suggestion: Suggestion
    let option: SuggestionOption
    /// The parameter the option answers — the completed param's name.
    let parameter: String
    /// The open phrase as typed, trimmed.
    let phrase: String
}
