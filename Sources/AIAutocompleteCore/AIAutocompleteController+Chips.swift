import Foundation

// Whole-chip deletion for identified chips. Split out of
// `AIAutocompleteController.swift` to keep that file under the `file_length`
// limit; mirrors the React SDK's `removeParamAtCaret`, whose identified-chip
// branch this is (the completed-chip branch is the re-edit lifecycle — see
// `removeEditingParam()` and tdb.md §6.5).
//
// The members this mutates are `internal(set)` rather than `private(set)`
// purely so this extension can reach them across the file boundary; the
// public API stays read-only.
extension AIAutocompleteController {

    /// Deletes the whole identified chip whose trailing edge sits at
    /// `offset`, treating it as an atomic chip rather than as editable text.
    ///
    /// Identified and completed params render as visually identical chips, so
    /// they must delete identically. A completed chip gets there in two
    /// presses — Backspace at its trailing edge *selects* it for re-edit, and
    /// the next Backspace removes it (`removeEditingParam()`) — because it has
    /// a re-edit affordance worth offering. An identified chip has none: it
    /// carries no cached options and is deliberately not re-editable, so there
    /// is no selected state to enter and the first press deletes it whole.
    ///
    /// The separating space goes with the chip, and offsets past it are
    /// rebased, exactly as in `removeEditingParam()`. The caret parks where
    /// the chip began; it never enters the chip.
    ///
    /// Input views should call this at a collapsed caret and consume the
    /// keystroke when it returns `true`, falling back to their default delete
    /// otherwise.
    ///
    /// - Parameter offset: caret position in `text`, in UTF-16 code units.
    /// - Returns: `true` when a chip was removed.
    @discardableResult
    public func removeIdentifiedParam(atCaret offset: Int) -> Bool {
        // A live re-edit owns its own range; the caret is inside that chip's
        // span, not at an identified chip's edge. Bailing keeps
        // `editingAnchor` / `editingTail` from being silently invalidated by a
        // text mutation they didn't account for.
        guard editingParam == nil else { return false }
        guard let hit = Segments.identifiedChip(in: segments, endingAt: offset),
              let removal = ChipSpan.remove(from: text, start: hit.start, end: hit.end) else {
            return false
        }

        text = removal.text
        identifiedParams.removeAll { $0.id == hit.param.id }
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

    /// Removes one completed chip whole, wherever the caret is: the action
    /// behind a chip's "×" (``Configuration/showChipRemove``). Mirrors the
    /// React SDK's `removeParam`.
    ///
    /// The result is the one Backspace gives at the chip's trailing edge, and
    /// it runs through the same code: the chip is selected for re-edit and
    /// removed with ``removeEditingParam()`` (a multi_select group through
    /// ``removeGroupedParam(atCaret:)``), so its text and the seam space it
    /// leaves come out together and the caret parks where the chip began. A
    /// re-edit open on any chip closes first, and none is left open after.
    ///
    /// - Parameter paramID: the ``CompletedParamState/id`` of the chip.
    /// - Returns: `true` when a chip was removed.
    @discardableResult
    public func removeCompletedParam(_ paramID: UUID) -> Bool {
        guard let param = completedParams.first(where: { $0.id == paramID }) else { return false }
        exitEditingIdentified()
        if editingParam != nil, editingParam?.id != paramID || param.group != nil { exitEditMode() }
        if let group = param.group {
            guard let end = groupChipEnd(group) else { return false }
            return removeGroupedParam(atCaret: end)
        }
        startEditingParam(paramID)
        guard editingParam?.id == paramID, removeEditingParam() else {
            exitEditMode()
            return false
        }
        pillTapped = false
        return true
    }

    /// The trailing edge, in UTF-16 units of `text`, of the chip that draws
    /// multi_select `group`.
    private func groupChipEnd(_ group: UUID) -> Int? {
        var offset = 0
        for segment in segments {
            switch segment {
            case .text(let value), .identified(let value, _):
                offset += value.utf16.count
            case .completed(let value, let param):
                offset += value.utf16.count
                if param.group == group { return offset }
            }
        }
        return nil
    }
}
