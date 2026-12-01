import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The date body is a system `UICalendarView`, so its month arithmetic, paging,
/// row heights and accessibility are Apple's to get right, not ours — testing
/// them here would be testing UIKit.
///
/// What IS ours is the seam: which month it opens on, which day it starts
/// selected, which days carry a reference mark, and that a change comes back
/// out as the option the SDK commits. That is what these cover.
@MainActor
final class DatePickerViewTests: XCTestCase {

    private func makePicker() -> DatePickerView {
        let picker = DatePickerView(appearance: .default)
        picker.frame = CGRect(x: 0, y: 0, width: 320, height: 360)
        picker.layoutIfNeeded()
        return picker
    }

    private func components(_ date: Date?) -> DateComponents {
        guard let date else { return DateComponents() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        return calendar.dateComponents([.year, .month, .day], from: date)
    }

    // MARK: - Opening state

    func testOpensOnTheDayTheParamAlreadyHolds() {
        let view = makePicker()
        view.update(month: DateMonthView(year: 2026, month: 9), selectedISO: "2026-09-05")

        let parts = components(view.selectedDate)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 9)
        XCTAssertEqual(parts.day, 5)
    }

    func testOpensOnTheMonthWhenNoDayIsKnown() {
        // The span's text couldn't be read, so the calendar shows the right
        // month with no day selected.
        let view = makePicker()
        view.update(month: DateMonthView(year: 2026, month: 9), selectedISO: nil)

        XCTAssertNil(view.selectedDate)
        XCTAssertEqual(view.visibleMonth, DateMonthView(year: 2026, month: 9))
    }

    func testNoMonthLeavesThePickerAlone() {
        let view = makePicker()
        view.update(month: DateMonthView(year: 2026, month: 9), selectedISO: "2026-09-05")
        let before = view.selectedDate

        view.update(month: nil, selectedISO: nil)

        XCTAssertEqual(view.selectedDate, before)
    }

    // MARK: - The commit seam

    func testAPickedDayBecomesTheOptionTheSDKCommits() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        // A year that is never the current one, so the committed text carries
        // it whatever day the suite runs on (DateGrid.displayText).
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2031, month: 3, day: 23)))

        let option = DatePickerView.option(for: date)

        // Canonical text, not a localised one: this is what reaches the server.
        XCTAssertEqual(option.text, "March 23 2031")
        XCTAssertTrue(option.isTappable)
        XCTAssertEqual(DateGrid.iso(of: option), "2031-03-23")
    }

    func testTheViewIsWiredToTheCalendarsSelection() throws {
        // Asserts the wiring rather than tapping a day, which a unit test
        // cannot do on the system calendar. What this catches is the selection
        // or its delegate going missing, which would leave the calendar unable
        // to report a pick at all.
        let view = makePicker()

        let selection = try XCTUnwrap(view.calendarView.selectionBehavior as? UICalendarSelectionSingleDate)
        XCTAssertTrue(selection.delegate === view)
        XCTAssertTrue(view.calendarView.delegate === view)
    }

    func testASingleDatePickCommitsAtOnce() throws {
        let view = makePicker()
        var committed: [SuggestionOption] = []
        view.onSelectOption = { committed.append($0) }
        view.update(month: .init(year: 2031, month: 3), selectedISO: "2031-03-23", parameter: "arrival",
                    type: .init(kind: "date", dateFormat: "YYYY-MM-DD"))

        let selection = try XCTUnwrap(view.calendarView.selectionBehavior as? UICalendarSelectionSingleDate)
        view.dateSelection(selection, didSelectDate: selection.selectedDate)

        XCTAssertEqual(committed.map(\.text), ["2031-03-23"])
    }

    // MARK: - Reference days

    func testAnotherAnswersDayCarriesAMarkAndTheSelectedDayDoesNot() {
        let view = makePicker()
        view.update(month: .init(year: 2031, month: 3), selectedISO: "2031-03-23",
                    references: ["2031-03-20", "2031-03-23"])

        let mark = { (day: Int) in
            view.calendarView(view.calendarView, decorationFor: DateComponents(year: 2031, month: 3, day: day))
        }
        XCTAssertNotNil(mark(20))
        XCTAssertNil(mark(23))
        XCTAssertNil(mark(21))
    }

    func testReferencesAreReplacedOnEachUpdate() {
        let view = makePicker()
        view.update(month: .init(year: 2031, month: 3), selectedISO: nil, references: ["2031-03-20"])
        view.update(month: .init(year: 2031, month: 3), selectedISO: nil, references: [])

        XCTAssertEqual(view.referenceISOs, [])
        XCTAssertNil(view.calendarView(view.calendarView, decorationFor: DateComponents(year: 2031, month: 3, day: 20)))
    }

    // MARK: - Layout

    func testReservedBandAddsToTheHeight() {
        let view = makePicker()
        view.update(month: DateMonthView(year: 2026, month: 3), selectedISO: nil)
        let bare = view.preferredHeight

        view.reservedBandInset = 24

        // The footer floats over the card's far edge, and a calendar can't
        // scroll under it — so the band has to be reserved as padding.
        XCTAssertEqual(view.preferredHeight, bare + 24, accuracy: 0.5)
    }
}

extension DatePickerViewTests {
    func testPickedDateUsesDeclaredFormatAndParameter() throws {
        let date = try XCTUnwrap(DateGrid.calendar.date(from: DateComponents(year: 2028, month: 2, day: 29)))
        let option = DatePickerView.option(
            for: date, parameter: "arrival", type: .init(kind: "date", dateFormat: "DD/MM/YYYY")
        )
        XCTAssertEqual(option.parameter, "arrival")
        XCTAssertEqual(option.text, "29/02/2028")
        XCTAssertEqual(DateGrid.iso(of: option), "2028-02-29")
    }

    func testRangeConfirmationCanPickTheSameDayTwice() throws {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test"))), client: CalendarTestClient()
        )
        let type = SuggestionType(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " to ")
        controller.suggestions = [.init(parameter: "travel", text: "Travel", required: true, options: [], type: type)]
        let view = makePicker()
        view.onSelectOption = { controller.selectOption($0) }
        view.update(month: .init(year: 2028, month: 2), selectedISO: "2028-02-29", parameter: "travel", type: type)
        XCTAssertFalse(view.confirmButton.isHidden)
        XCTAssertEqual(view.confirmButton.title(for: .normal), "Use start date")
        XCTAssertTrue((view.confirmButton.actions(forTarget: view, forControlEvent: .touchUpInside) ?? [])
            .contains("confirmDate"))
        view.confirmDate()
        XCTAssertTrue(controller.completedParams.isEmpty)
        view.update(month: .init(year: 2028, month: 2), selectedISO: "2028-02-29", parameter: "travel", type: type,
                    rangeStartISO: controller.dateRangeStartISO)
        XCTAssertEqual(view.confirmButton.title(for: .normal), "Use end date")
        view.confirmDate()
        XCTAssertEqual(controller.completedParams.first?.text, "2028-02-29 to 2028-02-29")
        controller.stop()
    }
}

private struct CalendarTestClient: AutocompleteClient {
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        throw AIAutocompleteError.cancelled
    }
}

extension DatePickerViewTests {
    func testRangeReEditOpensTheExistingEndAfterConfirmingStart() {
        let view = makePicker()
        let type = SuggestionType(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " to ")
        view.update(
            month: .init(year: 2028, month: 2), selectedISO: "2028-02-29", parameter: "travel",
            type: type, rangeStartISO: "2028-02-29", selectedEndISO: "2028-03-02"
        )
        let parts = components(view.selectedDate)
        XCTAssertEqual(parts.year, 2028)
        XCTAssertEqual(parts.month, 3)
        XCTAssertEqual(parts.day, 2)
    }
}

extension DatePickerViewTests {
    func testRangeLabelsUseAppearanceAndRefreshDuringSelection() throws {
        let view = makePicker()
        var appearance = AIAutocompleteAppearance(
            dateRangeStartPrompt: "Escolha a data inicial",
            dateRangeEndPrompt: "Escolha a data final",
            dateRangeStartButtonTitle: "Usar início",
            dateRangeEndButtonTitle: "Usar fim"
        )
        view.appearance = appearance
        let type = SuggestionType(kind: "date_range", dateFormat: "YYYY-MM-DD", separator: " to ")
        view.update(month: .init(year: 2028, month: 2), selectedISO: nil, type: type)
        let stack = try XCTUnwrap(view.subviews.compactMap { $0 as? UIStackView }.first)
        let prompt = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? UILabel }.first)
        XCTAssertEqual(prompt.text, "Escolha a data inicial")
        XCTAssertEqual(view.confirmButton.title(for: .normal), "Usar início")

        view.update(month: .init(year: 2028, month: 2), selectedISO: nil, type: type,
                    rangeStartISO: "2028-02-01")
        XCTAssertEqual(prompt.text, "Escolha a data final")
        XCTAssertEqual(view.confirmButton.title(for: .normal), "Usar fim")

        appearance.dateRangeEndPrompt = "Choose the last day"
        appearance.dateRangeEndButtonTitle = "Confirm last day"
        view.appearance = appearance
        XCTAssertEqual(prompt.text, "Choose the last day")
        XCTAssertEqual(view.confirmButton.title(for: .normal), "Confirm last day")
    }
}
