import AIAutocompleteCore
import UIKit

// One dropdown option cell. Renders a `SuggestionOption` (server-provided
// picture or optional SF Symbol icon, text, optional tag, optional trailing
// item count) or, during a fetch with no cached options, a shimmering
// skeleton bar via ShimmerAnimator.

/// `UICollectionViewCell` for a suggestion option.
final class SuggestionCell: UICollectionViewCell {
    static let reuseIdentifier = "SuggestionCell"

    /// Insets of the loading skeleton bar within the cell — the bar keeps the
    /// row's vertical text padding (`appearance.optionVerticalPadding` — a bar
    /// per option, like React's "bars appear where text was") but spans the
    /// cell's full content box horizontally, so the bars left-align with the
    /// pill bar's chips (and their loading skeletons) above: both boxes start
    /// at the card's 8pt section inset, while the option *text* sits a further
    /// 6pt in.
    private var skeletonInsets: UIEdgeInsets {
        UIEdgeInsets(
            top: appearance.optionVerticalPadding, left: 0,
            bottom: appearance.optionVerticalPadding, right: 0)
    }

    /// The row's horizontal text inset — the gap between the cell's content box
    /// edge and the option text (the Mobile frame's row inset). The skeleton bar
    /// starts at the content-box edge, so `SuggestionGridView` adds this to a
    /// word's measured width to reach its trailing edge. Shared so the two can't
    /// drift; change it here and both follow.
    static let textHorizontalInset: CGFloat = 6

    /// Horizontal spacing between the row's elements (icon / text / tag).
    /// Shared with `SuggestionGridView.lineCount(for:font:columnWidth:)`, which
    /// subtracts it when measuring the label's box, so the two can't drift.
    static let elementSpacing: CGFloat = 6

    /// The tag renders at this fraction of the option font. Shared with the
    /// grid's row-plan measurement for the same no-drift reason.
    static let tagFontScale: CGFloat = 0.85

    /// The trailing `item_count` label renders at this fraction of the option
    /// font — the same quiet step down the tag takes (React sizes both by
    /// their own token; the two land on the same ratio). Shared with the
    /// grid's row-plan measurement.
    static let countFontScale: CGFloat = 0.85

    /// Gap kept between the option's text (or tag) and the trailing count, so
    /// the count reads as its own column rather than as more text. React's
    /// `.magicx-aia-option-count` reserves the same 12px.
    static let countLeadingSpacing: CGFloat = 12

    /// An icon row's glyph in a pictured grid draws at this multiple of the
    /// option font unless `optionTileIconSize` overrides it — React's 1.5em,
    /// about where a picture's subject sits in its 40pt frame.
    static let tileIconFontScale: CGFloat = 1.5

    /// The option's server-provided picture, drawn before the text in place of
    /// the icon. Internal for test access.
    let thumbnailView = OptionImageView()
    /// The option's SF Symbol icon, drawn only when it has no picture.
    /// Internal for test access.
    let iconView = UIImageView()

    /// Side of the multi_select checkbox (the web's 18px box).
    static let checkboxSize: CGFloat = 18
    /// Gap between the checkbox and the option text (the web's 10px).
    static let checkboxSpacing: CGFloat = 10
    /// Border width of the multi_select checkbox (the web's 1.5px).
    static let checkboxBorderWidth: CGFloat = 1.5
    /// Opacity of the option text the unticked checkbox border defaults to
    /// (the web's 65% `color-mix` with transparent).
    static let checkboxBorderOpacity: CGFloat = 0.65

    /// The multi_select checkbox, leading the row while a multi_select
    /// question is open; hidden otherwise. Internal for test access.
    let checkbox = UIView()
    /// The tick inside the checkbox: a drawn stroke with round caps and
    /// joins, like the SF Symbols checkmark, rather than a "✓" text glyph.
    /// Hidden while unpicked. Internal for test access.
    let checkmark = CAShapeLayer()
    /// The appearance's far-right marker on a suggestion's last option row
    /// (`lastOptionTrailingIcon`).
    private let trailingIconView = UIImageView()
    private let label = UILabel()
    private let tagLabel = UILabel()
    /// How many catalog items offer this option, at the row's trailing edge.
    /// Never wraps — a long option wraps its text instead. Internal for test
    /// access.
    let countLabel = UILabel()
    /// The loading skeleton: a capsule bar inset to the text box, shimmered by
    /// `shimmer`. A dedicated subview (not a fill on `contentView`) so its
    /// corner radius can be clamped to its own final size in `layoutSubviews` —
    /// deriving the radius from `contentView` at configure time read stale
    /// (template) bounds on freshly dequeued cells and rendered a pointy lens
    /// until the next layout pass. Internal for test access.
    let skeletonBar = UIView()
    /// Fired on the rising edge of a press (touch-down on a tappable option)
    /// that answers the question — the grid uses it to step the other options
    /// back until the next question's options arrive (see
    /// `SuggestionGridView.dimSiblings`). Not fired for a tick on a
    /// multi_select checkbox: a tick only changes the box.
    var onPress: (() -> Void)?
    /// The press window: the same 170 ms Core's selection animation freezes
    /// the dropdown for. The row shows its press shade, never a scale, so the
    /// layout under the finger stays still.
    static let pressEffectDuration: TimeInterval = 0.17
    /// How long the press shade takes to fade in and out.
    static let pressShadeFadeDuration: TimeInterval = 0.08
    /// How long a checkbox takes to change state: the fill crossfades while
    /// the box pops from 82% back to full size.
    static let checkboxChangeDuration: TimeInterval = 0.16
    private let stack = UIStackView()
    private let shimmer = ShimmerAnimator()
    /// Pins the icon to a tile-wide box while the row reserves the picture
    /// column. Inactive otherwise, so an icon in a pictureless grid keeps
    /// hugging its glyph exactly as before.
    private var iconColumnWidth: NSLayoutConstraint?

    private var appearance: AIAutocompleteAppearance = .default
    private var isTappable = true
    private(set) var isSkeleton = false
    /// Explicit width for the skeleton bar, decided up front by the grid's
    /// frozen plan so it never has to be measured (and animated into place) as
    /// the cell appears. `nil` fills the cell's text box — the cold-load bar.
    private var skeletonBarWidth: CGFloat?
    /// Room held at the head of the skeleton row for the icon column of the
    /// option the bar stands in for, so the bar and the text that replaces it
    /// start at the same x. `0` when that option had no icon.
    private var skeletonBarLeadingInset: CGFloat = 0
    /// The scaled option font this cell was configured with, kept so the
    /// selection weight flip (regular ↔ semibold) can restore the regular face.
    private var baseOptionFont: UIFont?
    /// Live-match cue while the user types (motion spec step 2): `true` lifts
    /// the row the typed text is heading toward, `false` dims a row it isn't,
    /// `nil` is the resting look (nothing typed, or nothing matches).
    private(set) var liveMatch: Bool?

    /// Alpha of a row the typed text does not match.
    static let unmatchedAlpha: CGFloat = 0.42

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.masksToBounds = true
        // The checkbox border is a CGColor snapshot, which a light/dark flip
        // does not re-resolve on its own (lessons.md, dynamic UIColors).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (cell: SuggestionCell, _) in
            cell.applyCheckboxBorder()
        }

        skeletonBar.isHidden = true
        skeletonBar.layer.masksToBounds = true
        contentView.addSubview(skeletonBar)

        iconView.contentMode = .scaleAspectFit
        // Hugging sits just below `.required` on purpose. A `UIImageView` with an
        // image reports that image's width as its intrinsic size, so hugging at
        // `.required` would behave as a required `width <= glyphWidth` — which
        // conflicts with the required `iconColumnWidth` (`width == optionImageSize`)
        // that `applyPicture` activates for a row reserving the picture column.
        // At `.defaultHigh` the explicit column width wins deterministically when
        // it is active, and when it is not the icon still hugs its glyph, because
        // `label` hugs at `.defaultLow` and so absorbs the stack's slack first.
        iconView.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        // Option text wraps to as many lines as it needs — never shrinks or
        // truncates. The grid's row plan measures the same font and width up
        // front (`SuggestionGridView.refreshRowPlan`) to make each row exactly
        // tall enough, so the label never needs to self-size.
        label.numberOfLines = 0
        tagLabel.numberOfLines = 1
        tagLabel.textAlignment = .right
        tagLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.numberOfLines = 1
        countLabel.textAlignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Self.elementSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.isLayoutMarginsRelativeArrangement = true
        // Vertical insets are the row's half of its text-to-text padding
        // (`appearance.optionVerticalPadding` — re-applied per configure, since
        // the token is consumer-tunable). The side margins (the Mobile frame's
        // row inset), combined with the grid's 8pt horizontal section inset,
        // put the text 14pt from the dropdown edge, aligned with the pill bar's
        // chip text above.
        stack.layoutMargins = .init(
            top: appearance.optionVerticalPadding, left: Self.textHorizontalInset,
            bottom: appearance.optionVerticalPadding, right: Self.textHorizontalInset)
        // The checkbox: an 18pt rounded square with a centered check, drawn
        // natively from the web's soft design (1.5pt border, 6pt radius, a
        // 14pt drawn tick). Colors are applied per state in `setChecked(_:)`.
        checkbox.isHidden = true
        checkmark.frame = CGRect(x: 0, y: 0, width: Self.checkboxSize, height: Self.checkboxSize)
        checkmark.path = Self.checkmarkPath()
        checkmark.fillColor = nil
        checkmark.lineWidth = Self.checkmarkLineWidth
        checkmark.lineCap = .round
        checkmark.lineJoin = .round
        checkmark.isHidden = true
        checkbox.layer.addSublayer(checkmark)
        checkbox.layer.borderWidth = Self.checkboxBorderWidth
        checkbox.layer.cornerRadius = 6
        checkbox.layer.masksToBounds = true
        checkbox.isAccessibilityElement = false
        checkbox.setContentHuggingPriority(.required, for: .horizontal)
        stack.addArrangedSubview(checkbox)
        stack.setCustomSpacing(Self.checkboxSpacing, after: checkbox)
        stack.addArrangedSubview(thumbnailView)
        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(tagLabel)
        stack.addArrangedSubview(countLabel)
        trailingIconView.contentMode = .scaleAspectFit
        trailingIconView.setContentHuggingPriority(.required, for: .horizontal)
        // Never yields width to a long wrapping label — without this the stack
        // squeezes the image view and aspect-fit shrinks the glyph, so the
        // marker's size varied with the option text's length.
        trailingIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingIconView.isHidden = true
        stack.addArrangedSubview(trailingIconView)
        contentView.addSubview(stack)

        // Built once and left inactive; `applyPicture` switches it on (and
        // retunes it to the live `optionImageSize`) only for the rows that
        // reserve the picture column.
        iconColumnWidth = iconView.widthAnchor.constraint(
            equalToConstant: AIAutocompleteAppearance.default.optionImageSize)

        NSLayoutConstraint.activate([
            checkbox.widthAnchor.constraint(equalToConstant: Self.checkboxSize),
            checkbox.heightAnchor.constraint(equalToConstant: Self.checkboxSize),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SuggestionCell is created programmatically and does not support NSCoding")
    }

    // MARK: - Configuration

    /// Renders `option` with the given appearance. Non-tappable options are
    /// dimmed and ignore touches. `reservesImageColumn` is the grid-wide flag
    /// (`SuggestionGridView.reservesImageColumn`): when some other row in the
    /// grid carries a thumbnail, this row keeps that column too, so every
    /// option's text starts at the same x.
    ///
    /// - Parameters:
    ///   - showsImages: `Configuration.showOptionImages`. When `false` the row
    ///     draws no thumbnail, and an option carrying a picture falls back to
    ///     its icon — the same row a picture-less option renders.
    ///   - isLastOption: The row is its suggestion's last option, which carries
    ///     `lastOptionTrailingIcon` when the appearance sets one.
    ///   - showsCounts: `Configuration.showOptionCounts`. When `false` the
    ///     count is neither drawn nor read out.
    func configure(
        with option: SuggestionOption,
        appearance: AIAutocompleteAppearance,
        showsIcon: Bool = true,
        showsImages: Bool = true,
        showsCounts: Bool = true,
        reservesImageColumn: Bool = false,
        isLastOption: Bool = false
    ) {
        self.appearance = appearance
        self.isTappable = option.isTappable
        isSkeleton = false
        shimmer.stop()
        skeletonBar.isHidden = true

        stack.isHidden = false
        // Consumer-tunable row padding — re-applied per configure so a live
        // appearance change reflows the reused cells.
        stack.layoutMargins.top = appearance.optionVerticalPadding
        stack.layoutMargins.bottom = appearance.optionVerticalPadding
        label.text = option.text
        // Dynamic Type: the scaled font tracks the cell's content size category,
        // clamped at `appearance.maximumContentSizeCategory` (tdb.md §11.3). The
        // grid derives its row height from the same call and reconfigures cells
        // on a category change, so text and row sizing stay in lockstep.
        let optionFont = appearance.scaledOptionFont(for: traitCollection)
        baseOptionFont = optionFont
        label.font = optionFont
        label.textColor = appearance.optionTextColor

        if let tag = option.tag, !tag.isEmpty {
            tagLabel.text = tag
            tagLabel.font = optionFont.withSize(optionFont.pointSize * Self.tagFontScale)
            tagLabel.textColor = appearance.placeholderColor
            tagLabel.isHidden = false
        } else {
            tagLabel.isHidden = true
        }

        let countText = applyCount(
            for: option, optionFont: optionFont, appearance: appearance, showsCounts: showsCounts)

        // VoiceOver: one element per option, `.button` when tappable
        // (tdb.md §2, §11.3); informational options read as static text. The
        // count is part of the row's name, read after the option's text (as
        // it is on the web, where it is a child of the row's content).
        isAccessibilityElement = true
        accessibilityLabel = [option.text, countText].compactMap { $0 }.joined(separator: ", ")
        accessibilityValue = option.tag
        accessibilityTraits = option.isTappable ? .button : .staticText

        applyPicture(
            for: option, appearance: appearance, showsIcon: showsIcon, showsImages: showsImages,
            reservesImageColumn: reservesImageColumn)

        // Far-right marker on the last option row of a suggestion, when the
        // appearance opts in (e.g. a flame). The label's lower hugging keeps
        // it pinned to the trailing edge, after the tag.
        if isLastOption,
           let name = appearance.lastOptionTrailingIcon,
           // Pinned to the option font so the glyph is the same size on every
           // row, one-line or wrapped, and tracks Dynamic Type with the text.
           let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(font: optionFont)) {
            trailingIconView.image = image
            trailingIconView.tintColor = appearance.lastOptionTrailingIconColor ?? appearance.placeholderColor
            trailingIconView.isHidden = false
        } else {
            trailingIconView.isHidden = true
        }

        contentView.layer.cornerRadius = appearance.optionCornerRadius
        contentView.alpha = restingAlpha
        isUserInteractionEnabled = option.isTappable
        updateSelectionBackground()
    }

    /// Draws the option's server-provided picture as a square thumbnail before
    /// the text, and its icon only when there is no picture: a row never leads
    /// with two visuals, so the picture stands in for the icon rather than
    /// joining it. The tile's wider gap replaces the row's element spacing
    /// while it is showing.
    ///
    /// When the grid reserves the picture column (`reservesImageColumn` — some
    /// other row has a thumbnail) a row without one keeps that column rather
    /// than collapsing it: its icon is centred in a tile-wide box at its own
    /// glyph size — drawn larger than an inline icon
    /// (`tileIconPointSize`, as in React) so it doesn't look lost beside the
    /// pictures — and a row with no icon either shows that box empty as pure
    /// indent. Either way the text starts where the pictured rows' text does.
    /// A grid with no pictures at all takes neither branch and is unchanged.
    ///
    /// `showsImages == false` makes the option read as picture-less all the way
    /// through, which is what hands the lead back to the icon: the web switch
    /// does the same, drawing `icon_svg` for a row whose thumbnail is off.
    private func applyPicture(
        for option: SuggestionOption,
        appearance: AIAutocompleteAppearance,
        showsIcon: Bool,
        showsImages: Bool,
        reservesImageColumn: Bool
    ) {
        let sources = showsImages ? option.imageSources : []
        let imageSource = sources.first
        if !sources.isEmpty {
            thumbnailView.isHidden = false
            thumbnailView.configure(sources: sources, appearance: appearance)
            stack.setCustomSpacing(appearance.optionImageSpacing, after: thumbnailView)
        } else {
            thumbnailView.isHidden = true
            thumbnailView.prepareForReuse()
        }

        let symbol = showsIcon && imageSource == nil
            ? option.icon.flatMap { UIImage(systemName: $0) }
            : nil
        iconView.image = symbol
        if symbol != nil {
            iconView.tintColor = appearance.optionTextColor
        }

        let reservesColumn = reservesImageColumn && imageSource == nil
        // The box is pure spacing when the option has no icon, so it stays in
        // the layout with a nil image rather than being hidden.
        iconView.isHidden = !reservesColumn && symbol == nil
        // In the reserved column the glyph is drawn at the tile icon size
        // (as in React), and `.center` keeps it at that size inside the wider
        // box — `.scaleAspectFit` would blow it up to the tile's full 40pt.
        iconView.preferredSymbolConfiguration = reservesColumn && symbol != nil
            ? UIImage.SymbolConfiguration(
                pointSize: Self.tileIconPointSize(
                    appearance: appearance,
                    // Set by `configure` just before this runs.
                    optionFont: baseOptionFont ?? appearance.scaledOptionFont(for: traitCollection)))
            : nil
        iconView.contentMode = reservesColumn ? .center : .scaleAspectFit
        iconColumnWidth?.constant = max(0, appearance.optionImageSize)
        iconColumnWidth?.isActive = reservesColumn
        // The reserved column takes the tile's wider gap, matching the pictured
        // rows it lines up with; otherwise the row's own element spacing.
        stack.setCustomSpacing(
            reservesColumn ? appearance.optionImageSpacing : Self.elementSpacing, after: iconView)
    }

    /// Point size of an icon row's glyph while it sits in the reserved picture
    /// column: `optionTileIconSize` when set, otherwise 1.5× the option font,
    /// capped at the tile so the glyph never spills out of its column.
    static func tileIconPointSize(appearance: AIAutocompleteAppearance, optionFont: UIFont) -> CGFloat {
        let size = appearance.optionTileIconSize ?? optionFont.pointSize * tileIconFontScale
        return max(0, min(size, appearance.optionImageSize))
    }

    /// Draws how many catalog items offer the option, at the row's trailing
    /// edge, and returns the drawn label (for the row's accessible name) or
    /// `nil` when the option carries no count. The number comes from the
    /// option, the unit word after it from `appearance.optionCountUnit` — the
    /// same division React draws, where the row prints the number and the
    /// stylesheet appends the word. The extra gap goes after
    /// whichever element the count actually follows — the row's own element
    /// spacing is kept everywhere else, so a countless row is unchanged.
    @discardableResult
    private func applyCount(
        for option: SuggestionOption,
        optionFont: UIFont,
        appearance: AIAutocompleteAppearance,
        showsCounts: Bool
    ) -> String? {
        guard showsCounts, let text = option.itemCountLabel(unit: appearance.optionCountUnit) else {
            countLabel.text = nil
            countLabel.isHidden = true
            stack.setCustomSpacing(Self.elementSpacing, after: label)
            stack.setCustomSpacing(Self.elementSpacing, after: tagLabel)
            return nil
        }
        countLabel.text = text
        countLabel.font = optionFont.withSize(optionFont.pointSize * Self.countFontScale)
        countLabel.alpha = appearance.optionCountOpacity
        countLabel.isHidden = false
        let precedesCount = tagLabel.isHidden ? label : tagLabel
        stack.setCustomSpacing(Self.elementSpacing, after: label)
        stack.setCustomSpacing(Self.countLeadingSpacing, after: precedesCount)
        return text
    }

    /// Shows the multi_select checkbox, ticked when `checked` is `true`, or
    /// hides it for `nil` (an ordinary list). Call after `configure(with:)`.
    ///
    /// Picked: a solid `confirmBackgroundColor` fill and border with a
    /// `confirmTextColor` check, the same pair as the Done button. Unpicked:
    /// the surface with its own border (`checkboxBorderColor`, else the option
    /// text at 65%), never the dropdown border, which may be faint or clear.
    /// VoiceOver reads a picked row as selected.
    func setChecked(_ checked: Bool?) {
        let animates = checked != nil && checkedState != nil && checked != checkedState
            && !checkbox.isHidden && window != nil && appearance.animationsEnabled
        checkedState = checked
        guard let checked else {
            checkbox.isHidden = true
            accessibilityTraits.remove(.selected)
            return
        }
        checkbox.isHidden = false
        // A standalone layer animates its own property changes; the explicit
        // checkbox transition is the only motion wanted here.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        checkmark.isHidden = !checked
        CATransaction.commit()
        checkbox.backgroundColor = checked
            ? appearance.confirmBackgroundColor
            : appearance.dropdownBackgroundColor
        applyCheckboxBorder()
        if checked {
            accessibilityTraits.insert(.selected)
        } else {
            accessibilityTraits.remove(.selected)
        }
        if animates { playCheckboxChange() }
    }

    /// Animates only the checkbox: its new fill, border and check crossfade in
    /// while the box pops from 82% back to full size. The row around it does
    /// not move. Presentation-only, so a relayout mid-flight leaves nothing
    /// behind. (JS parity: the checkbox `aia-check-pop` keyframes.)
    private func playCheckboxChange() {
        let fade = CATransition()
        fade.type = .fade
        fade.duration = Self.checkboxChangeDuration
        // A transition is always stored under `kCATransition`, whatever key
        // it is given.
        checkbox.layer.add(fade, forKey: kCATransition)
        let pop = CABasicAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.82
        pop.toValue = 1
        pop.duration = Self.checkboxChangeDuration
        pop.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        checkbox.layer.add(pop, forKey: "aia.checkboxPop")
        // The tick fades with the fill, so it never pops in ahead of it.
        if checkedState == true {
            let tickFade = CABasicAnimation(keyPath: "opacity")
            tickFade.fromValue = 0
            tickFade.toValue = 1
            tickFade.duration = Self.checkboxChangeDuration
            checkmark.add(tickFade, forKey: "aia.tickFade")
        }
    }

    /// The checkbox state last applied, so the border can be re-resolved when
    /// the trait collection changes or the cell joins a window.
    private var checkedState: Bool?

    /// Resolves the checkbox border and tick against the cell's current
    /// traits (both are CGColor snapshots).
    private func applyCheckboxBorder() {
        guard let checked = checkedState else { return }
        let border = checked
            ? appearance.confirmBackgroundColor.resolvedColor(with: traitCollection)
            : Self.uncheckedBorderColor(appearance, traits: traitCollection)
        checkbox.layer.borderColor = border.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        checkmark.strokeColor = appearance.confirmTextColor.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }

    /// The unticked checkbox border, resolved for `traits`:
    /// `checkboxBorderColor` when set, else the option text with its own
    /// alpha scaled to 65% (the web's `color-mix` with transparent).
    static func uncheckedBorderColor(
        _ appearance: AIAutocompleteAppearance, traits: UITraitCollection
    ) -> UIColor {
        if let custom = appearance.checkboxBorderColor {
            return custom.resolvedColor(with: traits)
        }
        let text = appearance.optionTextColor.resolvedColor(with: traits)
        return text.withAlphaComponent(text.cgColor.alpha * checkboxBorderOpacity)
    }

    /// Stroke width of the tick: the web's 2.6 on a 24-unit box, drawn 14pt.
    static let checkmarkLineWidth: CGFloat = 2.6 * 14 / 24

    /// The tick, centered in the checkbox: the web's SVG path
    /// `M5.2 12.6l4.6 4.6 9-10.6` on a 24-unit box, scaled to 14pt.
    static func checkmarkPath() -> CGPath {
        let scale: CGFloat = 14 / 24
        let inset = (checkboxSize - 14) / 2
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: inset + x * scale, y: inset + y * scale)
        }
        let path = CGMutablePath()
        path.move(to: point(5.2, 12.6))
        path.addLine(to: point(9.8, 17.2))
        path.addLine(to: point(18.8, 6.6))
        return path
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // A dequeued cell is configured before it is in a window, when its
        // traits may not be the window's yet.
        applyCheckboxBorder()
    }

    /// Loading skeleton — a capsule bar, inset to where the option text would
    /// sit, that shimmers while a fetch is in flight. `barWidth` is the bar's
    /// width, decided up front by the grid (the word it stands in for); `nil`
    /// fills the cell's text box (the cold-load bar). `leadingInset` is the icon
    /// column the replaced option held: the icon itself isn't drawn while the row
    /// loads, but its room is kept, so the bar and the text that succeeds it
    /// start at the same x and the row doesn't slide sideways around a request.
    func configureAsSkeleton(
        appearance: AIAutocompleteAppearance,
        barWidth: CGFloat? = nil,
        leadingInset: CGFloat = 0
    ) {
        self.appearance = appearance
        self.skeletonBarWidth = barWidth
        self.skeletonBarLeadingInset = max(0, leadingInset)
        isSkeleton = true
        shimmer.stop()              // mirror configure(with:) — restart cleanly if re-configured live
        // A skeleton is decorative — invisible to VoiceOver.
        isAccessibilityElement = false
        accessibilityLabel = nil
        accessibilityValue = nil
        isUserInteractionEnabled = false
        stack.isHidden = true
        // A skeleton row draws bars, not content — drop any picture still in
        // flight from the option this cell was showing.
        thumbnailView.prepareForReuse()
        contentView.backgroundColor = .clear
        skeletonBar.isHidden = false
        skeletonBar.backgroundColor = appearance.shimmerColor
        // Frame + corner radius are laid out (and re-clamped) in layoutSubviews,
        // where the cell's final bounds are known — a fresh cell may still carry
        // template bounds here.
        layoutSkeletonBar()
        shimmer.isEnabled = appearance.animationsEnabled
        shimmer.start(on: skeletonBar)
    }

    // MARK: - multi_select tap zone

    /// How far past the checkbox a tap still counts as "on the checkbox"
    /// (the web's 10px).
    static let checkboxTapSlop: CGFloat = 10
    /// The checkbox zone is never narrower than this from the row's leading
    /// edge: the smallest comfortable touch target.
    static let checkboxTapMinWidth: CGFloat = 44

    /// Where the touch now on this row went down, in the cell's coordinates.
    /// Read once by the grid when the tap lands, then cleared.
    /// Internal (not private) so tests can place a touch on the checkbox.
    var touchDownX: CGFloat?

    /// Whether a touch that went down at `x` belongs to the checkbox: from the
    /// row's leading edge to a little past the box. Anything else on the row
    /// answers the question outright.
    static func isCheckboxTap(x: CGFloat, checkboxFrame: CGRect, rowWidth: CGFloat, isRTL: Bool) -> Bool {
        if isRTL {
            return x >= min(checkboxFrame.minX - checkboxTapSlop, rowWidth - checkboxTapMinWidth)
        }
        return x <= max(checkboxFrame.maxX + checkboxTapSlop, checkboxTapMinWidth)
    }

    /// Reads and forgets the last touch: `true` when it went down on the row
    /// outside the checkbox zone. `false` with no touch on record (a keyboard,
    /// VoiceOver or programmatic selection) or with the checkbox hidden.
    func takeTapOutsideCheckbox() -> Bool {
        defer { touchDownX = nil }
        guard let x = touchDownX, !checkbox.isHidden else { return false }
        return !Self.isCheckboxTap(
            x: x,
            checkboxFrame: checkbox.convert(checkbox.bounds, to: self),
            rowWidth: bounds.width,
            isRTL: effectiveUserInterfaceLayoutDirection == .rightToLeft)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchDownX = touches.first?.location(in: self).x
        super.touchesBegan(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchDownX = nil
        super.touchesCancelled(touches, with: event)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        touchDownX = nil
        shimmer.stop()
        // A recycled cell must not carry a half-played checkbox change, a
        // sibling dim, a stale press callback, or a half-played row entrance.
        checkbox.layer.removeAnimation(forKey: kCATransition)
        checkbox.layer.removeAnimation(forKey: "aia.checkboxPop")
        checkmark.removeAnimation(forKey: "aia.tickFade")
        alpha = 1
        onPress = nil
        layer.removeAnimation(forKey: "aia.rowEnter")
        isSkeleton = false
        skeletonBarWidth = nil
        // A recycled cell must not keep the previous bar's icon column, or a
        // no-icon option's bar would render indented.
        skeletonBarLeadingInset = 0
        baseOptionFont = nil
        liveMatch = nil
        iconView.image = nil
        // Drop the reserved picture column: a recycled cell must not carry the
        // previous grid's tile-wide icon box into a grid with no pictures.
        iconColumnWidth?.isActive = false
        iconView.preferredSymbolConfiguration = nil
        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = true
        trailingIconView.image = nil
        trailingIconView.isHidden = true
        label.text = nil
        tagLabel.text = nil
        countLabel.text = nil
        countLabel.isHidden = true
        // Cancels any picture still in flight: a recycled cell must not have
        // another option's thumbnail land in it.
        thumbnailView.prepareForReuse()
        thumbnailView.isHidden = true
        checkbox.isHidden = true
        contentView.backgroundColor = .clear
        // Reset reuse-carried visual state: a non-tappable option dims the
        // content view (alpha 0.5) and a skeleton shows the shimmer bar.
        // Neither configure path restores these, so a reused cell would
        // otherwise render dimmed / barred. Clearing the bar's mask here also
        // makes the reuse contract explicit rather than relying on shimmer.stop().
        contentView.alpha = 1
        skeletonBar.isHidden = true
        skeletonBar.layer.mask = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if isSkeleton {
            // Re-lay-out against the now-final bounds (configure may have run
            // before the cell had them).
            layoutSkeletonBar()
        }
        if shimmer.isAnimating {
            shimmer.updateBounds(skeletonBar.bounds)
        }
    }

    /// Positions the skeleton bar over the cell's text box and rounds it into a
    /// capsule. The radius is clamped to half the *smaller* side of the bar's
    /// final frame, so it can never overshoot into a pointy lens regardless of
    /// what bounds the cell had at configure time.
    private func layoutSkeletonBar() {
        let box = contentView.bounds.inset(by: skeletonInsets)
        guard box.width > 0, box.height > 0 else {
            skeletonBar.frame = .zero
            return
        }
        // Left-align with the cell's text box — so the bar stays aligned with the
        // pill bar's loading chips above — then step past the icon column the
        // replaced option held, so the bar sits where its text will rather than
        // jumping right when the icon comes back. The inset is clamped to leave
        // the bar its minimum height's worth of width on a degenerate column.
        let inset = min(skeletonBarLeadingInset, max(0, box.width - box.height))
        let available = box.width - inset
        // Only the width tracks the word, taken from the grid's plan and clamped
        // to what the column has left as a safety. `nil` fills the box (the
        // cold-load bar, which holds no icon column).
        let width = skeletonBarWidth.map { min($0, available) } ?? available
        let radius = min(width, box.height) / 2
        // Commit the geometry without an implicit animation. This runs from
        // `layoutSubviews`, which can execute inside the collection view's
        // insert / reconfigure animation — and the bar's width now varies by
        // word (a reused cell's bar may start at a different word's width), so
        // an unguarded set animates as a horizontal grow.
        UIView.performWithoutAnimation {
            skeletonBar.frame = CGRect(
                x: box.minX + inset, y: box.minY, width: width, height: box.height)
            skeletonBar.layer.cornerRadius = radius
            shimmer.cornerRadius = radius
        }
    }

    override var isSelected: Bool {
        didSet { updateSelectionBackground(animated: true) }
    }

    override var isHighlighted: Bool {
        didSet {
            updateSelectionBackground(animated: true)
            // Step the siblings back once on press (the rising edge of
            // `isHighlighted`, i.e. touch-down), matching React's `.pressed`.
            // Keying off the press alone avoids the double-trigger from
            // `isHighlighted` then `isSelected` both firing for a single tap.
            // A checkbox tick answers nothing, so it dims nothing.
            if isHighlighted, !oldValue, isTappable, !isSkeleton, appearance.animationsEnabled,
               !pressIsCheckboxTick {
                onPress?()
            }
        }
    }

    /// Whether the touch now on this row is a tick on its multi_select
    /// checkbox: the checkbox shows and the touch went down in its zone. Such
    /// a press shows no row shade and no sibling dim; only the box changes.
    var pressIsCheckboxTick: Bool {
        guard let x = touchDownX, !checkbox.isHidden else { return false }
        return Self.isCheckboxTap(
            x: x,
            checkboxFrame: checkbox.convert(checkbox.bounds, to: self),
            rowWidth: bounds.width,
            isRTL: effectiveUserInterfaceLayoutDirection == .rightToLeft)
    }

    /// Applies the active (selected / highlighted) state: the
    /// `optionHighlightBackgroundColor` shade behind the row, fading in over
    /// ``pressShadeFadeDuration`` when `animated`, with the emphasis text
    /// color and weight (`optionSelectedFontWeight`, React's
    /// --aia-option-color-selected). The row never scales, so nothing under
    /// the finger moves. A checkbox tick keeps the row at rest. The regular
    /// face is restored on release, and row height is unaffected — weight
    /// doesn't move a font's line height.
    private func updateSelectionBackground(animated: Bool = false) {
        guard !isSkeleton else { return }
        let active = (isSelected || isHighlighted) && isTappable && !pressIsCheckboxTick
        // With animations on the shade is the press cue, so it shows only
        // while the finger is down; a selection the collection view keeps
        // after the tap must not leave the row shaded. With animations off
        // the fill marks the selection as before.
        let shaded = appearance.animationsEnabled ? (isHighlighted && active) : active
        let matched = liveMatch == true && isTappable
        let background = shaded
            ? appearance.optionHighlightBackgroundColor
            : (matched ? appearance.optionMatchBackgroundColor : .clear)
        if animated, window != nil, appearance.animationsEnabled,
           contentView.backgroundColor != background {
            UIView.animate(
                withDuration: Self.pressShadeFadeDuration, delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) { self.contentView.backgroundColor = background }
        } else {
            contentView.backgroundColor = background
        }
        let textColor = active ? appearance.optionSelectedTextColor : appearance.optionTextColor
        label.textColor = textColor
        iconView.tintColor = textColor
        // The count inherits the row's ink unless a consumer pinned it, so it
        // follows the selection color the way React's `inherit` default does.
        countLabel.textColor = appearance.optionCountColor ?? textColor
        if let baseOptionFont {
            let weight: UIFont.Weight? = active ? appearance.optionSelectedFontWeight : (matched ? .medium : nil)
            label.font = weight.map { Self.weighted(baseOptionFont, weight: $0) } ?? baseOptionFont
        }
    }

    /// The content alpha outside any press: non-tappable rows sit at half,
    /// and a row the typed text doesn't match drops to ``unmatchedAlpha``.
    private var restingAlpha: CGFloat {
        guard isTappable else { return 0.5 }
        return liveMatch == false ? Self.unmatchedAlpha : 1
    }

    /// Applies the live-match cue (see ``liveMatch``): background, weight and
    /// alpha ease over 180 ms (spec step 2), or snap under Reduce Motion.
    func setLiveMatch(_ match: Bool?, animated: Bool) {
        guard match != liveMatch, !isSkeleton else { return }
        liveMatch = match
        let apply = {
            self.updateSelectionBackground()
            self.contentView.alpha = self.restingAlpha
        }
        guard animated, appearance.animationsEnabled, window != nil else { return apply() }
        // The weight flip isn't animatable on its own; a cross-dissolve on the
        // cell blends it with the fill and alpha over the same 180 ms.
        UIView.transition(
            with: contentView, duration: 0.18,
            options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
            animations: apply)
    }

    /// `font` at the given weight, derived through its descriptor so a
    /// consumer-supplied face keeps its family (falling back to the same font
    /// when the family has no matching cut).
    private static func weighted(_ font: UIFont, weight: UIFont.Weight) -> UIFont {
        let descriptor = font.fontDescriptor.addingAttributes(
            [.traits: [UIFontDescriptor.TraitKey.weight: weight]])
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }
}
