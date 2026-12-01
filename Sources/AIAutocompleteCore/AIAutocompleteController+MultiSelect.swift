import Foundation

// multi_select questions: a suggestion with `type.kind == "multi_select"` is
// answered with several of its options at once.
//
// Ported from the JS SDK's `AIAutocomplete.toggleMultiSelectOption` /
// `commitMultiSelect` and `derive/state.ts` (`multiSelectView`). Tapping a row
// only toggles it in a draft and sends nothing. Done commits every pick
// through the ordinary answer path — one undebounced request — writing them
// joined in plain words ("Red, Blue and Green") as one chip, with one
// `completed_params` entry per value. Done with no picks skips the question.

/// What the open multi_select question shows: the options toggled on, in the
/// order they were picked.
public struct MultiSelectView: Sendable, Equatable {
    /// Texts of the options toggled on, in pick order.
    public let picked: [String]

    /// Creates a view of the given picks.
    public init(picked: [String]) {
        self.picked = picked
    }
}

/// The picks for one multi_select question, tagged with that question (see
/// `dateViewKey`) so they never carry over to another.
struct MultiSelectDraft: Sendable, Equatable {
    let picked: [String]
    let key: String
}

/// A multi_select answer on its way through `selectOption`: the picked options
/// and any typed phrase that closed the question, re-appended after the chip.
struct MultiSelectCommit: Sendable {
    let options: [SuggestionOption]
    let suffix: String
}

extension AIAutocompleteController {

    // MARK: - Derived

    /// The open multi_select question's picks, or `nil` when the active pill
    /// is not a multi_select question (or a param is being re-edited).
    ///
    /// Picks are honoured only while they are tagged with the current question;
    /// otherwise the question opens with nothing picked.
    public var multiSelectView: MultiSelectView? {
        guard editingParam == nil, editingIdentified == nil,
              activeSuggestion?.isMultiSelect == true else { return nil }
        guard let draft = multiSelectDraft, draft.key == dateViewKey else {
            return MultiSelectView(picked: [])
        }
        return MultiSelectView(picked: draft.picked)
    }

    // MARK: - Toggling and committing

    /// Toggles `option` in the open multi_select question's picks. Nothing is
    /// committed and no request is sent. No-op outside a multi_select question
    /// or for a non-tappable option.
    ///
    /// ``selectOption(_:)`` routes here while such a question is open, so a
    /// view's ordinary row tap toggles the row.
    public func toggleMultiSelectOption(_ option: SuggestionOption) {
        guard let view = multiSelectView, option.isTappable else { return }
        let picked = view.picked.contains(option.text)
            ? view.picked.filter { $0 != option.text }
            : view.picked + [option.text]
        multiSelectDraft = MultiSelectDraft(picked: picked, key: dateViewKey)
    }

    /// Answers the open multi_select question with every option toggled on —
    /// the dropdown's Done. With nothing picked, the question is skipped
    /// (``skipActivePill()``). No-op outside a multi_select question.
    public func commitMultiSelect() {
        finishMultiSelect(suffix: "")
    }

    /// Answers the open multi_select question with `option` and anything
    /// already toggled on — a tap on a row outside its checkbox, which needs
    /// no Done. `option` is ticked first when it isn't already. No-op outside
    /// a multi_select question or for a non-tappable option.
    public func answerMultiSelect(with option: SuggestionOption) {
        guard let view = multiSelectView, option.isTappable else { return }
        if !view.picked.contains(option.text) {
            toggleMultiSelectOption(option)
        }
        commitMultiSelect()
    }

    /// Removes the whole multi_select chip whose trailing edge sits at
    /// `offset`, with every value it holds. Such a chip never opens for
    /// re-edit, so this is the one press that deletes it — the same contract
    /// as ``removeIdentifiedParam(atCaret:)``. Input views call it at a
    /// collapsed caret and consume the keystroke when it returns `true`.
    ///
    /// - Parameter offset: caret position in `text`, in UTF-16 code units.
    /// - Returns: `true` when a chip was removed.
    @discardableResult
    public func removeGroupedParam(atCaret offset: Int) -> Bool {
        guard editingParam == nil else { return false }
        guard let hit = Segments.groupChip(in: segments, endingAt: offset),
              let removal = ChipSpan.remove(from: text, start: hit.start, end: hit.end) else {
            return false
        }

        text = removal.text
        completedParams.removeAll { $0.group == hit.group }
        filterBase = ChipSpan.rebase(
            offset: filterBase,
            chipStart: hit.start,
            removed: removal.removed,
            newLength: text.utf16.count
        )
        caretOffset = hit.start
        pillTapped = false
        activeIndex = -1
        refreshSegments()
        scheduleDebouncedFetch()
        return true
    }

    // MARK: - Internals

    /// Routes a row tap on an open multi_select question to the toggle.
    /// Returns `true` when it did, so `selectOption` stops there; a commit
    /// already in flight passes through.
    func toggledMultiSelect(_ option: SuggestionOption, in active: Suggestion) -> Bool {
        guard multiSelectCommit == nil, active.isMultiSelect, multiSelectView != nil else { return false }
        toggleMultiSelectOption(option)
        return true
    }

    /// Commits the picks (or skips with none), re-appending `suffix` after the
    /// answer. Returns `true` when picks were committed (and so a request went
    /// out); `false` for a skip or a refused selection.
    @discardableResult
    func finishMultiSelect(suffix: String) -> Bool {
        guard let view = multiSelectView, let active = activeSuggestion else { return false }
        guard !view.picked.isEmpty else {
            multiSelectDraft = nil
            skipActivePill()
            return false
        }
        let options = view.picked.compactMap { text in
            active.options?.first { $0.text == text }
        }
        guard !options.isEmpty else { return false }

        let joined = MultiSelectJoin.join(options.map(\.text), language: language)
        let before = completedParams
        multiSelectCommit = MultiSelectCommit(options: options, suffix: suffix)
        selectOption(SuggestionOption(text: joined, isTappable: true), in: active)
        multiSelectCommit = nil
        // Answered: drop the picks. Only on an actual commit, so a refused
        // selection (mid-animation) keeps them.
        guard completedParams != before else { return false }
        multiSelectDraft = nil
        return true
    }

    /// A typed phrase no option of the open multi_select question matches
    /// closes the question and keeps the phrase: picks already made commit
    /// ahead of it, and with none the question is skipped. Returns `true` when
    /// a commit went out, so `updateText` does not schedule a second request.
    func finishMultiSelectOnUnmatchedText() -> Bool {
        guard multiSelectView != nil else { return false }
        let query = rawFilterQuery()
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              filteredOptions.isEmpty else { return false }
        return finishMultiSelect(suffix: query)
    }

    /// The params a selection appends: `param` alone, or — while a
    /// multi_select commit is in flight — one param per picked value, sliced
    /// from where the joined answer sits in `finalText` and sharing a group.
    func multiSelectMembers(of param: CompletedParamState, in finalText: String) -> [CompletedParamState] {
        guard let commit = multiSelectCommit else { return [param] }
        let group = UUID()
        var cursor = finalText.range(of: param.text, options: .backwards)?.lowerBound ?? finalText.startIndex
        let members = commit.options.compactMap { option -> CompletedParamState? in
            guard let range = finalText.range(
                of: option.text,
                options: .caseInsensitive,
                range: cursor..<finalText.endIndex
            ) else { return nil }
            cursor = range.upperBound
            return CompletedParamState(
                placeholder: "",
                parameter: param.parameter,
                text: String(finalText[range]),
                suggestionParameter: param.suggestionParameter,
                suggestionPlaceholder: param.suggestionPlaceholder,
                options: param.options,
                metadata: option.metadata,
                type: param.type,
                value: option.value,
                group: group,
                icon: option.icon,
                iconSvg: option.iconSvg,
                imageURL: option.imageURL
            )
        }
        return members.count == commit.options.count ? members : [param]
    }

    /// Drops a stale time-wheel turn and stale multi_select picks — called from
    /// the observers of every input `dateViewKey` is built from.
    func dropStaleDrafts() {
        dropStaleTimeDraft()
        dropStaleLocationFocus()
        guard let draft = multiSelectDraft, draft.key != dateViewKey else { return }
        multiSelectDraft = nil
    }
}

/// Joins multi_select picks in plain words — "Red", "Red and Blue",
/// "Red, Blue and Green" — with `controller.language`'s word for "and"
/// (English when `nil`), the same table as the web SDK's `uiStrings.and`.
enum MultiSelectJoin {
    private static let andByLanguage: [String: String] = [
        "en": "and", "es": "y", "fr": "et", "pt-BR": "e", "it": "e", "tr": "ve",
        "id": "dan", "pl": "i", "de": "und", "nl": "en", "sv": "och", "nb": "og",
        "da": "og", "fi": "ja", "ja": "と", "ko": "및", "zh-CN": "和", "zh-TW": "和"
    ]

    private static let languageAliases = ["pt": "pt-BR", "no": "nb", "nn": "nb"]

    static func join(_ picked: [String], language: String? = nil) -> String {
        guard let last = picked.last else { return "" }
        guard picked.count > 1 else { return last }
        let word = andByLanguage[key(for: language)] ?? "and"
        return "\(picked.dropLast().joined(separator: ", ")) \(word) \(last)"
    }

    /// The table key for a language tag, following the web SDK's `uiStringsFor`
    /// (and UIKit's `UIStrings.key(for:)`).
    static func key(for language: String?) -> String {
        guard let language else { return "en" }
        let tags = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).map(String.init)
        guard let primary = tags.first else { return "en" }
        if primary == "zh" {
            let traditional = tags.dropFirst().contains { ["hant", "tw", "hk", "mo"].contains($0) }
            return traditional ? "zh-TW" : "zh-CN"
        }
        return languageAliases[primary] ?? primary
    }
}
