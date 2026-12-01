import UIKit

/// The product strip's fonts at one trait collection's content size category,
/// clamped at `AIAutocompleteAppearance.maximumContentSizeCategory`. The strip
/// resolves them on every rebuild and again when the text size changes, so a
/// Dynamic Type change re-measures the cards instead of clipping them.
struct ProductFonts {
    let title: UIFont
    let price: UIFont
    let vendor: UIFont
    let sectionLabel: UIFont
    let badge: UIFont
    let listBadge: UIFont

    init(appearance: AIAutocompleteAppearance, traitCollection: UITraitCollection) {
        title = appearance.scaledFont(appearance.productTitleFont, for: traitCollection)
        price = appearance.scaledFont(appearance.productPriceFont, for: traitCollection)
        vendor = appearance.scaledFont(appearance.productVendorFont, for: traitCollection)
        sectionLabel = appearance.scaledFont(appearance.productSectionLabelFont, for: traitCollection)
        badge = appearance.scaledFont(DefaultTypography.productBadge, for: traitCollection)
        listBadge = appearance.scaledFont(DefaultTypography.productListBadge, for: traitCollection)
    }
}
