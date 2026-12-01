import UIKit

// Scroll-to-caret for the input's own scroll container — the text view itself.
//
// UIKit scrolls a `UITextView` to the insertion point as the *user* types, but
// not when the caret is moved by script. This view moves it by script on every
// render that rebuilds the storage from the controller: answering a param from
// the dropdown, entering re-edit, picking a date, a caret park. Past the
// `appearance.maxInputLines` cap the input scrolls internally, so a
// script-placed caret can land outside the visible box — leaving the caret, and
// everything the user types next, off-screen until the next keystroke, which is
// exactly when they are reading what the widget just wrote. Everything here
// closes that gap.
//
// Ported from the JS SDK's `scrollCaretIntoView` (`packages/vanilla`),
// with the same intent expressed in native primitives: exactly one box is
// scrolled — this view's own `contentOffset` — only on the axis that actually
// overflows, only when the caret is genuinely outside it, and leaving a small
// margin. Nothing above the input ever moves, so a host scroll view (or the
// screen) can never be dragged along by a caret placement.

extension PillTextView {

    /// Kept between the caret and the visible edge after a correction, so the
    /// caret never sits flush against the boundary. Mirrors the JS SDK's
    /// `CARET_SCROLL_MARGIN` (2 CSS px → 2 pt).
    static let caretScrollMargin: CGFloat = 2

    /// The correction to add to the scroll offset on one axis so a caret running
    /// past `visibleMax` (or starting before `visibleMin`) comes back inside,
    /// with `caretScrollMargin` to spare.
    ///
    /// `0` when the caret is already visible: a caret in view is never
    /// re-clamped, which is what keeps the reveal from fighting a scroll the
    /// user performed themselves.
    static func caretRevealDelta(
        caretMin: CGFloat,
        caretMax: CGFloat,
        visibleMin: CGFloat,
        visibleMax: CGFloat
    ) -> CGFloat {
        if caretMax > visibleMax {
            return caretMax - visibleMax + caretScrollMargin
        }
        if caretMin < visibleMin {
            return -(visibleMin - caretMin + caretScrollMargin)
        }
        return 0
    }

    /// One-shot: when the model placed the caret (`needsCaretReveal`, armed in
    /// `renderFromModel`) and the input is scrollable, bring that caret back
    /// inside the visible box.
    ///
    /// Runs from `layoutSubviews`, not the render turn: the caret rect is glyph
    /// geometry, and geometry read in the same runloop turn as a `textStorage`
    /// swap can be stale or empty. It runs *after* `revealBottomPillIfNeeded`,
    /// so the coarse bottom reveal lands first and this only corrects when the
    /// caret ended up outside — in the common case (the caret sits just before
    /// the trailing pills) the bottom reveal already shows it and this no-ops.
    ///
    /// Like the pill reveal this is NOT a continuous pin: the request is
    /// consumed once, so the user stays free to scroll afterward and ordinary
    /// typing is left to UIKit's own insertion-point tracking.
    func revealCaretIfNeeded() {
        guard needsCaretReveal else { return }
        guard isScrollEnabled else {
            needsCaretReveal = false   // everything fits — nothing to reveal
            return
        }
        // Only correct an axis that actually overflows, and hold the request
        // while neither does: the frame may not have shrunk to the cap yet on
        // the pass that enabled scrolling, so the visible box isn't meaningful.
        let overflowsX = contentSize.width > bounds.width + 0.5
        let overflowsY = contentSize.height > bounds.height + 0.5
        guard overflowsX || overflowsY else { return }
        guard let caret = revealableCaretRect() else {
            needsCaretReveal = false
            return
        }
        needsCaretReveal = false

        // `bounds.origin` is `contentOffset`, so the caret rect and the visible
        // box share the content coordinate space. The insets trim the part of
        // the box a scroll indicator / safe area would obscure.
        let inset = adjustedContentInset
        let visible = CGRect(
            x: contentOffset.x + inset.left,
            y: contentOffset.y + inset.top,
            width: max(0, bounds.width - inset.left - inset.right),
            height: max(0, bounds.height - inset.top - inset.bottom)
        )

        var target = contentOffset
        if overflowsX {
            target.x += Self.caretRevealDelta(
                caretMin: caret.minX,
                caretMax: caret.maxX,
                visibleMin: visible.minX,
                visibleMax: visible.maxX
            )
        }
        if overflowsY {
            target.y += Self.caretRevealDelta(
                caretMin: caret.minY,
                caretMax: caret.maxY,
                visibleMin: visible.minY,
                visibleMax: visible.maxY
            )
        }

        // Never leave the scrollable range — the margin could otherwise push a
        // caret on the last line past the end of the content.
        let maxX = max(-inset.left, contentSize.width + inset.right - bounds.width)
        let maxY = max(-inset.top, contentSize.height + inset.bottom - bounds.height)
        target.x = min(max(target.x, -inset.left), maxX)
        target.y = min(max(target.y, -inset.top), maxY)

        if abs(target.x - contentOffset.x) > 0.5 || abs(target.y - contentOffset.y) > 0.5 {
            setContentOffset(target, animated: false)
        }
    }

    /// The caret's rect in this view's content coordinates, or `nil` when there
    /// is nothing measurable to reveal.
    ///
    /// A ranged selection isn't a caret and is left to the system. An
    /// unmeasurable position reports an empty / non-finite rect, which reads as
    /// the content origin — acting on it would yank the input back to the start,
    /// so it bails instead (the JS port bails on the same zero-height box).
    private func revealableCaretRect() -> CGRect? {
        guard let range = selectedTextRange, range.isEmpty else { return nil }
        let rect = caretRect(for: range.end)
        guard !rect.isNull, !rect.isInfinite, rect.height > 0,
              rect.minX.isFinite, rect.minY.isFinite else { return nil }
        return rect
    }
}
