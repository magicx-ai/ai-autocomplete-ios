import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `PendingSpanEngine`. Mirrors React's
/// `tests/utils/pendingSpan.test.ts` so both SDKs anchor, close and hint
/// identically. All offsets are UTF-16 code units.
final class PendingSpanEngineTests: XCTestCase {

    // MARK: - Fixtures

    private func completed(_ text: String) -> CompletedParamState {
        CompletedParamState(
            placeholder: "",
            parameter: "task",
            text: text,
            suggestionParameter: "task",
            suggestionPlaceholder: "",
            options: []
        )
    }

    private func suggestion(parameter: String, text: String) -> Suggestion {
        Suggestion(parameter: parameter, text: text, required: true, options: [])
    }

    // MARK: - coveredEnd

    func testCoveredEndReturnsFilterBaseWhenThereAreNoPills() {
        XCTAssertEqual(
            PendingSpanEngine.coveredEnd(segments: [.text("Send email")], filterBase: 5),
            5
        )
    }

    func testCoveredEndUsesTheEndOfTheLastPillWhenItIsFurther() {
        let param = completed("email")
        let segments: [Segment] = [
            .text("Send "),
            .completed(value: "email", param: param),
            .text(" to Bob")
        ]
        // "Send " (5) + "email" (5) → the pill ends at 10, past filterBase 0.
        XCTAssertEqual(PendingSpanEngine.coveredEnd(segments: segments, filterBase: 0), 10)
    }

    func testCoveredEndCountsIdentifiedPillsAsCoverage() {
        let param = IdentifiedParamState(parameter: "contact", text: "Bob")
        let segments: [Segment] = [
            .text("Ping "),
            .identified(value: "Bob", param: param),
            .text(" later")
        ]
        XCTAssertEqual(PendingSpanEngine.coveredEnd(segments: segments, filterBase: 0), 8)
    }

    func testCoveredEndKeepsFilterBaseWhenItIsPastEveryPill() {
        let param = completed("email")
        let segments: [Segment] = [.completed(value: "email", param: param), .text(" now")]
        XCTAssertEqual(PendingSpanEngine.coveredEnd(segments: segments, filterBase: 9), 9)
    }

    // MARK: - isTrailingCovered

    func testTrailingIsUncoveredWhenPlainTextFollowsTheAnchor() {
        let param = completed("email")
        let segments: [Segment] = [
            .text("Send "),
            .completed(value: "email", param: param),
            .text(" to Bob")
        ]
        XCTAssertFalse(PendingSpanEngine.isTrailingCovered(segments: segments, anchor: 10))
    }

    func testTrailingIsCoveredWhenOnlyWhitespaceFollowsTheAnchor() {
        let param = completed("email")
        let segments: [Segment] = [
            .text("Send "),
            .completed(value: "email", param: param),
            .text("   ")
        ]
        XCTAssertTrue(PendingSpanEngine.isTrailingCovered(segments: segments, anchor: 10))
    }

    func testTrailingIsCoveredWhenAPillClaimedTheText() {
        // The user typed "Bob" past the anchor and a param then covered it.
        let param = completed("Bob")
        let segments: [Segment] = [.text("Ping "), .completed(value: "Bob", param: param)]
        XCTAssertTrue(PendingSpanEngine.isTrailingCovered(segments: segments, anchor: 5))
    }

    func testTrailingIgnoresTextEntirelyBeforeTheAnchor() {
        let segments: [Segment] = [.text("Send email")]
        XCTAssertTrue(PendingSpanEngine.isTrailingCovered(segments: segments, anchor: 10))
    }

    func testTrailingOnlyMeasuresThePartOfASegmentPastTheAnchor() {
        // The single text segment straddles the anchor: "Send " is before it,
        // "email" after, so the trailing text is uncovered.
        let segments: [Segment] = [.text("Send email")]
        XCTAssertFalse(PendingSpanEngine.isTrailingCovered(segments: segments, anchor: 5))
    }

    // MARK: - rebaseAnchor

    func testRebaseLeavesTheAnchorAloneForAnEditAfterIt() {
        XCTAssertEqual(
            PendingSpanEngine.rebaseAnchor(from: "abc def", to: "abc defg", anchor: 4),
            4
        )
    }

    func testRebaseShiftsTheAnchorForAnEditEntirelyBeforeIt() {
        // One character inserted at offset 2 pushes everything after it right.
        XCTAssertEqual(
            PendingSpanEngine.rebaseAnchor(from: "abc def", to: "abXc def", anchor: 4),
            5
        )
    }

    func testRebaseShiftsBackWhenTextBeforeTheAnchorIsDeleted() {
        XCTAssertEqual(
            PendingSpanEngine.rebaseAnchor(from: "abXc def", to: "abc def", anchor: 5),
            4
        )
    }

    func testRebaseReturnsNilForAnEditStraddlingTheAnchor() {
        XCTAssertNil(PendingSpanEngine.rebaseAnchor(from: "abc def", to: "aXf", anchor: 4))
    }

    func testRebaseIsIdentityWhenTheTextDidNotChange() {
        XCTAssertEqual(PendingSpanEngine.rebaseAnchor(from: "abc", to: "abc", anchor: 2), 2)
    }

    // MARK: - buildRecentlySuggested

    func testHintPutsSnapshotEntriesFirstThenCurrentOnes() {
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: [suggestion(parameter: "task", text: "[type]")],
            current: [suggestion(parameter: "goal", text: "[goal]")]
        )
        XCTAssertEqual(hint, [
            RecentlySuggested(parameter: "task", text: "[type]"),
            RecentlySuggested(parameter: "goal", text: "[goal]")
        ])
    }

    func testHintDedupesByType() {
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: [suggestion(parameter: "task", text: "[type]")],
            current: [
                suggestion(parameter: "task", text: "[type]"),
                suggestion(parameter: "goal", text: "[goal]")
            ]
        )
        XCTAssertEqual(hint.map(\.parameter), ["task", "goal"])
    }

    func testHintExcludesTheTraditionalAutocompleteSuggestion() {
        let completion = Suggestion(
            parameter: "completion",
            text: "",
            required: false,
            options: [],
            type: SuggestionType(kind: SuggestionType.traditionalAutocompleteKind)
        )
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: [completion],
            current: [completion, suggestion(parameter: "goal", text: "[goal]")]
        )
        XCTAssertEqual(hint.map(\.parameter), ["goal"])
    }

    func testHintExcludesPlaceholderRowsFromBothSides() {
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: [suggestion(parameter: "placeholder", text: "Create a")],
            current: [suggestion(parameter: "placeholder", text: "Create a")]
        )
        XCTAssertTrue(hint.isEmpty)
    }

    func testHintCarriesTheTappableOptionTextsOfBothSides() {
        let snapshot = Suggestion(parameter: "city", text: "[city]", required: true, options: [
            SuggestionOption(text: "Paris", isTappable: true),
            SuggestionOption(text: "Pick one", isTappable: false)
        ])
        let current = Suggestion(parameter: "city", text: "[city]", required: true, options: [
            SuggestionOption(text: "Paris", isTappable: true),
            SuggestionOption(text: "Rome", isTappable: true)
        ])
        let hint = PendingSpanEngine.buildRecentlySuggested(snapshot: [snapshot], current: [current])
        XCTAssertEqual(hint, [RecentlySuggested(parameter: "city", text: "[city]", options: ["Paris", "Rome"])])
    }

    func testHintOmitsOptionsWhenNoneWereTappable() throws {
        let hint = PendingSpanEngine.buildRecentlySuggested(
            snapshot: [],
            current: [suggestion(parameter: "goal", text: "[goal]")]
        )
        XCTAssertNil(hint.first?.options)
        let data = try JSONEncoder().encode(hint)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("options"))
    }

    func testHintIsUncapped() {
        // Deliberately no client-side cap — both sides are already bounded by
        // one response each, and a cap would silently clip the hint the day
        // the server raises its own.
        let snapshot = (0..<6).map { suggestion(parameter: "t\($0)", text: "[\($0)]") }
        let current = (6..<12).map { suggestion(parameter: "t\($0)", text: "[\($0)]") }
        let hint = PendingSpanEngine.buildRecentlySuggested(snapshot: snapshot, current: current)
        XCTAssertEqual(hint.count, 12)
    }
}
