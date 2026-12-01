import XCTest
@testable import AIAutocompleteCore

/// Coverage for identified values the server marks `need_confirmation`: no
/// pill, no echo, and only a submit of the same text admits them. Mirrors
/// vanilla's `tests/needConfirmation.test.ts`.
@MainActor
final class AIAutocompleteControllerNeedConfirmationTests: XCTestCase {

    // MARK: - Fixtures

    private func emptyResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-11-16T00:00:00Z")
        )
    }

    /// "San" is a city the user may still be typing.
    private func waitingResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Fly to San",
                input: [
                    InputItem(parameter: "text", text: "Fly to ", state: .completed, source: .selected),
                    InputItem(parameter: "city", text: "San", state: .needConfirmation, source: .identified)
                ],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-11-16T00:00:01Z")
        )
    }

    private func mount(
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(waitingResponse()))
        let controller = AIAutocompleteController(
            configuration: AIAutocompleteController.Configuration(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
                onSubmit: onSubmit
            ),
            client: mock
        )
        controller.start()
        await waitUntil { await mock.invocationCount > 0 }
        try? await Task.sleep(for: .milliseconds(30))
        controller.updateText("Fly to San")
        await waitUntil { controller.waitingIdentified != nil }
        return (controller, mock)
    }

    // MARK: - Response

    func testWaitingValueGetsNoPill() async {
        let (controller, _) = await mount()

        XCTAssertEqual(controller.waitingIdentified?.candidates.map(\.text), ["San"])
        XCTAssertTrue(controller.identifiedParams.isEmpty)
        XCTAssertEqual(controller.segments, [.text("Fly to San")])
        controller.stop()
    }

    // MARK: - Submit

    func testSubmitOfTheSameTextAdmitsTheWaitingValue() async throws {
        let captured = ResultBox()
        let (controller, _) = await mount { captured.value = $0 }

        controller.submit()

        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.identifiedParams.map(\.text), ["San"])
        XCTAssertEqual(result.identifiedParams.map(\.parameter), ["city"])
        XCTAssertNil(controller.waitingIdentified)
        controller.stop()
    }

    func testPrepareSubmitAdmitsTheWaitingValue() async {
        let (controller, _) = await mount()

        controller.prepareSubmit()

        XCTAssertEqual(controller.identifiedParams.map(\.text), ["San"])
        controller.stop()
    }

    func testAnEditDropsTheWaitingValue() async throws {
        let captured = ResultBox()
        let (controller, _) = await mount { captured.value = $0 }

        controller.updateText("Fly to San ")
        XCTAssertNil(controller.waitingIdentified)
        controller.submit()

        let result = try XCTUnwrap(captured.value)
        XCTAssertTrue(result.identifiedParams.isEmpty)
        controller.stop()
    }

    func testResetClearsTheWaitingValue() async {
        let (controller, _) = await mount()

        controller.reset()

        XCTAssertNil(controller.waitingIdentified)
    }

    // MARK: - Helpers

    private func waitUntil(_ predicate: () async -> Bool) async {
        for _ in 0..<80 {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class ResultBox: @unchecked Sendable {
    var value: AutocompleteResult?
}
