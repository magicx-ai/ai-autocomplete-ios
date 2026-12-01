import UIKit

// The header over traditional autocomplete options ("Smart Suggestion"), drawn
// in the dropdown pill bar where the question chips sit. It matches the web
// SDK's design 12: plain words in the pill color at 70%, a purple sparkle after
// them that twinkles, and a faint purple band that crosses the words, both on a
// 3.6s cycle. It is a header, not a question, so it drops the small-caps look,
// never fades by position (except as a loading skeleton) and takes no taps.

/// The traditional autocomplete header chip in the dropdown pill bar.
final class SmartSuggestionChipView: UIView {
    /// The sparkle and the peak of the shimmer band (web `--aia-smart-suggestion-accent`).
    static let accentColor = UIColor(red: 0x8B / 255, green: 0x5C / 255, blue: 0xF6 / 255, alpha: 1)
    /// The soft edges of the shimmer band (web `--aia-smart-suggestion-glow`).
    static let glowColor = UIColor(red: 0xC4 / 255, green: 0xB5 / 255, blue: 0xFD / 255, alpha: 1)
    /// One cycle of the twinkle and the shimmer.
    static let cycleDuration: CFTimeInterval = 3.6
    /// Gap between the words and the sparkle.
    static let sparkleGap: CGFloat = 5
    /// The sparkle's side, as a multiple of the header font size (web `1.15em`).
    static let sparkleScale: CGFloat = 1.15
    /// The words' opacity: the grey of a leading pill label. The sparkle stays full strength.
    static let wordsAlpha: CGFloat = 0.7

    private static let twinkleKey = "aiAutocomplete.smartSuggestion.twinkle"
    private static let shimmerKey = "aiAutocomplete.smartSuggestion.shimmer"

    private let words = UILabel()
    /// Holds the words and the band over them, so the band shares their 70%.
    private let wordsContainer = UIView()
    /// Carries the purple band and clips it to the glyphs through `mask`.
    private let bandView = UIView()
    private let band = CAGradientLayer()
    private let sparkle = CALayer()
    private let displayText: String
    private let appearance: AIAutocompleteAppearance
    private let insets: UIEdgeInsets
    /// The container's pill font, which the chip is sized from.
    private let baseFont: UIFont
    /// The header font the words draw in.
    private let font: UIFont
    private let isLoading: Bool
    private let shimmer = ShimmerAnimator()

    /// - Parameters:
    ///   - font: The pill font of the container; the header draws at 90% of it.
    ///   - actionableIndex: The chip's slot, which sets its opacity only while loading.
    init(
        text: String,
        appearance: AIAutocompleteAppearance,
        actionableIndex: Int,
        isLoading: Bool,
        insets: UIEdgeInsets,
        font: UIFont
    ) {
        self.displayText = text
        self.appearance = appearance
        self.insets = insets
        self.baseFont = font
        self.font = Self.headerFont(from: font)
        self.isLoading = isLoading
        super.init(frame: .zero)

        words.attributedText = Self.styledLabel(text, font: self.font, color: appearance.pillTextColor)
        let glyphs = UILabel()
        glyphs.attributedText = Self.styledLabel(text, font: self.font, color: .black)
        bandView.mask = glyphs
        wordsContainer.alpha = Self.wordsAlpha
        wordsContainer.addSubview(words)
        wordsContainer.addSubview(bandView)
        addSubview(wordsContainer)

        let accent = Self.accentColor.cgColor
        let glow = Self.glowColor.cgColor
        let clear = Self.accentColor.withAlphaComponent(0).cgColor
        band.colors = [clear, glow, accent, glow, clear]
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        // At rest the band waits past the trailing edge, out of sight.
        band.locations = Self.bandLocations(center: Self.bandEnd)
        bandView.layer.addSublayer(band)

        for index in Self.sparklePaths.indices {
            let shape = CAShapeLayer()
            shape.fillColor = accent
            // The small star sits a step back from the large one.
            shape.opacity = index == 0 ? 1 : 0.7
            sparkle.addSublayer(shape)
        }
        sparkle.anchorPoint = CGPoint(x: 0.45, y: 0.55)
        layer.addSublayer(sparkle)

        layer.cornerRadius = appearance.pillCornerRadius
        layer.masksToBounds = true
        if isLoading {
            // A skeleton like the chips beside it: no purple, the words and
            // sparkle hidden but still holding the chip's width.
            wordsContainer.isHidden = true
            sparkle.isHidden = true
            backgroundColor = appearance.shimmerColor
            alpha = PillChipView.emphasisOpacity(forActionableIndex: actionableIndex)
            shimmer.isEnabled = appearance.animationsEnabled
            shimmer.start(on: self)
        } else {
            backgroundColor = appearance.pillBackgroundColor
        }

        // VoiceOver reads the words as a header; the sparkle is a layer and is never read.
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SmartSuggestionChipView is created programmatically and does not support NSCoding")
    }

    override var intrinsicContentSize: CGSize {
        Self.chipSize(text: displayText, insets: insets, font: baseFont)
    }

    /// The header font: 90% of the container's pill font, medium weight. Derived
    /// through the descriptor so a consumer-supplied face keeps its family.
    static func headerFont(from base: UIFont) -> UIFont {
        let descriptor = base.fontDescriptor.addingAttributes(
            [.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.medium]])
        return UIFont(descriptor: descriptor, size: base.pointSize * 0.9)
    }

    /// The words as drawn: plain case, no extra tracking.
    static func styledLabel(_ text: String, font: UIFont, color: UIColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    /// Chip size for `text` in a container whose pill font is `font`, shared with
    /// the pill bar's layout so the two never disagree.
    static func chipSize(text: String, insets: UIEdgeInsets, font: UIFont) -> CGSize {
        let header = headerFont(from: font)
        let textSize = styledLabel(text, font: header, color: .clear).size()
        let side = header.pointSize * sparkleScale
        return CGSize(
            width: ceil(textSize.width) + sparkleGap + ceil(side) + insets.left + insets.right,
            height: ceil(max(textSize.height, side)) + insets.top + insets.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(appearance.pillCornerRadius, bounds.height / 2)
        let content = bounds.inset(by: insets)
        let textSize = words.intrinsicContentSize
        let side = font.pointSize * Self.sparkleScale
        wordsContainer.frame = CGRect(
            x: content.minX, y: content.midY - textSize.height / 2,
            width: ceil(textSize.width), height: textSize.height)
        words.frame = wordsContainer.bounds
        bandView.frame = wordsContainer.bounds
        bandView.mask?.frame = bandView.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.frame = bandView.bounds
        // Setting bounds and position, not frame, keeps the twinkle's transform intact.
        sparkle.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        sparkle.position = CGPoint(
            x: wordsContainer.frame.maxX + Self.sparkleGap + side * sparkle.anchorPoint.x,
            y: content.midY - side / 2 + side * sparkle.anchorPoint.y)
        var scale = CGAffineTransform(scaleX: side / 24, y: side / 24)
        for (shape, path) in zip(sparkle.sublayers ?? [], Self.sparklePaths) {
            guard let shape = shape as? CAShapeLayer else { continue }
            shape.frame = sparkle.bounds
            shape.path = path.cgPath.copy(using: &scale)
        }
        CATransaction.commit()
        if isLoading { shimmer.updateBounds(bounds) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Core Animation drops animations when a layer leaves the window, so
        // they are added each time the chip appears.
        if window == nil || isLoading || !appearance.animationsEnabled {
            stopMotion()
        } else {
            startMotion()
        }
    }

    /// Whether the twinkle and the shimmer are running.
    var isAnimating: Bool {
        sparkle.animation(forKey: Self.twinkleKey) != nil && band.animation(forKey: Self.shimmerKey) != nil
    }

    private func startMotion() {
        // The pill bar rebuilds its chips on every keystroke, so both animations
        // count their cycles from a shared clock: a new chip picks up where the
        // one it replaced left off, instead of twinkling again at once.
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        let cycleStart = now - fmod(now, Self.cycleDuration)

        // The sparkle swells and turns over the first 30% of the cycle, then rests.
        let twinkle = CAKeyframeAnimation(keyPath: "transform")
        let peak = CATransform3DRotate(CATransform3DMakeScale(1.28, 1.28, 1), 24 * .pi / 180, 0, 0, 1)
        twinkle.values = [CATransform3DIdentity, peak, CATransform3DIdentity, CATransform3DIdentity]
            .map { NSValue(caTransform3D: $0) }
        twinkle.keyTimes = [0, 0.1, 0.3, 1]
        twinkle.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        twinkle.duration = Self.cycleDuration
        twinkle.repeatCount = .infinity
        twinkle.beginTime = sparkle.convertTime(cycleStart, from: layer)
        sparkle.add(twinkle, forKey: Self.twinkleKey)

        // The band crosses the words over the first 32% of the cycle, then waits off the end.
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = Self.bandLocations(center: Self.bandStart)
        sweep.toValue = Self.bandLocations(center: Self.bandEnd)
        sweep.duration = Self.cycleDuration * 0.32
        sweep.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1)
        let cycle = CAAnimationGroup()
        cycle.animations = [sweep]
        cycle.duration = Self.cycleDuration
        cycle.repeatCount = .infinity
        cycle.beginTime = band.convertTime(cycleStart, from: layer)
        band.add(cycle, forKey: Self.shimmerKey)
    }

    private func stopMotion() {
        sparkle.removeAnimation(forKey: Self.twinkleKey)
        band.removeAnimation(forKey: Self.shimmerKey)
    }

    // MARK: - Shimmer band

    /// Band centers, as a fraction of the words' width, at the start and end of a
    /// sweep: fully off the leading edge, then fully off the trailing one.
    private static let bandStart: CGFloat = -0.5
    private static let bandEnd: CGFloat = 1.5

    /// Gradient stops for a band centered at `center`. The web band spans 16% of a
    /// gradient three times the words' width, so 48% of the words, with its glow
    /// 6% either side of the peak.
    static func bandLocations(center: CGFloat) -> [NSNumber] {
        [center - 0.24, center - 0.06, center, center + 0.06, center + 0.24].map { NSNumber(value: Double($0)) }
    }

    // MARK: - Sparkle

    /// The sparkle on a 24×24 grid: a large four-point star and a small one. The
    /// same curves as the web SDK's `SMART_SUGGESTION_SPARKLE_PATHS`.
    static let sparklePaths: [UIBezierPath] = [
        fourPointStar(center: CGPoint(x: 10.2, y: 11), radius: 7.8, near: 0.5, far: 4.3),
        fourPointStar(center: CGPoint(x: 19, y: 4.5), radius: 2.7, near: 0.2, far: 1.5)
    ]

    /// A star with points `radius` from `center`, each side a curve pulled in
    /// toward the center. `near` and `far` are the control points' offsets from a
    /// point, across and along its axis, as in the web path's relative curves.
    static func fourPointStar(center ctr: CGPoint, radius rad: CGFloat, near: CGFloat, far: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: ctr.x, y: ctr.y - rad))
        path.addCurve(
            to: CGPoint(x: ctr.x + rad, y: ctr.y),
            controlPoint1: CGPoint(x: ctr.x + near, y: ctr.y - rad + far),
            controlPoint2: CGPoint(x: ctr.x + rad - far, y: ctr.y - near))
        path.addCurve(
            to: CGPoint(x: ctr.x, y: ctr.y + rad),
            controlPoint1: CGPoint(x: ctr.x + rad - far, y: ctr.y + near),
            controlPoint2: CGPoint(x: ctr.x + near, y: ctr.y + rad - far))
        path.addCurve(
            to: CGPoint(x: ctr.x - rad, y: ctr.y),
            controlPoint1: CGPoint(x: ctr.x - near, y: ctr.y + rad - far),
            controlPoint2: CGPoint(x: ctr.x - rad + far, y: ctr.y + near))
        path.addCurve(
            to: CGPoint(x: ctr.x, y: ctr.y - rad),
            controlPoint1: CGPoint(x: ctr.x - rad + far, y: ctr.y - near),
            controlPoint2: CGPoint(x: ctr.x - near, y: ctr.y - rad + far))
        path.close()
        return path
    }
}
