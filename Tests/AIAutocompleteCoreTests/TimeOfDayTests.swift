import XCTest
@testable import AIAutocompleteCore

/// The time wheel's pure helpers and the `time` format. Mirrors the JS SDK's
/// `tests/time/time.test.ts`.
final class TimeOfDayTests: XCTestCase {

    // MARK: - Format

    func testDeclaredTimeResolvesToTheTimeWheel() {
        XCTAssertEqual(FormatType.resolve(declared: .init(kind: "time")), .time)
    }

    /// Only the declared kind picks the wheel: a list of times without it stays
    /// a list.
    func testTimeOptionsWithoutTheKindStayAList() {
        let options = ["6 PM", "7 PM", "8 PM"].map { SuggestionOption(text: $0, isTappable: true) }
        let reminder = Suggestion(parameter: "reminder", text: "[when]", required: true, options: options)
        XCTAssertEqual(FormatType.resolve(reminder), .options)
    }

    func testPickerAndCalendarAreDistinctQuestions() {
        XCTAssertTrue(FormatType.time.isPicker)
        XCTAssertFalse(FormatType.time.isCalendar)
        XCTAssertTrue(FormatType.date.isCalendar)
        XCTAssertTrue(FormatType.dateRange.isCalendar)
        XCTAssertTrue(FormatType.dateRange.isPicker)
        XCTAssertFalse(FormatType.options.isPicker)
        XCTAssertFalse(FormatType.options.isCalendar)
    }

    // MARK: - Parsing

    func testParsesTheWaysPeopleWriteATime() {
        XCTAssertEqual(TimeOfDay.parse("7 PM"), 19 * 60)
        XCTAssertEqual(TimeOfDay.parse("7:30pm"), 19 * 60 + 30)
        XCTAssertEqual(TimeOfDay.parse("7:30 p.m."), 19 * 60 + 30)
        XCTAssertEqual(TimeOfDay.parse(" 9 am "), 9 * 60)
        XCTAssertEqual(TimeOfDay.parse("12 AM"), 0)
        XCTAssertEqual(TimeOfDay.parse("12:05 PM"), 12 * 60 + 5)
        XCTAssertEqual(TimeOfDay.parse("19:30"), 19 * 60 + 30)
        XCTAssertEqual(TimeOfDay.parse("Noon"), 12 * 60)
        XCTAssertEqual(TimeOfDay.parse("midnight"), 0)
    }

    func testRefusesToGuess() {
        XCTAssertNil(TimeOfDay.parse(nil))
        XCTAssertNil(TimeOfDay.parse(""))
        XCTAssertNil(TimeOfDay.parse("7"), "morning or evening?")
        XCTAssertNil(TimeOfDay.parse("13 PM"))
        XCTAssertNil(TimeOfDay.parse("19:30pm"))
        XCTAssertNil(TimeOfDay.parse("24:00"))
        XCTAssertNil(TimeOfDay.parse("7:3 pm"))
        XCTAssertNil(TimeOfDay.parse("7 pmx"))
        XCTAssertNil(TimeOfDay.parse("tonight"))
    }

    // MARK: - Formatting

    func testWritesTheAnswerAndItsExactValue() {
        XCTAssertEqual(TimeOfDay.displayText(minutes: 19 * 60 + 30), "7:30 PM")
        XCTAssertEqual(TimeOfDay.displayText(minutes: 5), "12:05 AM")
        XCTAssertEqual(TimeOfDay.displayText(minutes: 12 * 60), "12:00 PM")
        XCTAssertEqual(TimeOfDay.isoText(minutes: 19 * 60 + 30), "19:30")
        XCTAssertEqual(TimeOfDay.isoText(minutes: 5), "00:05")
    }

    func testSnapsToTheStepAndWrapsAroundTheClock() {
        XCTAssertEqual(TimeOfDay.snap(7 * 60 + 2), 7 * 60)
        XCTAssertEqual(TimeOfDay.snap(7 * 60 + 3), 7 * 60 + 5)
        XCTAssertEqual(TimeOfDay.snap(23 * 60 + 58), 0)
        XCTAssertEqual(TimeOfDay.wrap(-5), 23 * 60 + 55)
    }

    // MARK: - Where the wheel opens

    func testOpensOnTheAnswerBeingReEdited() {
        let options = [SuggestionOption(text: "6 PM", isTappable: true)]
        XCTAssertEqual(TimeOfDay.initial(editingText: "9:41 AM", options: options), 9 * 60 + 40)
    }

    func testOpensOnTheMiddleOfTheSuggestedTimes() {
        let options = ["6 PM", "7 PM", "8 PM"].map { SuggestionOption(text: $0, isTappable: true) }
        XCTAssertEqual(TimeOfDay.initial(editingText: nil, options: options), 19 * 60)
    }

    func testOpensOnTheNextWholeHourWithoutAHint() throws {
        let calendar = Calendar.current
        let components = DateComponents(year: 2026, month: 11, day: 11, hour: 14, minute: 20)
        let now = try XCTUnwrap(calendar.date(from: components))
        XCTAssertEqual(TimeOfDay.initial(editingText: nil, options: [], now: now), 15 * 60)
    }

    func testCommittedOptionCarriesTheExactValue() {
        let option = TimeOfDay.option(minutes: 19 * 60 + 30, parameter: "reminder_time")
        XCTAssertEqual(option.text, "7:30 PM")
        XCTAssertEqual(option.parameter, "reminder_time")
        XCTAssertTrue(option.isTappable)
        XCTAssertEqual(option.metadata?[TimeOfDay.metadataKey]?.stringValue, "19:30")
    }
}
