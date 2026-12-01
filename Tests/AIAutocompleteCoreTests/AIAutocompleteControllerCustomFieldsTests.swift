import XCTest
@testable import AIAutocompleteCore

/// Coverage for the catalog report as controller state: replaced
/// wholesale by every applied response (nil included), cleared by `reset()`,
/// and carried on the result handed to `onSubmit`. The decode path itself is
/// covered in `CustomFieldsReportTests`.
@MainActor
final class AIAutocompleteControllerCustomFieldsTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            onSubmit: onSubmit
        )
    }

    private func report(total: Int) -> CustomFieldsReport {
        CustomFieldsReport(
            appliedFilters: [ExpressedFilter(parameter: "color", value: "black", op: .eq)],
            droppedFilters: [ExpressedFilter(parameter: "price", value: "cheap", op: .lt)],
            items: MatchedItems(
                total: total,
                matched: [MatchedItem(sourceId: "s1", title: "Black Tee", handle: "black-tee")]
            )
        )
    }

    private func makeResponse(customFields: CustomFieldsReport?) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true)
                    ])
                ],
                isReady: true,
                customFields: customFields
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-09-14T10:00:00Z")
        )
    }

    // MARK: - Tests

    func testResponseReportLandsOnStateAndSubmitResult() async {
        let captured = Box<AutocompleteResult?>(nil)
        let mock = MockAutocompleteClient(default: .success(makeResponse(customFields: report(total: 87))))
        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { captured.value = $0 }),
            client: mock
        )

        controller.start()
        await waitUntil { controller.customFields != nil }

        XCTAssertEqual(controller.customFields?.items.total, 87)
        XCTAssertEqual(controller.customFields?.appliedFilters.first?.parameter, "color")
        // The dropped one is what makes the items readable: "87 black t-shirts"
        // and "no black item, so here are t-shirts" look identical without it.
        XCTAssertEqual(controller.customFields?.droppedFilters.first?.parameter, "price")

        controller.updateText("black shirt")
        controller.submit()
        XCTAssertEqual(captured.value?.customFields?.items.total, 87)
        XCTAssertEqual(captured.value?.customFields?.items.matched.first?.productLink, "/products/black-tee")
    }

    func testResponseWithoutAReportClearsThePreviousOne() async {
        // Nil is "no news", but the previous report described a previous query
        // — leaving it up would caption fresh suggestions with stale counts, so
        // it is replaced wholesale, nil included.
        let mock = MockAutocompleteClient(default: .success(makeResponse(customFields: nil)))
        await mock.enqueue(.success(makeResponse(customFields: report(total: 12))))

        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { controller.customFields != nil }
        XCTAssertEqual(controller.customFields?.items.total, 12)

        controller.updateText("black shirt under 100")
        await waitUntil { controller.customFields == nil }
        XCTAssertNil(controller.customFields)
    }

    func testResetClearsTheReport() async {
        let mock = MockAutocompleteClient(default: .success(makeResponse(customFields: report(total: 5))))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { controller.customFields != nil }

        controller.reset()
        XCTAssertNil(controller.customFields)
    }

    /// Polls `condition` on the main actor until it holds or `timeout` elapses
    /// — a fixed sleep races the debounce + `apply(response:)` cycle on a
    /// contended CI runner.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

// MARK: - Test doubles

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
