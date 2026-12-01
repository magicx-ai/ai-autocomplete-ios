import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The time body is a system `UIDatePicker` wheel, so its scrolling, detents
/// and accessibility are Apple's. What is ours is the seam: the time it shows,
/// that a turn comes back out as minutes past midnight, and that Done and the
/// keyboard reach the controller.
@MainActor
final class TimeWheelViewTests: XCTestCase {

    private func makeWheel() -> TimeWheelView {
        let wheel = TimeWheelView(appearance: .default)
        wheel.frame = CGRect(x: 0, y: 0, width: 320, height: 280)
        wheel.layoutIfNeeded()
        return wheel
    }

    func testShowsTheControllersTime() {
        let wheel = makeWheel()
        wheel.update(TimeView(minutes: 19 * 60 + 30, isTouched: false))

        XCTAssertEqual(TimeWheelView.minutes(of: wheel.picker.date), 19 * 60 + 30)
    }

    func testClockReadingsRoundTrip() {
        for minutes in [0, 5, 12 * 60, 23 * 60 + 55] {
            XCTAssertEqual(TimeWheelView.minutes(of: TimeWheelView.date(minutes: minutes)), minutes)
        }
    }

    func testATurnReportsMinutesPastMidnight() {
        let wheel = makeWheel()
        var reported: Int?
        wheel.onTurn = { reported = $0 }

        wheel.picker.date = TimeWheelView.date(minutes: 7 * 60 + 15)
        wheel.picker.sendActions(for: .valueChanged)

        XCTAssertEqual(reported, 7 * 60 + 15)
    }

    func testDoneReportsACommit() {
        let wheel = makeWheel()
        var done = false
        wheel.onDone = { done = true }

        wheel.doneButton.sendActions(for: .touchUpInside)

        XCTAssertTrue(done)
    }

    func testWheelsStepByTheCoresMinuteStep() {
        XCTAssertEqual(makeWheel().picker.minuteInterval, TimeOfDay.stepMinutes)
    }

    func testDoneAndTimeLabelAreLocalized() {
        XCTAssertEqual(UIStrings.done(language: "en-US"), "Done")
        XCTAssertEqual(UIStrings.done(language: "de-DE"), "Fertig")
        XCTAssertEqual(UIStrings.timeLabel(language: "pt-PT"), "Horário")
        XCTAssertEqual(UIStrings.timeLabel(language: "zh-Hant"), "時間")
    }
}
