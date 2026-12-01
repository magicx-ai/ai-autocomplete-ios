import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The multi_select Done row and the option checkbox: the native half of the
/// web SDK's `.magicx-aia-multi-done` and `.magicx-aia-checkbox`.
@MainActor
final class MultiSelectDoneViewTests: XCTestCase {

    func testDoneReportsATapAndReadsTheLocalizedTitle() {
        let row = MultiSelectDoneView(appearance: .default)
        row.frame = CGRect(x: 0, y: 0, width: 320, height: MultiSelectDoneView.Metrics.rowHeight)
        row.layoutIfNeeded()
        var tapped = false
        row.onDone = { tapped = true }

        row.button.sendActions(for: .touchUpInside)

        XCTAssertTrue(tapped)
        XCTAssertEqual(row.button.configuration?.title, UIStrings.done())
        XCTAssertEqual(row.button.frame.height, MultiSelectDoneView.Metrics.buttonHeight, accuracy: 0.5)
    }

    func testDoneSpansTheRowInTheDoneColors() {
        let row = MultiSelectDoneView(appearance: .default)
        row.frame = CGRect(x: 0, y: 0, width: 320, height: MultiSelectDoneView.Metrics.rowHeight)
        row.layoutIfNeeded()
        row.button.setNeedsUpdateConfiguration()
        row.button.updateConfiguration()
        let insets = MultiSelectDoneView.Metrics.insets

        XCTAssertEqual(row.button.frame.minX, insets.left, accuracy: 0.5)
        XCTAssertEqual(row.button.frame.width, 320 - insets.left - insets.right, accuracy: 0.5)
        XCTAssertEqual(
            row.button.configuration?.background.backgroundColor,
            AIAutocompleteAppearance.default.doneBackgroundColor)
        XCTAssertEqual(
            row.button.configuration?.baseForegroundColor,
            AIAutocompleteAppearance.default.doneTextColor)
    }

    func testDoneTakesItsFitWidthWithinTheMinimumAndTheRow() {
        let row = MultiSelectDoneView(appearance: .default)
        row.frame = CGRect(x: 0, y: 0, width: 320, height: MultiSelectDoneView.Metrics.rowHeight)
        let insets = MultiSelectDoneView.Metrics.insets

        row.fitWidth = 180
        row.layoutIfNeeded()
        XCTAssertEqual(row.button.frame.minX, insets.left, accuracy: 0.5)
        XCTAssertEqual(row.button.frame.width, 180, accuracy: 0.5)

        row.fitWidth = 40
        row.layoutIfNeeded()
        XCTAssertEqual(row.button.frame.width, MultiSelectDoneView.Metrics.minWidth, accuracy: 0.5)

        row.fitWidth = 900
        row.layoutIfNeeded()
        XCTAssertEqual(row.button.frame.width, 320 - insets.left - insets.right, accuracy: 0.5)

        row.fitWidth = nil
        row.layoutIfNeeded()
        XCTAssertEqual(row.button.frame.width, 320 - insets.left - insets.right, accuracy: 0.5)
    }

    func testWidestOptionExtentFollowsTheLongestOption() {
        func extent(_ texts: [String]) -> CGFloat? {
            let grid = SuggestionGridView(appearance: .default)
            grid.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
            grid.update(
                options: texts.map { SuggestionOption(text: $0, isTappable: true) },
                isLoading: false, picked: [])
            grid.layoutIfNeeded()
            return grid.widestOptionExtent
        }
        let short = try? XCTUnwrap(extent(["Red", "Blue"]))
        let long = try? XCTUnwrap(extent(["Red", "Blue", "Midnight navy blue"]))

        XCTAssertNotNil(short)
        XCTAssertNotNil(long)
        XCTAssertGreaterThan(long ?? 0, short ?? 0)
        XCTAssertLessThanOrEqual(long ?? 0, 360)
    }

    func testGridReportsAnExtentChangeForANewListOfTheSameLength() {
        let grid = SuggestionGridView(appearance: .default)
        grid.frame = CGRect(x: 0, y: 0, width: 360, height: 300)
        grid.update(
            options: ["Red", "Blue"].map { SuggestionOption(text: $0, isTappable: true) },
            isLoading: false, picked: [])
        grid.layoutIfNeeded()
        var reports = 0
        grid.onOptionExtentChange = { reports += 1 }

        grid.update(
            options: ["Red", "Midnight navy blue"].map { SuggestionOption(text: $0, isTappable: true) },
            isLoading: false, picked: [])
        XCTAssertEqual(reports, 1)

        grid.update(
            options: ["Red", "Midnight navy blue"].map { SuggestionOption(text: $0, isTappable: true) },
            isLoading: false, picked: [])
        XCTAssertEqual(reports, 1, "an identical re-render is inert")
    }

    func testTimeWheelDoneUsesTheSameDoneColors() {
        let wheel = TimeWheelView(appearance: .default)
        wheel.frame = CGRect(x: 0, y: 0, width: 320, height: 280)
        wheel.layoutIfNeeded()
        wheel.doneButton.setNeedsUpdateConfiguration()
        wheel.doneButton.updateConfiguration()

        XCTAssertEqual(
            wheel.doneButton.configuration?.background.backgroundColor,
            AIAutocompleteAppearance.default.doneBackgroundColor)
        XCTAssertEqual(
            wheel.doneButton.configuration?.baseForegroundColor,
            AIAutocompleteAppearance.default.doneTextColor)
    }

    func testAPickedCheckboxIsASolidConfirmFillWithAContrastingTick() {
        let cell = SuggestionCell(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        cell.configure(with: SuggestionOption(text: "Red", isTappable: true), appearance: .default)

        cell.setChecked(true)

        XCTAssertEqual(cell.checkbox.backgroundColor, AIAutocompleteAppearance.default.confirmBackgroundColor)
        XCTAssertEqual(
            cell.checkmark.strokeColor,
            AIAutocompleteAppearance.default.confirmTextColor.resolvedColor(with: cell.traitCollection).cgColor)
    }

    func testDoneColorsAreSoftBlueGrayOnLightAndTheConfirmGreyOnDark() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let appearance = AIAutocompleteAppearance.default

        XCTAssertEqual(
            appearance.doneBackgroundColor.resolvedColor(with: light),
            UIColor(red: 228 / 255, green: 232 / 255, blue: 240 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.doneTextColor.resolvedColor(with: light),
            UIColor(red: 42 / 255, green: 49 / 255, blue: 80 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.doneBackgroundColor.resolvedColor(with: dark),
            appearance.confirmBackgroundColor.resolvedColor(with: dark))
        XCTAssertEqual(
            appearance.doneTextColor.resolvedColor(with: dark),
            appearance.confirmTextColor.resolvedColor(with: dark))
    }

    func testDoneIs44PointsTallInBothPickers() {
        XCTAssertEqual(MultiSelectDoneView.Metrics.buttonHeight, 44)
        let row = MultiSelectDoneView(appearance: .default)
        row.frame = CGRect(x: 0, y: 0, width: 320, height: MultiSelectDoneView.Metrics.rowHeight)
        row.layoutIfNeeded()
        XCTAssertEqual(row.button.frame.height, 44, accuracy: 0.5)

        let wheel = TimeWheelView(appearance: .default)
        wheel.frame = CGRect(x: 0, y: 0, width: 320, height: 280)
        wheel.layoutIfNeeded()
        XCTAssertEqual(wheel.doneButton.frame.height, 44, accuracy: 0.5)
    }

    func testConfirmColorsAreNearBlackOnLightAndASoftGreyOnDark() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        let fill = AIAutocompleteAppearance.default.confirmBackgroundColor

        let nearBlack = UIColor(red: 38 / 255, green: 38 / 255, blue: 38 / 255, alpha: 1)
        let grey = UIColor(red: 166 / 255, green: 166 / 255, blue: 166 / 255, alpha: 1)

        XCTAssertEqual(fill.resolvedColor(with: light), nearBlack)
        XCTAssertEqual(fill.resolvedColor(with: dark), grey)
    }

    func testCheckboxShowsOnlyForAMultiSelectRowAndTicksWhenPicked() {
        let cell = SuggestionCell(frame: CGRect(x: 0, y: 0, width: 300, height: 44))
        cell.configure(with: SuggestionOption(text: "Red", isTappable: true), appearance: .default)

        cell.setChecked(nil)
        XCTAssertTrue(cell.checkbox.isHidden)

        cell.setChecked(false)
        XCTAssertFalse(cell.checkbox.isHidden)
        XCTAssertTrue(cell.checkmark.isHidden)
        XCTAssertFalse(cell.accessibilityTraits.contains(.selected))

        cell.setChecked(true)
        XCTAssertFalse(cell.checkmark.isHidden)
        XCTAssertEqual(cell.checkmark.lineCap, .round)
        XCTAssertTrue(cell.accessibilityTraits.contains(.selected))
    }

    func testRowsWithACheckboxWrapInTheNarrowerTextBox() {
        let font = UIFont.systemFont(ofSize: 17)
        let option = SuggestionOption(text: "word word word", isTappable: true)
        // A column that fits the text on one line with a point to spare, so
        // only the checkbox deduction can push it onto a second line.
        let textWidth = ceil((option.text as NSString).size(withAttributes: [.font: font]).width)
        let columnWidth = textWidth + SuggestionCell.textHorizontalInset * 2 + 1
        let plain = SuggestionGridView.lineCount(for: option, font: font, columnWidth: columnWidth)
        let boxed = SuggestionGridView.lineCount(
            for: option, font: font, columnWidth: columnWidth, checkbox: true
        )

        XCTAssertEqual(plain, 1)
        XCTAssertGreaterThan(boxed, plain)
    }

    func testAHintRowGetsNoCheckboxWhileAPickableRowDoes() {
        let pickable = SuggestionOption(text: "Red", isTappable: true)
        let hint = SuggestionOption(text: "or type something else…", isTappable: false)

        XCTAssertNil(SuggestionGridView.checkboxState(for: pickable, picked: nil))
        XCTAssertNil(SuggestionGridView.checkboxState(for: hint, picked: nil))
        XCTAssertNil(SuggestionGridView.checkboxState(for: hint, picked: ["or type something else…"]))
        XCTAssertEqual(SuggestionGridView.checkboxState(for: pickable, picked: []), false)
        XCTAssertEqual(SuggestionGridView.checkboxState(for: pickable, picked: ["Red"]), true)
    }
}
