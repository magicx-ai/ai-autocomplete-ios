import XCTest
@testable import AIAutocompleteCore

/// `ShopifyImage` rewrites only Shopify-hosted PNGs and WebPs to a thumbnail width and
/// keeps the original as the fallback. Mirrors the JS SDK's
/// `tests/render/shopifyImage.test.ts`.
final class ShopifyImageTests: XCTestCase {

    private func url(_ string: String) throws -> URL {
        try XCTUnwrap(URL(string: string))
    }

    private func source(_ string: String, width: Int = 120) throws -> String {
        try ShopifyImage.source(for: url(string), width: width).absoluteString
    }

    func testResizesPNGOnShopifyCDN() throws {
        XCTAssertEqual(
            try source("https://cdn.shopify.com/s/files/1/0001/products/a.png?v=1700"),
            "https://cdn.shopify.com/s/files/1/0001/products/a.png?v=1700&width=120&format=pjpg"
        )
    }

    func testResizesPNGOnStoreOwnCDNPath() throws {
        XCTAssertEqual(
            try source("https://shop.example/cdn/shop/files/a.PNG", width: 360),
            "https://shop.example/cdn/shop/files/a.PNG?width=360&format=pjpg"
        )
    }

    func testReplacesExistingWidthAndFormatInPlace() throws {
        XCTAssertEqual(
            try source("https://cdn.shopify.com/s/files/a.png?width=2000&v=3&format=png&width=9"),
            "https://cdn.shopify.com/s/files/a.png?width=120&v=3&format=pjpg"
        )
    }

    func testSameInputGivesSameURL() throws {
        let input = "https://cdn.shopify.com/s/files/a.png?v=1"
        XCTAssertEqual(try source(input), try source(input))
    }

    func testResizesWebPAtWidthAloneWithNoFormat() throws {
        XCTAssertEqual(
            try source("https://cdn.shopify.com/s/files/1/0001/products/a.webp?v=4"),
            "https://cdn.shopify.com/s/files/1/0001/products/a.webp?v=4&width=120"
        )
        XCTAssertEqual(
            try source("https://shop.example/cdn/shop/files/a.WEBP", width: 360),
            "https://shop.example/cdn/shop/files/a.WEBP?width=360"
        )
    }

    func testReplacesWebPWidthButKeepsItsFormat() throws {
        XCTAssertEqual(
            try source("https://shop.example/cdn/shop/files/a.webp?width=1600&format=jpg"),
            "https://shop.example/cdn/shop/files/a.webp?width=120&format=jpg"
        )
    }

    func testLeavesOtherFormatsAndHostsUnchanged() throws {
        let unchanged = [
            "https://cdn.shopify.com/s/files/a.jpg",
            "https://cdn.shopify.com/s/files/a.JPG",
            "https://cdn.shopify.com/s/files/a.avif",
            "https://cdn.shopify.com/s/files/a.svg",
            "https://cdn.shopify.com/s/files/a.gif",
            "https://cdn.shopify.com.evil.example/s/files/a.png",
            "https://cdn.shopify.com/extensions/abc/assets/a.png",
            "https://images.example/s/files/a.png"
        ]
        for input in unchanged {
            XCTAssertEqual(try source(input), input, input)
        }
    }

    func testSourcesListThumbnailThenOriginal() throws {
        let original = try url("https://cdn.shopify.com/s/files/a.png")
        XCTAssertEqual(
            ShopifyImage.sources(for: original, width: ShopifyImage.productImageWidth).map(\.absoluteString),
            ["https://cdn.shopify.com/s/files/a.png?width=360&format=pjpg", original.absoluteString]
        )
    }

    func testWebPSourcesFallBackToOriginal() throws {
        let original = try url("https://cdn.shopify.com/s/files/a.webp")
        XCTAssertEqual(
            ShopifyImage.sources(for: original, width: ShopifyImage.optionImageWidth).map(\.absoluteString),
            ["https://cdn.shopify.com/s/files/a.webp?width=120", original.absoluteString]
        )
        XCTAssertEqual(
            ShopifyImage.sources(for: original, width: ShopifyImage.productImageWidth).map(\.absoluteString),
            ["https://cdn.shopify.com/s/files/a.webp?width=360", original.absoluteString]
        )
    }

    func testSourcesIsTheOriginalAloneWhenUnchanged() throws {
        let original = try url("https://cdn.shopify.com/s/files/a.jpg")
        XCTAssertEqual(ShopifyImage.sources(for: original, width: 120), [original])
    }

    func testOptionImageSourcesUseOptionWidth() {
        let raw = " https://cdn.shopify.com/s/files/a.png?v=2 "
        XCTAssertEqual(
            SuggestionOption.imageSources(from: raw).map(\.absoluteString),
            [
                "https://cdn.shopify.com/s/files/a.png?v=2&width=120&format=pjpg",
                "https://cdn.shopify.com/s/files/a.png?v=2"
            ]
        )
        XCTAssertEqual(
            SuggestionOption.imageSource(from: raw)?.absoluteString,
            "https://cdn.shopify.com/s/files/a.png?v=2&width=120&format=pjpg"
        )
        XCTAssertEqual(SuggestionOption.imageSources(from: "javascript:alert(1)"), [])
        XCTAssertEqual(SuggestionOption.imageSources(from: nil), [])
        XCTAssertEqual(SuggestionOption.imageSources(from: "   "), [])
    }
}
