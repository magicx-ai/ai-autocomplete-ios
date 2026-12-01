import XCTest
@testable import AIAutocompleteCore

/// Coverage for ``Segment`` — primarily equality semantics, since the type
/// is client-only and never crosses a Codable boundary.
final class SegmentTests: XCTestCase {

    func testTextSegmentEqualityMatchesPayload() {
        XCTAssertEqual(Segment.text("hello"), Segment.text("hello"))
        XCTAssertNotEqual(Segment.text("hello"), Segment.text("HELLO"))
    }

    func testCompletedSegmentEqualityRequiresMatchingParamIdentity() {
        let param = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: []
        )

        let lhs = Segment.completed(value: "Email", param: param)
        let rhs = Segment.completed(value: "Email", param: param)

        XCTAssertEqual(lhs, rhs)
    }

    func testCompletedSegmentInequalForDifferentParamIdentities() {
        // Two state values built from the same fields still hold distinct
        // UUIDs — distinct segments. Mirrors the React SDK where the param's
        // `id` carries identity through the segment list.
        let lhs = Segment.completed(
            value: "Email",
            param: CompletedParamState(
                placeholder: "{{TASK_1}}",
                parameter: "task",
                text: "Email",
                suggestionParameter: "task",
                suggestionPlaceholder: "[task]",
                options: []
            )
        )
        let rhs = Segment.completed(
            value: "Email",
            param: CompletedParamState(
                placeholder: "{{TASK_1}}",
                parameter: "task",
                text: "Email",
                suggestionParameter: "task",
                suggestionPlaceholder: "[task]",
                options: []
            )
        )

        XCTAssertNotEqual(lhs, rhs)
    }

    func testTextAndCompletedAreDistinctCases() {
        let param = CompletedParamState(
            placeholder: "{{TASK_1}}",
            parameter: "task",
            text: "Email",
            suggestionParameter: "task",
            suggestionPlaceholder: "[task]",
            options: []
        )

        XCTAssertNotEqual(
            Segment.text("Email"),
            Segment.completed(value: "Email", param: param)
        )
    }
}
