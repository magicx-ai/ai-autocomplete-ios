import UIKit

// A non-interactive overlay that sweeps a soft light band over the text beneath
// it — a "glint", used to shimmer a newly-promoted param's text. Distinct from
// `ShimmerAnimator`, which masks its host to render a skeleton; this only sits
// *above* text so the glyphs stay visible while the band passes.
//
// When the param wraps onto more than one line the sweep travels in reading
// order: one band per line, played top-to-bottom in sequence, each confined to
// that line's glyph rect — so the glint crosses the first line's words, then the
// wrapped line's, rather than both lines at once or edge-to-edge.

/// Overlay that shimmers the text under it with a light sweep that travels line
/// by line in reading order. Position it over the param's union rect, set
/// `lineRects` (each line's glyph rect, top-to-bottom, in this view's coordinate
/// space), then call `start()`.
final class TextShimmerView: UIView {
    private static let animationKey = "aiAutocomplete.textShimmer"
    /// The sweep window, split evenly across the param's lines (so each line's glint
    /// is brisk — a single line gets the whole window, two lines get half each).
    private static let sweepWindow: CFTimeInterval = 0.6
    /// A short pause between one line's sweep ending and the next line's starting,
    /// so a wrapped param reads as "first line, *then* the wrapped line" rather than
    /// one continuous run. `start()` returns the full length including these gaps so
    /// the caller can hold the param's "new" state until the sweep finishes.
    private static let interLineDelay: CFTimeInterval = 0.1

    /// Per-line glyph rects (this view's coordinate space), ordered top-to-bottom.
    /// Each gets its own band, swept in turn, so a param that wraps shimmers its
    /// first line, then the wrapped line — and only across its own words on each.
    var lineRects: [CGRect] = [] {
        didSet { layoutBands() }
    }

    /// Tint of the sweep band. Set it to the color *behind* the text (the input
    /// surface), so the glint washes the glyphs toward the background and stays
    /// invisible over the background itself — which is what makes it read as a
    /// shimmer on the text rather than a bar passing over it. Pass a resolved
    /// (non-dynamic) color; the bands are `CAGradientLayer`s whose CGColors don't
    /// self-resolve on a trait flip. Defaults to white (correct for a light
    /// surface; a dark surface needs black). All three stops share this RGB and
    /// vary only in alpha, so the gradient interpolates cleanly with no fringe.
    var bandTint: UIColor = .white {
        didSet { bands.forEach { applyColors(to: $0) } }
    }

    /// One gradient band per line, swept in sequence by `start()`.
    private var bands: [CAGradientLayer] = []

    /// Host-layer time `start()` was called, nil when idle. The sweep's
    /// animations are derived from this timeline, so a mid-sweep band rebuild
    /// (the line count can settle a layout pass after the sweep starts) re-adds
    /// the animations against the *original* start time and the sweep continues
    /// seamlessly — instead of the rebuild silently killing it.
    private var sweepStart: CFTimeInterval?

    /// Whether a sweep is in flight (started and not yet stopped).
    var isSweeping: Bool { sweepStart != nil }

    /// Full run length (sweeps + inter-line gaps) for the current line count.
    var runLength: CFTimeInterval {
        Self.sweepWindow + Self.interLineDelay * CFTimeInterval(max(1, lineRects.count) - 1)
    }

    /// Time left in the in-flight sweep, or nil when idle. Recomputed from the
    /// current line count, so a mid-sweep geometry correction that lengthens
    /// the run is reflected — the caller re-arms its teardown from this.
    var remainingRunLength: CFTimeInterval? {
        guard let sweepStart else { return nil }
        let elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - sweepStart
        return max(0, runLength - elapsed)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TextShimmerView is created programmatically and does not support NSCoding")
    }

    private func applyColors(to band: CAGradientLayer) {
        band.colors = [
            bandTint.withAlphaComponent(0).cgColor,
            bandTint.withAlphaComponent(0.6).cgColor,
            bandTint.withAlphaComponent(0).cgColor
        ]
    }

    /// (Re)builds one band per line rect, parked off the leading edge (invisible).
    /// A fresh build each promotion keeps the band count in step with the line
    /// count. With a sweep in flight, the rebuilt bands immediately re-join its
    /// timeline (see `addSweepAnimations`).
    private func rebuildBands() {
        bands.forEach { $0.removeFromSuperlayer() }
        bands = lineRects.map { rect in
            let band = CAGradientLayer()
            band.startPoint = CGPoint(x: 0, y: 0.5)
            band.endPoint = CGPoint(x: 1, y: 0.5)
            // Parked off the leading edge: before its slot the band shows this
            // model value (the bright stop clamped off-screen), so it's invisible.
            band.locations = [-0.6, -0.3, 0.0]
            applyColors(to: band)
            band.frame = rect
            layer.addSublayer(band)
            return band
        }
        if isSweeping {
            addSweepAnimations()
        }
    }

    /// Repositions the existing bands to the current line rects, rebuilding if the
    /// line count changed. Actions are disabled so the frames snap rather than
    /// animate, and the in-flight `locations` sweep (a different keypath) is
    /// untouched.
    private func layoutBands() {
        guard bands.count == lineRects.count else {
            rebuildBands()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (band, rect) in zip(bands, lineRects) {
            band.frame = rect
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutBands()
    }

    /// Plays the staggered sweep: line 0 first, then line 1, … each taking an even
    /// share of `sweepWindow`, with `interLineDelay` between them. Each line's band
    /// sweeps its bright stripe across that line's width; before its slot the band
    /// sits parked off the leading edge (invisible), and after it the swept-off end
    /// state is held (also invisible), so only one line glints at a time and nothing
    /// lingers. Returns the full run length (sweeps + gaps) so the caller can keep
    /// the param alive until the sweep completes.
    @discardableResult
    func start() -> CFTimeInterval {
        sweepStart = layer.convertTime(CACurrentMediaTime(), from: nil)
        rebuildBands()   // re-joins the just-opened timeline via `addSweepAnimations`
        return runLength
    }

    /// Adds each band's sweep animation against the in-flight timeline. Bands
    /// whose slot is ahead sit parked (a future `beginTime` leaves the model
    /// value showing); a band whose slot already passed holds its swept-off end
    /// state (`fillMode` + past `beginTime`); a band mid-slot picks up mid-sweep.
    /// That makes this safe to call both at `start()` and on a mid-sweep rebuild.
    private func addSweepAnimations() {
        guard let sweepStart else { return }
        let count = max(1, bands.count)
        let segment = Self.sweepWindow / CFTimeInterval(count)
        let stride = segment + Self.interLineDelay
        for (index, band) in bands.enumerated() {
            let sweep = CABasicAnimation(keyPath: "locations")
            sweep.fromValue = [-0.6, -0.3, 0.0] as [NSNumber]
            sweep.toValue = [1.0, 1.3, 1.6] as [NSNumber]
            sweep.duration = segment
            sweep.beginTime = sweepStart + CFTimeInterval(index) * stride
            sweep.timingFunction = CAMediaTimingFunction(name: .easeOut)
            // Hold the end state (band swept off) instead of snapping back to the
            // parked model value when each line's segment completes.
            sweep.fillMode = .forwards
            sweep.isRemovedOnCompletion = false
            band.add(sweep, forKey: Self.animationKey)
        }
    }

    /// Ends the sweep: closes the timeline and removes every line's animation.
    /// Safe to call when idle.
    func stop() {
        sweepStart = nil
        bands.forEach { $0.removeAnimation(forKey: Self.animationKey) }
    }
}
