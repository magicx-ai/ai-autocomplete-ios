import Foundation
import XCTest
@testable import AIAutocompleteCore

/// ``LooseDate`` — reading a date written in a user's own words.
///
/// Mirrors the JS SDK's `tests/date/identifiedDate.test.ts`. Every case that
/// expects `nil` is pinning a *deliberate refusal*: a wrong date sitting
/// pre-selected is worse than no pre-selection, so anything ambiguous is
/// declined rather than guessed.
final class LooseDateTests: XCTestCase {

    // MARK: - Helpers

    private func makeDate(_ year: Int, _ month: Int, _ dayOfMonth: Int) throws -> Date {
        let components = DateComponents(year: year, month: month, day: dayOfMonth)
        return try XCTUnwrap(DateGrid.calendar.date(from: components))
    }

    // MARK: - ISO

    func testReadsISOWithOrWithoutPadding() {
        XCTAssertEqual(LooseDate.parse("2026-03-05"), "2026-03-05")
        XCTAssertEqual(LooseDate.parse("2026-3-5"), "2026-03-05")
    }

    /// `Calendar` would roll February 31 forward into March; it must be
    /// refused instead.
    func testRefusesAnISODateThatOverflowsItsMonth() {
        XCTAssertNil(LooseDate.parse("2026-02-31"))
        XCTAssertNil(LooseDate.parse("2026-13-01"))
    }

    // MARK: - Month names

    func testReadsAMonthNamedEitherSideOfItsDay() {
        for text in [
            "September 5, 2026",
            "september 5 2026",
            "sep 5 2026",
            "sept. 5 2026",
            "September 5th, 2026",
            "5 September 2026",
            "5 of September 2026",
            "5th September 2026"
        ] {
            XCTAssertEqual(LooseDate.parse(text), "2026-09-05", "expected \(text) to read as 2026-09-05")
        }
    }

    func testReadsAnOrdinalDayInEitherPosition() {
        XCTAssertEqual(LooseDate.parse("1st March 2026"), "2026-03-01")
        XCTAssertEqual(LooseDate.parse("March 22nd 2026"), "2026-03-22")
        XCTAssertEqual(LooseDate.parse("March 23rd 2026"), "2026-03-23")
    }

    /// Two letters would make "ma" (March/May) and "ju" (June/July)
    /// coin-flips, so the shortest abbreviation accepted is three.
    func testRefusesAMonthAbbreviatedToTwoLetters() {
        XCTAssertNil(LooseDate.parse("ma 5 2026"))
        XCTAssertNil(LooseDate.parse("ju 5 2026"))
    }

    /// A month and a year with no day names a range, not a date.
    func testRefusesABareMonthAndYear() {
        XCTAssertNil(LooseDate.parse("March 2026"))
    }

    // MARK: - The yearless rule

    /// Someone writing "september 5th" in October means next September, not
    /// one eleven months gone.
    func testResolvesAYearlessDateToTheNextOccurrence() throws {
        let inOctober = try makeDate(2026, 10, 15)
        XCTAssertEqual(LooseDate.parse("september 5", today: inOctober), "2027-09-05")

        let inJanuary = try makeDate(2026, 1, 15)
        XCTAssertEqual(LooseDate.parse("september 5", today: inJanuary), "2026-09-05")
    }

    /// Today itself is still "the next occurrence" — the comparison is against
    /// the start of the day, not the current instant.
    func testAYearlessDateMatchingTodayStaysOnToday() throws {
        let today = try makeDate(2026, 9, 5)
        XCTAssertEqual(LooseDate.parse("september 5", today: today), "2026-09-05")
    }

    /// Only this year and the next are tried, so a February 29 written in a
    /// run of non-leap years is refused rather than skipped years ahead.
    func testRefusesFebruary29WhenNeitherThisYearNorNextIsLeap() throws {
        let inJune = try makeDate(2026, 6, 1)
        XCTAssertNil(LooseDate.parse("february 29", today: inJune))
        // Stated explicitly, it is readable.
        XCTAssertEqual(LooseDate.parse("february 29 2028"), "2028-02-29")
    }

    // MARK: - Numeric pairs

    /// `09/05` is September 5th to an American and May 9th to everyone else,
    /// and nothing in the response says which.
    func testRefusesANumericPairThatReadsBothWays() {
        XCTAssertNil(LooseDate.parse("09/05"))
        XCTAssertNil(LooseDate.parse("5.9"))
        XCTAssertNil(LooseDate.parse("01-02"))
        XCTAssertNil(LooseDate.parse("12/12/2026"))
    }

    /// One number over 12 leaves only one reading.
    func testReadsANumericPairWithOnlyOnePossibleReading() {
        XCTAssertEqual(LooseDate.parse("13/05/2026"), "2026-05-13")
        XCTAssertEqual(LooseDate.parse("25.12.2026"), "2026-12-25")
        XCTAssertEqual(LooseDate.parse("12-25-2026"), "2026-12-25")
    }

    func testRefusesATwoDigitYear() {
        XCTAssertNil(LooseDate.parse("13/05/26"))
        XCTAssertNil(LooseDate.parse("sep 5 26"))
    }

    // MARK: - Day of the month alone

    /// "on the 1st" means the next 1st, today included.
    func testReadsADayAloneAsTheNextDateOnThatDay() throws {
        let today = try makeDate(2026, 11, 19)
        let cases: [(String, String)] = [
            ("the 1st", "2026-12-01"),
            ("on the 1st", "2026-12-01"),
            ("1st", "2026-12-01"),
            ("from the 1st", "2026-12-01"),
            ("On  The 2nd", "2026-12-02"),
            ("the 23rd", "2026-11-23"),
            ("the 19th", "2026-11-19"),
            ("the 31st", "2026-12-31")
        ]
        for (text, expected) in cases {
            XCTAssertEqual(LooseDate.parse(text, today: today), expected, text)
        }
    }

    func testSkipsMonthsTooShortForTheDay() throws {
        XCTAssertEqual(LooseDate.parse("the 30th", today: try makeDate(2027, 1, 31)), "2027-03-30")
    }

    func testRollsADayAloneIntoNextYear() throws {
        XCTAssertEqual(LooseDate.parse("the 5th", today: try makeDate(2026, 12, 20)), "2027-01-05")
    }

    func testRefusesADayAloneThatIsNoDay() throws {
        let today = try makeDate(2026, 11, 19)
        for text in ["the 233rd", "the 32nd", "the 0th", "the 1", "1", "the 1sts"] {
            XCTAssertNil(LooseDate.parse(text, today: today), "expected \(text) to be refused")
        }
    }

    // MARK: - Refusals

    /// Relative phrases depend on a reference the user may not share with the
    /// server, and getting them subtly wrong is the expensive kind of wrong.
    func testRefusesRelativePhrases() {
        for text in ["today", "tomorrow", "yesterday", "next friday", "next week", "in 3 days"] {
            XCTAssertNil(LooseDate.parse(text), "expected \(text) to be refused")
        }
    }

    func testRefusesEmptyInput() {
        XCTAssertNil(LooseDate.parse(nil))
        XCTAssertNil(LooseDate.parse(""))
        XCTAssertNil(LooseDate.parse("   "))
    }

    /// The ordinal strip is boundary-checked, so it never rewrites the middle
    /// of a word into something that then reads as a date.
    func testDoesNotStripAnOrdinalFromInsideAWord() {
        XCTAssertNil(LooseDate.parse("21stcentury"))
        XCTAssertNil(LooseDate.parse("1style"))
    }

    /// Surrounding whitespace and internal runs are normalized away.
    func testNormalizesWhitespace() {
        XCTAssertEqual(LooseDate.parse("  5   September   2026 "), "2026-09-05")
    }
}
