import XCTest
@testable import AIAutocompleteCore

/// Codable coverage for the wire-format ``CompletedParam`` plus identity /
/// init coverage for the client-side ``CompletedParamState``.
final class CompletedParamTests: XCTestCase {

    // MARK: - CompletedParam (wire)

    func testCompletedParamDecodesTextWhenPresent() throws {
        let json = #"""
        {
            "placeholder": "{{TASK_1}}",
            "parameter": "task",
            "text": "Send email"
        }
        """#
        let value = try decoder.decode(CompletedParam.self, from: Data(json.utf8))

        XCTAssertEqual(value.placeholder, "{{TASK_1}}")
        XCTAssertEqual(value.parameter, "task")
        XCTAssertEqual(value.text, "Send email")
    }

    func testCompletedParamHandlesMissingText() throws {
        // When `maskCompletedText` is enabled, the SDK omits `text` from the
        // wire payload — decoder must treat the absent field as `nil`.
        let json = #"""
        {"placeholder": "{{TASK_1}}", "parameter": "task"}
        """#
        let value = try decoder.decode(CompletedParam.self, from: Data(json.utf8))

        XCTAssertNil(value.text)
    }

    // MARK: - CompletedParamState (client)

    func testCompletedParamStateCarriesThePickedOptionsPicture() {
        let param = CompletedParamState(
            placeholder: "{{PRODUCT_1}}",
            parameter: "product",
            text: "Air Max 90",
            suggestionParameter: "product",
            suggestionPlaceholder: "[product]",
            options: [],
            imageURL: "https://cdn.example/air_max_90.jpg"
        )

        XCTAssertEqual(param.imageURL, "https://cdn.example/air_max_90.jpg")
        // Resolved for display exactly the way the option rows resolve theirs.
        XCTAssertEqual(
            SuggestionOption.imageSource(from: param.imageURL)?.absoluteString,
            "https://cdn.example/air_max_90.jpg")
    }

    func testCompletedParamStatePictureIsNilByDefault() {
        // A param minted from typed text or a calendar has no option picture,
        // and nothing about the wire payload changes because of this field.
        let param = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: []
        )

        XCTAssertNil(param.imageURL)
        XCTAssertNil(SuggestionOption.imageSource(from: param.imageURL))
    }

    func testCompletedParamStateDefaultsToFreshIdentity() {
        let lhs = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: []
        )
        let rhs = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: []
        )

        XCTAssertNotEqual(lhs.id, rhs.id, "Each init() call should mint a fresh UUID.")
        // Identity is the only differing field — equality must reflect that.
        XCTAssertNotEqual(lhs, rhs)
    }

    func testCompletedParamStatePreservesCachedSuggestionContext() {
        // Re-edit relies on these cached fields to restore the dropdown pill
        // without a re-fetch (see docs/tdb.md §7.6).
        let options = [
            SuggestionOption(text: "Email", isTappable: true),
            SuggestionOption(text: "Automation", isTappable: true)
        ]
        let state = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: options,
            metadata: .object(["priority": .int(2)])
        )

        XCTAssertEqual(state.suggestionParameter, "task")
        XCTAssertEqual(state.suggestionPlaceholder, "[task]")
        XCTAssertEqual(state.options.count, 2)
        XCTAssertEqual(state.metadata?["priority"]?.intValue, 2)
    }

    // MARK: - Helpers

    private lazy var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()
}
