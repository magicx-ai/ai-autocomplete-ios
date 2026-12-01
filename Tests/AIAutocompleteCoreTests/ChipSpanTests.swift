import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `ChipSpan`. Mirrors React's
/// `tests/utils/chipSpan.test.ts` (so the two SDKs agree on exactly when the
/// separating space goes with the chip) plus Swift-specific UTF-16 edge cases.
final class ChipSpanTests: XCTestCase {

    // MARK: - remove: seam collapse

    func testRemoveCollapsesTheSeamBetweenTwoWords() {
        // "Send <chip> later" must become "Send later", not "Send  later".
        let result = ChipSpan.remove(from: "Send Email later", start: 5, end: 10)
        XCTAssertEqual(result, ChipSpan.Removal(text: "Send later", removed: 6))
    }

    func testRemoveCollapsesTheTrailingSeamOfALeadingChip() {
        // A chip at offset 0 has no left-hand space to pair with, so the space
        // that follows it is the seam.
        let result = ChipSpan.remove(from: "Email later", start: 0, end: 5)
        XCTAssertEqual(result, ChipSpan.Removal(text: "later", removed: 6))
    }

    func testRemoveDropsATrailingSpaceLeftBehindByTheLastChip() {
        // "Create a Email " — the input the SDK leaves after a selection.
        let result = ChipSpan.remove(from: "Create a Email ", start: 9, end: 14)
        XCTAssertEqual(result, ChipSpan.Removal(text: "Create a ", removed: 6))
    }

    // MARK: - remove: no seam to collapse

    func testRemoveKeepsTextWhenNothingFollowsTheChip() {
        let result = ChipSpan.remove(from: "Create a Email", start: 9, end: 14)
        XCTAssertEqual(result, ChipSpan.Removal(text: "Create a ", removed: 5))
    }

    func testRemoveKeepsASucceedingNonSpaceCharacter() {
        // No separator between the chip and what follows — nothing to drop.
        let result = ChipSpan.remove(from: "Email, later", start: 0, end: 5)
        XCTAssertEqual(result, ChipSpan.Removal(text: ", later", removed: 5))
    }

    func testRemoveKeepsTheSpaceWhenThePrecedingCharacterIsNotASpace() {
        // "(Email later" — the chip isn't space-separated on its left, so the
        // space on its right is a real separator for the text that remains.
        let result = ChipSpan.remove(from: "(Email later", start: 1, end: 6)
        XCTAssertEqual(result, ChipSpan.Removal(text: "( later", removed: 5))
    }

    // MARK: - remove: invalid spans

    func testRemoveReturnsNilForOutOfRangeOrInvertedSpans() {
        XCTAssertNil(ChipSpan.remove(from: "Email", start: 0, end: 99))
        XCTAssertNil(ChipSpan.remove(from: "Email", start: 4, end: 2))
        XCTAssertNil(ChipSpan.remove(from: "Email", start: -1, end: 3))
    }

    func testRemoveReturnsNilWhenAnOffsetStraddlesASurrogatePair() {
        // "👋" is two UTF-16 code units; offset 1 lands mid-pair.
        XCTAssertNil(ChipSpan.remove(from: "👋 hi", start: 1, end: 3))
    }

    func testRemoveCountsSurrogatePairsInUTF16Units() {
        let result = ChipSpan.remove(from: "Send 👋 later", start: 5, end: 7)
        XCTAssertEqual(result, ChipSpan.Removal(text: "Send later", removed: 3))
    }

    // MARK: - rebase

    func testRebaseShiftsAnOffsetThatSatAfterTheChip() {
        // "Send Email later", chip [5, 10) + seam → 6 units out. A filter base
        // at 11 ("later") must land on 5, where "later" now starts.
        XCTAssertEqual(
            ChipSpan.rebase(offset: 11, chipStart: 5, removed: 6, newLength: 10),
            5
        )
    }

    func testRebaseLeavesAnOffsetAtOrBeforeTheChipAlone() {
        XCTAssertEqual(ChipSpan.rebase(offset: 5, chipStart: 5, removed: 6, newLength: 10), 5)
        XCTAssertEqual(ChipSpan.rebase(offset: 2, chipStart: 5, removed: 6, newLength: 10), 2)
    }

    func testRebaseFloorsAtTheChipStartForOffsetsInsideTheRemovedSpan() {
        XCTAssertEqual(ChipSpan.rebase(offset: 8, chipStart: 5, removed: 6, newLength: 10), 5)
    }

    func testRebaseClampsToTheNewTextLength() {
        XCTAssertEqual(ChipSpan.rebase(offset: 40, chipStart: 50, removed: 6, newLength: 10), 10)
    }
}
