import XCTest
@testable import AIAutocompleteCore

/// Coverage for ``AutocompleteResult``. The type is delivered to consumers
/// via `Configuration.onSubmit` and is never serialized, so the tests focus
/// on init / equality semantics rather than Codable.
final class AutocompleteResultTests: XCTestCase {

    func testInitStoresAllFields() {
        let params = [
            CompletedParam(placeholder: "{{TASK_1}}", parameter: "task", text: "Email")
        ]
        let result = AutocompleteResult(
            query: "Send Email",
            rawQuery: "Send {{TASK_1}}",
            completedParams: params
        )

        XCTAssertEqual(result.query, "Send Email")
        XCTAssertEqual(result.rawQuery, "Send {{TASK_1}}")
        XCTAssertEqual(result.completedParams.count, 1)
        XCTAssertEqual(result.completedParams.first?.text, "Email")
    }

    /// The response-derived fields are defaulted so a result built before any
    /// response has landed — the mount fetch's own payload — is well-defined.
    func testResponseDerivedFieldsDefaultToEmpty() {
        let result = AutocompleteResult(query: "", rawQuery: "", completedParams: [])

        XCTAssertTrue(result.identifiedParams.isEmpty)
        XCTAssertFalse(result.isReady)
    }

    func testInitStoresIdentifiedParamsAndIsReady() {
        let result = AutocompleteResult(
            query: "Send email to Bob",
            rawQuery: "Send email to Bob",
            completedParams: [],
            identifiedParams: [IdentifiedParam(parameter: "contact", text: "Bob")],
            isReady: true
        )

        XCTAssertEqual(result.identifiedParams.map(\.text), ["Bob"])
        XCTAssertEqual(result.identifiedParams.map(\.parameter), ["contact"])
        XCTAssertTrue(result.isReady)
    }

    func testEqualityFailsOnDifferingIsReady() {
        let base = AutocompleteResult(query: "Send", rawQuery: "Send", completedParams: [])
        let ready = AutocompleteResult(
            query: "Send",
            rawQuery: "Send",
            completedParams: [],
            isReady: true
        )

        XCTAssertNotEqual(base, ready)
    }

    func testEqualityMatchesAllFields() {
        let lhs = AutocompleteResult(
            query: "Send Email",
            rawQuery: "Send {{TASK_1}}",
            completedParams: [
                CompletedParam(placeholder: "{{TASK_1}}", parameter: "task", text: "Email")
            ]
        )
        let rhs = AutocompleteResult(
            query: "Send Email",
            rawQuery: "Send {{TASK_1}}",
            completedParams: [
                CompletedParam(placeholder: "{{TASK_1}}", parameter: "task", text: "Email")
            ]
        )

        XCTAssertEqual(lhs, rhs)
    }

    func testEqualityFailsOnDifferingQuery() {
        let base = AutocompleteResult(
            query: "Send Email",
            rawQuery: "Send {{TASK_1}}",
            completedParams: []
        )
        let differingQuery = AutocompleteResult(
            query: "Send Automation",
            rawQuery: "Send {{TASK_1}}",
            completedParams: []
        )

        XCTAssertNotEqual(base, differingQuery)
    }
}
