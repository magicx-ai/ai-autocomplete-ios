import XCTest
@testable import AIAutocompleteCore

/// Coverage for `removeCompletedParam(_:)`, the action behind a chip's "×"
/// (`Configuration.showChipRemove`). Mirrors the React SDK's `removeParam`.
@MainActor
final class AIAutocompleteControllerChipRemoveTests: XCTestCase {

    // MARK: - Fixtures

    private func makeParam(_ parameter: String, _ text: String) -> CompletedParamState {
        CompletedParamState(
            placeholder: "",
            parameter: parameter,
            text: text,
            suggestionParameter: parameter,
            suggestionPlaceholder: parameter,
            options: []
        )
    }

    /// A controller holding "Send Email to Bob at Noon" with three chips:
    /// Email [5, 10), Bob [14, 17) and Noon [21, 25).
    private func bootstrapWithThreeChips() -> (AIAutocompleteController, [CompletedParamState]) {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))),
            client: MockAutocompleteClient(default: .success(response))
        )
        let params = [makeParam("channel", "Email"), makeParam("person", "Bob"), makeParam("time", "Noon")]
        controller.completedParams = params
        controller.updateText("Send Email to Bob at Noon")
        return (controller, params)
    }

    // MARK: - Configuration

    func testShowChipRemoveDefaultsToOff() {
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        XCTAssertFalse(config.showChipRemove)
        let enabled = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), showChipRemove: true)
        XCTAssertTrue(enabled.showChipRemove)
    }

    // MARK: - Removal

    func testRemovingTheFirstChipTakesItsSeamSpace() {
        let (controller, params) = bootstrapWithThreeChips()
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email", "Bob", "Noon"])

        XCTAssertTrue(controller.removeCompletedParam(params[0].id))

        XCTAssertEqual(controller.text, "Send to Bob at Noon")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Bob", "Noon"])
        XCTAssertEqual(controller.caretOffset, 5)
        XCTAssertNil(controller.editingParam, "the tap never leaves a chip open for re-edit")
        controller.stop()
    }

    func testRemovingAMiddleChipLeavesItsNeighboursInPlace() {
        let (controller, params) = bootstrapWithThreeChips()

        XCTAssertTrue(controller.removeCompletedParam(params[1].id))

        XCTAssertEqual(controller.text, "Send Email to at Noon")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email", "Noon"])
        XCTAssertEqual(controller.caretOffset, 14)
        XCTAssertNil(controller.editingParam)
        controller.stop()
    }

    func testRemovingTheLastChipParksTheCaretWhereItBegan() {
        let (controller, params) = bootstrapWithThreeChips()

        XCTAssertTrue(controller.removeCompletedParam(params[2].id))

        XCTAssertEqual(controller.text, "Send Email to Bob at ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email", "Bob"])
        XCTAssertEqual(controller.caretOffset, 21)
        controller.stop()
    }

    func testRemovalMatchesBackspaceOnTheSelectedChip() {
        let (tapped, tappedParams) = bootstrapWithThreeChips()
        let (keyed, keyedParams) = bootstrapWithThreeChips()

        tapped.removeCompletedParam(tappedParams[1].id)
        keyed.startEditingParam(keyedParams[1].id)
        keyed.removeEditingParam()

        XCTAssertEqual(tapped.text, keyed.text)
        XCTAssertEqual(tapped.caretOffset, keyed.caretOffset)
        XCTAssertEqual(tapped.completedParams.map(\.text), keyed.completedParams.map(\.text))
        tapped.stop()
        keyed.stop()
    }

    // MARK: - Removal during a re-edit

    func testRemovingTheChipBeingReEditedRemovesIt() {
        let (controller, params) = bootstrapWithThreeChips()
        controller.startEditingParam(params[1].id)

        XCTAssertTrue(controller.removeCompletedParam(params[1].id))

        XCTAssertEqual(controller.text, "Send Email to at Noon")
        XCTAssertNil(controller.editingParam)
        XCTAssertNil(controller.editingAnchor)
        controller.stop()
    }

    func testRemovingAnotherChipClosesTheOpenReEditFirst() {
        let (controller, params) = bootstrapWithThreeChips()
        controller.startEditingParam(params[2].id)

        XCTAssertTrue(controller.removeCompletedParam(params[0].id))

        XCTAssertEqual(controller.text, "Send to Bob at Noon")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Bob", "Noon"])
        XCTAssertNil(controller.editingParam, "the re-edit on Noon closed; its chip stays")
        XCTAssertNil(controller.editingTail)
        controller.stop()
    }

    func testAnUnknownChipIsANoOp() {
        let (controller, _) = bootstrapWithThreeChips()

        XCTAssertFalse(controller.removeCompletedParam(UUID()))

        XCTAssertEqual(controller.text, "Send Email to Bob at Noon")
        XCTAssertEqual(controller.completedParams.count, 3)
        controller.stop()
    }
}
