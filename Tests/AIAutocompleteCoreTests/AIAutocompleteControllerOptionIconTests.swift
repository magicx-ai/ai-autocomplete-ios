import XCTest
@testable import AIAutocompleteCore

/// The picked option's icon has to survive the hop from `SuggestionOption`
/// to `CompletedParamState`, so the completed chip in the input can draw the
/// same glyph its option row did (React SDK PRs #239/#240). Every path that
/// mints a param is covered here: tap, exact-match promotion, in-edit tap,
/// and in-edit promotion.
@MainActor
final class AIAutocompleteControllerOptionIconTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    /// One task pill whose two options carry different icons — so a test can
    /// tell which option's icon was carried, not merely that one was.
    private func makeTaskSuggestion() -> Suggestion {
        Suggestion(parameter: "task", text: "[type]", required: true, options: [
            SuggestionOption(
                text: "Email",
                icon: "envelope",
                iconSvg: "<svg xmlns=\"http://www.w3.org/2000/svg\"><path d=\"M0 0h4v4H0z\"/></svg>",
                isTappable: true),
            SuggestionOption(text: "Slack", icon: "bubble.left", isTappable: true),
            SuggestionOption(text: "Call", isTappable: true)
        ])
    }

    private func bootstrap() async -> AIAutocompleteController {
        let response = AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [makeTaskSuggestion()],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-09-11T00:00:00Z")
        )
        let mock = MockAutocompleteClient(default: .success(response))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await drain()
        return controller
    }

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    // MARK: - Selection

    func testSelectOptionCarriesBothIconFieldsOntoTheCompletedParam() async throws {
        let controller = await bootstrap()
        let active = try XCTUnwrap(controller.suggestions.first)
        let option = try XCTUnwrap(active.options?.first)

        controller.selectOption(option, in: active)

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.icon, "envelope")
        XCTAssertEqual(param.iconSvg, option.iconSvg)
    }

    func testSelectOptionWithoutAnIconLeavesTheParamIconNil() async throws {
        let controller = await bootstrap()
        let active = try XCTUnwrap(controller.suggestions.first)
        let option = try XCTUnwrap(active.options?.last)

        controller.selectOption(option, in: active)

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertNil(param.icon)
        XCTAssertNil(param.iconSvg)
    }

    // MARK: - Exact-match promotion (§7.3)

    func testExactMatchPromotionCarriesThePickedOptionsIcon() async throws {
        let controller = await bootstrap()

        controller.updateText("Slack")

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "Slack")
        XCTAssertEqual(param.icon, "bubble.left")
        XCTAssertNil(param.iconSvg)
    }

    // MARK: - Re-edit (§7.6)

    func testReEditTapCarriesTheReplacementOptionsIcon() async throws {
        let controller = await bootstrap()
        let active = try XCTUnwrap(controller.suggestions.first)
        let first = try XCTUnwrap(active.options?.first)
        controller.selectOption(first, in: active)
        await drain()
        let original = try XCTUnwrap(controller.completedParams.first)

        controller.startEditingParam(original.id)
        // The cached options the re-edit dropdown shows — they must still
        // carry their icons for the replacement param to inherit one.
        let replacement = try XCTUnwrap(controller.filteredOptions.first { $0.text == "Slack" })
        // The controller routes through edit mode on `editingParam`, not on
        // the suggestion passed in; rebuild the source pill for the call.
        controller.selectOption(replacement, in: makeTaskSuggestion())

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "Slack")
        XCTAssertEqual(param.icon, "bubble.left")
        // The replaced option's markup must not linger on the new param.
        XCTAssertNil(param.iconSvg)
    }

    func testReEditExactMatchPromotionCarriesTheReplacementOptionsIcon() async throws {
        let controller = await bootstrap()
        let active = try XCTUnwrap(controller.suggestions.first)
        let first = try XCTUnwrap(active.options?.first)
        controller.selectOption(first, in: active)
        await drain()
        let original = try XCTUnwrap(controller.completedParams.first)

        controller.startEditingParam(original.id)
        _ = controller.replaceEditingRange(with: "Slack")

        let param = try XCTUnwrap(controller.completedParams.first)
        XCTAssertEqual(param.text, "Slack")
        XCTAssertEqual(param.icon, "bubble.left")
        XCTAssertNil(param.iconSvg)
    }
}
