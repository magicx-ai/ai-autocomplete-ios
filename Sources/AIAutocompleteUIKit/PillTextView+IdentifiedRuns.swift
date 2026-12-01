import UIKit

// Lookup and geometry for identified runs — the spans the server recognised in
// the user's own words.
//
// Split out because `PillTextView.swift` sits at its 1500-line budget. Kept
// alongside the completed-param equivalents it mirrors (`paramID(atUTF16:)`,
// `paramGlyphArea(_:)`), which stay in the main file next to their callers.
extension PillTextView {

    /// The tappable area of an identified run, padded like a completed param's
    /// so a tap on the chip's edge still counts.
    func identifiedGlyphArea(_ paramID: UUID) -> [CGRect] {
        lineRects(forParamID: paramID, stamp: .identifiedParamID).map {
            $0.insetBy(dx: -appearance.completedParamHorizontalPadding, dy: -2)
        }
    }

    /// The identified-param id stamped on the character at `location`, or nil.
    ///
    /// A separate stamp from `.pillParamID` on purpose (see the key's own
    /// note): Backspace must not treat an identified run as re-editable. A tap
    /// may, but only when the run is a date — which is the controller's call,
    /// not this view's.
    func identifiedParamID(atUTF16 location: Int) -> UUID? {
        guard let storage = textStorage as NSTextStorage?,
              location >= 0, location < storage.length else { return nil }
        guard let raw = storage.attribute(
            .identifiedParamID, at: location, effectiveRange: nil) as? String else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    /// The tap's actual behaviour, separated from the gesture that delivers it.
    ///
    /// Split out because everything about a tap that can go wrong lives here —
    /// which run it lands on and what that means — while a recognizer's
    /// `location(in:)` cannot be synthesised in a test. Taking the point makes
    /// the decision reachable.
    func handleTap(at point: CGPoint) {
        guard !consumeChipRemoveTap(at: point), let position = closestPosition(to: point) else { return }
        let offset = self.offset(from: beginningOfDocument, to: position)
        guard let storage = textStorage as NSTextStorage? else { return }
        // `closestPosition(to:)` returns an insertion point (a gap between
        // glyphs), so a tap on the right half of a pill yields the offset *after*
        // the attachment character. Probe both `offset` and `offset - 1` so a tap
        // anywhere on the pill registers (tdb.md §6.2).
        let attachment = [offset, offset - 1]
            .filter { $0 >= 0 && $0 < storage.length }
            .lazy
            .compactMap { storage.attribute(.attachment, at: $0, effectiveRange: nil) as? PillAttachment }
            .first
        if let attachment {
            // Tapping a pill focuses the input (and shows the keyboard), like
            // tapping the text does.
            becomeFirstResponder()
            // One light tick, but only when the tap switches the active pill —
            // index 0 is already active, so re-tapping it shouldn't re-cue.
            if appearance.haptics, attachment.actionableIndex != 0 {
                HapticEngine.light()
            }
            controller.setActivePill(attachment.actionableIndex)
            return
        }
        // No pill under the tap — if it landed on a completed param, enter
        // re-edit directly. This is keyed off the *tapped glyph* (probing
        // `offset` and `offset - 1`, like the pill case), not the snapped caret,
        // so a tap on the param's last character — which parks the caret at the
        // trailing boundary — still opens its options. The glyph-rect check
        // keeps a tap that merely *snapped* to the param's boundary from empty
        // space (e.g. past the end of a trailing param) from counting as a tap
        // on it — such a tap should fall through to the exit branch below.
        if let paramID = [offset, offset - 1]
            .lazy
            .compactMap({ self.paramID(atUTF16: $0) })
            .first,
           paramGlyphArea(paramID).contains(where: { $0.contains(point) }) {
            controller.startEditingParam(paramID)
            return
        }
        // Same probe for a date the user wrote in their own words. The
        // controller decides whether the run is one — an identified span of any
        // other type stays inert, exactly as every identified span used to.
        if let identifiedID = [offset, offset - 1]
            .lazy
            .compactMap({ self.identifiedParamID(atUTF16: $0) })
            .first,
           identifiedGlyphArea(identifiedID).contains(where: { $0.contains(point) }),
           controller.startEditingIdentified(identifiedID) {
            return
        }
        // Tapped clear of every pill and param: end any in-progress re-edit
        // (mirrors React's click-away deselect). Explicit because the
        // caret-move exit in `handleCaretMove` only fires when the caret leaves
        // the editing range — impossible for a trailing param with nothing
        // after it, where every tap clamps the caret to the param's tail.
        controller.exitEditMode()
    }

    /// The tappable area of a completed param's rendered text: its per-line
    /// glyph rects padded out to the drawn capsule, so a tap on the chip's edge
    /// still counts as a tap on the param.
    private func paramGlyphArea(_ paramID: UUID) -> [CGRect] {
        lineRects(forParamID: paramID).map {
            $0.insetBy(dx: -appearance.completedParamHorizontalPadding, dy: -2)
        }
    }
}
