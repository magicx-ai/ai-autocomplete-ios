import XCTest
@testable import AIAutocompleteCore

/// Codable coverage for the co-located `Suggestion` + `SuggestionOption` pair.
/// `is_tappable` snake_case bridging and the absent-`options` → `nil` mapping
/// are the main areas of risk.
final class SuggestionTests: XCTestCase {

    func testSuggestionDecodesSchemaOneDateDescriptor() throws {
        let json = #"""
        {
          "parameter": "arrival", "text": "Arrival", "required": true,
          "type": {"kind": "date", "date_format": "DD/MM/YYYY"},
          "options": [{"parameter": "arrival", "text": "Today", "is_tappable": true}],
          "future_optional_field": true
        }
        """#
        let suggestion = try decoder.decode(Suggestion.self, from: Data(json.utf8))
        XCTAssertEqual(suggestion.parameter, "arrival")
        XCTAssertEqual(suggestion.type?.dateFormat, "DD/MM/YYYY")
        XCTAssertEqual(suggestion.options?.first?.parameter, "arrival")
        XCTAssertEqual(suggestion.text, "Arrival")
        XCTAssertEqual(suggestion.options?.first?.text, "Today")
    }

    // MARK: - Suggestion

    func testSuggestionDecodesNestedOptions() throws {
        let json = #"""
        {
            "parameter": "task",
            "text": "[task]",
            "required": true,
            "options": [
                {"parameter": "task", "text": "Email", "is_tappable": true},
                {"parameter": "task", "text": "Section header", "is_tappable": false}
            ]
        }
        """#
        let value = try decoder.decode(Suggestion.self, from: Data(json.utf8))

        XCTAssertEqual(value.parameter, "task")
        XCTAssertEqual(value.text, "[task]")
        XCTAssertTrue(value.required)
        XCTAssertEqual(value.options?.count, 2)
        XCTAssertEqual(value.options?[0].isTappable, true)
        XCTAssertEqual(value.options?[1].isTappable, false)
    }

    func testSuggestionHandlesMissingOptions() throws {
        let json = #"{"parameter": "info", "text": "Note", "required": false}"#
        let value = try decoder.decode(Suggestion.self, from: Data(json.utf8))

        XCTAssertNil(value.options)
    }

    // MARK: - SuggestionOption

    func testSuggestionOptionDecodesSnakeCaseIsTappable() throws {
        let json = #"""
        {
            "parameter": "task",
            "text": "Send onboarding email",
            "icon": "envelope",
            "tag": "Email",
            "is_tappable": true,
            "metadata": {"priority": 3}
        }
        """#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertEqual(value.text, "Send onboarding email")
        XCTAssertEqual(value.icon, "envelope")
        XCTAssertEqual(value.tag, "Email")
        XCTAssertTrue(value.isTappable)
        XCTAssertEqual(value.metadata?["priority"]?.intValue, 3)
    }

    func testSuggestionOptionDecodesServerIconMarkup() throws {
        // `icon` is the icon's *name* once `icon_svg` rides along (the server's
        // own icon set maps one to the other); both are carried.
        let json = #"""
        {
            "parameter": "brand",
            "text": "Apple",
            "icon": "apple",
            "icon_svg": "<svg viewBox=\"0 0 4 4\"><path d=\"M0 0h4v4H0z\"/></svg>",
            "is_tappable": true
        }
        """#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertEqual(value.icon, "apple")
        XCTAssertEqual(value.iconSvg, #"<svg viewBox="0 0 4 4"><path d="M0 0h4v4H0z"/></svg>"#)
    }

    func testSuggestionOptionWithoutIconMarkupDecodesNilIconSvg() throws {
        let json = #"{"parameter": "task", "text": "Email", "icon": "envelope", "is_tappable": true}"#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertEqual(value.icon, "envelope")
        XCTAssertNil(value.iconSvg)
    }

    func testSuggestionOptionEncodesSnakeCaseIconSvg() throws {
        let option = SuggestionOption(text: "Apple", icon: "apple", iconSvg: "<svg/>", isTappable: true)

        let data = try encoder.encode(option)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(dict["icon_svg"] as? String, "<svg/>")
    }

    func testSuggestionOptionEncodesSnakeCaseIsTappable() throws {
        let option = SuggestionOption(
            text: "Send",
            isTappable: false
        )

        let data = try encoder.encode(option)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(dict["is_tappable"] as? Bool, false)
        XCTAssertEqual(dict["text"] as? String, "Send")
        XCTAssertNil(dict["icon"])
        XCTAssertNil(dict["tag"])
        XCTAssertNil(dict["metadata"])
    }

    func testSuggestionOptionMetadataNilWhenAbsent() throws {
        let json = #"{"parameter": "task", "text": "Send", "is_tappable": true}"#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertNil(value.metadata)
    }

    // MARK: - Option details (image_url / item_count)

    func testSuggestionOptionDecodesImageURLAndItemCount() throws {
        let json = #"""
        {
            "parameter": "category",
            "text": "Shoes",
            "is_tappable": true,
            "image_url": "https://cdn.example/air_max_90.jpg",
            "item_count": 12
        }
        """#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertEqual(value.imageURL, "https://cdn.example/air_max_90.jpg")
        XCTAssertEqual(value.itemCount, 12)
    }

    func testSuggestionOptionImageURLAndItemCountNilWhenAbsent() throws {
        let json = #"{"parameter": "category", "text": "Shoes", "is_tappable": true}"#
        let value = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))

        XCTAssertNil(value.imageURL)
        XCTAssertNil(value.itemCount)
        XCTAssertNil(value.imageSource)
        XCTAssertNil(value.itemCountLabel)
        XCTAssertFalse(value.hasImage)
    }

    func testSuggestionOptionEncodesImageURLAsSnakeCase() throws {
        let option = SuggestionOption(
            text: "Shoes",
            imageURL: "https://cdn.example/a.png",
            itemCount: 3,
            isTappable: true
        )

        let data = try encoder.encode(option)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(dict["image_url"] as? String, "https://cdn.example/a.png")
        XCTAssertEqual(dict["item_count"] as? Int, 3)
    }

    func testImageSourceAcceptsHTTPAndHTTPSOnly() {
        XCTAssertEqual(
            SuggestionOption.imageSource(from: "https://cdn.example/air_max_90.jpg")?.absoluteString,
            "https://cdn.example/air_max_90.jpg")
        XCTAssertEqual(
            SuggestionOption.imageSource(from: "  http://cdn.example/a.png  ")?.absoluteString,
            "http://cdn.example/a.png")
        // A served URL can never script, inline or reach off the network stack.
        XCTAssertNil(SuggestionOption.imageSource(from: "javascript:alert(1)"))
        XCTAssertNil(SuggestionOption.imageSource(from: "data:image/png;base64,AAAA"))
        XCTAssertNil(SuggestionOption.imageSource(from: "file:///etc/passwd"))
        XCTAssertNil(SuggestionOption.imageSource(from: "ftp://cdn.example/a.png"))
        // No page to resolve a relative path against on iOS.
        XCTAssertNil(SuggestionOption.imageSource(from: "/images/a.webp"))
        XCTAssertNil(SuggestionOption.imageSource(from: ""))
        XCTAssertNil(SuggestionOption.imageSource(from: "   "))
        XCTAssertNil(SuggestionOption.imageSource(from: nil))
    }

    func testHasImageTracksWhatWouldLoad() {
        XCTAssertTrue(SuggestionOption(text: "a", imageURL: "https://x.example/a.png", isTappable: true).hasImage)
        XCTAssertFalse(SuggestionOption(text: "a", isTappable: true).hasImage)
        XCTAssertFalse(SuggestionOption(text: "a", imageURL: "javascript:1", isTappable: true).hasImage)
    }

    func testItemCountLabelPluralisesAndGroups() {
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 1), "1 item")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 0), "0 items")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 12), "12 items")
        // Grouped the way the running locale groups numbers.
        let grouped = Int(1200).formatted(.number)
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 1200), "\(grouped) items")
    }

    func testItemCountLabelIsNilForAbsentOrNegativeCount() {
        XCTAssertNil(SuggestionOption.itemCountLabel(for: nil))
        XCTAssertNil(SuggestionOption.itemCountLabel(for: -1))
        XCTAssertEqual(SuggestionOption(text: "a", itemCount: 7, isTappable: true).itemCountLabel, "7 items")
    }

    // MARK: - The count's unit word

    func testFormattedItemCountIsTheNumberWithoutAUnit() {
        // What the built-in rows print: the unit word is the view's to append.
        XCTAssertEqual(SuggestionOption.formatItemCount(1), "1")
        XCTAssertEqual(SuggestionOption.formatItemCount(0), "0")
        XCTAssertEqual(SuggestionOption.formatItemCount(1200), Int(1200).formatted(.number))
        XCTAssertEqual(SuggestionOption(text: "a", itemCount: 7, isTappable: true).formattedItemCount, "7")
    }

    func testFormattedItemCountIsNilForAbsentOrNegativeCount() {
        XCTAssertNil(SuggestionOption.formatItemCount(nil))
        XCTAssertNil(SuggestionOption.formatItemCount(-1))
        XCTAssertNil(SuggestionOption(text: "a", isTappable: true).formattedItemCount)
    }

    func testItemCountLabelTakesAUnitOfItsOwn() {
        let sneakers = SuggestionOption.ItemCountUnit(one: "sneaker", other: "sneakers")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 1, unit: sneakers), "1 sneaker")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 12, unit: sneakers), "12 sneakers")

        // One word given for every count — what the web gets when only the
        // plural token is set, so a count of 1 reads it too.
        let uninflected = SuggestionOption.ItemCountUnit("towels")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 1, unit: uninflected), "1 towels")
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 4, unit: uninflected), "4 towels")

        let option = SuggestionOption(text: "a", itemCount: 3, isTappable: true)
        XCTAssertEqual(option.itemCountLabel(unit: sneakers), "3 sneakers")
    }

    func testNumberOnlyUnitLeavesTheBareNumber() {
        XCTAssertEqual(SuggestionOption.itemCountLabel(for: 1200, unit: .numberOnly), Int(1200).formatted(.number))
        XCTAssertEqual(
            SuggestionOption(text: "a", itemCount: 1, isTappable: true).itemCountLabel(unit: .numberOnly), "1")
        // Still nothing to print when there is no count.
        XCTAssertNil(SuggestionOption.itemCountLabel(for: nil, unit: .numberOnly))
    }

    func testTheStockUnitIsWhatTheUnitlessLabelUses() {
        XCTAssertEqual(SuggestionOption.ItemCountUnit.default.word(for: 1), "item")
        XCTAssertEqual(SuggestionOption.ItemCountUnit.default.word(for: 0), "items")
        XCTAssertEqual(
            SuggestionOption(text: "a", itemCount: 5, isTappable: true).itemCountLabel,
            SuggestionOption(text: "a", itemCount: 5, isTappable: true).itemCountLabel(unit: .default))
    }

    // MARK: - Helpers

    private lazy var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private lazy var encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
}

extension SuggestionTests {
    func testServerOptionsRequireTheirOwnParameter() {
        for parameter in ["", #", "parameter": null"#, #", "parameter": """#] {
            let json = "{\"text\":\"Green\",\"is_tappable\":true\(parameter)}"
            XCTAssertThrowsError(try decoder.decode(SuggestionOption.self, from: Data(json.utf8)))
        }
    }

    func testOptionDecodesCatalogValueAndParameter() throws {
        let json = #"{"parameter":"category","text":"Shoes","value":"Women > Shoes","is_tappable":true}"#
        let option = try decoder.decode(SuggestionOption.self, from: Data(json.utf8))
        XCTAssertEqual(option.parameter, "category")
        XCTAssertEqual(option.value, "Women > Shoes")
    }
}

extension SuggestionTests {
    func testLegacyParameterNamesAreRejected() {
        let json = #"{"type":"color","text":"Color","required":true,"options":[]}"#
        XCTAssertThrowsError(try decoder.decode(Suggestion.self, from: Data(json.utf8)))
    }

    func testEmptyCatalogValueUsesDisplayText() {
        let option = SuggestionOption(text: "Shoes", parameter: "category", value: "", isTappable: true)
        XCTAssertNil(option.value)
    }
}

extension SuggestionTests {
    func testTraditionalAutocompleteIsReadFromTheTypeKind() throws {
        let json = #"""
        {"parameter": "", "text": "", "required": false, "type": {"kind": "traditional_autocomplete"},
         "options": [{"parameter": "color", "text": "Green", "is_tappable": true}]}
        """#
        let suggestion = try decoder.decode(Suggestion.self, from: Data(json.utf8))
        XCTAssertTrue(suggestion.isTraditionalAutocomplete)

        let plain = Suggestion(parameter: "color", text: "Color", required: true, options: nil)
        XCTAssertFalse(plain.isTraditionalAutocomplete)
        let dated = Suggestion(
            parameter: "arrival", text: "Arrival", required: true, options: nil, type: SuggestionType(kind: "date"))
        XCTAssertFalse(dated.isTraditionalAutocomplete)
    }
}
