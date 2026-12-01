import AIAutocompleteCore
import UIKit

// The dropdown's pill bar: a horizontally-scrolling row of unfilled-parameter
// chips shown inside the dropdown when `pillPlacement == .dropdown` (tdb.md §6.2,
// React's dropdown pill list). It reuses `PillChipView` — the same chip the
// inline path renders — so the two presentations never drift, and reports tap
// to `onSelectPill`, which the host wires to `controller.setActivePill(_:)`.
//
// The host (`AIAutocompleteDropdownView`) places this bar nearest the input edge:
// above the option grid when the dropdown sits below the input, below it when the
// dropdown floats above — matching React's column-reverse ordering keyed off
// `optionsPosition`.

/// A single row of pill chips for the dropdown.
final class DropdownPillBarView: UIView {
    /// Padding between the chips and the dropdown's input edge (the bar's top
    /// when the dropdown sits below the input, its bottom when above) — the
    /// Mobile frame's 10pt card padding. Together with the horizontal inset it
    /// also keeps a corner chip inside the card's rounded curve (a point 8pt in
    /// from both edges clears the default 6pt corner, and stays inside the
    /// curve of any corner up to a 27pt radius).
    private static let edgePadding: CGFloat = 10
    /// Padding between the chips and the option grid on the bar's other side —
    /// zero, because the grid's own 8pt section inset already separates the
    /// first option from the chips.
    private static let gridSidePadding: CGFloat = 0
    /// Trailing inset at the bar's edge — the Mobile frame's 8pt card padding.
    private static let trailingInset: CGFloat = 8
    /// Leading inset of the pill bar, chosen so the chips align to the option
    /// column below. When the chips carry a border, their *border edge* lands on
    /// the option text's leading (the border reads as the chip's visual edge);
    /// borderless, the chip *text* lands there instead. Recomputed on appearance
    /// change (border presence and `optionLeadingInset` can both shift).
    private var leadingInset: CGFloat {
        let optionText = SuggestionGridView.optionTextLeadingInset(for: appearance)
        // The cell content edge — where the option loaders (and, per the design,
        // the pill chips' loading skeletons) start; the option text sits a chip
        // inset further in.
        let contentEdge = max(0, optionText - Self.chipInsets.left)
        // A loading skeleton has no outline yet, so it aligns to the content
        // column (the option loaders below) rather than an eventual border edge —
        // regardless of the pill's border style.
        guard !inlineLoading else { return contentEdge }
        let hasBorder = appearance.pillBorderStyle != .none && appearance.pillBorderWidth > 0
        return hasBorder ? optionText : contentEdge
    }
    /// Spacing between adjacent chips (Mobile frame: ~3pt).
    private static let chipSpacing: CGFloat = 3
    /// Text insets for the dropdown chips — the Mobile frame's compact box
    /// (chip height tracks the pill font's line height plus 3.5pt per side),
    /// with enough side padding that a descender (p, y, g) on the first/last
    /// character clears the capsule's inward-curving edge.
    private static let chipInsets = UIEdgeInsets(top: 3.5, left: 6, bottom: 3.5, right: 6)

    // MARK: - Skip button metrics

    /// Padding inside the skip button's tap target / hover fill — React's
    /// `padding: 5px 8px`.
    private static let skipInsets = NSDirectionalEdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8)
    /// The skip label's size as a fraction of the resolved option font: about
    /// the header's own size, since it now reads as part of "Task | skip".
    /// Kept as a ratio rather than a literal so it still tracks Dynamic Type
    /// and a consumer-supplied `optionFont`.
    private static let skipFontRatio: CGFloat = 0.8
    /// Floor for the scaled skip label, so the smallest Dynamic Type settings
    /// can't shrink it below legibility.
    private static let skipFontMinimumSize: CGFloat = 9
    /// Gap between the last chip and the skip button.
    private static let skipLeadingGap: CGFloat = 6
    /// The thin line between the header and "skip".
    private static let dividerSize = CGSize(width: 1, height: 12)
    /// Width of the fade that overflowing chips scroll under, so they dissolve
    /// before reaching the skip button instead of colliding with it. React's
    /// `mask-image` on `.magicx-aia-pill-scroll` uses the same 48px ramp.
    private static let scrollFadeWidth: CGFloat = 48
    /// Opacity of the skip button while disabled — React's `:disabled` rule.
    private static let skipDisabledAlpha: CGFloat = 0.5
    /// The server's type for non-actionable filler suggestions. Mirrors the Core
    /// controller's own constant, which is private to that module.
    private static let placeholderSuggestionParameter = "placeholder"

    /// Visual styling. Setting it rebuilds the chips against the new tokens.
    var appearance: AIAutocompleteAppearance {
        didSet { rebuild() }
    }

    /// `controller.language`: the skip button's words and the traditional
    /// autocomplete header follow it (English when `nil`).
    var language: String? {
        didSet {
            guard language != oldValue else { return }
            applySkipStyle(font: skipFont)
            rebuild()
        }
    }

    /// Invoked with the tapped chip's actionable index (its position among the
    /// unfilled suggestions), to be forwarded to `controller.setActivePill(_:)`.
    var onSelectPill: (@MainActor (Int) -> Void)?

    /// Called when the bar's height changes (pills appear / disappear), so the
    /// host dropdown can re-publish its `intrinsicContentSize` for SwiftUI. Hops
    /// nothing — both set and called from this `@MainActor` view — but annotated to
    /// match `onSelectPill` and keep the callback main-actor-isolated under strict
    /// concurrency (it invalidates UIKit layout state).
    var onPreferredHeightChange: (@MainActor () -> Void)?

    /// Invoked when the trailing "skip" button is tapped — the host wires it to
    /// `controller.skipActivePill()`.
    var onSkip: (@MainActor () -> Void)?

    /// Clips and fades the chip scroller. The mask lives here rather than on
    /// `scrollView` because a scroll view's own layer bounds track
    /// `contentOffset` — a mask applied there would scroll away with the
    /// content instead of staying pinned to the viewport's trailing edge. It
    /// also must not cover the skip button, which is this view's sibling:
    /// React makes the same split (`.magicx-aia-pill-scroll` carries the mask,
    /// `.magicx-aia-pill-bar` does not).
    private let scrollClip = UIView()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let skipButton = UIButton(type: .custom)
    /// The thin line between the header and "skip"; shown and hidden with skip.
    private let skipDivider = UIView()
    private let scrollFadeMask = CAGradientLayer()
    private var heightConstraint: NSLayoutConstraint?
    /// Trailing pin used when the skip button is hidden — the scroller takes
    /// the whole bar. Mutually exclusive with `scrollTrailingToSkip`.
    private var scrollTrailingToBar: NSLayoutConstraint?
    /// Trailing pin used when the skip button is showing.
    private var scrollTrailingToSkip: NSLayoutConstraint?
    /// The chips' leading pin — its constant is `leadingInset`, updated on every
    /// appearance change so the alignment tracks border presence and the option
    /// inset.
    private var stackLeadingConstraint: NSLayoutConstraint?

    /// Retained so an appearance change can rebuild the chips without the host
    /// re-supplying state.
    private var suggestions: [Suggestion] = []
    private var inlineLoading = false
    /// Whether the bar should end in the skip button. The host ANDs the
    /// consumer's `showSkipButton` with "not re-editing" before setting it.
    private var showSkipButton = false
    /// Extra disabled gate beyond `inlineLoading`. The host passes
    /// `inSelectionAnimation`: the loading flag is deliberately suppressed for
    /// that window (no skeleton flicker while the answered pill animates out),
    /// but `skipActivePill()` no-ops in it — so the button must render
    /// disabled rather than swallow taps silently.
    private var skipDisabled = false

    /// The bar's current height — 0 when there are no pills, so an empty bar
    /// reserves no space in the dropdown.
    var preferredHeight: CGFloat { heightConstraint?.constant ?? 0 }

    /// Vertical padding above the chips: the dropdown-edge share when the bar
    /// sits at the dropdown's top (`optionsPosition == .below`), the grid share
    /// when the grid is above it (`.above`).
    private let topPadding: CGFloat
    /// Vertical padding below the chips — the counterpart of `topPadding`.
    private let bottomPadding: CGFloat

    init(appearance: AIAutocompleteAppearance, placement: AIAutocompleteController.OptionsPosition) {
        self.appearance = appearance
        // The bar hugs the dropdown's input edge (host places it there):
        // 10pt toward that edge, 0 toward the grid (which supplies its own 8).
        self.topPadding = placement == .below ? Self.edgePadding : Self.gridSidePadding
        self.bottomPadding = placement == .below ? Self.gridSidePadding : Self.edgePadding
        super.init(frame: .zero)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        // The bar is tap-driven; the default ~150ms touch-delay would only hold
        // back touch-down feedback, never the tap itself, but disable it anyway so
        // chip taps register instantly. Horizontal scrolling still works — the pan
        // recognizer resolves independently.
        scrollView.delaysContentTouches = false

        scrollClip.translatesAutoresizingMaskIntoConstraints = false
        scrollClip.backgroundColor = .clear
        // Horizontal ramp, opaque until the last `scrollFadeWidth` points.
        scrollFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        scrollFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        scrollFadeMask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        scrollClip.layer.mask = scrollFadeMask
        addSubview(scrollClip)
        scrollClip.addSubview(scrollView)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Self.chipSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        configureSkipButton()
        addSubview(skipButton)
        skipDivider.translatesAutoresizingMaskIntoConstraints = false
        skipDivider.isUserInteractionEnabled = false
        skipDivider.isHidden = true
        addSubview(skipDivider)

        setUpConstraints()
    }

    private func setUpConstraints() {
        let height = heightAnchor.constraint(equalToConstant: 0)
        // Below required (see `SuggestionGridView`'s height): a host frame transiently
        // shorter than the chrome would hard-conflict a required height; let it yield.
        height.priority = .required - 1
        heightConstraint = height
        // Asymmetric vertical padding (edge 10 / grid 0). Below required too, so when a
        // transient pass squeezes the bar these pins yield instead of breaking + logging.
        let scrollTop = scrollClip.topAnchor.constraint(equalTo: topAnchor, constant: topPadding)
        let scrollBottom = scrollClip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -bottomPadding)
        scrollTop.priority = .required - 1
        scrollBottom.priority = .required - 1
        let stackLeading = stack.leadingAnchor.constraint(
            equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: leadingInset)
        stackLeadingConstraint = stackLeading
        // Exactly one of these is active at a time — see `applySkipVisibility`.
        let toBar = scrollClip.trailingAnchor.constraint(equalTo: trailingAnchor)
        let toSkip = scrollClip.trailingAnchor.constraint(
            equalTo: skipButton.leadingAnchor, constant: -Self.skipLeadingGap)
        scrollTrailingToBar = toBar
        scrollTrailingToSkip = toSkip
        toBar.isActive = true
        // The scroller hugs the header, so "skip" sits right after it rather
        // than at the bar's far edge; a header too long for the bar still
        // scrolls, since this yields to the skip button's trailing limit.
        let hugContent = scrollClip.widthAnchor.constraint(equalTo: scrollView.contentLayoutGuide.widthAnchor)
        hugContent.priority = .defaultHigh
        NSLayoutConstraint.activate([
            hugContent,
            skipDivider.widthAnchor.constraint(equalToConstant: Self.dividerSize.width),
            skipDivider.heightAnchor.constraint(equalToConstant: Self.dividerSize.height),
            skipDivider.centerYAnchor.constraint(equalTo: scrollClip.centerYAnchor),
            skipDivider.centerXAnchor.constraint(
                equalTo: skipButton.leadingAnchor, constant: -Self.skipLeadingGap / 2),
            scrollClip.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.leadingAnchor.constraint(equalTo: scrollClip.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: scrollClip.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: scrollClip.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: scrollClip.bottomAnchor),
            skipButton.trailingAnchor.constraint(
                lessThanOrEqualTo: trailingAnchor, constant: -Self.trailingInset),
            skipButton.centerYAnchor.constraint(equalTo: scrollClip.centerYAnchor),
            scrollTop,
            scrollBottom,
            // The stack drives the content size (pinned to all four content-guide
            // edges, with horizontal insets), so the bar scrolls horizontally when
            // the chips overflow. Vertically it's centered against the frame.
            stackLeading,
            stack.trailingAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -Self.trailingInset),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.centerYAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerYAnchor),
            height
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DropdownPillBarView is created programmatically and does not support NSCoding")
    }

    /// Replaces the rendered chips. Active pill is index 0 (matching the inline
    /// path); while a fetch is in flight, index 0 renders as a loading skeleton.
    ///
    /// - Parameters:
    ///   - showSkipButton: Whether the bar ends in the trailing skip button.
    ///     The host ANDs the consumer's opt-in with "not re-editing".
    ///
    /// The disabled gate is deliberately *not* a parameter here: the host
    /// freezes the bar's content for the selection window, which is exactly
    /// when that gate turns on, so it travels through `setSkipDisabled(_:)`
    /// instead — see that method.
    func update(
        suggestions: [Suggestion],
        inlineLoading: Bool,
        showSkipButton: Bool
    ) {
        self.suggestions = suggestions
        self.inlineLoading = inlineLoading
        self.showSkipButton = showSkipButton
        rebuild()
    }

    /// Flips the skip button's disabled gate on its own, without rebuilding the
    /// bar.
    ///
    /// The host withholds content updates for Core's ~170 ms
    /// `inSelectionAnimation` window, so a gate carried on `update(...)` could
    /// never actually arrive while it was on: the button would stay opaque and
    /// tap-responsive for the whole window and silently swallow the tap that
    /// `skipActivePill()` no-ops. Storing it here keeps a later `rebuild()`
    /// (which reads the stored value) consistent even when the button is
    /// currently hidden.
    func setSkipDisabled(_ disabled: Bool) {
        guard skipDisabled != disabled else { return }
        skipDisabled = disabled
        guard !skipButton.isHidden else { return }
        skipButton.isEnabled = !(inlineLoading || disabled)
        skipButton.setNeedsUpdateConfiguration()
    }

    /// Re-resolves the chips' trait-dependent colors (the dashed border stroke is
    /// a CGColor snapshot that doesn't self-track light/dark). The host dropdown
    /// calls this on an interface-style change, since the bar's chips are only
    /// rebuilt on a suggestions/appearance update — not on a bare trait flip.
    func refreshTraitDependentColors() {
        for case let chip as PillChipView in stack.arrangedSubviews {
            chip.refreshTraitDependentColors()
        }
    }

    /// The fade ramp is expressed in points, so its stop locations have to be
    /// recomputed whenever the scroller's width changes.
    override func layoutSubviews() {
        super.layoutSubviews()
        // A mask layer isn't a sublayer, so UIKit doesn't wrap its property
        // changes in the zero-duration transaction it uses for real sublayers
        // during layout. Left alone, every frame/locations change here animates
        // over CoreAnimation's default ~0.25s — and because this is a mask, that
        // reads as the chips being wiped in top-to-bottom (a "swipe to reveal")
        // whenever the bar's height shifts, e.g. a skip's loading→loaded swap.
        // Pin the changes to the current frame so they apply instantly.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let width = scrollClip.bounds.width
        scrollFadeMask.frame = scrollClip.bounds
        guard width > 0 else { return }
        // Only a header that overflows fades; one that fits keeps its last letters.
        guard scrollView.contentSize.width > width + 0.5 else {
            scrollFadeMask.locations = [0, 1, 1]
            return
        }
        // Opaque up to the start of the ramp, then out to nothing at the edge.
        // A bar narrower than the ramp fades across its whole width rather
        // than producing a negative location.
        let rampStart = max(0, width - Self.scrollFadeWidth) / width
        scrollFadeMask.locations = [0, NSNumber(value: Double(rampStart)), 1]
    }

    // MARK: - Skip button

    /// The skip label's font: the option font scaled for Dynamic Type, then
    /// taken down to React's 10px-against-14pt proportion, never below the 9pt floor.
    private var skipFont: UIFont {
        let base = appearance.scaledOptionFont(for: traitCollection)
        return base.withSize(max(Self.skipFontMinimumSize, base.pointSize * Self.skipFontRatio))
    }

    private func configureSkipButton() {
        skipButton.translatesAutoresizingMaskIntoConstraints = false
        skipButton.addTarget(self, action: #selector(handleSkip), for: .touchUpInside)
        // Chrome, not content: VoiceOver reaches the pills themselves for
        // selection, and "skip" alone doesn't say what gets skipped — the
        // label is filled in with the active pill's text on every rebuild.
        skipButton.accessibilityTraits = .button
        applySkipStyle(font: skipFont)
    }

    /// Rebuilds the button's configuration against the current appearance. The
    /// resting/pressed split mirrors React's `:hover` rule, which brightens the
    /// ink to the pill color over the option-row highlight fill.
    private func applySkipStyle(font: UIFont) {
        var config = UIButton.Configuration.plain()
        var container = AttributeContainer()
        container.font = font
        config.attributedTitle = AttributedString(UIStrings.skip(language: language), attributes: container)
        config.contentInsets = Self.skipInsets
        // Matches the completed-param chip radius, so the pressed fill reads as
        // a soft rectangle rather than a capsule.
        config.background.cornerRadius = max(0, appearance.completedParamCornerRadius)
        config.background.backgroundColor = .clear
        config.baseForegroundColor = appearance.skipButtonTextColor
        skipButton.configuration = config
        skipDivider.backgroundColor = appearance.skipButtonTextColor.withAlphaComponent(0.35)

        // Reads `appearance` live rather than capturing its colors, so a
        // restyle lands on the next configuration pass without reinstalling
        // the handler. Weak, since the button retains it.
        skipButton.configurationUpdateHandler = { [weak self] button in
            guard let self, var updated = button.configuration else { return }
            let pressed = button.state.contains(.highlighted)
            let ink = pressed ? self.appearance.pillTextColor : self.appearance.skipButtonTextColor
            updated.baseForegroundColor = ink
            updated.background.backgroundColor = pressed
                ? self.appearance.optionHighlightBackgroundColor
                : .clear
            button.configuration = updated
            button.alpha = button.isEnabled ? 1 : DropdownPillBarView.skipDisabledAlpha
        }
    }

    /// Swaps the scroller's trailing pin and shows/hides the button. Only makes
    /// sense next to a real, skippable pill: the fallback loading skeleton has
    /// nothing to skip.
    private func applySkipVisibility(activePillText: String?) {
        let visible = showSkipButton && activePillText != nil
        skipButton.isHidden = !visible
        skipDivider.isHidden = !visible
        // Deactivate both before activating one: leaving the outgoing pin live
        // for even one statement gives the scroller two conflicting trailing
        // constraints, which Auto Layout resolves by breaking one and logging.
        scrollTrailingToBar?.isActive = false
        scrollTrailingToSkip?.isActive = false
        (visible ? scrollTrailingToSkip : scrollTrailingToBar)?.isActive = true
        guard visible else { return }
        skipButton.isEnabled = !(inlineLoading || skipDisabled)
        skipButton.accessibilityLabel = UIStrings.skipLabel(pill: activePillText, language: language)
        skipButton.setNeedsUpdateConfiguration()
    }

    @objc private func handleSkip() {
        if appearance.haptics {
            HapticEngine.light()
        }
        onSkip?()
    }

    private func rebuild() {
        // Re-pin the leading inset: border presence and `optionLeadingInset` both
        // feed it, and either can change with the appearance.
        stackLeadingConstraint?.constant = leadingInset
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let pills = PillTextView.unfilledSuggestions(Self.labelTraditionalAutocomplete(
            suggestions, header: UIStrings.smartSuggestion(language: language)))
        // Mirror the inline path: the active pill is the first actionable
        // suggestion, suppressed (and shown as a skeleton) while inline-loading.
        let activeIndex = inlineLoading ? -1 : 0
        let loadingIndex = inlineLoading ? 0 : -1
        // The bar's chips follow the dropdown's font (the container they sit
        // in), not the input's — see `resolvedDropdownPillFont`.
        let chipFont = appearance.resolvedDropdownPillFont
        // The first chip's measured height also drives the bar's height below —
        // one text measurement per chip covers both uses (rebuilds run on every
        // observation tick while the dropdown is open).
        var firstChipHeight: CGFloat?
        // Only the current question is shown: its name, then "skip". The
        // other questions are reached only through skip, which moves the
        // active pill on to the next one.
        for (index, suggestion) in pills.prefix(1).enumerated() {
            let chip: UIView
            let chipSize: CGSize
            if suggestion.isTraditionalAutocomplete {
                // A header over the options, not a question: it takes no tap, so
                // it never runs the pill-tap path (telemetry, active pill).
                chipSize = SmartSuggestionChipView.chipSize(
                    text: suggestion.text, insets: Self.chipInsets, font: chipFont)
                chip = SmartSuggestionChipView(
                    text: suggestion.text,
                    appearance: appearance,
                    actionableIndex: index,
                    isLoading: index == loadingIndex,
                    insets: Self.chipInsets,
                    font: chipFont)
            } else {
                chipSize = PillChipView.chipSize(
                    text: suggestion.text, appearance: appearance, insets: Self.chipInsets, font: chipFont,
                    isActive: index == activeIndex, sentenceCase: true)
                chip = PillChipView(
                    text: suggestion.text,
                    appearance: appearance,
                    actionableIndex: index,
                    isActive: index == activeIndex,
                    isLoading: index == loadingIndex,
                    insets: Self.chipInsets,
                    font: chipFont,
                    sentenceCase: true)
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
                chip.addGestureRecognizer(tap)
            }
            if firstChipHeight == nil { firstChipHeight = chipSize.height }
            chip.translatesAutoresizingMaskIntoConstraints = false
            chip.tag = index
            // Pin each chip to its text width so the row never compresses a chip to
            // make it fit — long pills keep their full text and the bar scrolls
            // horizontally instead.
            chip.widthAnchor.constraint(equalToConstant: ceil(chipSize.width)).isActive = true
            stack.addArrangedSubview(chip)
        }

        // One Dynamic Type resolution per pass: the label's attributes and the
        // row height below both need this font, and rebuilds run on every
        // observation tick while the dropdown is open.
        let skipLabelFont = skipFont
        applySkipStyle(font: skipLabelFont)
        // Not `pills.first`: the button acts on the controller's first
        // *actionable* suggestion, which filters placeholders only — while
        // `pills` also drops empty-text entries, which a not-ready response can
        // lead with. Requiring the skip target to carry text keeps the label and
        // the mutation in lockstep, because a non-empty first actionable IS
        // `pills.first`; while an empty one leads, the button hides rather than
        // offering to skip a pill the user was never shown.
        // The traditional autocomplete header is never a question to skip.
        let skipTarget = suggestions.first { $0.parameter != Self.placeholderSuggestionParameter }
        let skipText = skipTarget?.isTraditionalAutocomplete == true ? "" : skipTarget?.text ?? ""
        let skippable = !skipText.trimmingCharacters(in: .whitespaces).isEmpty
        let activePillText: String? = skippable ? skipText : nil
        applySkipVisibility(activePillText: activePillText)

        // The button is taller than a chip at small type sizes, so the row has
        // to clear whichever is taller — otherwise its fill would be clipped.
        let contentHeight: CGFloat
        if let firstChipHeight {
            contentHeight = skipButton.isHidden
                ? firstChipHeight
                : max(firstChipHeight, skipButtonHeight(for: skipLabelFont))
        } else {
            // No chips means no skippable pill either, so the bar collapses.
            contentHeight = 0
        }
        let newHeight = contentHeight > 0 ? ceil(contentHeight) + topPadding + bottomPadding : 0
        if let heightConstraint, abs(heightConstraint.constant - newHeight) > 0.5 {
            heightConstraint.constant = newHeight
            onPreferredHeightChange?()
        }
    }

    /// Gives the traditional autocomplete suggestion its header ("Smart
    /// Suggestion", in `language`) when the server left its text empty.
    static func labelTraditionalAutocomplete(
        _ suggestions: [Suggestion], header: String = UIStrings.smartSuggestion()
    ) -> [Suggestion] {
        suggestions.map { suggestion in
            guard suggestion.isTraditionalAutocomplete, suggestion.text.isEmpty else { return suggestion }
            return Suggestion(
                parameter: suggestion.parameter, text: header, required: suggestion.required,
                options: suggestion.options, type: suggestion.type, completesWord: suggestion.completesWord)
        }
    }

    /// The skip button's laid-out height — its label's line height plus the
    /// vertical share of `skipInsets`. Takes the font the caller already
    /// resolved rather than re-deriving it from the appearance.
    private func skipButtonHeight(for font: UIFont) -> CGFloat {
        font.lineHeight + Self.skipInsets.top + Self.skipInsets.bottom
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let index = gesture.view?.tag else { return }
        // One light tick on pill activation, matching the inline pill path and
        // the promotion cue. Gated on `haptics`, not `animations`.
        if appearance.haptics {
            HapticEngine.light()
        }
        onSelectPill?(index)
    }
}
