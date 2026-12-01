import XCTest
@testable import AIAutocompleteCore

final class DateValueFormatTests: XCTestCase {
    func testRangeReadsExactSeparatorsIncludingDateDelimiters() throws {
        let cases = [
            ("YYYY-MM-DD", "-", "2028-02-29-2028-03-02"),
            ("DD/MM/YYYY", " to ", "29/02/2028 to 02/03/2028"),
            ("YYYY-MM", " / ", "2028-02 / 2028-03"),
            ("YYYY", " through ", "2027 through 2028")
        ]
        for (format, separator, value) in cases {
            let type = SuggestionType(kind: "date_range", dateFormat: format, separator: separator)
            let range = try XCTUnwrap(DateValueFormat.range(from: value, type: type))
            XCTAssertLessThanOrEqual(range.0, range.1)
            XCTAssertEqual(DateGrid.displayText(for: range.0, format: format)
                + separator + DateGrid.displayText(for: range.1, format: format), value)
        }
    }

    func testRangeRejectsWrongSeparatorsInvalidDatesAndReversedEndpoints() {
        let type = SuggestionType(kind: "date_range", dateFormat: "DD/MM/YYYY", separator: " to ")
        for value in ["29/02/2028to02/03/2028", "29/02/2027 to 02/03/2027", "02/03/2028 to 29/02/2028"] {
            XCTAssertNil(DateValueFormat.range(from: value, type: type))
        }
    }
}

extension DateValueFormatTests {
    func testFormattingAndParsingRemainCorrectWhenTimeZonesAlternate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let instant = try XCTUnwrap(calendar.date(from: DateComponents(year: 2028, month: 2, day: 29, hour: 16)))
        let zones = [
            (try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")), "2028-02-29"),
            (try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")), "2028-03-01")
        ]
        for _ in 0..<3 {
            for (zone, expected) in zones {
                XCTAssertEqual(DateValueFormat.text(for: instant, format: "YYYY-MM-DD", timeZone: zone), expected)
                let parsed = try XCTUnwrap(DateValueFormat.date(from: expected, format: "YYYY-MM-DD", timeZone: zone))
                XCTAssertEqual(DateValueFormat.text(for: parsed, format: "YYYY-MM-DD", timeZone: zone), expected)
            }
        }
    }

    func testConcurrentFormattingAndParsingKeepEachCallsTimeZone() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let instant = try XCTUnwrap(calendar.date(from: DateComponents(year: 2028, month: 2, day: 29, hour: 16)))
        let zones = [
            (try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles")), "2028-02-29"),
            (try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo")), "2028-03-01")
        ]
        await withTaskGroup(of: (String?, String?, String).self) { group in
            for index in 0..<100 {
                let (zone, expected) = zones[index % zones.count]
                group.addTask {
                    let text = DateValueFormat.text(for: instant, format: "YYYY-MM-DD", timeZone: zone)
                    let date = DateValueFormat.date(from: expected, format: "YYYY-MM-DD", timeZone: zone)
                    let roundTrip = date.flatMap {
                        DateValueFormat.text(for: $0, format: "YYYY-MM-DD", timeZone: zone)
                    }
                    return (text, roundTrip, expected)
                }
            }
            for await (text, roundTrip, expected) in group {
                XCTAssertEqual(text, expected)
                XCTAssertEqual(roundTrip, expected)
            }
        }
    }
}
