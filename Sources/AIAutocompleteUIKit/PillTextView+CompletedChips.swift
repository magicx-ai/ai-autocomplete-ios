import AIAutocompleteCore
import UIKit

// Geometry for the completed-param chip capsules: which rects get filled on
// a given pass, and how two capsules colliding on one line share the space.
// Split out of `PillTextView.swift` to keep that file under the 1500-line
// lint ceiling. The rects are a self-contained calculation over the
// controller's params and the laid-out glyph geometry, with no view state of
// their own, so they read perfectly well apart from the drawing code in
// `updateCompletedPills` that consumes them.

extension PillTextView {

    /// One capsule to fill: the rect it covers, whether it's the active
    /// (re-edit) param — which picks the fill color downstream — the param it
    /// belongs to, so a newly formed chip can fade in, and the chip icon drawn
    /// in its leading pad, if this fragment carries one.
    struct ChipEntry {
        /// Capsule rect in text-view content coordinates. Mutable: collision
        /// trimming pulls a colliding capsule's leading edge back.
        var rect: CGRect
        let isActive: Bool
        let id: UUID
        let icon: UIImage?
        /// Where this fragment's "×" sits (content coordinates), when the chip
        /// ends here and `showChipRemove` is on.
        var removeRect: CGRect?
    }

    /// Every capsule rect to draw this pass, completed params first.
    ///
    /// Identified params get the same resting chip (React renders them with the
    /// completed class) but are never the re-edit target, so they only ever
    /// contribute inactive entries — and only under `.highlight`.
    func chipEntries(pad: CGFloat, restingChips: Bool, icons: [UUID: UIImage]) -> [ChipEntry] {
        var entries = completedChipEntries(pad: pad, restingChips: restingChips, icons: icons)
        guard restingChips else { return entries }
        let verticalPad = max(0, appearance.completedParamVerticalPadding)
        for param in controller.identifiedParams {
            for rect in lineRects(forParamID: param.id, stamp: .identifiedParamID) {
                entries.append(ChipEntry(
                    rect: rect.insetBy(dx: -pad, dy: -verticalPad), isActive: false, id: param.id, icon: nil))
            }
        }
        return entries
    }

    /// Capsule rects for the completed params — one per param per line fragment.
    func completedChipEntries(
        pad: CGFloat, restingChips: Bool, icons: [UUID: UIImage]
    ) -> [ChipEntry] {
        // The active (re-edit) param, but only while it's still a completed param.
        let editingID: UUID? = controller.editingParam.flatMap { editing in
            controller.completedParams.contains { $0.id == editing.id } ? editing.id : nil
        }
        var entries: [ChipEntry] = []
        for param in controller.completedParams {
            let isActive = param.id == editingID
            // Outside `.highlight` mode only the active (re-edit) param gets a
            // capsule.
            guard isActive || restingChips else { continue }
            // `lineRects` returns glyph-tight per-fragment rects (see
            // `textSegmentRects`), so a symmetric inset centers the text with
            // equal padding on every fragment — single-line and wrapped alike.
            // The vertical inset expands the capsule into the `lineSpacing` gap
            // (see the token's doc for the overlap bound).
            let verticalPad = max(0, appearance.completedParamVerticalPadding)
            // The icon lives on the param's *first* fragment only — a wrapped
            // param's later lines start under the text, like the web's hanging
            // indent. The capsule grows leading-ward to enclose it, into the
            // room `makeAttributedText` reserved as kern.
            let icon = icons[param.id]
            let fragments = lineRects(forParamID: param.id)
            for (fragment, rect) in fragments.enumerated() {
                var box = rect.insetBy(dx: -pad, dy: -verticalPad)
                if fragment == 0, let icon {
                    let lead = Self.completedIconLead(for: icon)
                    box = CGRect(
                        x: box.minX - lead, y: box.minY,
                        width: box.width + lead, height: box.height)
                }
                // The "×" ends the param's *last* fragment; the capsule grows
                // trailing-ward to enclose it, into the kern reserved for it.
                var removeRect: CGRect?
                if chipRemoveEnabled, fragment == fragments.count - 1 {
                    removeRect = chipRemoveRect(after: rect)
                    box.size.width += Self.chipRemoveRoom(for: appearance)
                }
                entries.append(ChipEntry(
                    rect: box, isActive: isActive, id: param.id,
                    icon: fragment == 0 ? icon : nil, removeRect: removeRect))
            }
        }
        return entries
    }

    /// Sorts the capsules into reading order and resolves same-line collisions.
    ///
    /// A wrapped param's *first* line fragment takes the symmetric-inset
    /// fallback, and its `.standard` leading edge absorbs the reservation kern on
    /// the preceding separator as slack — so its capsule can run into (or under)
    /// the previous param's capsule on that line. When two same-line capsules
    /// actually collide, the later one's leading edge is pulled back to a clean
    /// gap; the trailing edge stays put. Only actual collisions are touched, so
    /// measured-good cases keep their full symmetric padding.
    static func trimmingSameLineCollisions(_ collected: [ChipEntry], pad: CGFloat) -> [ChipEntry] {
        var entries = collected
        entries.sort { lhs, rhs in
            abs(lhs.rect.minY - rhs.rect.minY) <= 1
                ? lhs.rect.minX < rhs.rect.minX
                : lhs.rect.minY < rhs.rect.minY
        }
        for index in entries.indices.dropFirst() {
            let prev = entries[index - 1].rect
            let rect = entries[index].rect
            guard abs(rect.minY - prev.minY) <= 1 else { continue }
            // Never trim past the capsule's own glyphs (`rect.minX + pad` is
            // their leading edge) — an over-tight layout (e.g. two params left
            // directly abutting by a Backspace) should cost the gap, not slice
            // the fill off the text.
            let floorX = min(prev.maxX + pad, rect.minX + pad)
            if rect.minX < floorX, floorX < rect.maxX {
                entries[index].rect = CGRect(
                    x: floorX, y: rect.minY, width: rect.maxX - floorX, height: rect.height)
            }
        }
        return entries
    }
}
