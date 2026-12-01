import XCTest
@testable import AIAutocompleteCore

final class JSONValueTests: XCTestCase {

    // MARK: - Decoding individual cases

    func testDecodeString() throws {
        let value = try decode(#""hello""#)
        XCTAssertEqual(value, .string("hello"))
    }

    func testDecodeInt() throws {
        let value = try decode("42")
        XCTAssertEqual(value, .int(42))
    }

    func testDecodeDouble() throws {
        let value = try decode("3.14")
        XCTAssertEqual(value, .double(3.14))
    }

    func testDecodeBool() throws {
        XCTAssertEqual(try decode("true"), .bool(true))
        XCTAssertEqual(try decode("false"), .bool(false))
    }

    func testDecodeNull() throws {
        XCTAssertEqual(try decode("null"), .null)
    }

    func testDecodeArray() throws {
        let value = try decode(#"[1, "two", null, true]"#)
        XCTAssertEqual(value, .array([.int(1), .string("two"), .null, .bool(true)]))
    }

    func testDecodeObject() throws {
        let value = try decode(#"{"a": 1, "b": "two"}"#)
        XCTAssertEqual(value, .object(["a": .int(1), "b": .string("two")]))
    }

    func testDecodeNestedStructure() throws {
        let json = """
        {
            "id": 42,
            "tags": ["alpha", "beta"],
            "nested": {
                "active": true,
                "score": 0.85
            }
        }
        """
        let value = try decode(json)
        XCTAssertEqual(value["id"]?.intValue, 42)
        XCTAssertEqual(value["tags"]?[0]?.stringValue, "alpha")
        XCTAssertEqual(value["tags"]?[1]?.stringValue, "beta")
        XCTAssertEqual(value["nested"]?["active"]?.boolValue, true)
        XCTAssertEqual(value["nested"]?["score"]?.doubleValue, 0.85)
    }

    // MARK: - Round-trip

    func testRoundTripPreservesShape() throws {
        let original: JSONValue = .object([
            "string": .string("hello"),
            "int": .int(7),
            "double": .double(1.5),
            "bool": .bool(false),
            "null": .null,
            "array": .array([.int(1), .int(2), .int(3)])
        ])

        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: encoded)

        XCTAssertEqual(decoded, original)
    }

    // MARK: - Accessors

    func testSubscriptReturnsNilForWrongType() {
        let stringValue: JSONValue = .string("foo")
        XCTAssertNil(stringValue["any"])
        XCTAssertNil(stringValue[0])
    }

    func testSubscriptReturnsNilForMissingKey() {
        let object: JSONValue = .object(["a": .int(1)])
        XCTAssertNil(object["missing"])
    }

    func testSubscriptReturnsNilForOutOfBoundsIndex() {
        let array: JSONValue = .array([.int(1)])
        XCTAssertNil(array[5])
        XCTAssertNil(array[-1])
    }

    func testDoubleValueAccessorReadsIntsAsDouble() {
        XCTAssertEqual(JSONValue.int(5).doubleValue, 5.0)
        XCTAssertEqual(JSONValue.double(5.5).doubleValue, 5.5)
        XCTAssertNil(JSONValue.string("5").doubleValue)
    }

    func testIsNull() {
        XCTAssertTrue(JSONValue.null.isNull)
        XCTAssertFalse(JSONValue.string("null").isNull)
    }

    func testDynamicMemberLookupMatchesSubscript() {
        let object: JSONValue = .object([
            "priority": .int(3),
            "label": .string("urgent")
        ])

        XCTAssertEqual(object.priority?.intValue, 3)
        XCTAssertEqual(object.label?.stringValue, "urgent")
        XCTAssertNil(object.missing)

        XCTAssertEqual(object.priority, object["priority"])
        XCTAssertEqual(object.label, object["label"])
    }

    func testDynamicMemberLookupReturnsNilForNonObject() {
        XCTAssertNil(JSONValue.string("foo").anything)
        XCTAssertNil(JSONValue.int(42).anything)
        XCTAssertNil(JSONValue.null.anything)
    }

    // MARK: - Helpers

    // MARK: - compactUTF8ByteCount

    func testCompactUTF8ByteCountMatchesCompactEncoding() {
        let value: JSONValue = .object(["user": .object(["name": .string("Alex"), "tier": .string("gold")])])
        // {"user":{"name":"Alex","tier":"gold"}} — 38 bytes, no whitespace.
        XCTAssertEqual(value.compactUTF8ByteCount, 38)
    }

    func testCompactUTF8ByteCountCountsNonASCIIAsUTF8Bytes() {
        // {"name":"홍길동"} — 11 ASCII bytes + 3 Hangul syllables at 3 bytes each.
        let value: JSONValue = .object(["name": .string("홍길동")])
        XCTAssertEqual(value.compactUTF8ByteCount, 11 + 9)
        XCTAssertEqual(JSONValue.null.compactUTF8ByteCount, 4)
    }

    /// The count must match the request encoder byte for byte — including its
    /// `\/` escaping — or it stops predicting the server's cap.
    func testCompactUTF8ByteCountMatchesTheWireEncoderIncludingSlashEscaping() throws {
        let value: JSONValue = .object(["url": .string("https://example.com/app"), "date": .string("8/19/2026")])
        let wire = try DefaultAutocompleteClient.makeEncoder().encode(value)
        XCTAssertEqual(value.compactUTF8ByteCount, wire.count)
        // Three slashes in the URL, two in the date — each escaped to two bytes.
        let unescaped = "{\"date\":\"8/19/2026\",\"url\":\"https://example.com/app\"}".utf8.count
        XCTAssertEqual(value.compactUTF8ByteCount, unescaped + 5)
    }

    func testCompactUTF8ByteCountIsMaxForUnencodableDoubles() {
        XCTAssertEqual(JSONValue.double(.nan).compactUTF8ByteCount, Int.max)
        XCTAssertEqual(JSONValue.object(["x": .double(.infinity)]).compactUTF8ByteCount, Int.max)
    }

    private func decode(_ json: String) throws -> JSONValue {
        let data = Data(json.utf8)
        return try JSONDecoder().decode(JSONValue.self, from: data)
    }
}
