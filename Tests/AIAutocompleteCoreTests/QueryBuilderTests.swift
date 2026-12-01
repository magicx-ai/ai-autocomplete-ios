import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `QueryBuilder`. Mirrors React's
/// `tests/utils/buildQuery.test.ts` cases so the two SDKs produce identical
/// `rawQuery` strings for identical state — wire-format parity matters because
/// the server's placeholder index is positional. Plus Swift-specific cases
/// for type-keys containing whitespace and identity preservation.
final class QueryBuilderTests: XCTestCase {

    // MARK: - Fixtures

    private func param(
        id: UUID = UUID(),
        parameter: String,
        text: String,
        suggestionParameter: String? = nil,
        suggestionPlaceholder: String = ""
    ) -> CompletedParamState {
        CompletedParamState(
            id: id,
            placeholder: "",
            parameter: parameter,
            text: text,
            suggestionParameter: suggestionParameter ?? parameter,
            suggestionPlaceholder: suggestionPlaceholder,
            options: []
        )
    }

    // MARK: - Ported from React buildQuery.test.ts

    func testPlaceholderNumberingPreservesThePickedOptionsPicture() {
        // Every param is rebuilt with its new placeholder on the way to the
        // wire, so anything the copy forgets is silently dropped one keystroke
        // after it was picked.
        let pictured = CompletedParamState(
            placeholder: "",
            parameter: "task",
            text: "automation",
            suggestionParameter: "task",
            suggestionPlaceholder: "",
            options: [],
            imageURL: "https://cdn.example/a.png"
        )

        let result = QueryBuilder.build(text: "Create an automation", completedParams: [pictured])

        XCTAssertEqual(result.rawQuery, "Create an {{TASK_1}}")
        XCTAssertEqual(result.completedParams.first?.placeholder, "{{TASK_1}}")
        XCTAssertEqual(result.completedParams.first?.imageURL, "https://cdn.example/a.png")
    }

    func testReturnsEmptyStringForEmptyTextAndNoParams() {
        let result = QueryBuilder.build(text: "", completedParams: [])
        XCTAssertEqual(result.rawQuery, "")
        XCTAssertEqual(result.completedParams, [])
    }

    func testReturnsTextAsIsWhenNoCompletedParams() {
        let result = QueryBuilder.build(text: "Create an automation", completedParams: [])
        XCTAssertEqual(result.rawQuery, "Create an automation")
    }

    func testReplacesFirstOccurrenceOfParamTextWithPlaceholder() {
        let result = QueryBuilder.build(
            text: "Create an automation",
            completedParams: [param(parameter: "task", text: "automation")]
        )
        XCTAssertEqual(result.rawQuery, "Create an {{TASK_1}}")
    }

    func testFillsInPlaceholderOnReturnedCompletedParams() {
        let result = QueryBuilder.build(
            text: "Create an automation",
            completedParams: [param(parameter: "task", text: "automation")]
        )
        XCTAssertEqual(result.completedParams.first?.placeholder, "{{TASK_1}}")
    }

    func testReplacesMultipleParamsOfDifferentTypes() {
        let result = QueryBuilder.build(
            text: "Create an automation for new users",
            completedParams: [
                param(parameter: "task", text: "automation"),
                param(parameter: "goal", text: "new users")
            ]
        )
        XCTAssertEqual(result.rawQuery, "Create an {{TASK_1}} for {{GOAL_1}}")
    }

    func testIncrementsCounterForRepeatedTypes() {
        let result = QueryBuilder.build(
            text: "Create an automation for new users who have joined after 12/31/2025",
            completedParams: [
                param(parameter: "goal", text: "new users"),
                param(parameter: "goal", text: "joined after 12/31/2025")
            ]
        )
        XCTAssertEqual(
            result.rawQuery,
            "Create an automation for {{GOAL_1}} who have {{GOAL_2}}"
        )
    }

    func testHandlesFullExampleFromTheTDB() {
        let result = QueryBuilder.build(
            text: "Create an automation for new users who have joined after 12/31/2025",
            completedParams: [
                param(parameter: "task", text: "automation"),
                param(parameter: "users_who", text: "new users"),
                param(parameter: "users_who", text: "joined after 12/31/2025")
            ]
        )
        XCTAssertEqual(
            result.rawQuery,
            "Create an {{TASK_1}} for {{USERS_WHO_1}} who have {{USERS_WHO_2}}"
        )
        XCTAssertEqual(result.completedParams.map(\.placeholder), [
            "{{TASK_1}}",
            "{{USERS_WHO_1}}",
            "{{USERS_WHO_2}}"
        ])
    }

    func testOnlyReplacesFirstOccurrenceOfParamText() {
        let result = QueryBuilder.build(
            text: "Send email about email updates",
            completedParams: [param(parameter: "task", text: "email")]
        )
        XCTAssertEqual(result.rawQuery, "Send {{TASK_1}} about email updates")
    }

    func testLeavesTextUnchangedWhenParamTextIsNotFound() {
        let result = QueryBuilder.build(
            text: "Create an automation",
            completedParams: [param(parameter: "task", text: "missing")]
        )
        XCTAssertEqual(result.rawQuery, "Create an automation")
        // Placeholder is still emitted on the returned state — the absence is
        // a state/text drift to be flagged elsewhere, not silently dropped.
        XCTAssertEqual(result.completedParams.first?.placeholder, "{{TASK_1}}")
    }

    // MARK: - Placeholder-collision safety (position cursor)

    func testShortValueNeverSplicesIntoAnEarlierPlaceholder() {
        // Live repro from React's suite: quantity "1" used to match the "1"
        // INSIDE the already-inserted "{{SIZE_1}}", producing
        // "{{SIZE_{{QUANTITY_1}}}}" and leaving the real "1" unreplaced.
        let result = QueryBuilder.build(
            text: "Order a pizza medium 14 a la totos no 2 regular 1 delivery 1290 howard ave mushrooms ",
            completedParams: [
                param(parameter: "size", text: "medium 14"),
                param(parameter: "pizza_type", text: "a la totos no 2"),
                param(parameter: "crust", text: "regular"),
                param(parameter: "quantity", text: "1"),
                param(parameter: "order_type", text: "delivery")
            ]
        )
        XCTAssertEqual(
            result.rawQuery,
            "Order a pizza {{SIZE_1}} {{PIZZA_TYPE_1}} {{CRUST_1}} {{QUANTITY_1}} {{ORDER_TYPE_1}} "
                + "1290 howard ave mushrooms "
        )
    }

    func testReplacesShortValueCollidingWithAnEarlierPlaceholdersDigits() {
        let result = QueryBuilder.build(
            text: "large 1",
            completedParams: [
                param(parameter: "size", text: "large"),
                param(parameter: "quantity", text: "1")
            ]
        )
        XCTAssertEqual(result.rawQuery, "{{SIZE_1}} {{QUANTITY_1}}")
    }

    func testCursorKeepsARepeatedValueFromReMatchingAnEarlierInsertion() {
        let result = QueryBuilder.build(
            text: "1 pizza and 1 soda",
            completedParams: [
                param(parameter: "pizza_qty", text: "1"),
                param(parameter: "soda_qty", text: "1")
            ]
        )
        XCTAssertEqual(result.rawQuery, "{{PIZZA_QTY_1}} pizza and {{SODA_QTY_1}} soda")
    }

    func testOutOfOrderParamsResolveViaTheFromZeroFallback() {
        // Params listed in reverse text order: "cheese" replaces first (the
        // cursor moves past it), then "large" only locates before the cursor.
        let result = QueryBuilder.build(
            text: "large pizza with cheese",
            completedParams: [
                param(parameter: "topping", text: "cheese"),
                param(parameter: "size", text: "large")
            ]
        )
        XCTAssertEqual(result.rawQuery, "{{SIZE_1}} pizza with {{TOPPING_1}}")
    }

    func testFallbackRejectsAMatchInsideAnInsertedPlaceholder() {
        // After the first replacement, "1" occurs only inside "{{TOPPING_1}}"
        // — the fallback must not splice into the placeholder; the param stays
        // unreplaced, same as the text-not-found path.
        let result = QueryBuilder.build(
            text: "cheese pizza",
            completedParams: [
                param(parameter: "topping", text: "cheese"),
                param(parameter: "quantity", text: "1")
            ]
        )
        XCTAssertEqual(result.rawQuery, "{{TOPPING_1}} pizza")
        XCTAssertEqual(result.completedParams.map(\.placeholder), ["{{TOPPING_1}}", "{{QUANTITY_1}}"])
    }

    func testEmptyParamTextIsLeftUnsubstituted() {
        // No text to locate — never splice a placeholder at the cursor.
        let result = QueryBuilder.build(
            text: "Create an automation",
            completedParams: [param(parameter: "task", text: "")]
        )
        XCTAssertEqual(result.rawQuery, "Create an automation")
    }

    // MARK: - Swift-specific

    func testTypeWithWhitespaceCollapsesToUnderscoreInPlaceholder() {
        let result = QueryBuilder.build(
            text: "Create a campaign for vip users",
            completedParams: [param(parameter: "vip users", text: "vip users")]
        )
        XCTAssertEqual(result.rawQuery, "Create a campaign for {{VIP_USERS_1}}")
    }

    func testTypeWithMultipleWhitespaceRunsCollapsesEachRunToOneUnderscore() {
        let result = QueryBuilder.build(
            text: "x foo",
            completedParams: [param(parameter: "a  b\tc", text: "foo")]
        )
        XCTAssertEqual(result.rawQuery, "x {{A_B_C_1}}")
    }

    func testPreservesParamIdentityAcrossRebuild() {
        let originalId = UUID()
        let input = [param(id: originalId, parameter: "task", text: "automation")]
        let result = QueryBuilder.build(text: "Create an automation", completedParams: input)
        // SwiftUI/Observation diffing relies on stable ids — buildQuery
        // generates the placeholder transient, never rotates id.
        XCTAssertEqual(result.completedParams.first?.id, originalId)
    }

    func testReplacementUsesCharacterRangeNotByteOffsets() {
        // An emoji ahead of the param text would desync byte-counted replacers
        // (each emoji can be 4 bytes in UTF-8). `String.range(of:)` works at
        // grapheme cluster level, so this stays correct.
        let result = QueryBuilder.build(
            text: "🎉 Create an automation",
            completedParams: [param(parameter: "task", text: "automation")]
        )
        XCTAssertEqual(result.rawQuery, "🎉 Create an {{TASK_1}}")
    }

    func testEachInvocationRestartsCounters() {
        // Counters live inside the call; rebuilding the same state twice
        // produces identical placeholders, never drifts.
        let params = [
            param(parameter: "task", text: "automation"),
            param(parameter: "task", text: "follow-up")
        ]
        let first = QueryBuilder.build(text: "automation then follow-up", completedParams: params)
        let second = QueryBuilder.build(text: "automation then follow-up", completedParams: params)
        XCTAssertEqual(first.rawQuery, second.rawQuery)
        XCTAssertEqual(first.rawQuery, "{{TASK_1}} then {{TASK_2}}")
    }

    // MARK: - Answers that share text (ported from the React SDK)

    func testShortAnswerIsNeverTokenizedInsideAnEarlierWord() {
        // The "m" of "Women's" used to become `{{SIZE_1}}`.
        let result = QueryBuilder.build(
            text: "Women's shoes in m mesh ",
            completedParams: [
                param(parameter: "size", text: "m"),
                param(parameter: "material", text: "mesh")
            ]
        )
        XCTAssertEqual(result.rawQuery, "Women's shoes in {{SIZE_1}} {{MATERIAL_1}} ")
    }

    func testAnswerIsNeverTokenizedInsideAHyphenatedWord() {
        let result = QueryBuilder.build(
            text: "Men's t-shirts in shirt ",
            completedParams: [param(parameter: "style", text: "shirt")]
        )
        XCTAssertEqual(result.rawQuery, "Men's t-shirts in {{STYLE_1}} ")
    }
}
