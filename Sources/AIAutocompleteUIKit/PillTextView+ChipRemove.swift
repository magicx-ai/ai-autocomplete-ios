import AIAutocompleteCore
import UIKit

// The small "×" that ends a completed chip and removes it in one tap
// (`Configuration.showChipRemove`, off by default; the web SDK's
// `showChipRemove`).
//
// Like the chip icon, the "×" is never a character: an inline attachment would
// shift every offset after it and break "text-view offset == `controller.text`
// offset". Room for it is reserved as `.kern` after the chip's last glyph, the
// capsule's last line fragment grows to enclose that room, and the "×" itself
// is a small `UIButton` laid over the room. A control rather than a drawn
// layer, because a button under the finger keeps the text view's own tap
// recognizers (caret placement, tap-to-re-edit) from firing, takes no part in
// first-responder changes (the keyboard stays as it was), and is its own
// accessibility element.

/// The "×" on one completed chip. Carries the chip's param id; the text view
/// keeps one per chip and reuses it across render passes.
final class ChipRemoveButton: UIButton {

    /// The completed param this button removes.
    let paramID: UUID

    private let cross = CAShapeLayer()

    init(paramID: UUID) {
        self.paramID = paramID
        super.init(frame: .zero)
        cross.fillColor = nil
        cross.lineCap = .round
        layer.addSublayer(cross)
        // The text view is one accessibility element; VoiceOver removes a chip
        // through the view's custom actions (`chipRemoveActions`).
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Draws the two strokes in `rect` (the button's own coordinates).
    func drawCross(in rect: CGRect, color: UIColor) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        cross.frame = bounds
        cross.path = path.cgPath
        cross.lineWidth = max(1, rect.width / 6)
        cross.strokeColor = color.withAlphaComponent(PillTextView.chipRemoveOpacity).cgColor
    }

    /// A tap that lands on the "×" belongs to it alone: the text view's own tap
    /// recognizers (caret placement, tap a chip to re-edit it) must not begin.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer is UITapGestureRecognizer, gestureRecognizer.view !== self { return false }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

extension PillTextView {

    /// Clear space between the chip's last glyph and the "×": the web's 5px.
    static let chipRemoveGap: CGFloat = 5

    /// Opacity of the "×" over the chip's text colour: the web's 0.32.
    static let chipRemoveOpacity: CGFloat = 0.32

    /// Side of the square the two strokes span: about the ink of the web's
    /// 0.62em "×" glyph.
    static func chipRemoveSide(for appearance: AIAutocompleteAppearance) -> CGFloat {
        max(5, (appearance.font.pointSize * 0.36).rounded())
    }

    /// Room reserved after a chip's last glyph: the gap plus the "×".
    static func chipRemoveRoom(for appearance: AIAutocompleteAppearance) -> CGFloat {
        chipRemoveGap + chipRemoveSide(for: appearance)
    }

    /// Whether completed chips carry the "×" this pass. Needs the `.highlight`
    /// capsule to sit in, like the chip icon.
    var chipRemoveEnabled: Bool {
        controller.configuration.showChipRemove && appearance.completedParamEmphasis.contains(.highlight)
    }

    /// `text` with room for the "×" after every completed chip, when enabled.
    func reservingChipRemoveRoom(in text: NSAttributedString) -> NSAttributedString {
        guard chipRemoveEnabled else { return text }
        return Self.reservingChipRemoveRoom(Self.chipRemoveRoom(for: appearance), in: text)
    }

    /// Adds `room` of `.kern` after the last character of every completed-param
    /// run (on top of any reserve already there). Kern moves glyphs, not
    /// character counts, so offsets are untouched. Identified runs get none.
    static func reservingChipRemoveRoom(_ room: CGFloat, in text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.pillParamID, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard value != nil, range.length > 0 else { return }
            let last = NSRange(location: range.upperBound - 1, length: 1)
            let kern = text.attribute(.kern, at: last.location, effectiveRange: nil) as? CGFloat ?? 0
            result.addAttribute(.kern, value: kern + room, range: last)
        }
        return result
    }

    /// Where the "×" sits for a chip whose last line fragment has the
    /// glyph-tight rect `glyphs`: after the gap, centred on the line.
    func chipRemoveRect(after glyphs: CGRect) -> CGRect {
        let side = Self.chipRemoveSide(for: appearance)
        return CGRect(x: glyphs.maxX + Self.chipRemoveGap, y: glyphs.midY - side / 2, width: side, height: side)
    }

    /// The "×" buttons currently laid over the text.
    var chipRemoveButtons: [ChipRemoveButton] {
        subviews.compactMap { $0 as? ChipRemoveButton }
    }

    /// Places one "×" button per entry that carries one, reusing the button a
    /// chip already has and dropping those whose chip is gone. Runs on every
    /// capsule pass, so it changes nothing when nothing moved, and does no
    /// work at all while the option is off and no button is left to drop.
    func layoutChipRemoveButtons(for entries: [ChipEntry]) {
        guard chipRemoveEnabled || subviews.contains(where: { $0 is ChipRemoveButton }) else { return }
        var spare = Dictionary(chipRemoveButtons.map { ($0.paramID, $0) }) { first, _ in first }
        let color = appearance.resolvedCompletedParamTextColor
        // One line of text leaves room for a touch-sized target; with more,
        // the target stays within its own line so it never covers a neighbour.
        // Measured only once a chip needs it.
        var oneLine: Bool?
        for entry in entries {
            guard let cross = entry.removeRect else { continue }
            let button = spare.removeValue(forKey: entry.id) ?? makeChipRemoveButton(entry.id)
            let single = oneLine ?? isOneLineOfText
            oneLine = single
            let height = single ? 44 : entry.rect.height + 4
            // Starts just past the chip's last glyph, so a tap on that letter
            // still re-edits the chip; never past the capsule's leading edge.
            let minX = max(cross.minX - Self.chipRemoveGap + 1, entry.rect.minX)
            let frame = CGRect(
                x: minX, y: cross.midY - height / 2,
                width: max(cross.maxX, entry.rect.maxX + 3) - minX, height: height)
            if button.frame != frame { button.frame = frame }
            button.drawCross(in: cross.offsetBy(dx: -frame.minX, dy: -frame.minY), color: color)
        }
        spare.values.forEach { $0.removeFromSuperview() }
    }

    private var isOneLineOfText: Bool {
        let height = textLayoutManager?.usageBoundsForTextContainer.height ?? .greatestFiniteMagnitude
        return height < appearance.font.lineHeight * 1.6
    }

    private func makeChipRemoveButton(_ paramID: UUID) -> ChipRemoveButton {
        let button = ChipRemoveButton(paramID: paramID)
        button.addAction(UIAction { [weak self] _ in self?.removeChip(paramID) }, for: .touchUpInside)
        addSubview(button)
        return button
    }

    /// The text the chip for `paramID` shows (a multi_select group's is its
    /// joined values).
    private func chipText(for paramID: UUID) -> String {
        for case .completed(let value, let param) in controller.segments where param.id == paramID {
            return value
        }
        return ""
    }

    /// Removes the chip, as Backspace at its trailing edge would. The caret
    /// parks where the chip began on the next render; focus is left alone.
    @discardableResult
    func removeChip(_ paramID: UUID) -> Bool {
        guard controller.removeCompletedParam(paramID) else { return false }
        if appearance.haptics { HapticEngine.light() }
        return true
    }

    /// Consumes a tap the view's own recognizer reports inside a "×" target, so
    /// it can never fall through to tap-to-re-edit. The button normally keeps
    /// that recognizer from firing at all; this is the backstop.
    func consumeChipRemoveTap(at point: CGPoint) -> Bool {
        guard let button = chipRemoveButtons.first(where: { $0.frame.contains(point) }) else { return false }
        removeChip(button.paramID)
        return true
    }

    /// One "Remove <value>" rotor action per chip that shows the "×". The text
    /// view is a single accessibility element, so VoiceOver reaches the buttons
    /// through these.
    var chipRemoveActions: [UIAccessibilityCustomAction] {
        chipRemoveButtons.map { button in
            UIAccessibilityCustomAction(name: "Remove \(chipText(for: button.paramID))") { [weak self] _ in
                MainActor.assumeIsolated { self?.removeChip(button.paramID) ?? false }
            }
        }
    }
}
