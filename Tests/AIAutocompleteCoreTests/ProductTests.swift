import XCTest
@testable import AIAutocompleteCore

/// The built-in strip's card for a server-matched item, mirroring the JS
/// SDK's `productFromMatchedItem`.
final class ProductTests: XCTestCase {

    func testAFullItemMapsOntoACard() {
        let item = MatchedItem(
            sourceId: "s1", title: "Runner", price: "120.00", vendor: "Acme", handle: "runner",
            imageUrl: "https://cdn.example.com/r.jpg", currency: "USD", compareAtPrice: "160.00",
            variantId: "44", available: false
        )

        let card = Product(matchedItem: item, language: "en-US")

        XCTAssertEqual(card, Product(
            id: "s1", title: "Runner", url: "/products/runner?variant=44",
            imageUrl: "https://cdn.example.com/r.jpg", price: "$120.00", compareAtPrice: "$160.00",
            vendor: "Acme", available: false
        ))
    }

    func testABareItemMapsOntoABareCard() {
        let card = Product(matchedItem: MatchedItem(sourceId: "s2", title: "Walker"), language: "en-US")
        XCTAssertEqual(card, Product(id: "s2", title: "Walker"))
    }

    func testEmptyStringsAreLeftOff() {
        // JS spreads only truthy fields, so "" never reaches a card.
        let item = MatchedItem(sourceId: "s3", title: "T", price: "", vendor: "", imageUrl: "")
        let card = Product(matchedItem: item, language: "en-US")
        XCTAssertNil(card.price)
        XCTAssertNil(card.vendor)
        XCTAssertNil(card.imageUrl)
    }

    func testImageSourcesAskShopifyForAProductSizedThumbnailFirst() {
        let png = "https://cdn.shopify.com/s/files/1/0001/products/tee.png?v=1"
        let card = Product(id: "a", title: "Tee", imageUrl: png)
        XCTAssertEqual(card.imageSources.map(\.absoluteString), [
            "https://cdn.shopify.com/s/files/1/0001/products/tee.png?v=1&width=360&format=pjpg",
            png
        ])
        XCTAssertTrue(Product(id: "b", title: "T", imageUrl: "javascript:alert(1)").imageSources.isEmpty)
        XCTAssertTrue(Product(id: "c", title: "T").imageSources.isEmpty)
    }

    func testCardsForAMissingReportAreEmpty() {
        XCTAssertTrue(Product.cards(for: nil, language: "en-US").isEmpty)
    }

    // MARK: - Initial

    func testTheInitialIsTheTitlesFirstCharacterUppercased() {
        XCTAssertEqual(Product(id: "a", title: "trail runner").initial, "T")
        XCTAssertEqual(Product(id: "a", title: "  éclair").initial, "É", "trimmed, and an accent kept")
        // A decomposed "e" + combining acute is one grapheme, composed first.
        XCTAssertEqual(Product(id: "a", title: "e\u{301}clair").initial, "\u{C9}")
        XCTAssertEqual(Product(id: "a", title: "👟 Runner").initial, "👟", "an emoji is never split")
    }

    func testABlankTitleHasAQuestionMarkInitial() {
        XCTAssertEqual(Product(id: "a", title: "").initial, "?")
        XCTAssertEqual(Product(id: "a", title: "   ").initial, "?")
    }

    func testTheImageFallbackDefaultsToThePlaceholder() {
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        XCTAssertEqual(config.productImageFallback, .image)
    }
}
