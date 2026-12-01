import QuartzCore
import UIKit

// The options box fades in and out as one piece, the motion the playground's
// genui tab uses and the JS SDK copies: it enters over 320ms after 40ms and
// leaves over 280ms, both on the same soft ease. No unfold, slide or scale —
// the box floats, so nothing reads as dropping out of the input.

extension AIAutocompleteDropdownView {

    /// The open fade's length (JS `.magicx-aia-dropdown--visible`, 320ms).
    static let openFadeDuration: TimeInterval = 0.32
    /// The open fade's start delay (JS 40ms), so the card arrives just after
    /// the input settles rather than on the same frame.
    static let openFadeDelay: TimeInterval = 0.04
    /// The close fade's length (JS 280ms).
    static let closeFadeDuration: TimeInterval = 0.28
    /// The shared soft ease (JS `cubic-bezier(0.25, 0.1, 0.25, 1)`).
    static let fadeTiming = UICubicTimingParameters(
        controlPoint1: CGPoint(x: 0.25, y: 0.1), controlPoint2: CGPoint(x: 0.25, y: 1))

    /// The open fade's animator, still to be given its animation and started
    /// after `openFadeDelay`.
    ///
    /// `isUserInteractionEnabled` is load-bearing: the fade animates the card's
    /// own container, and without it every tap that lands during the fade (an
    /// option row, the header, the skip button) is swallowed, so the dropdown
    /// reads as dead for the first frames of every open. Pinned by
    /// `AIAutocompleteDropdownViewTests.testOpenFadeKeepsTheCardTappable`.
    static func makeOpenFade() -> UIViewPropertyAnimator {
        let fade = UIViewPropertyAnimator(duration: openFadeDuration, timingParameters: fadeTiming)
        fade.isUserInteractionEnabled = true
        return fade
    }
}
