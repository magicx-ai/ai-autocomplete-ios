import XCTest
@testable import AIAutocompleteCore

/// Words the server recognized as another question's answer stay out of the
/// open location field, also while `commitOnWordEnd` holds their chip back
/// until the word ends. Mirrors the JS SDK's
/// `tests/location/locationRecognized.test.ts`.
@MainActor
final class AIAutocompleteControllerLocationRecognizedTests: XCTestCase {

    private let paris = LocationPlace(id: "p-par", name: "Paris", secondary: "France")
    private let typed = "book a flight to paris"

    private var origin: Suggestion {
        Suggestion(
            parameter: "origin", text: "[origin]", required: true, options: [],
            type: .init(kind: "location"), leadIn: "from")
    }

    private func response(input: [InputItem] = []) -> AutocompleteResponse {
        AutocompleteResponse(
            data: .init(rawQuery: "", input: input, suggestions: [origin], isReady: true),
            meta: .init(requestId: "r", requestAt: "2026-11-13T00:00:00Z"))
    }

    /// "paris" recognized as the destination while the origin is asked.
    private var recognized: AutocompleteResponse {
        response(input: [
            InputItem(parameter: "text", text: "book a flight to ", state: .completed, source: .selected),
            InputItem(parameter: "destination", text: "paris", state: .completed, source: .identified)
        ])
    }

    private func bootstrap(commitOnWordEnd: Bool) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(recognized))
        await mock.enqueue(.success(response()))
        await mock.setLocationOutcome(.success([paris]))
        var config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        config.commitOnWordEnd = commitOnWordEnd
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await settle(milliseconds: 15)
        controller.setFocused(true)
        return (controller, mock)
    }

    private func settle(milliseconds: Int = 400) async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private func type(_ text: String, into controller: AIAutocompleteController) {
        for end in text.indices {
            controller.updateText(String(text[...end]))
        }
    }

    func testAPlaceRecognizedAsAnotherAnswerLeavesTheField() async {
        let (controller, _) = await bootstrap(commitOnWordEnd: false)

        type(typed, into: controller)
        await settle()

        XCTAssertEqual(controller.identifiedParams.map(\.parameter), ["destination"])
        XCTAssertEqual(controller.locationView?.query, "")
    }

    func testAPlaceHeldUntilItsWordEndsLeavesTheField() async {
        let (controller, _) = await bootstrap(commitOnWordEnd: true)

        type(typed, into: controller)
        await settle()

        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertEqual(controller.activeFormatType, .location)
        XCTAssertEqual(controller.locationView?.query, "")
    }

    func testTheFieldStaysEmptyOnceTheHeldWordEnds() async {
        let (controller, _) = await bootstrap(commitOnWordEnd: true)
        type(typed, into: controller)
        await settle()

        controller.updateText(typed + " ")
        await settle()

        XCTAssertEqual(controller.identifiedParams.map(\.parameter), ["destination"])
        XCTAssertTrue(controller.completedParams.isEmpty)
        XCTAssertEqual(controller.locationView?.query, "")
    }

    func testTheFieldStaysEmptyWhenTabEndsTheHeldWord() async {
        let (controller, _) = await bootstrap(commitOnWordEnd: true)
        type(typed, into: controller)
        await settle()

        controller.endTypedWord()
        await settle()

        XCTAssertEqual(controller.identifiedParams.map(\.parameter), ["destination"])
        XCTAssertEqual(controller.locationView?.query, "")
    }
}
