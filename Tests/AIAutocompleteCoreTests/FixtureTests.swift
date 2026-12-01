import XCTest
@testable import AIAutocompleteCore

/// Smoke tests for the JSON fixtures bundle and decoder pipeline. These
/// prove `Bundle.module` is wired up and that the captured fixtures match
/// the current wire schema — so `DefaultAutocompleteClient` can rely on
/// them without surprise.
final class FixtureTests: XCTestCase {

    func testInitialResponseDecodes() throws {
        let response = try Fixture.decode(AutocompleteResponse.self, from: "initial-response")

        XCTAssertEqual(response.data.rawQuery, "")
        XCTAssertTrue(response.data.input.isEmpty)
        XCTAssertEqual(response.data.suggestions.count, 2)
        XCTAssertEqual(response.data.suggestions[1].parameter, "task")
        XCTAssertEqual(response.data.suggestions[1].options?.count, 3)
        XCTAssertEqual(response.data.isReady, true)
        XCTAssertEqual(response.meta.requestId, "fixture-initial")
    }

    func testFilledResponseDecodes() throws {
        let response = try Fixture.decode(AutocompleteResponse.self, from: "filled-response")

        XCTAssertEqual(response.data.rawQuery, "Send a {{TASK_1}}")
        XCTAssertEqual(response.data.input.count, 2)
        XCTAssertEqual(response.data.input[1].state, .inProgress)

        let options = try XCTUnwrap(response.data.suggestions.first?.options)
        XCTAssertEqual(options.count, 4)

        // Mixed tappable / non-tappable options round-trip the boolean.
        XCTAssertTrue(options[0].isTappable)
        XCTAssertFalse(options[2].isTappable)

        // metadata decodes into JSONValue with subscript access.
        XCTAssertEqual(options[0].metadata?.category?.stringValue, "messaging")
        XCTAssertEqual(options[3].tag, "PDF")
        XCTAssertEqual(options[3].icon, "doc.text")
    }

}
