import XCTest
@testable import AIAutocompleteCore

/// Codable coverage for ``InputItem``. The `in_progress` enum raw value is
/// the critical case — `.convertFromSnakeCase` only transforms CodingKeys,
/// not enum raw values, so the wire spelling must be set explicitly on the
/// enum case.
final class InputItemTests: XCTestCase {

    func testInputItemDecodesCompletedState() throws {
        let json = #"{"parameter": "task", "text": "Send email", "state": "completed"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.state, .completed)
    }

    func testInputItemDecodesInProgressState() throws {
        // Critical: the wire value is `in_progress` with an underscore. The
        // enum raw value spells this out because `.convertFromSnakeCase` only
        // converts CodingKeys, not enum raw values.
        let json = #"{"parameter": "task", "text": "Send", "state": "in_progress"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.state, .inProgress)
    }

    func testInputItemDecodesNeedConfirmationState() throws {
        let json = #"{"parameter": "city", "text": "San", "state": "need_confirmation", "source": "identified"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.state, .needConfirmation)
    }

    func testInputItemDecodesCarriedDates() throws {
        let json = """
        {"parameter": "dates", "text": "this Saturday to Monday", "state": "completed",
         "source": "identified", "iso_date": "2026-11-21", "iso_date_end": "2026-11-23"}
        """
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.isoDate, "2026-11-21")
        XCTAssertEqual(value.isoDateEnd, "2026-11-23")
        let identified = IdentifiedParamState(identified: value)
        XCTAssertEqual(identified.isoDate, "2026-11-21")
        XCTAssertEqual(identified.isoDateEnd, "2026-11-23")
    }

    func testInputItemWithoutCarriedDatesDecodesThemAsNil() throws {
        let json = #"{"parameter": "task", "text": "Send", "state": "completed"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertNil(value.isoDate)
        XCTAssertNil(value.isoDateEnd)
    }

    func testInputItemEncodesInProgressAsSnakeCase() throws {
        let item = InputItem(parameter: "task", text: "Send", state: .inProgress)
        let data = try encoder.encode(item)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(dict["state"] as? String, "in_progress")
    }

    // MARK: - source

    func testInputItemDecodesIdentifiedSource() throws {
        let json = #"{"parameter": "contact", "text": "Bob", "state": "completed", "source": "identified"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.source, .identified)
    }

    func testInputItemDecodesSelectedSource() throws {
        let json = #"{"parameter": "task", "text": "Send", "state": "completed", "source": "selected"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertEqual(value.source, .selected)
    }

    func testInputItemDecodesMissingSourceAsNil() throws {
        // Older servers omit the key entirely — treat as "not identified".
        let json = #"{"parameter": "task", "text": "Send", "state": "completed"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertNil(value.source)
    }

    func testInputItemDecodesUnknownSourceAsNilInsteadOfThrowing() throws {
        // A server that grows a new provenance value must not fail the whole
        // response — React's `item.source === "identified"` simply doesn't
        // match an unknown string.
        let json = #"{"parameter": "task", "text": "Send", "state": "completed", "source": "inferred_v2"}"#
        let value = try decoder.decode(InputItem.self, from: Data(json.utf8))

        XCTAssertNil(value.source)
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
