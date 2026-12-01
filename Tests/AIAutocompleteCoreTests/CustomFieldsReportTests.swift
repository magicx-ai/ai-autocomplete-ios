import XCTest
@testable import AIAutocompleteCore

/// Decode coverage for ``CustomFieldsReport`` and its payload types, plus the
/// link derivation on ``MatchedItem``. Decodable-only — the SDK never encodes
/// a response, so the decode path is the only one exercised. The controller
/// state the report lands in is covered in
/// `AIAutocompleteControllerCustomFieldsTests`.
final class CustomFieldsReportTests: XCTestCase {

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func decodeBody(_ json: String) throws -> AutocompleteResponse.Body {
        try decoder.decode(AutocompleteResponse.self, from: Data(json.utf8)).data
    }

    private func envelope(customFields: String) -> String {
        """
        {
            "data": {
                "raw_query": "black shirt under 100",
                "input": [],
                "suggestions": [],
                "is_ready": false,
                "custom_fields": \(customFields)
            },
            "meta": {"request_id": "r1", "request_at": "2026-09-14T10:00:00Z", "schema_version": "1.0"}
        }
        """
    }

    // MARK: - Decoding

    func testDecodesFullReport() throws {
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [{"parameter": "color", "value": "black", "op": "eq"}],
            "dropped_filters": [{"parameter": "price", "value": "cheap", "op": "lt"}],
            "items": {
                "total": 87,
                "matched": [
                    {
                        "source_id": "s1",
                        "origin_id": "gid://shopify/Product/1",
                        "title": "Black Tee",
                        "price": "131.00",
                        "vendor": "Acme",
                        "handle": "black-tee",
                        "image_url": "https://cdn.example.com/1.jpg"
                    },
                    {"source_id": "s2", "title": "Charcoal Tee"}
                ]
            }
        }
        """#))

        let report = try XCTUnwrap(body.customFields)
        XCTAssertEqual(report.appliedFilters, [ExpressedFilter(parameter: "color", value: "black", op: .eq)])
        XCTAssertEqual(report.droppedFilters.first?.parameter, "price")
        XCTAssertEqual(report.droppedFilters.first?.op, .lt)
        XCTAssertEqual(report.items.total, 87)
        XCTAssertEqual(report.items.matched.count, 2)

        let first = report.items.matched[0]
        XCTAssertEqual(first.sourceId, "s1")
        XCTAssertEqual(first.originId, "gid://shopify/Product/1")
        XCTAssertEqual(first.title, "Black Tee")
        XCTAssertEqual(first.price, "131.00")
        XCTAssertEqual(first.vendor, "Acme")
        XCTAssertEqual(first.imageUrl, "https://cdn.example.com/1.jpg")

        // Only source_id and title are guaranteed — everything else reflows.
        let second = report.items.matched[1]
        XCTAssertNil(second.price)
        XCTAssertNil(second.vendor)
        XCTAssertNil(second.handle)
        XCTAssertNil(second.imageUrl)
        XCTAssertNil(second.itemUrl)
    }

    func testAbsentBlockDecodesToNil() throws {
        // A response that read no catalog omits the block entirely. Absence is
        // "no news", so it must decode to nil rather than throwing.
        let json = #"""
        {
            "data": {"raw_query": "", "input": [], "suggestions": []},
            "meta": {"request_id": "r1", "request_at": "2026-09-14T10:00:00Z", "schema_version": "1.0"}
        }
        """#
        XCTAssertNil(try decodeBody(json).customFields)
    }

    func testPartialReportFillsEmptyLists() throws {
        // A server shipping only part of the block must still deliver its
        // suggestions — same null-to-empty treatment `input`/`suggestions` get.
        let body = try decodeBody(envelope(customFields: #"{"applied_filters": []}"#))

        let report = try XCTUnwrap(body.customFields)
        XCTAssertTrue(report.appliedFilters.isEmpty)
        XCTAssertTrue(report.droppedFilters.isEmpty)
        XCTAssertEqual(report.items.total, 0)
        XCTAssertTrue(report.items.matched.isEmpty)
    }

    func testUnknownFilterOpDecodesToNilWithoutFailingTheResponse() throws {
        // A comparison this SDK version doesn't know must degrade to nil, the
        // way an unrecognized `InputItem.source` or `format_type` does.
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [{"parameter": "size", "value": "M", "op": "startswith"}],
            "dropped_filters": [],
            "items": {"total": 0, "matched": []}
        }
        """#))

        let report = try XCTUnwrap(body.customFields)
        XCTAssertEqual(report.appliedFilters.count, 1)
        XCTAssertEqual(report.appliedFilters[0].parameter, "size")
        XCTAssertEqual(report.appliedFilters[0].value, "M")
        XCTAssertNil(report.appliedFilters[0].op)
    }

    func testReadsThePreSchemaParamKey() throws {
        // The server's legacy wire still names the parameter `param`.
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [{"param": "brand", "value": "Nike", "op": "eq"}],
            "dropped_filters": [],
            "items": {"total": 0, "matched": []}
        }
        """#))

        XCTAssertEqual(try XCTUnwrap(body.customFields).appliedFilters, [
            ExpressedFilter(parameter: "brand", value: "Nike", op: .eq)
        ])
    }

    func testMatchedItemsCanBeEmptyWithNonZeroTotal() throws {
        // "87 items matched but here are none" is a real server answer: naming
        // arbitrary items would be worse than naming none.
        let body = try decodeBody(envelope(customFields: #"""
        {"applied_filters": [], "dropped_filters": [], "items": {"total": 87, "matched": []}}
        """#))

        let report = try XCTUnwrap(body.customFields)
        XCTAssertEqual(report.items.total, 87)
        XCTAssertTrue(report.items.matched.isEmpty)
    }

    // MARK: - Link derivation

    func testHandleLinkIsRelativeAndPercentEncoded() {
        let plain = MatchedItem(sourceId: "s1", title: "Black Tee", handle: "black-tee")
        XCTAssertEqual(plain.productLink, "/products/black-tee")

        let spaced = MatchedItem(sourceId: "s2", title: "Black Tee", handle: "black tee/xl")
        XCTAssertEqual(spaced.productLink, "/products/black%20tee%2Fxl")
    }

    func testVariantFieldsDecode() throws {
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [],
            "dropped_filters": [],
            "items": {
                "total": 2,
                "matched": [
                    {
                        "source_id": "s1",
                        "title": "Runner",
                        "price": "120.00",
                        "compare_at_price": "160.00",
                        "handle": "runner",
                        "variant_id": "4455",
                        "available": false
                    },
                    {"source_id": "s2", "title": "Walker"}
                ]
            }
        }
        """#))

        let matched = try XCTUnwrap(body.customFields).items.matched
        XCTAssertEqual(matched[0].compareAtPrice, "160.00")
        XCTAssertEqual(matched[0].variantId, "4455")
        XCTAssertEqual(matched[0].available, false)
        // Absent `available` is "the catalog doesn't say", not sold out.
        XCTAssertNil(matched[1].available)
        XCTAssertNil(matched[1].compareAtPrice)
        XCTAssertNil(matched[1].variantId)
    }

    func testHandleLinkOpensOnTheChosenVariant() {
        let item = MatchedItem(sourceId: "s1", title: "Runner", handle: "runner", variantId: "4455")
        XCTAssertEqual(item.productLink, "/products/runner?variant=4455")

        let odd = MatchedItem(sourceId: "s2", title: "Runner", handle: "runner", variantId: "a&b=c")
        XCTAssertEqual(odd.productLink, "/products/runner?variant=a%26b%3Dc")

        let empty = MatchedItem(sourceId: "s3", title: "Runner", handle: "runner", variantId: "")
        XCTAssertEqual(empty.productLink, "/products/runner")

        // The merchant's own page outranks the handle path, variant and all.
        let named = MatchedItem(
            sourceId: "s4", title: "Runner", handle: "runner", itemUrl: "/shoes/runner", variantId: "4455"
        )
        XCTAssertEqual(named.productLink, "/shoes/runner")
    }

    func testProductLinkIsNilWithoutAHandleOrItemURL() {
        // The JS SDK renders a link-less item as a card with no link at all.
        XCTAssertNil(MatchedItem(sourceId: "s1", title: "Black Tee").productLink)
        XCTAssertNil(MatchedItem(sourceId: "s2", title: "Black Tee", handle: "").productLink)
    }

    func testItemURLDecodesAndOutranksTheHandlePath() throws {
        // An uploaded catalog names the item's own page; a platform item has
        // only a slug. When both are present the item's own page wins.
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [],
            "dropped_filters": [],
            "items": {
                "total": 2,
                "matched": [
                    {
                        "source_id": "s1",
                        "title": "Pizza",
                        "handle": "pizza",
                        "item_url": "https://www.example.com/menu/pizza"
                    },
                    {"source_id": "s2", "title": "Pizza", "item_url": "/menu/pizza"}
                ]
            }
        }
        """#))

        let matched = try XCTUnwrap(body.customFields).items.matched
        XCTAssertEqual(matched[0].itemUrl, "https://www.example.com/menu/pizza")
        XCTAssertEqual(matched[0].productLink, "https://www.example.com/menu/pizza")
        // Storefront-relative is kept verbatim, for the app to resolve against
        // whatever base it uses for the same catalog.
        XCTAssertEqual(matched[1].productLink, "/menu/pizza")
    }

    func testItemURLThatIsNotAWebAddressFallsBackToTheHandle() {
        // The value is merchant-authored and is handed on as a link target, so
        // anything that is not http(s) or root-relative never reaches a card.
        // The last three read as a single leading slash but parse
        // protocol-relative in a browser: a backslash is a slash in an http
        // URL, and tabs/newlines are stripped before parsing.
        let rejected = [
            "javascript:alert(1)",
            "//evil.example/x",
            "ftp://x",
            "menu/pizza",
            "",
            "/\\evil.example/x",
            "/\t/evil.example/x",
            "/\r\n/evil.example/x"
        ]

        for bad in rejected {
            let withHandle = MatchedItem(sourceId: "s1", title: "T", handle: "t", itemUrl: bad)
            XCTAssertEqual(withHandle.productLink, "/products/t", "should have been rejected: \(bad)")

            let withoutHandle = MatchedItem(sourceId: "s2", title: "T", itemUrl: bad)
            XCTAssertNil(withoutHandle.productLink, "should have been rejected: \(bad)")
        }
    }

    // MARK: - Price display

    /// Foundation, like `Intl`, may put a no-break space between number and symbol.
    private func spaced(_ text: String?) -> String? {
        text?.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    func testCurrencyDecodes() throws {
        let body = try decodeBody(envelope(customFields: #"""
        {
            "applied_filters": [],
            "dropped_filters": [],
            "items": {
                "total": 1,
                "matched": [{"source_id": "s1", "title": "Chaqueta", "price": "60.00", "currency": "USD"}]
            }
        }
        """#))

        let item = try XCTUnwrap(body.customFields?.items.matched.first)
        XCTAssertEqual(item.currency, "USD")
        XCTAssertEqual(item.price, "60.00")
    }

    func testDisplayPriceFormatsForAnEnglishShopper() {
        let item = MatchedItem(sourceId: "x", title: "Jacket", price: "250.00", currency: "USD")
        XCTAssertEqual(item.displayPrice(language: "en-US"), "$250.00")
    }

    func testDisplayPriceFormatsForASpanishShopper() throws {
        let item = MatchedItem(sourceId: "x", title: "Chaqueta", price: "250.00", currency: "USD")
        let shown = try XCTUnwrap(spaced(item.displayPrice(language: "es")))
        // Decimal comma, with the currency marked — the exact symbol spelling
        // ("US$") is ICU data, so the number is the load-bearing part.
        XCTAssertTrue(shown.contains("250,00"), shown)
        XCTAssertNotEqual(shown, "250.00")
    }

    func testDisplayPriceKeepsTheRawPriceWhenThereIsNothingSafeToFormat() {
        let noCurrency = MatchedItem(sourceId: "x", title: "Jacket", price: "250.00")
        XCTAssertEqual(noCurrency.displayPrice(language: "es"), "250.00")

        let notANumber = MatchedItem(sourceId: "x", title: "Jacket", price: "from 250", currency: "USD")
        XCTAssertEqual(notANumber.displayPrice(language: "es"), "from 250")

        let badCurrency = MatchedItem(sourceId: "x", title: "Jacket", price: "250.00", currency: "U$")
        XCTAssertEqual(badCurrency.displayPrice(language: "es"), "250.00")

        // No language: the app formats prices itself, as the JS results page does.
        let noLanguage = MatchedItem(sourceId: "x", title: "Jacket", price: "250.00", currency: "USD")
        XCTAssertEqual(noLanguage.displayPrice(language: nil), "250.00")
    }

    func testDisplayCompareAtPriceFormatsAMarkdownLikeThePrice() {
        let item = MatchedItem(
            sourceId: "x", title: "Jacket", price: "120.00", currency: "USD", compareAtPrice: "160.00"
        )
        XCTAssertEqual(item.displayCompareAtPrice(language: "en-US"), "$160.00")
        XCTAssertEqual(item.displayCompareAtPrice(language: nil), "160.00")
    }

    func testDisplayCompareAtPriceIsNilUnlessTheItemIsMarkedDown() {
        let cases: [(price: String?, was: String?)] = [
            ("120.00", nil),
            (nil, "160.00"),
            ("160.00", "160.00"),
            ("160.00", "120.00"),
            ("120.00", "was 160"),
            ("from 120", "160.00")
        ]
        for (price, was) in cases {
            let item = MatchedItem(sourceId: "x", title: "J", price: price, currency: "USD", compareAtPrice: was)
            XCTAssertNil(item.displayCompareAtPrice(language: "en-US"), "\(price ?? "nil") / \(was ?? "nil")")
        }
    }

    func testDisplayPriceIsNilWithoutAPrice() {
        XCTAssertNil(MatchedItem(sourceId: "x", title: "Jacket", currency: "USD").displayPrice(language: "en-US"))
    }
}
