import UIKit

// Inline pill chip for an unfilled suggestion parameter (e.g. `[type]`),
// hosted in PillTextView's UITextView via a TextKit 2 view-based attachment.
// `PillAttachment` carries the data + appearance; `PillAttachmentViewProvider`
// supplies the live `PillChipView` and its layout bounds.

/// `NSTextAttachment` that renders a suggestion parameter as an inline pill.
///
/// `@MainActor`: `NSTextAttachment` is `NSObject`-rooted and cross-platform, so
/// its overridable methods are `nonisolated` by default. `viewProvider(for:…)`
/// constructs the `@MainActor` `PillAttachmentViewProvider`, so this type must
/// be main-actor-isolated too — anything touching UIKit state is
/// `@MainActor`. TextKit drives view-based attachments on the
/// main thread, so the isolation is satisfied at runtime.
@MainActor
final class PillAttachment: NSTextAttachment {
    /// Display text of the pill (the suggestion's `text`, e.g. `[type]`).
    let pillText: String

    /// Source suggestion `parameter`, carried for telemetry/diagnostics. Tap routing
    /// uses `actionableIndex`, not this.
    let suggestionParameter: String

    /// Index of the suggestion among the actionable (non-placeholder) ones.
    /// `PillTextView` passes this to `setActivePill` on tap.
    let actionableIndex: Int

    /// Styling tokens. Immutable: PillTextView rebuilds the attachment run on
    /// every render, so restyling happens by constructing a fresh attachment.
    let appearance: AIAutocompleteAppearance

    /// Whether this is the active pill (the one the dropdown is filling).
    /// Immutable for the same reason as `appearance`.
    let isActive: Bool

    /// Whether a fetch for this pill's options is in flight — renders the pill
    /// as a shimmering skeleton (text hidden) until the response lands.
    let isLoading: Bool

    init(
        pillText: String,
        suggestionParameter: String,
        actionableIndex: Int,
        appearance: AIAutocompleteAppearance,
        isActive: Bool = false,
        isLoading: Bool = false
    ) {
        self.pillText = pillText
        self.suggestionParameter = suggestionParameter
        self.actionableIndex = actionableIndex
        self.appearance = appearance
        self.isActive = isActive
        self.isLoading = isLoading
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PillAttachment is created programmatically and does not support NSCoding")
    }

    override func viewProvider(
        for parentView: UIView?,
        location: any NSTextLocation,
        textContainer: NSTextContainer?
    ) -> NSTextAttachmentViewProvider? {
        let provider = PillAttachmentViewProvider(
            textAttachment: self,
            parentView: parentView,
            textLayoutManager: textContainer?.textLayoutManager,
            location: location
        )
        provider.tracksTextAttachmentViewBounds = true
        return provider
    }
}

/// Supplies the `PillChipView` for a `PillAttachment` and reports its bounds to
/// the layout system.
///
/// `@MainActor` for the same reason as `PillAttachment`: `loadView()` builds a
/// `PillChipView` (`@MainActor` via `UIView`), which is a strict-concurrency
/// violation from the otherwise-`nonisolated` override.
@MainActor
final class PillAttachmentViewProvider: NSTextAttachmentViewProvider {
    private var pillAttachment: PillAttachment? { textAttachment as? PillAttachment }

    override func loadView() {
        guard let pillAttachment else {
            view = UIView()
            return
        }
        view = PillChipView(
            text: pillAttachment.pillText,
            appearance: pillAttachment.appearance,
            actionableIndex: pillAttachment.actionableIndex,
            isActive: pillAttachment.isActive,
            isLoading: pillAttachment.isLoading
        )
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any],
        location: any NSTextLocation,
        textContainer: NSTextContainer?,
        proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        // TextKit queries this during the metrics pass, which runs *before*
        // loadView() — so `view` is nil on the first call. Measure from the
        // attachment data (same math as the live chip) instead of returning
        // .zero, which would otherwise produce a 0×0 first frame that jumps to
        // full size once the view loads.
        let size: CGSize
        if let chip = view as? PillChipView {
            size = chip.intrinsicContentSize
        } else if let pillAttachment {
            size = PillChipView.chipSize(
                text: pillAttachment.pillText,
                appearance: pillAttachment.appearance,
                isActive: pillAttachment.isActive)
        } else {
            size = .zero
        }
        // Vertically center the chip on the text's mid-line (the midpoint between
        // ascender and descender) rather than offsetting only by the descender —
        // the latter pinned the chip's bottom to the baseline and let its full
        // height push *up*, so the pill text read much higher than the surrounding
        // text. `attachmentBounds.origin.y` is measured up from the baseline, so a
        // box of `size.height` is centered on `textMid` by starting it half its
        // height below that midpoint. Centering also keeps the chip from extending
        // far above the line's ascender, which is what let stacked pills overlap the
        // line above (tdb.md §6.2).
        let font = attributes[.font] as? UIFont ?? pillAttachment?.appearance.resolvedInlinePillFont
        let ascender = font?.ascender ?? 0
        let descender = font?.descender ?? 0          // negative
        let textMid = (ascender + descender) / 2
        return CGRect(x: 0, y: textMid - size.height / 2, width: size.width, height: size.height)
    }
}

/// Rounded chip view rendering the pill text with appearance styling.
final class PillChipView: UIView {
    /// Text insets for the inline pill — tight padding so the chip hugs the
    /// surrounding text. The vertical inset is deliberately small: the chip's
    /// height is the text's full line height plus this padding, so any extra here
    /// makes the chip taller than the line and lets it overlap the line above when
    /// pills wrap onto stacked rows. The line height already carries enough slack
    /// above the glyphs to read as a padded pill. Horizontally the inset is wider
    /// so a descender (p, y, g) on the first/last character clears the capsule's
    /// inward-curving edge. The dropdown pill bar passes its own insets (see
    /// `DropdownPillBarView`).
    static let defaultInsets = UIEdgeInsets(top: 1, left: 8, bottom: 1, right: 8)

    /// Positional emphasis ladder from the design system's Pill component (and
    /// React's `PILL_OPACITY`): the leading pill — the one the dropdown fills
    /// next — renders at 70%, the second at 40%, and the rest at 20%, so the
    /// queue reads progressively de-emphasized. Applies to loading skeletons
    /// too, matching React's skeleton pills.
    static func emphasisOpacity(forActionableIndex index: Int) -> CGFloat {
        switch index {
        case 0: 0.7
        case 1: 0.4
        default: 0.2
        }
    }

    private let label = UILabel()
    /// The original (un-styled) pill text. Kept so `intrinsicContentSize` can
    /// re-measure without reading it back through `label.text`, which now
    /// returns the uppercased string once `attributedText` is set.
    private let displayText: String
    /// Dashed outline (Figma "ParamPill"). A stroked rounded-rect sublayer
    /// rather than `layer.borderColor`, since only `CAShapeLayer` can draw a
    /// dashed stroke. Unused on loading skeletons (they paint a solid fill).
    private let borderLayer = CAShapeLayer()
    private let isActive: Bool
    private let isLoading: Bool
    private let appearance: AIAutocompleteAppearance
    private let insets: UIEdgeInsets
    /// The chip's text font. Defaults to the inline-pill resolution (the
    /// input's font) — the dropdown pill bar passes the dropdown's font so a
    /// chip always matches the container it renders in.
    private let font: UIFont
    private let shimmer = ShimmerAnimator()

    /// Border width clamped to non-negative — a negative `pillBorderWidth` would
    /// invert the stroke inset and paint the dashed outline outside the clipped
    /// bounds instead of inside them.
    private var resolvedBorderWidth: CGFloat { max(0, appearance.pillBorderWidth) }

    init(
        text: String,
        appearance: AIAutocompleteAppearance,
        actionableIndex: Int,
        isActive: Bool,
        isLoading: Bool = false,
        insets: UIEdgeInsets = PillChipView.defaultInsets,
        font: UIFont? = nil,
        sentenceCase: Bool = false
    ) {
        self.isActive = isActive
        self.isLoading = isLoading
        self.appearance = appearance
        self.insets = insets
        self.font = font ?? appearance.resolvedInlinePillFont
        self.displayText = text
        super.init(frame: .zero)
        // Param labels read as small-caps section headers: uppercased, tracked,
        // and a step smaller than the options they head. Rendered via
        // attributedText so the kerning applies; the same transform drives
        // `chipSize` so the chip's width always matches the drawn glyphs.
        label.attributedText = Self.styledLabel(
            text, baseFont: self.font, color: appearance.pillTextColor, isActive: isActive,
            sentenceCase: sentenceCase)
        label.textAlignment = .center
        label.isHidden = isLoading          // skeleton hides the text and shimmers the box
        addSubview(label)

        // Corner radius is clamped to half the height in `layoutSubviews` (a clean
        // capsule max) — CALayer does not clamp it itself, so a `pillCornerRadius`
        // larger than half the chip's height (easy to hit with a small font, which
        // makes the chip short) would overlap the top/bottom arcs into a pointy
        // lens. Set here too so the first paint before layout isn't square.
        layer.cornerRadius = appearance.pillCornerRadius
        layer.masksToBounds = true
        // Positional emphasis: the leading (active) pill is the most prominent
        // and each later pill fades further back, so the fill order reads at a
        // glance — no outline. Loading skeletons keep their slot's tier.
        alpha = Self.emphasisOpacity(forActionableIndex: actionableIndex)
        if isLoading {
            // Skeleton fills the interior (the base pill is now transparent) and
            // pulses so it still reads as a loading chip — no dashed outline.
            backgroundColor = appearance.shimmerColor
            shimmer.isEnabled = appearance.animationsEnabled
            shimmer.start(on: self)
        } else {
            // Figma "ParamPill": transparent fill (unless the consumer overrode
            // `pillBackgroundColor`) with an outline. The border path and its
            // trait-resolved stroke color are set in `layoutSubviews`, where the
            // final bounds and current trait collection are known. A `nil` dash
            // pattern strokes a continuous solid outline. `.none` skips the
            // outline entirely — a plain (text-only, with the default clear fill)
            // pill, so `layoutSubviews` also leaves the unattached layer alone.
            backgroundColor = appearance.pillBackgroundColor
            // The outline is optionally reserved for the active pill — the
            // one outlined slot being filled, the rest waiting.
            if appearance.pillBorderStyle != .none, isActive || appearance.showsInactivePillBorders {
                borderLayer.fillColor = UIColor.clear.cgColor
                borderLayer.lineWidth = resolvedBorderWidth
                borderLayer.lineDashPattern = appearance.pillBorderStyle == .dashed ? [4, 3] : nil
                layer.insertSublayer(borderLayer, at: 0)
            }
        }

        isAccessibilityElement = true
        accessibilityLabel = text
        // `.selected` lets VoiceOver announce which pill the dropdown is filling.
        accessibilityTraits = isActive ? [.button, .selected] : .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PillChipView is created programmatically and does not support NSCoding")
    }

    override var intrinsicContentSize: CGSize {
        Self.chipSize(text: displayText, appearance: appearance, insets: insets, font: font, isActive: isActive)
    }

    /// The small-caps label font — a step (0.8×) below the container font it's
    /// passed, matching the option-vs-label size hierarchy. The active param —
    /// the one the dropdown is filling — renders bold on top of its emphasis
    /// opacity, so the chip being answered is unmistakable. Derived through the
    /// descriptor so a consumer-supplied face keeps its family.
    static func labelFont(from base: UIFont, isActive: Bool = false) -> UIFont {
        let sized = base.withSize((base.pointSize * 0.8).rounded())
        guard isActive else { return sized }
        let descriptor = sized.fontDescriptor.addingAttributes(
            [.traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.bold]])
        return UIFont(descriptor: descriptor, size: sized.pointSize)
    }

    /// The rendered param-label string: uppercased, tracked (letter-spacing
    /// ~0.06em), in the smaller label font (bold when active). The single
    /// source both `init`'s label and `chipSize`'s measurement build from, so
    /// they never disagree. `sentenceCase` is the options box's header
    /// ("Task", not "TASK"): first letter capitalized, the rest as written,
    /// no tracking.
    static func styledLabel(
        _ text: String, baseFont: UIFont, color: UIColor, isActive: Bool = false,
        sentenceCase: Bool = false
    ) -> NSAttributedString {
        let font = labelFont(from: baseFont, isActive: isActive)
        guard sentenceCase else {
            return NSAttributedString(
                string: text.uppercased(),
                attributes: [.font: font, .kern: font.pointSize * 0.06, .foregroundColor: color])
        }
        return NSAttributedString(
            string: text.prefix(1).uppercased() + text.dropFirst(),
            attributes: [.font: font, .foregroundColor: color])
    }

    /// Chip size from text + appearance, independent of a live view — shared with
    /// `PillAttachmentViewProvider.attachmentBounds` so the two never disagree.
    /// `font` nil falls back to the inline-pill resolution, matching `init`.
    /// Measures the styled (uppercased + tracked + smaller, bold when active)
    /// label so the chip's box matches what `init` draws.
    static func chipSize(
        text: String,
        appearance: AIAutocompleteAppearance,
        insets: UIEdgeInsets = PillChipView.defaultInsets,
        font: UIFont? = nil,
        isActive: Bool = false,
        sentenceCase: Bool = false
    ) -> CGSize {
        let resolvedFont = font ?? appearance.resolvedInlinePillFont
        let textSize = styledLabel(
            text, baseFont: resolvedFont, color: .clear, isActive: isActive, sentenceCase: sentenceCase).size()
        return CGSize(
            width: ceil(textSize.width) + insets.left + insets.right,
            height: ceil(textSize.height) + insets.top + insets.bottom
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.inset(by: insets)
        // Clamp to half the height so a large `pillCornerRadius` rounds into a
        // capsule rather than overlapping its arcs into a pointy lens.
        let radius = min(appearance.pillCornerRadius, bounds.height / 2)
        layer.cornerRadius = radius
        if isLoading {
            shimmer.updateBounds(bounds)
        } else if appearance.pillBorderStyle != .none, isActive || appearance.showsInactivePillBorders {
            // Inset the stroke by half its width so it paints fully inside the
            // clipped bounds, and resolve the (possibly dynamic) border color
            // against the live trait collection — a `CAShapeLayer` stroke is a
            // CGColor snapshot and won't self-track light/dark otherwise.
            let inset = resolvedBorderWidth / 2
            borderLayer.frame = bounds
            borderLayer.path = UIBezierPath(
                roundedRect: bounds.insetBy(dx: inset, dy: inset),
                cornerRadius: max(0, radius - inset)).cgPath
            borderLayer.strokeColor = appearance.pillBorderColor
                .resolvedColor(with: traitCollection).cgColor
        }
    }

    /// Re-resolves the dashed border's stroke color against the current trait
    /// collection. `CAShapeLayer.strokeColor` is a CGColor snapshot that — unlike
    /// `backgroundColor` — doesn't self-track a light/dark flip, and the dropdown
    /// pill bar's chips aren't rebuilt on a trait change the way the inline run is,
    /// so the host calls this on an interface-style change. No-op for loading
    /// skeletons (they paint a solid fill and draw no outline).
    func refreshTraitDependentColors() {
        guard !isLoading, appearance.pillBorderStyle != .none else { return }
        borderLayer.strokeColor = appearance.pillBorderColor
            .resolvedColor(with: traitCollection).cgColor
    }
}
