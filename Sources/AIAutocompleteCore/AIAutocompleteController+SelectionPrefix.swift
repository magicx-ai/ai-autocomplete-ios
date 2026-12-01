import Foundation

// How a picked option joins the typed text: the prefix it is appended to,
// after the placeholder, `completes_word` and prefix-overlap rules (tdb.md §7.3).
//
// Lives in its own file rather than in `AIAutocompleteController.swift` because
// that file is at the `file_length` limit; `selectOption` is the only caller.

extension AIAutocompleteController {

    /// `leadingFromEmpty` is `true` when the prefix was synthesized from
    /// the server placeholder — that's the case where the assembled text
    /// gets capitalized so `Segments.derive` finds the option.
    struct SelectionPrefix {
        let prefix: String
        let leadingFromEmpty: Bool
    }

    /// Prefix that an option selection concatenates onto:
    /// `text[0..<filterBase]` in the typical case, or the placeholder
    /// text when the user hasn't typed past it yet (so "Crea" grows to
    /// "Create a Email " rather than getting clobbered).
    func makeSelectionPrefix() -> SelectionPrefix {
        let utf16 = text.utf16
        let safeBase = min(max(filterBase, 0), utf16.count)
        let endUTF16 = utf16.index(utf16.startIndex, offsetBy: safeBase)
        let prefixSlice = endUTF16.samePosition(in: text).map { String(text[..<$0]) } ?? ""

        let inputWasEmpty = prefixSlice.isEmpty && text.isEmpty
        let placeholderText = placeholder ?? ""
        let inputIsPlaceholderPrefix = prefixSlice.isEmpty
            && !text.isEmpty
            && !placeholderText.isEmpty
            && placeholderText.lowercased().hasPrefix(text.lowercased())

        let leadingFromEmpty = inputWasEmpty || inputIsPlaceholderPrefix
        if leadingFromEmpty, !placeholderText.isEmpty {
            return SelectionPrefix(prefix: "\(placeholderText) ", leadingFromEmpty: true)
        }
        return SelectionPrefix(
            prefix: prefixSlice,
            leadingFromEmpty: leadingFromEmpty
        )
    }

    /// The prefix `option` is appended to. A traditional autocomplete option
    /// replaces the typed fragment (`completionPrefix(for:)`). Otherwise the
    /// server's `completes_word` decides: `true` replaces the last typed word,
    /// `false` appends as is, and without it typed text the option already
    /// starts with is dropped.
    func selectionPrefix(
        for option: SuggestionOption,
        in active: Suggestion,
        completesWord: Bool
    ) -> SelectionPrefix {
        if completesWord {
            let prefix = completionPrefix(for: option)
            return SelectionPrefix(prefix: prefix, leadingFromEmpty: prefix.isEmpty)
        }
        let prefixBuild = makeSelectionPrefix()
        switch active.completesWord {
        case .some(true):
            return SelectionPrefix(
                prefix: lastTypedWordCut(of: prefixBuild.prefix),
                leadingFromEmpty: prefixBuild.leadingFromEmpty
            )
        case .some(false):
            return prefixBuild
        case .none:
            break
        }
        var overlap = selectionOverlap(prefix: prefixBuild.prefix, optionText: option.text)
        if overlap == 0 { overlap = placeNameOverlap(prefix: prefixBuild.prefix, option: option) }
        return SelectionPrefix(
            prefix: Self.dropTrailingUTF16(overlap, from: prefixBuild.prefix),
            leadingFromEmpty: prefixBuild.leadingFromEmpty
        )
    }
}
