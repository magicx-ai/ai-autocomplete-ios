import XCTest
@testable import AIAutocompleteCore

final class SuggestionTypeTests: XCTestCase {
    func testDescriptorDecodesOptionalFormattingAndFutureKinds() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let cases = [
            (#"{"kind":"date"}"#, SuggestionType(kind: "date")),
            (#"{"kind":"date_range","date_format":"DD/MM/YYYY","separator":" to "}"#,
             SuggestionType(kind: "date_range", dateFormat: "DD/MM/YYYY", separator: " to ")),
            (#"{"kind":"numeric","unit":"kg","future_field":true}"#,
             SuggestionType(kind: "numeric", unit: "kg"))
        ]
        for (json, expected) in cases {
            let type = try decoder.decode(SuggestionType.self, from: Data(json.utf8))
            XCTAssertEqual(type, expected)
        }
    }
}
