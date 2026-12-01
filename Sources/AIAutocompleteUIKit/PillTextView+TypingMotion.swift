import UIKit

// The input's typing-and-chip motion: the chip-form fade (spec step 3) and the
// eased height change (step 5), split out of `PillTextView` to keep it under
// the file-length limit.

extension PillTextView {

    /// Eases the input box to its new height when a render grows or shrinks it
    /// (motion spec step 5): 340 ms on cubic-bezier(.2,.8,.2,1). The host is laid
    /// out inside the animation (on its superview, which owns its frame), so the
    /// box and the floating options card pinned to it move together. Two passes:
    /// the first resizes the input row, republishing the container's intrinsic
    /// height; the second lets the container's frame follow.
    func easeHeightChange() {
        guard bounds.width > 0 else { return }
        let height = intrinsicContentSize.height
        // Recorded first, so a render during the layout below can't nest.
        let previous = renderedHeight; renderedHeight = height
        guard previous > 0, abs(height - previous) > 0.5,
              appearance.animationsEnabled, window != nil else { return }
        var host: UIView = self
        while let parent = host.superview, !(host is AIAutocompleteView) { host = parent }
        let root = host.superview ?? host
        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.2, y: 0.8), controlPoint2: CGPoint(x: 0.2, y: 1))
        let animator = UIViewPropertyAnimator(duration: 0.34, timingParameters: timing)
        animator.addAnimations {
            root.layoutIfNeeded()
            root.layoutIfNeeded()
        }
        animator.startAnimation()
    }

    /// Marks the chip that just formed, if any, and fades its fill in over
    /// 300 ms on its own layer (`freshChipShape`).
    func noteFormedChip(in entries: [ChipEntry]) {
        // Formed = the one id new since the last pass (active ids tracked too,
        // so a cancelled re-edit doesn't replay it; several new ids fade none).
        let newIDs = Set(entries.map(\.id)).subtracting(paintedChipIDs)
        paintedChipIDs = Set(entries.map(\.id))
        let formed = newIDs.count == 1 ? newIDs.first.flatMap { id in
            entries.contains { $0.id == id && !$0.isActive } ? id : nil } : nil
        if let formed {
            freshChipID = formed
            if appearance.animationsEnabled, window != nil {
                let fade = CABasicAnimation(keyPath: "opacity")
                (fade.fromValue, fade.toValue) = (0, 1)
                fade.duration = 0.3
                fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                freshChipShape.add(fade, forKey: "aia.chipForm")
            }
        }
    }
}
