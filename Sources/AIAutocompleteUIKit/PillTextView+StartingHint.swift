import AIAutocompleteCore
import UIKit

// The empty box's starting hint (`StartingHintView`), split out of
// `PillTextView.swift` to keep it under the file-length limit.

extension PillTextView {

    /// The hint's light weight (JS `--aia-hint-font-weight: 300`).
    static func startingHintFont(_ base: UIFont) -> UIFont {
        var traits = base.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any] ?? [:]
        traits[.weight] = UIFont.Weight.light
        return UIFont(descriptor: base.fontDescriptor.addingAttributes([.traits: traits]), size: base.pointSize)
    }

    /// An empty box with a starting question shows the hint in place of the
    /// placeholder: its lead word, then the question's first options, one at
    /// a time. Not under a composition or beside inline pills. Returns whether
    /// it shows.
    func syncStartingHint(empty: Bool, pillsShown: Bool) -> Bool {
        startingHint.sync(
            lead: controller.placeholder ?? "",
            options: empty && !pillsShown && markedTextRange == nil
                ? StartingHintView.options(from: controller.suggestions) : [],
            font: Self.startingHintFont(appearance.resolvedWrittenTextFont),
            color: appearance.startingHintColor,
            animated: appearance.animationsEnabled)
    }

    // Marked text never reaches the controller, so no render runs when a
    // composition (IME, dictation) starts: hide the hint here, and let a render
    // bring it back if the composition ends with the box still empty.
    override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        super.setMarkedText(markedText, selectedRange: selectedRange)
        if markedTextRange != nil { startingHint.stop() } else { restoreHintAfterComposition() }
    }

    override func unmarkText() {
        super.unmarkText()
        restoreHintAfterComposition()
    }

    func restoreHintAfterComposition() {
        hintRestoreTask?.cancel()
        guard text.isEmpty, controller.segments.isEmpty else { return }
        hintRestoreTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self, self.markedTextRange == nil else { return }
            self.hintRestoreTask = nil
            self.renderFromModel()
        }
    }

    /// Lays the hint over the text's first line, where the placeholder sits.
    func layoutStartingHint() {
        guard startingHint.isShowing else { return }
        let inset = textContainerInset
        let pad = textContainer.lineFragmentPadding
        let font = Self.startingHintFont(appearance.resolvedWrittenTextFont)
        startingHint.frame = CGRect(
            x: inset.left + pad,
            y: inset.top,
            width: max(0, bounds.width - inset.left - inset.right - pad * 2),
            height: ceil(font.lineHeight))
    }
}
