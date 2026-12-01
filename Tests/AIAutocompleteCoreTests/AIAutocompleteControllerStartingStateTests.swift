import XCTest
@testable import AIAutocompleteCore

/// `Configuration.productId`: an empty request reads the product's starting
/// state instead of `/suggest`, and falls back to `/suggest` in the same fetch
/// when it cannot be read. Any other request is a `/suggest` request.
@MainActor
final class AIAutocompleteControllerStartingStateTests: XCTestCase {

    func testMountReadsTheStartingStateInsteadOfSuggest() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        await mock.setStartingState(Self.startingState)
        let controller = makeController(productId: "prod_1", client: mock)

        controller.start()
        await drain()

        let startingStateRequests = await mock.startingStateRequests
        let suggestCount = await mock.invocationCount
        XCTAssertEqual(startingStateRequests, ["prod_1"])
        XCTAssertEqual(suggestCount, 0)
        XCTAssertEqual(controller.suggestions.map(\.parameter), ["task"])
        XCTAssertFalse(controller.isLoading)
    }

    func testStartingStateIsReadInTheRequestLanguage() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = makeController(productId: "prod_1", client: mock)

        controller.start()
        await drain()

        // Unreadable, so the same fetch falls back to /suggest: both must
        // carry the one language the request resolved.
        let languages = await mock.startingStateLanguages
        let received = await mock.receivedRequests
        XCTAssertEqual(languages, [received.first?.meta.language])
        XCTAssertNotNil(received.first?.meta.language)
    }

    func testUnreadableStartingStateFallsBackToSuggest() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        let controller = makeController(productId: "prod_1", client: mock)

        controller.start()
        await drain()

        let startingStateRequests = await mock.startingStateRequests
        let suggestCount = await mock.invocationCount
        XCTAssertEqual(startingStateRequests, ["prod_1"])
        XCTAssertEqual(suggestCount, 1)
    }

    func testWithoutProductIdMountAsksSuggest() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        await mock.setStartingState(Self.startingState)
        let controller = makeController(productId: nil, client: mock)

        controller.start()
        await drain()

        let startingStateRequests = await mock.startingStateRequests
        let suggestCount = await mock.invocationCount
        XCTAssertTrue(startingStateRequests.isEmpty)
        XCTAssertEqual(suggestCount, 1)
    }

    func testANonEmptyRequestAsksSuggest() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))
        await mock.setStartingState(Self.startingState)
        let controller = makeController(productId: "prod_1", client: mock)
        controller.start()
        await drain()

        controller.updateText("shoes for")
        try await Task.sleep(for: .milliseconds(400))

        let startingStateRequests = await mock.startingStateRequests
        let received = await mock.receivedRequests
        XCTAssertEqual(startingStateRequests, ["prod_1"])
        XCTAssertEqual(received.last?.data.rawQuery, "shoes for")
    }

    func testStartingStateIsOnlyForAnEmptyRequest() {
        let controller = makeController(
            productId: "prod_1",
            client: MockAutocompleteClient(default: .success(.empty))
        )
        XCTAssertEqual(controller.startingStateProductId(for: Self.request(rawQuery: "")), "prod_1")
        XCTAssertNil(controller.startingStateProductId(for: Self.request(rawQuery: "a")))
        XCTAssertNil(controller.startingStateProductId(for: Self.request(
            rawQuery: "",
            completedParams: [CompletedParam(placeholder: "{{TASK_0}}", parameter: "task", text: "skipped")]
        )))
    }

    // MARK: - Helpers

    private func makeController(
        productId: String?,
        client: MockAutocompleteClient
    ) -> AIAutocompleteController {
        AIAutocompleteController(
            configuration: AIAutocompleteController.Configuration(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
                productId: productId
            ),
            client: client
        )
    }

    private static let startingState = AutocompleteResponse(
        data: AutocompleteResponse.Body(
            rawQuery: "",
            input: [],
            suggestions: [
                Suggestion(parameter: "task", text: "[type]", required: true, options: [
                    SuggestionOption(text: "Email", isTappable: true)
                ])
            ],
            isReady: true
        ),
        meta: AutocompleteResponse.Meta(requestId: "", requestAt: "")
    )

    private static func request(
        rawQuery: String,
        completedParams: [CompletedParam] = []
    ) -> AutocompleteRequest {
        AutocompleteRequest(
            data: AutocompleteRequest.Body(rawQuery: rawQuery, completedParams: completedParams),
            meta: AutocompleteRequest.Meta(
                requestId: "r",
                sessionId: "s",
                requestAt: "2026-10-20T00:00:00Z",
                language: "en-US",
                clientVersion: "test"
            )
        )
    }

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }
}
