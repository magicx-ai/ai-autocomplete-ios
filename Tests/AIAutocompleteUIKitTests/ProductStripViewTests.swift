import AIAutocompleteCore
import UIKit
import XCTest
@testable import AIAutocompleteUIKit

/// The dropdown's product strip. The load-bearing contracts are the ones the
/// web SDK got wrong first: an empty strip adds no height and no spacing, the
/// row is uniformly tall, and the footer's band has exactly one owner.
@MainActor
final class ProductStripViewTests: XCTestCase {

    private func product(
        _ id: String,
        title: String = "A product",
        price: String? = nil,
        compareAtPrice: String? = nil,
        vendor: String? = nil,
        available: Bool? = nil
    ) -> Product {
        Product(
            id: id, title: title, url: "/products/\(id)", price: price,
            compareAtPrice: compareAtPrice, vendor: vendor, available: available
        )
    }

    private func makeStrip(
        appearance: AIAutocompleteAppearance = .default,
        layout: AIAutocompleteController.ProductsLayout = .row,
        imageFallback: AIAutocompleteController.ProductImageFallback = .image
    ) -> ProductStripView {
        let strip = ProductStripView(
            appearance: appearance, placement: .below, layout: layout, imageFallback: imageFallback
        )
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 0)
        return strip
    }

    private func layout(_ strip: ProductStripView) {
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: strip.preferredHeight)
        strip.layoutIfNeeded()
    }

    // MARK: - Strip

    func testAnEmptyStripIsHiddenAndReservesNoHeight() {
        let strip = makeStrip()
        strip.update(products: [])
        XCTAssertTrue(strip.isHidden)
        XCTAssertEqual(strip.preferredHeight, 0)
        XCTAssertTrue(strip.cardViews.isEmpty)
    }

    func testOneCardPerProductInOrder() {
        let strip = makeStrip()
        strip.update(products: [product("a"), product("b"), product("c")])
        XCTAssertFalse(strip.isHidden)
        XCTAssertEqual(strip.cardViews.map(\.product.id), ["a", "b", "c"])
        XCTAssertGreaterThan(strip.preferredHeight, 0)

        strip.update(products: [])
        XCTAssertEqual(strip.preferredHeight, 0)
        XCTAssertTrue(strip.isHidden)
    }

    func testEveryCardInTheRowSharesOneHeight() {
        let strip = makeStrip()
        strip.update(products: [
            product("bare"),
            product("full", title: "A considerably longer title that wraps", price: "$10", vendor: "Acme")
        ])
        layout(strip)
        XCTAssertEqual(Set(strip.cardViews.map { $0.bounds.height }).count, 1)
    }

    func testOptionalLinesAddHeightOnlyWhenPresent() {
        let fonts = ProductFonts(appearance: .default, traitCollection: UITraitCollection())
        let bare = ProductStripView.rowCardHeight(for: [product("a")], appearance: .default, fonts: fonts)
        let full = ProductStripView.rowCardHeight(
            for: [product("a", price: "$10", vendor: "Acme")], appearance: .default, fonts: fonts
        )
        XCTAssertGreaterThan(full, bare)
    }

    func testALargerTextSizeMakesTallerCardsUpToTheCap() {
        var appearance = AIAutocompleteAppearance.default
        appearance.maximumContentSizeCategory = .extraExtraLarge
        let cards = [product("a", title: "A considerably longer title that wraps", price: "$10", vendor: "Acme")]
        func height(_ category: UIContentSizeCategory) -> CGFloat {
            let traits = UITraitCollection(preferredContentSizeCategory: category)
            let fonts = ProductFonts(appearance: appearance, traitCollection: traits)
            return ProductStripView.rowCardHeight(for: cards, appearance: appearance, fonts: fonts)
        }
        XCTAssertGreaterThan(height(.extraExtraLarge), height(.large))
        XCTAssertEqual(height(.accessibilityExtraExtraExtraLarge), height(.extraExtraLarge), "clamped at the cap")
    }

    func testATextSizeChangeRemeasuresTheRow() {
        // Trait changes only propagate to a view in a window.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        let strip = makeStrip()
        window.addSubview(strip)
        window.isHidden = false
        window.traitOverrides.preferredContentSizeCategory = .large
        window.layoutIfNeeded()
        strip.update(products: [product("a", title: "Trail Runner", price: "$10", vendor: "Acme")])
        layout(strip)
        let before = strip.preferredHeight

        window.traitOverrides.preferredContentSizeCategory = .extraExtraLarge
        window.layoutIfNeeded()
        layout(strip)

        XCTAssertGreaterThan(strip.preferredHeight, before)
    }

    func testTheLabelGrowsWithTheTextSizeAndTheStripMakesRoomForIt() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 600))
        let strip = makeStrip()
        window.addSubview(strip)
        window.isHidden = false
        window.traitOverrides.preferredContentSizeCategory = .large
        window.layoutIfNeeded()
        strip.update(products: [product("a")])
        XCTAssertEqual(strip.labelHeightForTesting, ProductStripView.labelLineHeight, "the web's 18pt by default")

        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        window.layoutIfNeeded()
        layout(strip)

        XCTAssertGreaterThan(strip.labelHeightForTesting, ProductStripView.labelLineHeight)
        let label = strip.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(
            label?.frame.height ?? 0, strip.labelHeightForTesting, accuracy: 0.5, "the label's box grows too"
        )
    }

    func testTheBadgeIsCasedForTheSDKLanguageNotTheDevice() {
        XCTAssertEqual(ProductCardView.badgeText(language: "tr"), "TÜKENDİ")
        XCTAssertEqual(ProductCardView.badgeText(language: "tr-TR"), "TÜKENDİ", "a region tag cases the same")
        XCTAssertEqual(ProductCardView.badgeText(language: "en"), "SOLD OUT")
        XCTAssertEqual(ProductCardView.badgeText(language: nil), "SOLD OUT")
    }

    func testADesaturatedPictureKeepsItsOrientationOnce() throws {
        // A 40×20 bitmap tagged `.right` (EXIF-rotated) displays as 20×40. The
        // sold-out filter must not turn it a second time.
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20))
        let pixels = try XCTUnwrap(renderer.image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        }.cgImage)
        let rotated = UIImage(cgImage: pixels, scale: 1, orientation: .right)

        let washed = OptionImageView.adjusted(rotated, saturation: ProductCardView.soldOutSaturation)

        XCTAssertEqual(washed.imageOrientation, .right)
        XCTAssertEqual(washed.size, rotated.size)
        XCTAssertEqual(washed.cgImage?.width, pixels.width)
    }

    func testThePressFillKeepsTheCardTappable() {
        // lessons.md: a `UIView.animate` block suspends touches to the view it
        // animates, and the press fill animates the card the tap is landing on.
        XCTAssertTrue(ProductCardView.highlightOptions.contains(.allowUserInteraction))
    }

    // MARK: - List layout

    func testTheShelfIsTheDefaultLayout() {
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        XCTAssertEqual(config.productsLayout, .row)
    }

    func testTheListStacksFullWidthRows() {
        let strip = makeStrip(layout: .list)
        strip.update(products: [product("a"), product("b")])
        layout(strip)

        let cards = strip.cardViews
        XCTAssertEqual(cards.count, 2)
        // The full width less the row's insets (the option text's leading edge
        // pulled out by the card padding, and the 4pt trailing inset).
        let expected = 320 - (SuggestionGridView.optionTextLeadingInset(for: .default) - 6) - 4
        for card in cards {
            XCTAssertEqual(card.bounds.width, expected, accuracy: 0.5)
        }
        XCTAssertLessThan(cards[0].frame.maxY, cards[1].frame.minY, "stacked, top to bottom")
    }

    func testAListRowIsAsTallAsItsThumbnailNotItsWidth() {
        let strip = makeStrip(layout: .list)
        strip.update(products: [product("a", title: "Short")])
        layout(strip)

        let card = strip.cardViews[0]
        XCTAssertEqual(card.bounds.height, AIAutocompleteAppearance.default.productListImageSize + 12, accuracy: 0.5)
    }

    func testAListRowGrowsForTextTallerThanItsThumbnail() {
        let strip = makeStrip(layout: .list)
        let tall = product("a", title: "A considerably longer title that wraps", price: "$10", vendor: "Acme")
        strip.update(products: [tall])
        layout(strip)

        let fonts = ProductFonts(appearance: .default, traitCollection: strip.traitCollection)
        let width = strip.cardViews[0].bounds.width
        XCTAssertEqual(
            strip.cardViews[0].bounds.height,
            ProductStripView.listCardHeight(for: tall, width: width, appearance: .default, fonts: fonts),
            accuracy: 0.5
        )
    }

    func testTheListScrollsInsideItsMaxHeight() {
        var appearance = AIAutocompleteAppearance.default
        appearance.productListMaxHeight = 120
        let strip = makeStrip(appearance: appearance, layout: .list)
        strip.update(products: (0..<8).map { product("p\($0)") })
        layout(strip)

        let chrome = ProductStripView.stackSpacing + ProductStripView.labelLineHeight
            + ProductStripView.labelSpacing + ProductStripView.rowBottomPadding
        XCTAssertEqual(strip.preferredHeight, chrome + 120, accuracy: 0.5)
        XCTAssertEqual(strip.cardViews.count, 8, "every row is there to scroll to")
    }

    func testAListGivesUpHeightWhenTheKeyboardLeavesLittleRoom() {
        // The 320pt token alone would push the lower rows under the keyboard on
        // a short phone: the column keeps to half of what is left after its own
        // chrome, so the options keep the other half.
        let strip = makeStrip(layout: .list)
        strip.update(products: (0..<8).map { product("p\($0)") })
        layout(strip)
        let chrome = ProductStripView.stackSpacing + ProductStripView.labelLineHeight
            + ProductStripView.labelSpacing + ProductStripView.rowBottomPadding
        XCTAssertEqual(strip.preferredHeight, chrome + 320, accuracy: 0.5, "the token with room to spare")

        strip.usableHeight = 300
        layout(strip)
        XCTAssertEqual(strip.preferredHeight, chrome + ((300 - chrome) / 2).rounded(.down), accuracy: 0.5)

        // Never below one row, however little room is left.
        strip.usableHeight = 40
        layout(strip)
        let row = AIAutocompleteAppearance.default.productListImageSize + 12
        XCTAssertEqual(strip.preferredHeight, chrome + row, accuracy: 0.5)

        strip.usableHeight = nil
        layout(strip)
        XCTAssertEqual(strip.preferredHeight, chrome + 320, accuracy: 0.5, "unknown room keeps the token")
    }

    func testAShortListTakesOnlyTheHeightItNeeds() {
        let strip = makeStrip(layout: .list)
        strip.update(products: [product("a"), product("b")])
        layout(strip)

        let row = AIAutocompleteAppearance.default.productListImageSize + 12
        let chrome = ProductStripView.stackSpacing + ProductStripView.labelLineHeight
            + ProductStripView.labelSpacing + ProductStripView.rowBottomPadding
        XCTAssertEqual(strip.preferredHeight, chrome + row * 2 + ProductStripView.listRowSpacing, accuracy: 0.5)
    }

    func testAListShowsTheSoldOutBanner() throws {
        let strip = makeStrip(layout: .list)
        strip.update(products: [product("a", available: false)])
        layout(strip)
        XCTAssertTrue(try XCTUnwrap(strip.cardViews.first).isShowingSoldOutBadge)
    }

    func testTheDropdownBuildsTheStripInTheConfiguredLayout() throws {
        let view = dropdown { $0.productsLayout = .list }
        let strip = try XCTUnwrap(view.productStrip)
        strip.update(products: [product("a"), product("b")])
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        strip.layoutIfNeeded()
        let cards = strip.cardViews
        XCTAssertLessThan(cards[0].frame.maxY, cards[1].frame.minY)
    }

    // MARK: - Image fallback

    private func card(
        _ product: Product,
        fallback: AIAutocompleteController.ProductImageFallback,
        layout: AIAutocompleteController.ProductsLayout = .row
    ) -> ProductCardView {
        let strip = makeStrip(layout: layout, imageFallback: fallback)
        strip.update(products: [product])
        if layout == .list { layoutList(strip) } else { self.layout(strip) }
        return strip.cardViews[0]
    }

    private func layoutList(_ strip: ProductStripView) {
        strip.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        strip.layoutIfNeeded()
    }

    private func pictured(_ id: String) -> Product {
        // A URL that never resolves in the test bundle: the tile stays loading.
        Product(id: id, title: "Trail Runner", imageUrl: "https://example.invalid/\(id).jpg")
    }

    func testThePlaceholderGlyphIsTheDefaultFallback() {
        let card = card(product("a", title: "Trail Runner"), fallback: .image)
        XCTAssertTrue(card.isShowingPlaceholderGlyph)
        XCTAssertFalse(card.isShowingInitial)
    }

    func testTheInitialFallbackShowsTheTitlesInitialWithNoPicture() {
        for layout in [AIAutocompleteController.ProductsLayout.row, .list] {
            let card = card(product("a", title: "trail runner"), fallback: .initial, layout: layout)
            XCTAssertTrue(card.isShowingInitial, "\(layout)")
            XCTAssertFalse(card.isShowingPlaceholderGlyph, "\(layout)")
        }
    }

    func testTheInitialWaitsWhileAPictureLoadsAndShowsWhenItFails() {
        let card = card(pictured("a"), fallback: .initial)
        XCTAssertFalse(card.isShowingInitial, "a loading tile shows only its fill")
        XCTAssertFalse(card.isShowingPlaceholderGlyph)

        card.simulatePictureMissing()

        XCTAssertTrue(card.isShowingInitial)
    }

    func testTheDropdownPassesTheFallbackToItsCards() throws {
        let view = dropdown { $0.productImageFallback = .initial }
        let strip = try XCTUnwrap(view.productStrip)
        strip.update(products: [product("a")])
        XCTAssertTrue(try XCTUnwrap(strip.cardViews.first).isShowingInitial)
    }

    func testCardWidthFollowsTheToken() {
        var appearance = AIAutocompleteAppearance.default
        appearance.productCardWidth = 160
        let strip = makeStrip(appearance: appearance)
        strip.update(products: [product("a")])
        layout(strip)
        XCTAssertEqual(strip.cardViews.first?.bounds.width, 160)
    }

    func testTheLabelFollowsTheLanguage() {
        let strip = makeStrip()
        strip.update(products: [product("a")])
        XCTAssertEqual(strip.labelText, "Best match")
        strip.language = "es"
        XCTAssertEqual(strip.labelText, "Mejor coincidencia")
    }

    func testTheFooterBandPadsTheStrip() {
        let strip = makeStrip()
        strip.update(products: [product("a")])
        let without = strip.preferredHeight
        strip.footerBandInset = 30
        XCTAssertEqual(strip.preferredHeight, without + 30)
    }

    // MARK: - Cards

    func testASoldOutCardShowsTheBadgeInTheStripsLanguage() throws {
        let strip = makeStrip()
        strip.language = "es"
        strip.update(products: [product("a", available: false), product("b", available: true), product("c")])

        XCTAssertEqual(strip.cardViews.map(\.isShowingSoldOutBadge), [true, false, false])
        let soldOut = try XCTUnwrap(strip.cardViews.first)
        XCTAssertEqual(soldOut.accessibilityLabel, "A product, Agotado")
    }

    func testTheStruckPriceFollowsThePrice() throws {
        let strip = makeStrip()
        strip.update(products: [product("a", price: "$120", compareAtPrice: "$160")])
        let text = try XCTUnwrap(strip.cardViews.first?.priceAttributedText)

        XCTAssertEqual(text.string, "$120 $160")
        let struck = text.attribute(.strikethroughStyle, at: text.length - 1, effectiveRange: nil) as? Int
        XCTAssertEqual(struck, NSUnderlineStyle.single.rawValue)
        XCTAssertNil(text.attribute(.strikethroughStyle, at: 0, effectiveRange: nil))
    }

    func testAStruckPriceWithoutAPriceIsNotShown() {
        let strip = makeStrip()
        strip.update(products: [product("a", compareAtPrice: "$160")])
        XCTAssertNil(strip.cardViews.first?.priceAttributedText)
        XCTAssertEqual(strip.cardViews.first?.accessibilityLabel, "A product")
    }

    func testEachCardIsOneVoiceOverButton() throws {
        let strip = makeStrip()
        strip.update(products: [product("a", title: "Runner", price: "$120", compareAtPrice: "$160", vendor: "Acme")])
        let card = try XCTUnwrap(strip.cardViews.first)
        XCTAssertTrue(card.isAccessibilityElement)
        XCTAssertTrue(card.accessibilityTraits.contains(.button))
        XCTAssertEqual(card.accessibilityLabel, "Acme, Runner, $120, $160")
    }

    func testActivatingACardSelectsItsProduct() throws {
        let strip = makeStrip()
        var selected: [String] = []
        strip.onSelectProduct = { selected.append($0.id) }
        strip.update(products: [product("a"), product("b")])

        XCTAssertTrue(try XCTUnwrap(strip.cardViews.last).accessibilityActivate())
        XCTAssertEqual(selected, ["b"])
    }

    // MARK: - In the dropdown

    private func dropdown(_ edit: (inout AIAutocompleteController.Configuration) -> Void = { _ in })
        -> AIAutocompleteDropdownView {
        var config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        edit(&config)
        var appearance = AIAutocompleteAppearance.default
        appearance.showBrandFooter = true
        return AIAutocompleteDropdownView(configuration: config, appearance: appearance)
    }

    func testTheStripExistsUnlessShowProductsIsOff() {
        XCTAssertNotNil(dropdown().productStrip)
        XCTAssertNil(dropdown { $0.showProducts = false }.productStrip)
    }

    func testATapReachesOnProductSelect() throws {
        var selected: [String] = []
        let view = dropdown { config in
            config.onProductSelect = { selected.append($0.id) }
        }
        let strip = try XCTUnwrap(view.productStrip)
        strip.update(products: [product("a")])

        XCTAssertTrue(try XCTUnwrap(strip.cardViews.first).accessibilityActivate())
        XCTAssertEqual(selected, ["a"])
    }

    func testTheFooterBandMovesToTheStripWhileItHasCards() throws {
        let view = dropdown()
        let strip = try XCTUnwrap(view.productStrip)
        let grid = try XCTUnwrap(view.contentContainer.subviews.compactMap { $0 as? SuggestionGridView }.first)
        let band = DropdownFooterView.preferredHeight

        XCTAssertEqual(grid.reservedBandInset, band, "no cards: the grid carries the band")
        XCTAssertEqual(strip.preferredHeight, 0)

        strip.update(products: [product("a")])
        XCTAssertEqual(grid.reservedBandInset, 0, "cards: the strip carries it")
        XCTAssertEqual(strip.footerBandInset, band)

        strip.update(products: [])
        XCTAssertEqual(grid.reservedBandInset, band, "emptied: back to the grid")
    }

    func testTheStripAddsItsHeightToTheDropdown() throws {
        let view = dropdown()
        let strip = try XCTUnwrap(view.productStrip)
        let before = view.intrinsicContentSize.height
        strip.update(products: [product("a")])
        // The grid hands its footer band to the strip, which carries it.
        XCTAssertEqual(
            view.intrinsicContentSize.height,
            before - DropdownFooterView.preferredHeight + strip.preferredHeight,
            accuracy: 0.5
        )
    }
}
