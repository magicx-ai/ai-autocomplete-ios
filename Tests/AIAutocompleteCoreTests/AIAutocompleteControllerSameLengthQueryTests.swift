import XCTest
@testable import AIAutocompleteCore

/// The slow debounce tier fetches on any change of the raw query, not only on
/// a length delta, so a same-length replacement (paste, select-all-and-type)
/// still reaches the server. Mirrors the JS SDK's `fetchSameLength.test.ts`.
@MainActor
final class AIAutocompleteControllerSameLengthQueryTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    /// An empty response that echoes `rawQuery`, as the server does. The
    /// controller measures the next change against this echo.
    private func makeEcho(_ rawQuery: String) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: rawQuery,
                input: [],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-10-15T12:00:00Z")
        )
    }

    /// Mounts a controller and settles it on `"merino"` as the last raw query
    /// the server saw.
    private func makeControllerSettledOnMerino() async -> (AIAutocompleteController, MockAutocompleteClient) {
        let mock = MockAutocompleteClient(default: .success(makeEcho("")))
        await mock.enqueue([.success(makeEcho("")), .success(makeEcho("merino"))])
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitForRequestCount(1, mock: mock, controller: controller)

        controller.updateText("merino")
        await waitForRequestCount(2, mock: mock, controller: controller)
        return (controller, mock)
    }

    // MARK: - Tests

    func testFetchesADifferentTextOfTheSameLength() async {
        let (controller, mock) = await makeControllerSettledOnMerino()
        await mock.enqueue(.success(makeEcho("size m")))

        // "merino" and "size m" both have 6 characters.
        controller.updateText("size m")
        await waitForRequestCount(3, mock: mock, controller: controller)

        let rawQueries = await mock.receivedRequests.map(\.data.rawQuery)
        XCTAssertEqual(rawQueries, ["", "merino", "size m"])
    }

    func testDoesNotFetchAgainForTheExactSameText() async {
        let (controller, mock) = await makeControllerSettledOnMerino()

        controller.updateText("merino")
        // Give the slow tier (300 ms) every chance to fire before asserting
        // that it didn't.
        try? await Task.sleep(for: .milliseconds(450))

        let rawQueries = await mock.receivedRequests.map(\.data.rawQuery)
        XCTAssertEqual(rawQueries, ["", "merino"])
    }

    func testOneCharacterChangeStillWaitsForTheSlowTier() async {
        let (controller, mock) = await makeControllerSettledOnMerino()
        await mock.enqueue(.success(makeEcho("merinos")))

        controller.updateText("merinos")
        await waitForRequestCount(3, mock: mock, controller: controller)

        let rawQueries = await mock.receivedRequests.map(\.data.rawQuery)
        XCTAssertEqual(rawQueries, ["", "merino", "merinos"])
    }

    // MARK: - Helpers

    /// Polls until the mock has seen `count` requests and the controller has
    /// finished loading — a fixed sleep races the debounce on a contended
    /// runner (see lessons.md).
    private func waitForRequestCount(
        _ count: Int,
        mock: MockAutocompleteClient,
        controller: AIAutocompleteController,
        timeout: Duration = .seconds(2)
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            let seen = await mock.invocationCount
            if seen >= count, !controller.isLoading { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out waiting for \(count) request(s)")
    }
}
