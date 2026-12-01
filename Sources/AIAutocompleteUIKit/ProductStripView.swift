import AIAutocompleteCore
import UIKit

// The dropdown's product strip: a labelled, horizontally scrolling row of
// product cards — `controller.products`, which by default are the items the
// `/suggest` response matched. Mirrors the web's `.magicx-aia-products` section
// (`renderProductStrip.ts`) in its `"row"` layout.
//
// It sits between the option body and the brand footer, on the footer's edge
// of the card. Like the web, an empty strip is absent: zero height and no
// spacing, so a dropdown with no products looks exactly as it did before.
//
// Under `productsLayout: .list` the same cards stack as full-width rows that
// scroll vertically inside `productListMaxHeight` (the web's
// `[data-aia-products-layout="list"]`). Each row's height depends on the
// strip's width (the text column wraps), so the list is re-measured whenever
// the width changes, from the same fonts and text measurement the shelf uses.
//
// The footer overlaps the far band of whatever sits against its edge. With
// cards on screen that is the strip, so the strip carries the band as padding
// on its far side (`footerBandInset`) and the option body above it reserves
// none — the web zeroes the grid's footer overlap under
// `[data-aia-has-products]` for the same reason.

/// A labelled row of product cards for the dropdown.
final class ProductStripView: UIView {

    /// Separation from the option body — the web's `--aia-stack-space` (8px).
    static let stackSpacing: CGFloat = 8
    /// Trailing inset for the label — the web's 10px section padding. The
    /// leading inset is the option text's (`leadingInset`), so the label and
    /// the first picture line up with the options above them, as on the web.
    static let trailingInset: CGFloat = 10
    /// Gap between the label and the row — the web's 6px.
    static let labelSpacing: CGFloat = 6
    /// The label's line height — the web's 18px. A larger text size grows it
    /// to the font's own line height (`labelHeight`).
    static let labelLineHeight: CGFloat = 18
    /// The label's tracking — the web's `letter-spacing: 0.02em`.
    static let labelKern: CGFloat = 0.02
    /// Gap between adjacent cards — the web's `--aia-product-gap` (8px).
    static let cardSpacing: CGFloat = 8
    /// The row's bottom padding — the web's `padding-bottom: 2px`.
    static let rowBottomPadding: CGFloat = 2
    /// Gap between a list's rows — the web's `--aia-product-list-gap` (2px).
    static let listRowSpacing: CGFloat = 2

    /// Visual styling. Setting it rebuilds the row against the new tokens.
    var appearance: AIAutocompleteAppearance {
        didSet { rebuild() }
    }

    /// The language the label and the "Sold out" badges are drawn in.
    var language: String? {
        didSet {
            guard language != oldValue else { return }
            rebuild()
        }
    }

    /// The footer's band, carried as padding on the strip's far side while it
    /// has cards. `0` while the footer is hidden.
    var footerBandInset: CGFloat = 0 {
        didSet {
            guard footerBandInset != oldValue else { return }
            // Only the padding moves: the cards, their pictures and the row's
            // scroll position stay.
            applyPadding()
            remeasure()
        }
    }

    /// The space the dropdown card may fill past the input, from the grid
    /// (`SuggestionGridView.onUsableHeightChange`). A list column gives up
    /// height to fit it; `nil` while it is unknown, and always above the input.
    var usableHeight: CGFloat? {
        didSet {
            guard usableHeight != oldValue else { return }
            remeasure()
        }
    }

    /// Invoked with the tapped product; the dropdown forwards it to
    /// `controller.selectProduct(_:)`.
    var onSelectProduct: (@MainActor (Product) -> Void)?

    /// Called when the strip's height changes, so the dropdown can re-reserve
    /// the footer band and re-publish its intrinsic size.
    var onPreferredHeightChange: (@MainActor () -> Void)?

    private let label = UILabel()
    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private let placement: AIAutocompleteController.OptionsPosition
    private let layout: AIAutocompleteController.ProductsLayout
    private let imageFallback: AIAutocompleteController.ProductImageFallback
    /// Pins a list's rows to the strip's width; inactive for the shelf.
    private var listWidthConstraint: NSLayoutConstraint?
    /// Each list row's height, in card order; empty for the shelf.
    private var listRowHeights: [NSLayoutConstraint] = []
    /// The width the list was last measured at, so a relayout at the same
    /// width does not re-measure.
    private var listMeasuredWidth: CGFloat = 0
    /// The fonts of the last rebuild, which list re-measurement reuses.
    private var fonts: ProductFonts?
    private var heightConstraint: NSLayoutConstraint?
    private var labelTop: NSLayoutConstraint?
    private var rowBottom: NSLayoutConstraint?
    private var labelLeading: NSLayoutConstraint?
    private var rowLeading: NSLayoutConstraint?
    private var rowTrailing: NSLayoutConstraint?
    private var products: [Product] = []
    /// The visible row's height: the shelf's card height, or the list's
    /// height capped at `productListMaxHeight`. `0` while empty.
    private var cardHeight: CGFloat = 0
    /// The label's height from the last rebuild: at least `labelLineHeight`,
    /// more when Dynamic Type makes its font taller.
    private var labelHeight: CGFloat = labelLineHeight
    private var labelHeightConstraint: NSLayoutConstraint?

    /// The strip's height: `0` with no products.
    var preferredHeight: CGFloat { heightConstraint?.constant ?? 0 }

    /// The rendered cards, in row order. Internal for tests.
    var cardViews: [ProductCardView] {
        stack.arrangedSubviews.compactMap { $0 as? ProductCardView }
    }

    /// The section label's text. Internal for tests.
    var labelText: String? { label.attributedText?.string }

    /// The section label's height. Internal for tests.
    var labelHeightForTesting: CGFloat { labelHeight }

    init(
        appearance: AIAutocompleteAppearance,
        placement: AIAutocompleteController.OptionsPosition,
        layout: AIAutocompleteController.ProductsLayout = .row,
        imageFallback: AIAutocompleteController.ProductImageFallback = .image
    ) {
        self.appearance = appearance
        self.placement = placement
        self.layout = layout
        self.imageFallback = imageFallback
        super.init(frame: .zero)

        clipsToBounds = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.accessibilityTraits = .header
        addSubview(label)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        // Card taps register at once, while the pan still scrolls the row.
        scrollView.delaysContentTouches = false
        addSubview(scrollView)

        let isList = layout == .list
        stack.axis = isList ? .vertical : .horizontal
        stack.alignment = isList ? .fill : .top
        stack.spacing = isList ? Self.listRowSpacing : Self.cardSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        let height = heightAnchor.constraint(equalToConstant: 0)
        // Below required, like the rest of the dropdown's chrome: a host frame
        // transiently shorter than the strip yields instead of conflicting.
        height.priority = .required - 1
        heightConstraint = height
        let top = label.topAnchor.constraint(equalTo: topAnchor)
        let bottom = scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        // Below the height too, so an empty strip (height 0) breaks these and
        // nothing else, every time.
        top.priority = .required - 2
        bottom.priority = .required - 2
        labelTop = top
        rowBottom = bottom

        let labelLeading = label.leadingAnchor.constraint(equalTo: leadingAnchor)
        let rowLeading = stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor)
        let rowTrailing = stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor)
        self.labelLeading = labelLeading
        self.rowLeading = rowLeading
        self.rowTrailing = rowTrailing
        let labelHeight = label.heightAnchor.constraint(equalToConstant: Self.labelLineHeight)
        labelHeightConstraint = labelHeight
        NSLayoutConstraint.activate([
            top,
            labelLeading,
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
            labelHeight,
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: label.bottomAnchor, constant: Self.labelSpacing),
            bottom,
            rowLeading,
            rowTrailing,
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(
                equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Self.rowBottomPadding),
            height
        ])
        if isList {
            let width = stack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
            width.priority = .required - 1
            width.isActive = true
            listWidthConstraint = width
        }
        applyPadding()
        applyInsets()
        // Empty means absent: hidden, so it never answers hit-testing or
        // VoiceOver before it has cards.
        isHidden = true

        // The fonts are resolved against the trait collection's text size, so
        // a Dynamic Type change re-measures and redraws the row.
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (strip: ProductStripView, _) in
            strip.rebuild()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ProductStripView is created programmatically and does not support NSCoding")
    }

    /// Replaces the cards. A list equal to the one on screen keeps the row,
    /// and its scroll position, as they are.
    func update(products: [Product]) {
        guard products != self.products else { return }
        self.products = products
        scrollView.contentOffset = .zero
        rebuild()
    }

    // MARK: - Rendering

    /// The grid-facing side gets the stack spacing; the footer-facing side the
    /// footer's band. The footer hugs the card's far edge — the bottom when
    /// the dropdown opens below the input, the top when it floats above.
    private var gridSidePadding: CGFloat { Self.stackSpacing }

    private func applyPadding() {
        let below = placement == .below
        labelTop?.constant = below ? gridSidePadding : footerBandInset
        rowBottom?.constant = -(below ? footerBandInset : gridSidePadding)
    }

    /// Puts the label on the option text's leading edge. The card's own 6pt
    /// padding would put its picture 6pt inside that edge, so the row is pulled
    /// out by as much (the web's `margin-inline: -6px`) and the picture, not
    /// its press fill, lines up with the label.
    private func applyInsets() {
        let leading = SuggestionGridView.optionTextLeadingInset(for: appearance)
        labelLeading?.constant = leading
        rowLeading?.constant = max(0, leading - ProductCardView.contentPadding)
        rowTrailing?.constant = -(Self.trailingInset - ProductCardView.contentPadding)
        listWidthConstraint?.constant = -horizontalRowInsets
    }

    /// What the row's leading and trailing insets take off the strip's width.
    private var horizontalRowInsets: CGFloat {
        (rowLeading?.constant ?? 0) - (rowTrailing?.constant ?? 0)
    }

    private func rebuild() {
        applyInsets()
        let fonts = ProductFonts(appearance: appearance, traitCollection: traitCollection)
        label.attributedText = NSAttributedString(
            string: UIStrings.products(language: language),
            attributes: [.font: fonts.sectionLabel, .kern: fonts.sectionLabel.pointSize * Self.labelKern]
        )
        labelHeight = max(Self.labelLineHeight, ceil(fonts.sectionLabel.lineHeight))
        labelHeightConstraint?.constant = labelHeight
        label.textColor = appearance.productVendorColor
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        guard !products.isEmpty else {
            isHidden = true
            cardHeight = 0
            applyHeight()
            return
        }
        isHidden = false

        self.fonts = fonts
        listRowHeights = []
        let shelfHeight = Self.rowCardHeight(for: products, appearance: appearance, fonts: fonts)
        for product in products {
            let card = ProductCardView(
                product: product, appearance: appearance, fonts: fonts, language: language,
                layout: layout, imageFallback: imageFallback
            )
            card.translatesAutoresizingMaskIntoConstraints = false
            card.onActivate = { [weak self] product in self?.select(product) }
            if layout == .list {
                // Sized by `measureList()`; the stack gives it the full width.
                let height = card.heightAnchor.constraint(equalToConstant: 0)
                height.isActive = true
                listRowHeights.append(height)
            } else {
                NSLayoutConstraint.activate([
                    card.widthAnchor.constraint(equalToConstant: appearance.productCardWidth),
                    card.heightAnchor.constraint(equalToConstant: shelfHeight)
                ])
            }
            card.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
            stack.addArrangedSubview(card)
        }
        if layout == .list {
            listMeasuredWidth = 0
            measureList()
        } else {
            cardHeight = shelfHeight
            applyHeight()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A list row's height depends on the width its text wraps at.
        if layout == .list, !products.isEmpty, bounds.width != listMeasuredWidth {
            measureList()
        }
    }

    /// Re-derives the height after a padding or space change: a list re-caps
    /// its column, a shelf only re-pads.
    private func remeasure() {
        if layout == .list, !products.isEmpty { measureList() } else { applyHeight() }
    }

    /// Sizes each list row for the strip's current width and caps the visible
    /// column (`listVisibleCap`). Before the strip has a width, each row
    /// takes its thumbnail's height so the dropdown reserves a first estimate.
    private func measureList() {
        guard let fonts else { return }
        listMeasuredWidth = bounds.width
        let rowWidth = bounds.width - horizontalRowInsets
        let heights = products.map { product in
            Self.listCardHeight(for: product, width: rowWidth, appearance: appearance, fonts: fonts)
        }
        for (constraint, height) in zip(listRowHeights, heights) where constraint.constant != height {
            constraint.constant = height
        }
        let content = heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * Self.listRowSpacing
        cardHeight = min(content, listVisibleCap(firstRow: heights.first ?? 0))
        applyHeight()
    }

    /// The list column's visible height: `productListMaxHeight`, but never more
    /// than half the space the card has left after the strip's own label and
    /// padding, so a short screen with the keyboard up keeps the options and
    /// the list above it, each scrolling in its half. Never less than one row,
    /// so with almost no room the card can still run past it, as the grid's
    /// own one-row floor already lets it.
    private func listVisibleCap(firstRow: CGFloat) -> CGFloat {
        guard let usableHeight else { return appearance.productListMaxHeight }
        let chrome = gridSidePadding + footerBandInset + labelHeight + Self.labelSpacing + Self.rowBottomPadding
        let half = ((usableHeight - chrome) / 2).rounded(.down)
        return min(appearance.productListMaxHeight, max(firstRow, half))
    }

    /// The strip's height for the current cards and padding: `0` while empty.
    private func applyHeight() {
        guard !products.isEmpty else { return setHeight(0) }
        setHeight(
            gridSidePadding + footerBandInset + labelHeight + Self.labelSpacing
                + cardHeight + Self.rowBottomPadding
        )
    }

    private func setHeight(_ newHeight: CGFloat) {
        guard let heightConstraint, abs(heightConstraint.constant - newHeight) > 0.5 else { return }
        heightConstraint.constant = newHeight
        onPreferredHeightChange?()
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let card = gesture.view as? ProductCardView else { return }
        select(card.product)
    }

    private func select(_ product: Product) {
        // The light tick every other tappable surface in the dropdown gives.
        if appearance.haptics { HapticEngine.light() }
        onSelectProduct?(product)
    }

    // MARK: - Measurement

    /// One height for every card in the row — the tallest the set needs, as
    /// the web's flex row stretches every card to its tallest.
    static func rowCardHeight(
        for products: [Product],
        appearance: AIAutocompleteAppearance,
        fonts: ProductFonts
    ) -> CGFloat {
        let padding = ProductCardView.contentPadding
        let innerWidth = appearance.productCardWidth - padding * 2
        let tallestBody = products
            .map { bodyHeight(for: $0, innerWidth: innerWidth, appearance: appearance, fonts: fonts) }
            .max() ?? 0
        // The tile is square at the card's inner width.
        return padding + innerWidth + ProductCardView.mediaTextGap + tallestBody + padding
    }

    /// One list row's height at `width`: the thumbnail or the text column,
    /// whichever is taller, inside the row's vertical padding. A width too
    /// narrow to measure leaves the thumbnail's height.
    static func listCardHeight(
        for product: Product,
        width: CGFloat,
        appearance: AIAutocompleteAppearance,
        fonts: ProductFonts
    ) -> CGFloat {
        let side = appearance.productListImageSize
        let textWidth = width - ProductCardView.listHorizontalPadding * 2 - side - ProductCardView.listMediaTextGap
        let body = textWidth > 0
            ? bodyHeight(for: product, innerWidth: textWidth, appearance: appearance, fonts: fonts)
            : 0
        return ceil(max(side, body)) + ProductCardView.contentPadding * 2
    }

    /// One card's text column. A missing line takes no space, not even a gap —
    /// the web renders no element for it.
    private static func bodyHeight(
        for product: Product,
        innerWidth: CGFloat,
        appearance: AIAutocompleteAppearance,
        fonts: ProductFonts
    ) -> CGFloat {
        var lines: [CGFloat] = []
        if product.vendor != nil {
            lines.append(ceil(fonts.vendor.lineHeight))
        }
        lines.append(measured(
            NSAttributedString(string: product.title, attributes: [.font: fonts.title]),
            width: innerWidth,
            lineHeight: fonts.title.lineHeight,
            lineLimit: ProductCardView.titleLineLimit
        ))
        if let price = ProductCardView.priceText(for: product, appearance: appearance, font: fonts.price) {
            lines.append(measured(
                price,
                width: innerWidth,
                lineHeight: fonts.price.lineHeight,
                lineLimit: ProductCardView.priceLineLimit
            ))
        }
        return lines.reduce(0, +) + CGFloat(max(0, lines.count - 1)) * ProductCardView.textLineGap
    }

    /// `text`'s height at `width`, between one line and `lineLimit` lines.
    private static func measured(
        _ text: NSAttributedString,
        width: CGFloat,
        lineHeight: CGFloat,
        lineLimit: Int
    ) -> CGFloat {
        let single = ceil(lineHeight)
        let bounds = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        return min(max(single, ceil(bounds.height)), single * CGFloat(lineLimit))
    }
}
