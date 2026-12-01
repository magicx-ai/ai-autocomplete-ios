import XCTest
@testable import AIAutocompleteCore

/// Coverage for `pickFirstOption()`: a hardware-keyboard Tab picks the first
/// tappable option, as a tap would. Mirrors vanilla's "Tab picks the first or
/// highlighted option" tests.
@MainActor
final class AIAutocompleteControllerTabTests: XCTestCase {

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    private func makeResponse(firstTappable: Bool = true) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Header", isTappable: firstTappable),
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-11-19T00:00:00Z")
        )
    }

    private func makeController(firstTappable: Bool = true) async -> AIAutocompleteController {
        let mock = MockAutocompleteClient(default: .success(makeResponse(firstTappable: firstTappable)))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        controller.setFocused(true)
        await waitUntil { !controller.suggestions.isEmpty && !controller.isLoading }
        return controller
    }

    func testPicksTheFirstOptionWhenTheDropdownIsOpen() async {
        let controller = await makeController()
        XCTAssertTrue(controller.isDropdownOpen)

        XCTAssertTrue(controller.pickFirstOption())

        XCTAssertEqual(controller.completedParams.map(\.text), ["Header"])
    }

    func testSkipsANonTappableFirstOption() async {
        let controller = await makeController(firstTappable: false)
        guard controller.isDropdownOpen else { return XCTFail("dropdown should be open") }

        XCTAssertTrue(controller.pickFirstOption())

        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
    }

    func testDoesNothingWhenNoOptionMatches() async {
        let controller = await makeController()
        controller.updateText("Create a zzzz")
        XCTAssertFalse(controller.isDropdownOpen)

        XCTAssertFalse(controller.pickFirstOption())

        XCTAssertTrue(controller.completedParams.isEmpty)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () async -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
