import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The "×" that ends a completed chip (`Configuration.showChipRemove`).
@MainActor
final class PillTextViewChipRemoveTests: XCTestCase {

    private struct Harness {
        let controller: AIAutocompleteController
        let view: PillTextView
        let params: [CompletedParamState]
    }

    private func makeParam(_ parameter: String, _ text: String) -> CompletedParamState {
        CompletedParamState(
            placeholder: "[\(parameter)]",
            parameter: parameter,
            text: text,
            suggestionParameter: parameter,
            suggestionPlaceholder: "[\(parameter)]",
            options: []
        )
    }

    /// "Send Email to Bob at Noon" with three completed chips, laid out.
    private func makeHarness(showChipRemove: Bool) async -> Harness {
        let controller = AIAutocompleteController(
            configuration: .init(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), showChipRemove: showChipRemove))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
        let params = [makeParam("type", "Email"), makeParam("who", "Bob"), makeParam("when", "Noon")]
        controller.setFocused(true)
        controller.completedParams = params
        controller.updateText("Send Email to Bob at Noon")
        await settle(view)
        return Harness(controller: controller, view: view, params: params)
    }

    private func settle(_ view: PillTextView) async {
        try? await Task.sleep(for: .milliseconds(60))
        view.layoutIfNeeded()
    }

    private func kern(in view: PillTextView, at index: Int) -> CGFloat {
        view.attributedText.attribute(.kern, at: index, effectiveRange: nil) as? CGFloat ?? 0
    }

    // MARK: - Rendering

    func testFlagOffDrawsNoRemoveButtonsAndReservesNoRoom() async {
        let harness = await makeHarness(showChipRemove: false)

        XCTAssertFalse(harness.view.chipRemoveEnabled)
        XCTAssertTrue(harness.view.chipRemoveButtons.isEmpty)
        XCTAssertTrue(harness.view.chipRemoveActions.isEmpty)
        // "Email" ends at offset 10; a chip followed by a space reserves nothing.
        XCTAssertEqual(kern(in: harness.view, at: 9), 0)
    }

    func testFlagOnPutsOneButtonAfterEachCompletedChipInsideItsCapsule() async throws {
        let off = await makeHarness(showChipRemove: false)
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        let room = PillTextView.chipRemoveRoom(for: .default)

        XCTAssertEqual(view.chipRemoveButtons.count, 3)
        XCTAssertEqual(kern(in: view, at: 9), room, "room is reserved as kern, never as a character")
        XCTAssertEqual(view.text, off.view.text, "offsets are untouched")

        for (index, param) in harness.params.enumerated() {
            let button = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == param.id })
            let glyphs = try XCTUnwrap(view.lineRects(forParamID: param.id).last)
            let plain = try XCTUnwrap(off.view.lineRects(forParamID: off.params[index].id).last)
            XCTAssertEqual(glyphs.width, plain.width, accuracy: 0.5, "the chip's own glyphs measure the same")
            let cross = view.chipRemoveRect(after: glyphs)
            XCTAssertEqual(cross.minX, glyphs.maxX + 5, accuracy: 0.01)
            XCTAssertTrue(button.frame.contains(cross), "the tap target covers the mark")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "a touch-sized target on a one-line input")
            XCTAssertGreaterThan(button.frame.minX, glyphs.maxX, "the chip's last glyph keeps its own tap")
            XCTAssertFalse(button.isAccessibilityElement)
        }
        // The first chip's glyphs start where they do without the flag: only
        // what follows a chip moves.
        let first = try XCTUnwrap(view.lineRects(forParamID: harness.params[0].id).first)
        let plainFirst = try XCTUnwrap(off.view.lineRects(forParamID: off.params[0].id).first)
        XCTAssertEqual(first.minX, plainFirst.minX, accuracy: 0.5)
        XCTAssertEqual(first.maxX, plainFirst.maxX, accuracy: 0.5)
        // ...and the second chip sits further right by exactly one chip's room.
        let second = try XCTUnwrap(view.lineRects(forParamID: harness.params[1].id).first)
        let plainSecond = try XCTUnwrap(off.view.lineRects(forParamID: off.params[1].id).first)
        XCTAssertEqual(second.minX - plainSecond.minX, room, accuracy: 0.5)
    }

    func testTheMarkSitsClearOfTheNextWord() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        let glyphs = try XCTUnwrap(view.lineRects(forParamID: harness.params[0].id).last)
        let cross = view.chipRemoveRect(after: glyphs)
        // "to" follows the first chip at offsets 11..<13.
        let start = try XCTUnwrap(view.position(from: view.beginningOfDocument, offset: 11))
        let end = try XCTUnwrap(view.position(from: start, offset: 2))
        let range = try XCTUnwrap(view.textRange(from: start, to: end))
        XCTAssertGreaterThanOrEqual(view.firstRect(for: range).minX, cross.maxX)
    }

    func testIdentifiedSpansAndNonHighlightEmphasisGetNoButton() async {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), showChipRemove: true))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th")
        controller.identifiedParams = [IdentifiedParamState(parameter: "travel_date", text: "september 5th")]
        controller.refreshSegments()
        await settle(view)
        XCTAssertTrue(view.chipRemoveButtons.isEmpty, "only completed chips carry the mark")

        var bold = AIAutocompleteAppearance.default
        bold.completedParamEmphasis = .bold
        let plain = PillTextView(controller: controller, appearance: bold)
        XCTAssertFalse(plain.chipRemoveEnabled, "no capsule to sit in")
    }

    func testReservingRoomAddsToAnExistingReserveAndSkipsOtherRuns() {
        let id = UUID()
        let text = NSMutableAttributedString(string: "a Email b")
        text.addAttribute(.pillParamID, value: id, range: NSRange(location: 2, length: 5))
        text.addAttribute(.kern, value: CGFloat(3), range: NSRange(location: 6, length: 1))
        text.addAttribute(.identifiedParamID, value: UUID(), range: NSRange(location: 8, length: 1))

        let reserved = PillTextView.reservingChipRemoveRoom(10, in: text)

        XCTAssertEqual(reserved.string, text.string)
        XCTAssertEqual(reserved.attribute(.kern, at: 6, effectiveRange: nil) as? CGFloat, 13)
        XCTAssertNil(reserved.attribute(.kern, at: 5, effectiveRange: nil))
        XCTAssertNil(reserved.attribute(.kern, at: 8, effectiveRange: nil))
    }

    // MARK: - Tapping

    func testTappingTheButtonRemovesItsChipWithoutStartingAReEdit() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        let button = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == harness.params[1].id })

        XCTAssertTrue(view.hitTest(CGPoint(x: button.frame.midX, y: button.frame.midY), with: nil) === button)
        button.sendActions(for: .touchUpInside)
        await settle(view)

        XCTAssertEqual(harness.controller.text, "Send Email to at Noon")
        XCTAssertEqual(harness.controller.completedParams.map(\.text), ["Email", "Noon"])
        XCTAssertNil(harness.controller.editingParam)
        XCTAssertTrue(harness.controller.isFocused, "focus is left alone")
        XCTAssertEqual(view.selectedRange, NSRange(location: 14, length: 0), "the caret parks where the chip began")
        XCTAssertEqual(Set(view.chipRemoveButtons.map(\.paramID)), [harness.params[0].id, harness.params[2].id])
    }

    func testATapTheViewsOwnRecognizerReportsOnTheMarkRemovesInsteadOfReEditing() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        let button = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == harness.params[0].id })

        view.handleTap(at: CGPoint(x: button.frame.midX, y: button.frame.midY))
        await settle(view)

        XCTAssertEqual(harness.controller.text, "Send to Bob at Noon")
        XCTAssertNil(harness.controller.editingParam)
    }

    func testTheButtonKeepsTheTextViewsTapRecognizersFromBeginning() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let button = try XCTUnwrap(harness.view.chipRemoveButtons.first)

        let foreign = UITapGestureRecognizer()
        harness.view.addGestureRecognizer(foreign)
        XCTAssertFalse(button.gestureRecognizerShouldBegin(foreign))
        let own = UITapGestureRecognizer()
        button.addGestureRecognizer(own)
        XCTAssertTrue(button.gestureRecognizerShouldBegin(own))
    }

    func testRemovingWhileAnotherChipIsBeingReEditedClosesTheReEdit() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        harness.controller.startEditingParam(harness.params[0].id)
        await settle(view)
        XCTAssertEqual(harness.controller.editingParam?.id, harness.params[0].id)

        let button = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == harness.params[2].id })
        button.sendActions(for: .touchUpInside)
        await settle(view)

        XCTAssertNil(harness.controller.editingParam)
        XCTAssertEqual(harness.controller.text, "Send Email to Bob at ")
        XCTAssertEqual(harness.controller.completedParams.map(\.text), ["Email", "Bob"])
    }

    func testTouchUpOutsideRemovesNothing() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let button = try XCTUnwrap(harness.view.chipRemoveButtons.first)

        button.sendActions(for: .touchUpOutside)
        button.sendActions(for: .touchDown)
        button.sendActions(for: .touchCancel)

        XCTAssertEqual(harness.controller.text, "Send Email to Bob at Noon")
        XCTAssertEqual(harness.controller.completedParams.count, 3)
    }

    func testATapOnTheChipsLastLetterStillReEditsIt() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        let glyphs = try XCTUnwrap(view.lineRects(forParamID: harness.params[1].id).last)

        // Inside the "b" of "Bob", a point short of the glyphs' trailing edge.
        let point = CGPoint(x: glyphs.maxX - 1, y: glyphs.midY)
        XCTAssertFalse(view.hitTest(point, with: nil) is ChipRemoveButton)
        view.handleTap(at: point)

        XCTAssertEqual(harness.controller.editingParam?.id, harness.params[1].id)
        XCTAssertEqual(harness.controller.text, "Send Email to Bob at Noon")
    }

    func testLeavingHighlightEmphasisDropsTheButtonsAndTheirRoom() async {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view
        XCTAssertEqual(view.chipRemoveButtons.count, 3)
        XCTAssertEqual(kern(in: view, at: 9), PillTextView.chipRemoveRoom(for: .default))

        // `Configuration` is fixed for a controller's life, so the emphasis is
        // what turns the mark off (and back on) under a live view.
        var bold = AIAutocompleteAppearance.default
        bold.completedParamEmphasis = .bold
        view.appearance = bold
        await settle(view)
        XCTAssertTrue(view.chipRemoveButtons.isEmpty)
        XCTAssertTrue(view.chipRemoveActions.isEmpty)
        XCTAssertEqual(kern(in: view, at: 9), 0)

        view.appearance = .default
        await settle(view)
        XCTAssertEqual(view.chipRemoveButtons.count, 3)
    }

    func testTwoChipsSideBySideEachKeepTheirMarkInsideTheirOwnCapsule() async throws {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), showChipRemove: true))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
        let params = [makeParam("who", "Bob"), makeParam("also", "Bob")]
        controller.setFocused(true)
        controller.completedParams = params
        controller.updateText("Bob Bob")
        await settle(view)

        let pad = AIAutocompleteAppearance.default.completedParamHorizontalPadding
        let entries = PillTextView.trimmingSameLineCollisions(
            view.chipEntries(pad: pad, restingChips: true, icons: [:]), pad: pad)
        XCTAssertEqual(entries.count, 2)
        for entry in entries {
            let cross = try XCTUnwrap(entry.removeRect)
            XCTAssertGreaterThanOrEqual(cross.minX, entry.rect.minX)
            XCTAssertLessThanOrEqual(cross.maxX, entry.rect.maxX, "the mark stays inside its capsule after trimming")
        }
        XCTAssertLessThanOrEqual(entries[0].rect.maxX, entries[1].rect.minX, "the capsules do not overlap")
        let first = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == params[0].id })
        let second = try XCTUnwrap(view.chipRemoveButtons.first { $0.paramID == params[1].id })
        XCTAssertFalse(first.frame.intersects(second.frame))

        // Identical text: the second chip's mark removes the second chip.
        second.sendActions(for: .touchUpInside)
        await settle(view)
        XCTAssertEqual(controller.completedParams.map(\.id), [params[0].id])
        XCTAssertEqual(controller.text, "Bob ", "as Backspace at the trailing chip leaves it")
    }

    func testAMultiSelectGroupChipCarriesOneMarkThatRemovesTheWholeGroup() async throws {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), showChipRemove: true))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
        let group = UUID()
        let members = ["Red", "Blue"].map { text in
            CompletedParamState(
                placeholder: "", parameter: "colors", text: text, suggestionParameter: "colors",
                suggestionPlaceholder: "[colors]", options: [], group: group)
        }
        controller.setFocused(true)
        controller.completedParams = members
        controller.updateText("Wear Red, Blue today")
        await settle(view)

        XCTAssertEqual(view.chipRemoveButtons.count, 1, "one chip, one mark")
        XCTAssertEqual(view.chipRemoveActions.map(\.name), ["Remove Red, Blue"])
        let button = try XCTUnwrap(view.chipRemoveButtons.first)
        button.sendActions(for: .touchUpInside)
        await settle(view)

        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.text, "Wear today")
    }

    // MARK: - Accessibility

    func testEachChipOffersARemoveAction() async throws {
        let harness = await makeHarness(showChipRemove: true)
        let view = harness.view

        XCTAssertEqual(
            Set(view.chipRemoveActions.map(\.name)), ["Remove Email", "Remove Bob", "Remove Noon"])
        let names = (view.accessibilityCustomActions ?? []).map(\.name)
        XCTAssertTrue(names.contains("Remove Bob"))

        let action = try XCTUnwrap(view.chipRemoveActions.first { $0.name == "Remove Noon" })
        XCTAssertEqual(action.actionHandler?(action), true)
        XCTAssertEqual(harness.controller.completedParams.map(\.text), ["Email", "Bob"])
    }
}
