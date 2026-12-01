import Foundation

// The re-edit selection path and its supporting arithmetic.
//
// Split out of `AIAutocompleteController.swift` verbatim: that file sat at
// 1483 of its 1500-line budget and could not take another feature. This is a
// pure move — no behaviour changed — following the same extension pattern as
// `+Chips`, `+DateView`, `+Refetch` and `+TextUtils`.
extension AIAutocompleteController {

    /// Replaces `text[anchor..<tail]` with the chosen option and creates a
    /// fresh `CompletedParamState` that inherits the editing param's
    /// cached suggestion metadata. Capitalizes at `anchor == 0`; adds a
    /// trailing space unless the next char already provides one.
    func selectOptionInEditMode(_ option: SuggestionOption) {
        guard option.isTappable, let option = prepareCalendarSelection(option) else { return }
        guard let editing = editingParam,
              let anchor = editingAnchor,
              let tail = editingTail else { return }

        let utf16 = text.utf16
        guard anchor >= 0, tail <= utf16.count, anchor <= tail,
              let anchorIdx = utf16.index(utf16.startIndex, offsetBy: anchor).samePosition(in: text),
              let tailIdx = utf16.index(utf16.startIndex, offsetBy: tail).samePosition(in: text) else {
            return
        }

        // Hold the rows the user is looking at as the loading skeleton's
        // mirror, before the mutations below clear `editingParam` and move
        // `filteredOptions` off this param's cached list.
        recordSkeletonMirror()

        let otherOptions = editing.options
            .filter { $0.text != option.text }
            .map(\.text)
        let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery

        let before = String(text[..<anchorIdx])
        let after = String(text[tailIdx...])

        let optionText: String
        if anchor == 0, let first = option.text.first {
            optionText = String(first).uppercased() + option.text.dropFirst()
        } else {
            optionText = option.text
        }
        let needsTrailingSpace = after.isEmpty || after.first != " "
        let replacement = needsTrailingSpace ? "\(optionText) " : optionText
        let newText = before + replacement + after
        // Caret goes to the END of the input, not just past the replacement.
        // Changing an answer immediately re-fetches the next suggestion (see
        // fetchNow below), and the dropdown only opens with the caret at the
        // end of the text (`isCaretAtEnd`) — parked mid-text it would close
        // the options box the user is in the middle of using. (JS parity:
        // ReEditManager.selectOption.)
        let caretPos = newText.utf16.count

        let newParam = CompletedParamState(
            id: UUID(),
            placeholder: "",
            parameter: option.parameter ?? editing.suggestionParameter,
            text: optionText,
            suggestionParameter: editing.suggestionParameter,
            suggestionPlaceholder: editing.suggestionPlaceholder,
            options: editing.options,
            metadata: option.metadata,
            type: editing.type,
            value: option.value,
            icon: option.icon,
            iconSvg: option.iconSvg,
            imageURL: option.imageURL
        )

        // Insert at the original param's position when it's still in
        // `completedParams`; otherwise append at the end (typing already
        // removed it).
        var params = completedParams.filter { $0.id != editing.id }
        let originalIdx = completedParams.firstIndex { $0.id == editing.id } ?? params.count
        params.insert(newParam, at: min(originalIdx, params.count))

        text = newText
        completedParams = params
        newParamID = newParam.id
        filterBase = caretPos
        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        caretOffset = caretPos
        activeIndex = -1
        pillTapped = false
        // Defensive only on this path — `fetchNow()` consumes it below; see its comment.
        skipNextFetch = true
        inSelectionAnimation = true
        refreshSegments()

        fireOptionTelemetry(chipOrigin: .tap, optionEventData(
            selectedText: option.text,
            otherTexts: otherOptions,
            rawQuery: rawQueryBefore,
            key: editing.suggestionParameter,
            serverOptions: editing.options
        ))

        startSelectionAnimationTimer()
        // Changing an answer is answering: everything the server suggested
        // after this param was conditioned on the value just replaced, so it
        // goes back for a fresh set on the same terms as a first-time
        // selection. Fired after the replacement is committed, never during
        // the pick — the re-edit dropdown shows this param's own cached
        // options, and a response arriving mid-interaction would swap them
        // under the user.
        fetchNow()
    }

    /// Exact-match promotion inside an active edit range. No-op while the bold
    /// pill is still in `completedParams` (the edit query would trivially
    /// match the param's own text).
    func tryPromoteEdit() {
        guard let editing = editingParam,
              let anchor = editingAnchor,
              let tail = editingTail else { return }
        guard !completedParams.contains(where: { $0.id == editing.id }) else { return }

        let editQuery = Self.substringUTF16(
            from: text,
            start: anchor,
            length: max(0, tail - anchor)
        ) ?? ""
        guard let match = Filtering.findExactMatch(in: editing.options, matching: editQuery) else {
            return
        }

        let otherOptions = editing.options
            .filter { $0.text != match.text }
            .map(\.text)
        let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery
        let placement = editPromotionPlacement(match: match, editQuery: editQuery, anchor: anchor)
        let newParam = CompletedParamState(
            id: UUID(),
            placeholder: "",
            parameter: match.parameter ?? editing.suggestionParameter,
            text: placement.optionInText,
            suggestionParameter: editing.suggestionParameter,
            suggestionPlaceholder: editing.suggestionPlaceholder,
            options: editing.options,
            metadata: match.metadata,
            type: editing.type,
            value: match.value,
            icon: match.icon,
            iconSvg: match.iconSvg,
            imageURL: match.imageURL
        )

        var params = completedParams
        let insertAt = insertionIndex(forCaretAt: placement.afterParam)
        params.insert(newParam, at: min(insertAt, params.count))
        // Typing the exact match commits the answer just like tapping it, so
        // it gets the same caret rule: end of the input, keeping the options
        // box open for the follow-up suggestion. `placement.afterParam` (the
        // old caret position) is only the text-order insertion anchor above.
        // (JS parity: promoteEdit.)
        let caretPos = text.utf16.count

        completedParams = params
        newParamID = newParam.id
        filterBase = caretPos
        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        caretOffset = caretPos
        activeIndex = -1
        refreshSegments()

        fireOptionTelemetry(chipOrigin: .typed, optionEventData(
            selectedText: match.text,
            otherTexts: otherOptions,
            rawQuery: rawQueryBefore,
            key: editing.suggestionParameter,
            serverOptions: editing.options
        ))
    }

    /// Placement of a promoted match inside the edit region. `afterParam` is
    /// the position just past the promoted text (its trailing space included
    /// when `text` already carries one) — the anchor for text-order insertion,
    /// NOT where the caret ends up (the caret goes to the end of the input).
    private struct EditPromotionPlacement {
        let optionInText: String
        let afterParam: Int
    }

    /// Locate the matched portion inside the edit region (case-insensitive)
    /// so the promoted param's casing matches what the user typed —
    /// `Segments.derive` is case-sensitive.
    private func editPromotionPlacement(
        match: SuggestionOption,
        editQuery: String,
        anchor: Int
    ) -> EditPromotionPlacement {
        let matchLower = match.text.lowercased()
        let queryLower = editQuery.lowercased()
        let matchStart: Int
        if let range = queryLower.range(of: matchLower, options: .backwards),
           let lower = range.lowerBound.samePosition(in: queryLower.utf16) {
            matchStart = queryLower.utf16.distance(from: queryLower.utf16.startIndex, to: lower)
        } else {
            matchStart = 0
        }
        let paramStart = anchor + max(0, matchStart)
        let paramEnd = paramStart + match.text.utf16.count
        let optionInText = Self.substringUTF16(
            from: text,
            start: paramStart,
            length: match.text.utf16.count
        ) ?? match.text
        let hasTrailingSpace = Self.utf16CodeUnit(at: paramEnd, in: text) == 32
        let afterParam = hasTrailingSpace ? paramEnd + 1 : paramEnd
        return EditPromotionPlacement(optionInText: optionInText, afterParam: afterParam)
    }

    /// Insert position in `completedParams` for a new pill at `caretPos` —
    /// walks remaining params in text order, returns the first whose match
    /// sits at or past the caret.
    private func insertionIndex(forCaretAt caretPos: Int) -> Int {
        var insertAt = completedParams.count
        var scan = text.startIndex
        for (offset, param) in completedParams.enumerated() {
            guard let range = ParamTextLocator.range(of: param.text, in: text, from: scan) else { continue }
            if let lower = range.lowerBound.samePosition(in: text.utf16) {
                let idx = text.utf16.distance(from: text.utf16.startIndex, to: lower)
                if idx >= caretPos {
                    insertAt = offset
                    break
                }
            }
            scan = range.upperBound
        }
        return insertAt
    }

    /// UTF-16 anchor of a completed param in `text`. Forward-cursor walk
    /// matches `Segments.derive` (whole-word occurrences preferred, via
    /// `ParamTextLocator`), so edit mode and segment rendering pin the pill
    /// at the same offset.
    func anchor(of paramID: UUID) -> Int? {
        var cursor = text.startIndex
        for param in completedParams {
            guard let range = ParamTextLocator.range(of: param.text, in: text, from: cursor) else { continue }
            if param.id == paramID {
                guard let lower = range.lowerBound.samePosition(in: text.utf16) else { return nil }
                return text.utf16.distance(from: text.utf16.startIndex, to: lower)
            }
            cursor = range.upperBound
        }
        return nil
    }
}
