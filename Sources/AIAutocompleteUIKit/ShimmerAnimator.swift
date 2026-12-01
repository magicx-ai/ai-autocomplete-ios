import UIKit

// Reusable skeleton-shimmer driver. A horizontal `CAGradientLayer` installed as
// the host view's layer mask, with a bright band swept across via a `locations`
// `CABasicAnimation`. The host view supplies the base color (its
// `backgroundColor`, typically `appearance.shimmerColor`); this type only owns
// the moving highlight.
//
// iOS renders the loading skeleton as a gradient sweep rather than React's
// opacity pulse — same intent (a "this is loading" shimmer), native idiom.
// Consumers: `SuggestionCell` and the inline pill skeletons while a fetch is in
// flight. Honors an `isEnabled` gate (driven by `appearance.animations`).

/// Drives a skeleton-shimmer sweep over a host view. `@MainActor` — all Core
/// Animation work happens on the main thread.
@MainActor
final class ShimmerAnimator {
    /// When `false`, `start(on:)` is a no-op and tears down any active sweep —
    /// the host view is left showing its static base color.
    var isEnabled: Bool = true

    /// One full left-to-right sweep duration. Defaults to 1.4s (matches the
    /// React skeleton cadence).
    var duration: CFTimeInterval = 1.4

    /// Corner radius for the mask. Set it to the host's corner radius so the
    /// sweep stays rounded — an explicit `layer.mask` otherwise overrides the
    /// host's own `cornerRadius`, squaring off the corners.
    var cornerRadius: CGFloat = 0 {
        didSet {
            // Actions disabled for the same reason as `updateBounds`: a
            // standalone layer animates `cornerRadius` implicitly otherwise.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradient.cornerRadius = cornerRadius
            CATransaction.commit()
        }
    }

    /// Whether a sweep is currently installed and animating.
    private(set) var isAnimating = false

    private let gradient = CAGradientLayer()
    private weak var hostLayer: CALayer?

    private static let animationKey = "aiAutocomplete.shimmer"

    init() {
        // Alpha-graded white: the mask reveals the host's base color brightly
        // under the centre band and dims it toward the edges.
        gradient.colors = [
            UIColor(white: 1, alpha: 0.4).cgColor,
            UIColor(white: 1, alpha: 1.0).cgColor,
            UIColor(white: 1, alpha: 0.4).cgColor
        ]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = [-1.0, -0.5, 0.0]
        gradient.masksToBounds = true   // clip to `cornerRadius` so corners round
    }

    /// Installs the gradient as `view`'s layer mask and starts the repeating
    /// sweep. Call `updateBounds(_:)` from the host's `layoutSubviews` so the
    /// mask tracks size changes. A no-op (and teardown) when `isEnabled` is off.
    func start(on view: UIView) {
        guard isEnabled else {
            stop()
            return
        }
        let layer = view.layer
        hostLayer = layer
        // The gradient is a standalone (non-view-backed) layer, so a `frame`
        // change implicitly animates over CA's default 0.25s. As a mask that
        // would reveal the host bar progressively — reading as the bar growing
        // into place when its width changes between configurations. Commit the
        // frame with actions disabled so the mask snaps to size.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = view.bounds
        layer.mask = gradient
        CATransaction.commit()

        // Sweep the bright band from fully off the leading edge to fully off the
        // trailing edge. CAGradientLayer clamps out-of-range stops, so the band
        // enters and exits cleanly.
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-1.0, -0.5, 0.0] as [NSNumber]
        sweep.toValue = [1.0, 1.5, 2.0] as [NSNumber]
        sweep.duration = duration
        sweep.repeatCount = .infinity
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        gradient.add(sweep, forKey: Self.animationKey)
        isAnimating = true
    }

    /// Resizes the mask to `bounds`. Drive from the host's `layoutSubviews`.
    /// Actions disabled: the gradient is a standalone layer, so an unguarded
    /// `frame` change implicitly animates and the mask reveals the host bar
    /// progressively — looking like the bar grows when its width changes.
    func updateBounds(_ bounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    /// Stops the sweep and removes the mask, restoring the host's normal
    /// rendering. Safe to call when not animating.
    /// **Consumers must call this before releasing the animator** 
    func stop() {
        gradient.removeAnimation(forKey: Self.animationKey)
        if hostLayer?.mask === gradient {
            hostLayer?.mask = nil
        }
        hostLayer = nil
        isAnimating = false
    }
}
