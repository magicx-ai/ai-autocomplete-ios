import Foundation

// The keystroke-time half of exact-match promotion (tdb.md §7.3, first call
// site). Split out of `AIAutocompleteController.swift` to keep that file under
// the `file_length` limit; the response-time half stays beside `apply`.

extension AIAutocompleteController {

    // MARK: - Sync exact-match (tdb.md §7.3 first call site)

    /// If the typed filter query exact-matches a tappable option of the
    /// active suggestion, promote it without waiting for the round-trip
    /// and drop the consumed suggestion. `internal` so the word-end extension
    /// can promote when the word ends.
    func promoteSyncExactMatchIfAny() {
        // Under `commitOnWordEnd`, a word still being typed waits for its end.
        // A completion is a pick, never matched from the typed text.
        guard !isWordOpen, let active = activeSuggestion, !active.isTraditionalAutocomplete else { return }
        // A picker pill's options are on the wire but never shown — the
        // calendar or the time wheel replaced them. Promoting one because the typed text happens to equal
        // it would answer the pill with something the user never saw.
        //
        // Resolved from `active`, not from `activeFormatType`: `updateText`
        // calls this on every keystroke INCLUDING during re-edit, where
        // `activeFormatType` describes the param being edited while the match
        // below runs against `active.options`. Asking the wrong entity both
        // misses this guard (re-editing an ordinary param while a date pill is
        // queued) and fires it spuriously (the reverse), which would silently
        // disable promotion for an unrelated pill.
        // A multi_select question is answered with Done, never by typing one
        // of its options out.
        guard !FormatType.resolve(active).isPicker, !active.isMultiSelect else { return }
        guard let match = typedExactMatch(in: active.options ?? []) else { return }

        let otherOptions = (active.options ?? [])
            .filter { $0.text != match.text }
            .map(\.text)
        let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery

        // Use the text the user actually typed (preserving its case), not the
        // option's canonical casing — `Segments.derive` matches case-sensitively,
        // so "thai" must stay "thai" in the param even though it exact-matches
        // the "Thai" option. Mirrors React's `optionInText` and the re-edit path.
        let optionInText: String = {
            guard let range = Self.utf16Range(ofLast: match.text, in: text),
                  let typed = Self.substringUTF16(from: text, start: range.lowerBound, length: range.count) else {
                return match.text
            }
            return typed
        }()

        let newParam = CompletedParamState(
            id: UUID(),
            placeholder: "",
            parameter: match.parameter ?? active.parameter,
            text: optionInText,
            suggestionParameter: active.parameter,
            suggestionPlaceholder: active.text,
            options: active.options ?? [],
            metadata: match.metadata,
            type: active.type,
            value: match.value,
            icon: match.icon,
            iconSvg: match.iconSvg,
            imageURL: match.imageURL
        )
        completedParams.append(newParam)
        newParamID = newParam.id
        suggestions.removeAll { $0.parameter == active.parameter && $0.text == active.text }

        fireOptionTelemetry(chipOrigin: .typed, optionEventData(
            selectedText: match.text,
            otherTexts: otherOptions,
            rawQuery: rawQueryBefore,
            key: active.parameter,
            serverOptions: active.options ?? []
        ))
    }
}
