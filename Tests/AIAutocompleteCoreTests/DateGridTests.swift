import Foundation
import XCTest
@testable import AIAutocompleteCore

/// ``FormatType`` resolution and ``DateGrid``'s month layout / text
/// round-trip. Mirrors the JS SDK's `tests/date/datepicker.test.ts`.
final class DateGridTests: XCTestCase {

    // MARK: - Format detection

    /// Only the server's declared `type` picks the calendar.
    func testDeclaredKindChoosesThePicker() {
        XCTAssertEqual(FormatType.resolve(declared: .init(kind: "date")), .date)
        XCTAssertEqual(FormatType.resolve(declared: .init(kind: "date_range")), .dateRange)
        XCTAssertEqual(FormatType.resolve(declared: .init(kind: "string")), .options)
        XCTAssertEqual(FormatType.resolve(declared: nil), .options)
    }

    /// A parameter without a declared type is an option list, however
    /// date-like its name reads.
    func testDateLikeNamesNoLongerPickTheCalendar() {
        for parameter in ["date", "end_date", "due-date", "endDate", "travel_date_range"] {
            let suggestion = Suggestion(parameter: parameter, text: "[due]", required: true, options: [])
            XCTAssertEqual(FormatType.resolve(suggestion), .options, "expected \(parameter) to read as options")
        }
    }

    /// The JS SDK's motivating case: options that parse as dates are not
    /// evidence of a date parameter. A ring size offering 4.75, 7.25 and 8.5
    /// keeps its sizes.
    func testDateLikeOptionsNoLongerPickTheCalendar() {
        let ringSize = Suggestion(parameter: "ring_size", text: "Ring size", required: true, options: [
            SuggestionOption(text: "4.75", isTappable: true),
            SuggestionOption(text: "7.25", isTappable: true),
            SuggestionOption(text: "8.5", isTappable: true)
        ])
        XCTAssertEqual(FormatType.resolve(ringSize), .options)

        let threeDates = Suggestion(parameter: "when", text: "[when]", required: true, options: [
            SuggestionOption(text: "2026-03-05", isTappable: true),
            SuggestionOption(text: "March 6 2026", isTappable: true),
            SuggestionOption(text: "7 March 2026", isTappable: true)
        ])
        XCTAssertEqual(FormatType.resolve(threeDates), .options)
    }

    func testSuggestionFormatComesFromItsType() {
        let suggestion = Suggestion(
            parameter: "task", text: "[due]", required: true, options: [], type: .init(kind: "date")
        )
        XCTAssertEqual(FormatType.resolve(suggestion), .date)
        XCTAssertEqual(FormatType.resolve(nil), .options)
    }

    /// A declared non-date kind wins even over a date-shaped name.
    func testDeclaredNonDateKindKeepsTheOptions() {
        let suggestion = Suggestion(
            parameter: "end_date", text: "[due]", required: true, options: [], type: .init(kind: "string")
        )
        XCTAssertEqual(FormatType.resolve(suggestion), .options)
    }

    /// Future value kinds remain decodable and fall back to ordinary options.
    func testUnknownValueKindDecodesAndUsesOptions() throws {
        let json = Data("""
        {"parameter":"end_date","text":"[due]","required":true,"options":[],"type":{"kind":"clock"}}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let suggestion = try decoder.decode(Suggestion.self, from: json)
        XCTAssertEqual(suggestion.type?.kind, "clock")
        XCTAssertEqual(FormatType.resolve(suggestion), .options)
    }

    func testDeclaredWireFormatDecodes() throws {
        let json = Data("""
        {"parameter":"task","text":"[type]","required":true,"options":[],"type":{"kind":"date"}}
        """.utf8)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let suggestion = try decoder.decode(Suggestion.self, from: json)
        XCTAssertEqual(suggestion.type?.kind, "date")
        XCTAssertEqual(FormatType.resolve(suggestion), .date)
    }

    /// The parameter-name splitter survives for labels only.
    func testTokenizeSplitsSeparatorsAndCaseChanges() {
        XCTAssertEqual(FormatType.tokenize("end_date"), ["end", "date"])
        XCTAssertEqual(FormatType.tokenize("travelDate"), ["travel", "date"])
        XCTAssertEqual(FormatType.tokenize("due date"), ["due", "date"])
    }

    // MARK: - Month layout

    /// March 2026 starts on a Sunday and has 31 days, so it needs no leading
    /// padding and fills five whole rows (35 cells).
    func testMarch2026LaysOutAsFiveWholeWeeks() {
        let cells = DateGrid.options(for: DateMonthView(year: 2026, month: 3))
        XCTAssertEqual(cells.count, 35)
        XCTAssertEqual(DateGrid.day(of: cells.first), 1)
        XCTAssertEqual(cells.filter(\.isTappable).count, 31)
        XCTAssertTrue(cells.count.isMultiple(of: DateGrid.columnCount))
    }

    /// August 2026 starts on a Saturday, so six blanks precede the 1st.
    func testLeadingPaddingPutsTheFirstUnderItsWeekday() {
        let cells = DateGrid.options(for: DateMonthView(year: 2026, month: 8))
        let lead = cells.prefix(while: { !$0.isTappable })
        XCTAssertEqual(lead.count, 6)
        XCTAssertTrue(lead.allSatisfy { $0.text.isEmpty })
        XCTAssertEqual(DateGrid.day(of: cells[6]), 1)
    }

    func testCellCommitsItsFullDateAndCarriesItsDay() {
        // Another year than the current one, so the text keeps its year.
        let cells = DateGrid.options(for: DateMonthView(year: 2031, month: 3))
        let twentyThird = cells.first { DateGrid.day(of: $0) == 23 }
        XCTAssertEqual(twentyThird?.text, "March 23 2031")
        XCTAssertEqual(DateGrid.iso(of: twentyThird), "2031-03-23")
        XCTAssertTrue(twentyThird?.isTappable == true)
    }

    func testPaddingCellsCarryNoDate() {
        let cells = DateGrid.options(for: DateMonthView(year: 2026, month: 8))
        XCTAssertNil(DateGrid.iso(of: cells.first))
        XCTAssertNil(DateGrid.day(of: cells.first))
    }

    func testFebruaryLeapYearHasTwentyNineDays() {
        let cells = DateGrid.options(for: DateMonthView(year: 2028, month: 2))
        XCTAssertEqual(cells.filter(\.isTappable).count, 29)
    }

    // MARK: - Month math

    func testPagingRollsTheYearOverAtEitherEnd() {
        let january = DateMonthView(year: 2026, month: 1)
        XCTAssertEqual(DateGrid.monthView(january, addingMonths: -1), DateMonthView(year: 2025, month: 12))

        let december = DateMonthView(year: 2026, month: 12)
        XCTAssertEqual(DateGrid.monthView(december, addingMonths: 1), DateMonthView(year: 2027, month: 1))
    }

    // MARK: - Text round-trip

    func testDisplayTextRoundTripsThroughParsing() {
        let cells = DateGrid.options(for: DateMonthView(year: 2026, month: 11))
        for cell in cells where cell.isTappable {
            let parsed = DateGrid.date(fromDisplayText: cell.text)
            XCTAssertNotNil(parsed, "failed to parse \(cell.text)")
            XCTAssertEqual(parsed.map { DateGrid.displayText(for: $0) }, cell.text)
        }
    }

    // MARK: - Natural committed text (JS formatDate / parseDate)

    /// Tuesday, March 17 2026, at midday.
    private var tuesday: Date {
        DateGrid.calendar.date(from: DateComponents(year: 2026, month: 3, day: 17, hour: 12)) ?? Date()
    }

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        DateGrid.calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? Date()
    }

    func testTheNextWeekCommitsAsBareWeekdays() {
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 17), now: tuesday), "Tuesday", "today")
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 18), now: tuesday), "Wednesday")
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 23), now: tuesday), "Monday", "six days out")
    }

    func testFurtherOutIsMonthDayWithTheYearOnlyWhenItIsNotThisOne() {
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 24), now: tuesday), "March 24", "day seven")
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 16), now: tuesday), "March 16", "yesterday")
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 12, 31), now: tuesday), "December 31")
        XCTAssertEqual(DateGrid.displayText(for: day(2027, 1, 1), now: tuesday), "January 1 2027")
        XCTAssertEqual(DateGrid.displayText(for: day(2025, 12, 31), now: tuesday), "December 31 2025")
    }

    func testAbsoluteTextNeverUsesTheWeekday() {
        // Each end of a range: "Tuesday" names a different date every week.
        XCTAssertEqual(DateGrid.absoluteText(for: day(2026, 3, 18), now: tuesday), "March 18")
        XCTAssertEqual(DateGrid.absoluteText(for: day(2027, 3, 18), now: tuesday), "March 18 2027")
    }

    func testADeclaredFormatStillWins() {
        XCTAssertEqual(DateGrid.displayText(for: day(2026, 3, 18), format: "YYYY-MM-DD", now: tuesday), "2026-03-18")
    }

    func testAWeekdayReadsBackAsItsDateInTheNextSevenDays() {
        XCTAssertEqual(DateGrid.date(fromDisplayText: "Tuesday", now: tuesday), day(2026, 3, 17), "today")
        XCTAssertEqual(DateGrid.date(fromDisplayText: "thursday", now: tuesday), day(2026, 3, 19))
        XCTAssertEqual(DateGrid.date(fromDisplayText: " Monday ", now: tuesday), day(2026, 3, 23))
    }

    func testAWeekdayIsReadRelativeToTheClockNotThePick() {
        // A week later the same sentence names the next Tuesday, as it does
        // for the user re-reading it and for the server.
        let nextWeek = DateGrid.calendar.date(byAdding: .day, value: 7, to: tuesday) ?? tuesday
        XCTAssertEqual(DateGrid.date(fromDisplayText: "Tuesday", now: nextWeek), day(2026, 3, 24))
    }

    func testAYearlessDateIsThisYear() {
        XCTAssertEqual(DateGrid.date(fromDisplayText: "March 23", now: tuesday), day(2026, 3, 23))
        XCTAssertEqual(DateGrid.date(fromDisplayText: "march 2", now: tuesday), day(2026, 3, 2))
        XCTAssertNil(DateGrid.date(fromDisplayText: "February 31", now: tuesday))
        XCTAssertNil(DateGrid.date(fromDisplayText: "Tues", now: tuesday))
        XCTAssertNil(DateGrid.date(fromDisplayText: "Tuesday March", now: tuesday))
    }

    func testNaturalTextRoundTripsAcrossAYear() {
        for offset in -40...400 {
            let date = DateGrid.calendar.date(byAdding: .day, value: offset, to: day(2026, 3, 17)) ?? tuesday
            let text = DateGrid.displayText(for: date, now: tuesday)
            XCTAssertEqual(DateGrid.date(fromDisplayText: text, now: tuesday), date, text)
        }
    }

    func testParsingIsCaseInsensitiveAndTolerantOfPadding() {
        let expected = DateGrid.isoString(fromDisplayText: "March 3 2026")
        XCTAssertEqual(expected, "2026-03-03")
        XCTAssertEqual(DateGrid.isoString(fromDisplayText: "  march 3 2026 "), "2026-03-03")
    }

    /// `Calendar` rolls an overflowing day forward into the next month; the
    /// parser has to refuse it instead.
    func testRejectsOverflowAndNonDates() {
        XCTAssertNil(DateGrid.date(fromDisplayText: "February 31 2026"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "Marchtember 3 2026"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "March 3 26"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "March 2026"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "Tomorrow"))
        XCTAssertNil(DateGrid.date(fromDisplayText: nil))
    }

    /// The committed text is fixed English regardless of the device locale —
    /// the server reads one shape.
    func testMonthLabelAndTextAreNotLocalized() {
        XCTAssertEqual(DateGrid.monthLabel(for: DateMonthView(year: 2026, month: 3)), "March 2026")
        XCTAssertEqual(DateGrid.weekdayLabels.count, DateGrid.columnCount)
    }

    /// A date is identified by the day the user tapped on their own calendar,
    /// so its `YYYY-MM-DD` comes from local components — converting to UTC
    /// first would shift the date back a day west of Greenwich.
    func testIsoStringUsesLocalComponents() {
        let components = DateComponents(year: 2026, month: 3, day: 23, hour: 1)
        guard let date = DateGrid.calendar.date(from: components) else {
            XCTFail("could not build the fixture date")
            return
        }
        XCTAssertEqual(DateGrid.isoString(from: date), "2026-03-23")
    }
}

extension DateGridTests {
    func testDeclaredDateFormatsRoundTripWithoutChangingTheCalendarDay() throws {
        let date = try XCTUnwrap(DateGrid.calendar.date(from: DateComponents(year: 2028, month: 2, day: 29)))
        let cases = [
            ("YYYY-MM-DD", "2028-02-29"), ("YYYY-MM", "2028-02"), ("YYYY", "2028"),
            ("DD/MM/YYYY", "29/02/2028"), ("MM/DD/YYYY", "02/29/2028"),
            ("DD-MM-YYYY", "29-02-2028"), ("MM-DD-YYYY", "02-29-2028")
        ]
        for (format, expected) in cases {
            XCTAssertEqual(DateGrid.displayText(for: date, format: format), expected)
            let parsed = try XCTUnwrap(DateGrid.date(fromDisplayText: expected, format: format))
            XCTAssertEqual(DateGrid.displayText(for: parsed, format: format), expected)
        }
        XCTAssertNil(DateGrid.date(fromDisplayText: "29/02/2027", format: "DD/MM/YYYY"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "02/29/2028", format: "DD/MM/YYYY"))
        XCTAssertNil(DateGrid.date(fromDisplayText: "1/2/2028", format: "DD/MM/YYYY"))
    }

    func testCalendarOptionsCarryTheirParameterAndDeclaredFormat() throws {
        let options = DateGrid.options(
            for: .init(year: 2028, month: 2), parameter: "arrival", format: "DD/MM/YYYY"
        )
        let day = try XCTUnwrap(options.first { DateGrid.day(of: $0) == 29 })
        XCTAssertEqual(day.parameter, "arrival")
        XCTAssertEqual(day.text, "29/02/2028")
    }
}
