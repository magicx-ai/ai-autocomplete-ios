import XCTest
@testable import AIAutocompleteCore

/// Decode coverage for ``AutocompleteResponse``. Decodable-only — the SDK
/// never encodes responses, so the decode path is the only one exercised.
final class AutocompleteResponseTests: XCTestCase {

    func testAutocompleteResponseDecodesFullPayload() throws {
        let json = #"""
        {
            "data": {
                "raw_query": "Send a {{TASK_1}}",
                "input": [
                    {"parameter": "free_text", "text": "Send a ", "state": "completed"},
                    {"parameter": "{{TASK_1}}", "text": "task", "state": "in_progress"}
                ],
                "suggestions": [
                    {
                        "parameter": "task",
                        "text": "[task]",
                        "required": true,
                        "options": [
                            {"parameter": "task", "text": "Email", "is_tappable": true},
                            {"parameter": "task", "text": "Automation", "is_tappable": true}
                        ]
                    }
                ],
                "is_ready": true
            },
            "meta": {
                "request_id": "r1",
                "request_at": "2026-05-27T10:00:00Z", "schema_version": "1.0"
            }
        }
        """#
        let value = try decoder.decode(AutocompleteResponse.self, from: Data(json.utf8))

        XCTAssertEqual(value.data.rawQuery, "Send a {{TASK_1}}")
        XCTAssertEqual(value.data.input.count, 2)
        XCTAssertEqual(value.data.input[1].state, .inProgress)
        XCTAssertEqual(value.data.suggestions.count, 1)
        XCTAssertEqual(value.data.suggestions[0].options?.count, 2)
        XCTAssertEqual(value.data.isReady, true)
        XCTAssertEqual(value.meta.requestId, "r1")
    }

    func testAutocompleteResponseHandlesMissingIsReady() throws {
        // Older server versions omit `is_ready` entirely — must decode as nil
        // without throwing.
        let json = #"""
        {
            "data": {
                "raw_query": "",
                "input": [],
                "suggestions": []
            },
            "meta": {"request_id": "r1", "request_at": "2026-05-27T10:00:00Z", "schema_version": "1.0"}
        }
        """#
        let value = try decoder.decode(AutocompleteResponse.self, from: Data(json.utf8))

        XCTAssertNil(value.data.isReady)
        XCTAssertNil(value.meta.phraseExactMatch)
    }

    func testAutocompleteResponseDecodesPhraseExactMatch() throws {
        let json = #"""
        {
            "data": {"raw_query": "", "input": [], "suggestions": []},
            "meta": {
                "request_id": "r1", "request_at": "2026-10-19T10:00:00Z",
                "schema_version": "1.0", "phrase_exact_match": true
            }
        }
        """#
        let value = try decoder.decode(AutocompleteResponse.self, from: Data(json.utf8))

        XCTAssertEqual(value.meta.phraseExactMatch, true)
    }

    // MARK: - Helpers

    private lazy var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}
