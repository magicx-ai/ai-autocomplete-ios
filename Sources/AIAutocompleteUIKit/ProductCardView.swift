import AIAutocompleteCore
import UIKit

// One card in the dropdown's product strip: a square image tile above an
// optional vendor line, the title (clamped to two lines) and an optional price,
// with the struck price before a markdown beside it. An unavailable product
// gets a "Sold out" chip over the tile and a washed-out picture. Mirrors the
// web's `.magicx-aia-product` (`renderProductStrip.ts` and its styles).
//
// Under `productsLayout: .list` the same card is a full-width row instead: a
// fixed square thumbnail on the left, the text column on the right, both
// centred vertically, and the "Sold out" badge a dark banner across the
// thumbnail's bottom edge — the web's `[data-aia-products-layout="list"]` rules.
//
// The web card is a flex column inside a flex row, so every card stretches to
// the tallest and its content hugs the top. The strip reproduces that by
// measuring one height for the whole row (`ProductStripView.rowCardHeight`)
// and pinning every card to it; the content stack's bottom is pinned `<=` so
// slack falls below the text instead of stretching the tile.

/// A single product card.
final class ProductCardView: UIView {

    /// Padding inside the card on all four edges — the web's 6px.
    static let contentPadding: CGFloat = 6
    /// Gap between the image tile and the text — the web's 6px card gap.
    static let mediaTextGap: CGFloat = 6
    /// Gap between the vendor, title and price lines — the web's 2px.
    static let textLineGap: CGFloat = 2
    /// The title clamp — the web's `-webkit-line-clamp: 2`.
    static let titleLineLimit = 2
    /// The price line wraps once at most: a price and struck price too wide for
    /// the card drop the struck one to a second line (the web's `flex-wrap`).
    static let priceLineLimit = 2
    /// The struck price's opacity — the web's `--aia-product-compare-at-opacity`.
    static let compareAtOpacity: CGFloat = 0.6
    /// The "Sold out" chip's offset from the card's corner: the card padding
    /// plus the same again — the web's `--aia-product-badge-inset` (12px).
    static let badgeInset: CGFloat = 12
    /// How much color a sold-out card's picture keeps — the web's
    /// `filter: grayscale(0.55)`.
    static let soldOutSaturation: CGFloat = 0.45
    /// A list row's horizontal padding — the web's `padding: 6px 8px`.
    static let listHorizontalPadding: CGFloat = 8
    /// Gap between a list row's thumbnail and its text — the web's 10px.
    static let listMediaTextGap: CGFloat = 10
    /// The list badge's tracking — the web's `letter-spacing: 0.02em`.
    private static let listBadgeKern: CGFloat = 0.02
    /// The row badge's tracking — the web's `letter-spacing: 0.08em`.
    private static let badgeKern: CGFloat = 0.08
    /// The placeholder glyph's inset inside the tile — the web's `inset: 22%`.
    private static let placeholderInsetRatio: CGFloat = 0.22
    /// The vendor line's opacity — the web's `opacity: 0.8`.
    private static let vendorOpacity: CGFloat = 0.8
    /// The press fill's fade — the web's `transition: background-color 150ms`.
    private static let highlightDuration: TimeInterval = 0.15
    /// The press fill's animation options. `.allowUserInteraction` is what keeps
    /// the tap that started the fade alive: a `UIView.animate` block suspends
    /// touches to the view it animates, and that view is the card (lessons.md).
    static let highlightOptions: UIView.AnimationOptions = [.beginFromCurrentState, .allowUserInteraction]

    private let mediaView = UIView()
    private let imageView = OptionImageView()
    private let placeholderView = UIImageView()
    /// The title's initial, shown on a tile with no picture under
    /// `productImageFallback: .initial`.
    private let initialLabel = UILabel()
    private let badgeLabel = BadgeLabel()
    private let vendorLabel = UILabel()
    private let titleLabel = UILabel()
    private let priceLabel = UILabel()
    private let textStack = UIStackView()
    private let cardStack = UIStackView()

    private var appearance: AIAutocompleteAppearance
    private let fonts: ProductFonts
    private let layout: AIAutocompleteController.ProductsLayout
    private let imageFallback: AIAutocompleteController.ProductImageFallback

    /// Where the tile's picture stands. The fallback reads it: the placeholder
    /// glyph until a picture draws, the initial only once there is none.
    private enum PictureState { case loading, loaded, missing }
    private var pictureState = PictureState.loading {
        didSet { applyPictureState() }
    }
    private var language: String?

    /// The product this card draws. Held so a tap reports the model rather
    /// than an index into a list that may already have been replaced.
    private(set) var product: Product

    /// Called when the card is activated, by a tap or by VoiceOver.
    var onActivate: (@MainActor (Product) -> Void)?

    private var isHighlighted = false {
        didSet { applyHighlight(animated: true) }
    }

    init(
        product: Product,
        appearance: AIAutocompleteAppearance,
        fonts: ProductFonts,
        language: String?,
        layout: AIAutocompleteController.ProductsLayout = .row,
        imageFallback: AIAutocompleteController.ProductImageFallback = .image
    ) {
        self.product = product
        self.appearance = appearance
        self.fonts = fonts
        self.layout = layout
        self.imageFallback = imageFallback
        self.language = language
        super.init(frame: .zero)
        setUp()
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ProductCardView is created programmatically and does not support NSCoding")
    }

    override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        // The strip discards its cards on every products change; drop a picture
        // still loading for a card that left the row.
        if newSuperview == nil { imageView.prepareForReuse() }
    }

    // MARK: - Layout

    private func setUp() {
        let isList = layout == .list
        cardStack.axis = isList ? .horizontal : .vertical
        cardStack.alignment = isList ? .center : .fill
        cardStack.spacing = isList ? Self.listMediaTextGap : Self.mediaTextGap
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        cardStack.isUserInteractionEnabled = false
        addSubview(cardStack)

        mediaView.translatesAutoresizingMaskIntoConstraints = false
        mediaView.addSubview(imageView)
        // The "no picture" glyph: decorative, shown until a picture draws.
        placeholderView.contentMode = .scaleAspectFit
        placeholderView.translatesAutoresizingMaskIntoConstraints = false
        placeholderView.image = UIImage(systemName: "photo")
        mediaView.addSubview(placeholderView)
        // Decorative, like the glyph: VoiceOver reads the card's title.
        initialLabel.textAlignment = .center
        initialLabel.adjustsFontSizeToFitWidth = true
        initialLabel.minimumScaleFactor = 0.5
        initialLabel.baselineAdjustment = .alignCenters
        initialLabel.isAccessibilityElement = false
        initialLabel.translatesAutoresizingMaskIntoConstraints = false
        mediaView.addSubview(initialLabel)
        imageView.onPictureMissing = { [weak self] in
            self?.pictureState = .missing
        }
        imageView.onPictureChange = { [weak self] hasPicture in
            self?.pictureState = hasPicture ? .loaded : .loading
        }

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = Self.textLineGap
        vendorLabel.numberOfLines = 1
        vendorLabel.lineBreakMode = .byTruncatingTail
        vendorLabel.alpha = Self.vendorOpacity
        titleLabel.numberOfLines = Self.titleLineLimit
        titleLabel.lineBreakMode = .byTruncatingTail
        priceLabel.numberOfLines = Self.priceLineLimit
        priceLabel.lineBreakMode = .byWordWrapping
        for label in [vendorLabel, titleLabel, priceLabel] {
            textStack.addArrangedSubview(label)
        }
        cardStack.addArrangedSubview(mediaView)
        cardStack.addArrangedSubview(textStack)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badgeLabel)

        let inset = Self.placeholderInsetRatio
        NSLayoutConstraint.activate((isList ? listConstraints() : rowConstraints()) + [
            imageView.leadingAnchor.constraint(equalTo: mediaView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: mediaView.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: mediaView.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: mediaView.bottomAnchor),
            placeholderView.centerXAnchor.constraint(equalTo: mediaView.centerXAnchor),
            placeholderView.centerYAnchor.constraint(equalTo: mediaView.centerYAnchor),
            placeholderView.widthAnchor.constraint(equalTo: mediaView.widthAnchor, multiplier: 1 - inset * 2),
            placeholderView.heightAnchor.constraint(equalTo: placeholderView.widthAnchor),
            initialLabel.centerYAnchor.constraint(equalTo: mediaView.centerYAnchor),
            initialLabel.leadingAnchor.constraint(equalTo: mediaView.leadingAnchor, constant: 4),
            initialLabel.trailingAnchor.constraint(equalTo: mediaView.trailingAnchor, constant: -4)
        ])

        // VoiceOver reads the card as one button, like every other tappable
        // surface in the dropdown; the tile is decorative.
        isAccessibilityElement = true
        accessibilityTraits = .button

        // The price and badge colors are baked into attributed strings, which
        // don't re-resolve dynamic colors on a light/dark flip (lessons.md).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (card: ProductCardView, _) in
            card.applyAppearance()
        }
    }

    /// The shelf card: a column, square tile at the card's inner width, content
    /// hugging the top, and the badge a chip in the tile's corner.
    private func rowConstraints() -> [NSLayoutConstraint] {
        let padding = Self.contentPadding
        let stackBottom = cardStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padding)
        stackBottom.priority = .required - 1
        return [
            cardStack.topAnchor.constraint(equalTo: topAnchor, constant: padding),
            cardStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            cardStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding),
            stackBottom,
            // The web's `aspect-ratio: 1 / 1`: square at any card width.
            mediaView.heightAnchor.constraint(equalTo: mediaView.widthAnchor),
            badgeLabel.topAnchor.constraint(equalTo: topAnchor, constant: Self.badgeInset),
            badgeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.badgeInset),
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.badgeInset)
        ]
    }

    /// The list row: thumbnail and text side by side, centred vertically, and
    /// the badge a banner across the thumbnail's bottom edge.
    private func listConstraints() -> [NSLayoutConstraint] {
        let padding = Self.contentPadding
        let side = appearance.productListImageSize
        badgeLabel.insets = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        badgeLabel.textAlignment = .center
        badgeLabel.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        return [
            cardStack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padding),
            cardStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -padding),
            cardStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.listHorizontalPadding),
            cardStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.listHorizontalPadding),
            mediaView.widthAnchor.constraint(equalToConstant: side),
            mediaView.heightAnchor.constraint(equalToConstant: side),
            badgeLabel.leadingAnchor.constraint(equalTo: mediaView.leadingAnchor),
            badgeLabel.trailingAnchor.constraint(equalTo: mediaView.trailingAnchor),
            badgeLabel.bottomAnchor.constraint(equalTo: mediaView.bottomAnchor)
        ]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(appearance.productCardCornerRadius, min(bounds.width, bounds.height) / 2)
    }

    // MARK: - Content

    private func configure() {
        let soldOut = product.available == false
        vendorLabel.text = product.vendor
        vendorLabel.isHidden = product.vendor == nil
        titleLabel.text = product.title
        priceLabel.isHidden = product.price == nil
        badgeLabel.isHidden = !soldOut
        imageView.saturation = soldOut ? Self.soldOutSaturation : 1
        accessibilityLabel = accessibilityText(soldOut: soldOut)
        applyAppearance()
    }

    /// The card's VoiceOver label: what it shows, in reading order, with the
    /// fields it has no value for left out.
    private func accessibilityText(soldOut: Bool) -> String {
        [
            product.vendor,
            product.title,
            product.price,
            product.price == nil ? nil : product.compareAtPrice,
            soldOut ? UIStrings.soldOut(language: language) : nil
        ]
        .compactMap { $0 }
        .joined(separator: ", ")
    }

    private func applyAppearance() {
        let tile = appearance.resolvedProductImageBackgroundColor
        imageView.configure(
            sources: product.imageSources,
            side: nil,
            cornerRadius: appearance.productImageCornerRadius,
            pictureCornerRadius: appearance.productImageCornerRadius,
            placeholderColor: tile
        )
        mediaView.layer.cornerRadius = appearance.productImageCornerRadius
        mediaView.backgroundColor = .clear
        placeholderView.tintColor = appearance.productVendorColor.withAlphaComponent(0.35)
        initialLabel.text = product.initial
        initialLabel.font = appearance.productInitialFont
        initialLabel.textColor = appearance.productTitleColor
        applyPictureState()
        titleLabel.font = fonts.title
        titleLabel.textColor = appearance.productTitleColor
        vendorLabel.font = fonts.vendor
        vendorLabel.textColor = appearance.productVendorColor
        priceLabel.attributedText = Self.priceText(for: product, appearance: appearance, font: fonts.price)
        let isList = layout == .list
        let badgeFont = isList ? fonts.listBadge : fonts.badge
        badgeLabel.attributedText = NSAttributedString(
            string: Self.badgeText(language: language),
            attributes: [
                .font: badgeFont,
                .foregroundColor: isList ? appearance.productListBadgeTextColor : appearance.productBadgeTextColor,
                .kern: badgeFont.pointSize * (isList ? Self.listBadgeKern : Self.badgeKern)
            ]
        )
        badgeLabel.backgroundColor = isList
            ? appearance.productListBadgeBackgroundColor
            : appearance.productBadgeBackgroundColor
        badgeLabel.layer.cornerRadius = isList ? appearance.productImageCornerRadius : BadgeLabel.chipCornerRadius
        // The list banner is pinned to the 44pt thumbnail, which doesn't grow
        // with Dynamic Type: a large text size shrinks the word to fit rather
        // than clipping it.
        badgeLabel.adjustsFontSizeToFitWidth = isList
        badgeLabel.minimumScaleFactor = 0.5
        applyHighlight(animated: false)
    }

    /// The "Sold out" chip's capitals, cased for the SDK's `language` rather
    /// than the device's: Turkish "Tükendi" is "TÜKENDİ", with the dotted İ,
    /// only under Turkish casing rules.
    static func badgeText(language: String?) -> String {
        UIStrings.soldOut(language: language).uppercased(with: Locale(identifier: language ?? "en"))
    }

    /// The price line: the price, then the struck price before a markdown. Each
    /// figure keeps its own spaces non-breaking, so a narrow card wraps between
    /// the two figures and never inside one (the web's `flex-wrap` on whole
    /// figures).
    static func priceText(
        for product: Product,
        appearance: AIAutocompleteAppearance,
        font: UIFont
    ) -> NSAttributedString? {
        guard let price = product.price else { return nil }
        let text = NSMutableAttributedString(
            string: unbroken(price),
            attributes: [.font: font, .foregroundColor: appearance.productPriceColor]
        )
        if let was = product.compareAtPrice {
            let regular = UIFont.systemFont(ofSize: font.pointSize, weight: .regular)
            text.append(NSAttributedString(string: " ", attributes: [.font: font]))
            text.append(NSAttributedString(string: unbroken(was), attributes: [
                .font: regular,
                .foregroundColor: appearance.productPriceColor.withAlphaComponent(compareAtOpacity),
                .strikethroughStyle: NSUnderlineStyle.single.rawValue
            ]))
        }
        return text
    }

    private static func unbroken(_ figure: String) -> String {
        figure.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    /// `.image` keeps the placeholder glyph up until a picture draws. `.initial`
    /// shows only the fill while the picture loads and the title's initial
    /// once there is none — the web's `data-aia-product-initial`.
    private func applyPictureState() {
        switch imageFallback {
        case .image:
            placeholderView.isHidden = pictureState == .loaded
            initialLabel.isHidden = true
        case .initial:
            placeholderView.isHidden = true
            initialLabel.isHidden = pictureState != .missing
        }
    }

    // MARK: - Activation

    override func accessibilityActivate() -> Bool {
        onActivate?(product)
        return true
    }

    private func applyHighlight(animated: Bool) {
        let color = isHighlighted ? appearance.productCardHighlightBackgroundColor : .clear
        guard animated, appearance.animationsEnabled else {
            backgroundColor = color
            return
        }
        UIView.animate(withDuration: Self.highlightDuration, delay: 0, options: Self.highlightOptions) {
            self.backgroundColor = color
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        isHighlighted = true
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        isHighlighted = false
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        isHighlighted = false
    }

    /// Internal for tests.
    var isShowingSoldOutBadge: Bool { !badgeLabel.isHidden }
    var isShowingInitial: Bool { !initialLabel.isHidden }
    var isShowingPlaceholderGlyph: Bool { !placeholderView.isHidden }
    /// Internal for tests: the tile's picture failed to load.
    func simulatePictureMissing() { pictureState = .missing }
    var priceAttributedText: NSAttributedString? { priceLabel.isHidden ? nil : priceLabel.attributedText }
}

/// The "Sold out" chip: tracked capitals on a light rounded fill, padded
/// 3 × 6pt — the web's `.magicx-aia-product-badge`.
private final class BadgeLabel: UILabel {
    /// The chip's corner radius — the web's 4px.
    static let chipCornerRadius: CGFloat = 4

    /// Padding around the text: the chip's 3 × 6pt by default; a list row's
    /// banner sets 2pt top and bottom.
    var insets = UIEdgeInsets(top: 3, left: 6, bottom: 3, right: 6) {
        didSet { invalidateIntrinsicContentSize() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = Self.chipCornerRadius
        layer.masksToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("BadgeLabel is created programmatically and does not support NSCoding")
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(
            width: size.width + insets.left + insets.right,
            height: size.height + insets.top + insets.bottom
        )
    }
}
