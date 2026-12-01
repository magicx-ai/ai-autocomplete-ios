import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `ParamTextLocator.range(of:in:from:accept:)`.
/// Mirrors React's `tests/utils/locateParamText.test.ts`; offsets are UTF-16,
/// matching the JS string offsets those cases assert.
final class ParamTextLocatorTests: XCTestCase {

    // MARK: - Fixtures

    /// UTF-16 offset of the located range's start, or -1 when none — the
    /// shape React's `indexOfParamText` returns.
    private func offset(
        of needle: String,
        in text: String,
        fromUTF16 from: Int = 0,
        accept: (Int) -> Bool = { _ in true }
    ) -> Int {
        let utf16 = text.utf16
        guard let start = utf16.index(utf16.startIndex, offsetBy: from).samePosition(in: text) else {
            return -2
        }
        let found = ParamTextLocator.range(of: needle, in: text, from: start) { range in
            accept(self.utf16Offset(range.lowerBound, in: text))
        }
        guard let found else { return -1 }
        return utf16Offset(found.lowerBound, in: text)
    }

    private func utf16Offset(_ index: String.Index, in text: String) -> Int {
        guard let position = index.samePosition(in: text.utf16) else { return -2 }
        return text.utf16.distance(from: text.utf16.startIndex, to: position)
    }

    // MARK: - Whole words first

    func testSkipsAnOccurrenceInsideALongerWordForAWholeWordOne() {
        XCTAssertEqual(offset(of: "m", in: "Women's shoes in m mesh"), 17)
    }

    func testReturnsTheFirstWholeWordOccurrenceAtOrAfterFrom() {
        XCTAssertEqual(offset(of: "m", in: "m and m", fromUTF16: 1), 6)
    }

    func testFallsBackToTheFirstOccurrenceWhenNoneIsAWholeWord() {
        // No word breaks at all: the answer sits glued to the text around it.
        XCTAssertEqual(offset(of: "M", in: "红色M码的鞋"), 2)
        XCTAssertEqual(offset(of: "m", in: "Shoes mx"), 6)
    }

    func testTreatsPunctuationAndSpacesAsBoundaries() {
        XCTAssertEqual(offset(of: "m", in: "sizes (m), mesh"), 7)
        XCTAssertEqual(offset(of: "m", in: "shoes, m."), 7)
    }

    func testTreatsAnApostropheOrHyphenBetweenLettersAsPartOfTheWord() {
        XCTAssertEqual(offset(of: "s", in: "Women's shoes in s"), 17)
        XCTAssertEqual(offset(of: "s", in: "Women\u{2019}s shoes in s"), 17)
        XCTAssertEqual(offset(of: "shirt", in: "Men's t-shirts in shirt"), 18)
        // No whole-word "t" anywhere: falls back to the first occurrence.
        XCTAssertEqual(offset(of: "t", in: "a t-shirt"), 2)
    }

    func testStillBreaksOnAnApostropheOrHyphenWithNothingAfterIt() {
        XCTAssertEqual(offset(of: "m", in: "the 'm' size"), 5)
        XCTAssertEqual(offset(of: "m", in: "size m- ish"), 5)
    }

    func testImposesNothingAtAnEdgeThatIsItselfPunctuation() {
        XCTAssertEqual(offset(of: "$50", in: "under$50 shoes"), 5)
        XCTAssertEqual(offset(of: "-shirt", in: "t-shirt"), 1)
    }

    func testMatchesDigitsAsWordCharacters() {
        XCTAssertEqual(offset(of: "1", in: "size 10 x 1"), 10)
    }

    func testMatchesCaseSensitivelyLikeTheSearchItReplaces() {
        XCTAssertEqual(offset(of: "m", in: "Mesh m"), 5)
        XCTAssertEqual(offset(of: "m", in: "Mesh"), -1)
    }

    // MARK: - accept / edge cases

    func testSkipsOccurrencesAcceptRejectsWholeWordOrNot() {
        let text = "m m mesh"
        XCTAssertEqual(offset(of: "m", in: text, accept: { $0 != 0 }), 2)
        XCTAssertEqual(offset(of: "m", in: text, accept: { $0 > 2 }), 4)
        XCTAssertEqual(offset(of: "m", in: text, accept: { _ in false }), -1)
    }

    func testReturnsNilWhenTheTextIsAbsent() {
        XCTAssertEqual(offset(of: "mesh", in: "shoes"), -1)
    }

    func testAnEmptyNeedleNeverMatches() {
        // Swift-specific: every caller already treats a param with no text as
        // unlocatable (QueryBuilder leaves it unsubstituted).
        XCTAssertEqual(offset(of: "", in: "abc", fromUTF16: 2), -1)
    }
}
