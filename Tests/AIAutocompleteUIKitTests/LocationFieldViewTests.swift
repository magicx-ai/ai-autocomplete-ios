import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The location body's seam: what it draws for each `LocationView`, and that
/// typing, taps, Return and the hardware keys come back out as the core's
/// calls. The search itself is the core's (`AIAutocompleteControllerLocationTests`).
@MainActor
final class LocationFieldViewTests: XCTestCase {

    private let places = [
        LocationPlace(id: "p1", name: "Seattle", secondary: "WA, USA"),
        LocationPlace(id: "p2", name: "London")
    ]

    private func makeField() -> LocationFieldView {
        let field = LocationFieldView(appearance: .default)
        field.frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        field.layoutIfNeeded()
        return field
    }

    func testDrawsOneRowPerPlaceWithTheHighlight() {
        let field = makeField()
        field.update(LocationView(query: "se", places: places, status: .done, highlighted: 1), widgetFocused: false)

        let visible = field.rows.filter { !$0.isHidden }
        XCTAssertEqual(visible.map { $0.nameLabel.text }, ["Seattle", "London"])
        XCTAssertEqual(visible[0].secondaryLabel.text, "WA, USA")
        XCTAssertTrue(visible[1].secondaryLabel.isHidden)
        XCTAssertTrue(visible[1].accessibilityTraits.contains(.selected))
        XCTAssertFalse(visible[0].accessibilityTraits.contains(.selected))
        XCTAssertEqual(field.body, .none)
    }

    func testRowsAreReusedAcrossRenders() {
        let field = makeField()
        field.update(LocationView(query: "se", places: places, status: .done, highlighted: 0), widgetFocused: false)
        let first = field.rows[0]

        let loading = LocationView(query: "sea", places: places, status: .loading, highlighted: -1)
        field.update(loading, widgetFocused: false)

        XCTAssertTrue(field.rows[0] === first, "a render mid-tap must not replace the pressed row")
    }

    func testBodyForEachStatus() {
        XCTAssertEqual(
            LocationFieldView.body(for: LocationView(query: "sea", places: [], status: .loading, highlighted: -1)),
            .loading
        )
        XCTAssertEqual(
            LocationFieldView.body(for: LocationView(query: "sea", places: [], status: .done, highlighted: -1)),
            .note(empty: true)
        )
        XCTAssertEqual(
            LocationFieldView.body(for: LocationView(query: "sea", places: [], status: .error, highlighted: -1)),
            .note(empty: false)
        )
        XCTAssertEqual(
            LocationFieldView.body(for: LocationView(query: " ", places: [], status: .idle, highlighted: -1)),
            .none
        )
    }

    func testTypingReportsTheQuery() {
        let field = makeField()
        var query: String?
        field.onQuery = { query = $0 }

        field.textField.text = "sea"
        field.textField.sendActions(for: .editingChanged)

        XCTAssertEqual(query, "sea")
    }

    func testATappedRowCommitsItsIndex() {
        let field = makeField()
        field.update(LocationView(query: "se", places: places, status: .done, highlighted: 0), widgetFocused: false)
        var committed: Int??
        field.onCommit = { committed = $0 }

        field.rows[1].sendActions(for: .touchUpInside)

        XCTAssertEqual(committed, .some(1))
    }

    func testReturnCommitsTheHighlightOrTheTypedText() {
        let field = makeField()
        var committed: Int??
        field.onCommit = { committed = $0 }

        XCTAssertFalse(field.textFieldShouldReturn(field.textField))

        XCTAssertEqual(committed, .some(nil))
        XCTAssertTrue(field.declined, "an answered field doesn't take focus back during the selection window")
    }

    func testARefusedAnswerKeepsTheFieldAndCommitsNothing() {
        let field = makeField()
        field.update(LocationView(query: "se", places: places, status: .done, highlighted: 0), widgetFocused: false)
        var committed: Int??
        field.onCommit = { committed = $0 }
        field.acceptsCommit = { false }

        field.rows[1].sendActions(for: .touchUpInside)
        XCTAssertFalse(field.textFieldShouldReturn(field.textField))

        XCTAssertNil(committed, "the selection window refuses the answer")
        XCTAssertFalse(field.declined, "the field keeps focus instead of handing it back unanswered")
    }

    func testBackspaceInAnEmptyFieldLeavesForTheInput() {
        let field = makeField()
        var focus: [Bool] = []
        field.onFocusChange = { focus.append($0) }

        field.textField.deleteBackward()

        XCTAssertTrue(field.declined)
        XCTAssertEqual(focus, [false])
    }

    func testTheWidgetLosingFocusForgetsADecline() {
        let field = makeField()
        field.textField.deleteBackward()
        XCTAssertTrue(field.declined)

        field.update(LocationView(query: "", places: [], status: .idle, highlighted: -1), widgetFocused: false)

        XCTAssertFalse(field.declined)
    }

    func testStringsAreLocalized() {
        XCTAssertEqual(UIStrings.locationSearch(language: "en-US"), "Search a city or address")
        XCTAssertEqual(UIStrings.locationNoResults(language: "de-DE"), "Keine Orte gefunden")
        XCTAssertEqual(UIStrings.locationUseTyped(language: "zh-Hant"), "按 Enter 使用你輸入的內容")
    }
}
