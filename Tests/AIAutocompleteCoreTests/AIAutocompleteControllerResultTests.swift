import XCTest
@testable import AIAutocompleteCore

/// Coverage for the per-response result payload: `Configuration.onResult`
/// fires once per applied response (never for a failed one), `currentResult`
/// answers the same value on demand, and both carry the identified params and
/// the server's `is_ready` verdict alongside the fields `onSubmit` has always
/// reported. Mirrors the JS core's `result` event + `getResult()`.
@MainActor
final class AIAutocompleteControllerResultTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        onResult: (@MainActor (AutocompleteResult) -> Void)? = nil,
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            onSubmit: onSubmit,
            onResult: onResult
        )
    }

    private func emptyResponse(isReady: Bool = false) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: isReady),
            meta: AutocompleteResponse.Meta(requestId: "r0", requestAt: "2026-09-03T00:00:00Z")
        )
    }

    /// Response whose input carries one identified span — the shape the server
    /// returns once it recognizes a date the user wrote in their own
    /// words — and which declares the query ready to act on.
    private func identifiedResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "Send email to Bob",
                input: [
                    InputItem(parameter: "text", text: "Send email to ", state: .completed, source: .selected),
                    InputItem(parameter: "contact", text: "Bob", state: .completed, source: .identified)
                ],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-09-03T00:00:01Z")
        )
    }

    // MARK: - onResult

    func testResultFiresOnceTheMountRequestLandsWithAnEmptyResult() async throws {
        let captured = ResultBox()
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        let controller = AIAutocompleteController(
            configuration: makeConfig(onResult: { captured.values.append($0) }),
            client: mock
        )

        controller.start()
        await waitUntil { !captured.values.isEmpty }

        XCTAssertEqual(captured.values.count, 1)
        let result = try XCTUnwrap(captured.values.first)
        XCTAssertEqual(result.query, "")
        XCTAssertEqual(result.rawQuery, "")
        XCTAssertTrue(result.completedParams.isEmpty)
        XCTAssertTrue(result.identifiedParams.isEmpty)
        XCTAssertFalse(result.isReady)
    }

    func testResultCarriesIdentifiedParamsAndIsReadyAfterATypedRoundTrip() async throws {
        let captured = ResultBox()
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse()))

        let controller = AIAutocompleteController(
            configuration: makeConfig(onResult: { captured.values.append($0) }),
            client: mock
        )
        controller.start()
        await waitUntil { !captured.values.isEmpty }

        controller.updateText("Send email to Bob")
        await waitUntil { captured.values.count == 2 }

        let result = try XCTUnwrap(captured.values.last)
        XCTAssertEqual(result.query, "Send email to Bob")
        // Identified spans are never placeholder-substituted, so the raw query
        // is the text verbatim.
        XCTAssertEqual(result.rawQuery, "Send email to Bob")
        XCTAssertEqual(result.identifiedParams, [IdentifiedParam(parameter: "contact", text: "Bob")])
        XCTAssertTrue(result.isReady)
    }

    func testResultDoesNotFireForAFailedRequest() async {
        let captured = ResultBox()
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.failure(.http(status: 500, message: "boom")))

        let controller = AIAutocompleteController(
            configuration: makeConfig(onResult: { captured.values.append($0) }),
            client: mock
        )
        controller.start()
        // No signal to poll for a callback that must NOT fire — the error
        // landing is the closest one, so wait past it and assert nothing came.
        await waitUntil { controller.error != nil }
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertTrue(captured.values.isEmpty)
    }

    // MARK: - currentResult

    func testCurrentResultReflectsUnsentKeystrokesUnlikeTheCallback() async throws {
        let captured = ResultBox()
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        let controller = AIAutocompleteController(
            configuration: makeConfig(onResult: { captured.values.append($0) }),
            client: mock
        )
        controller.start()
        await waitUntil { !captured.values.isEmpty }

        // Typing is debounced, so whatever request this keystroke eventually
        // schedules cannot have landed by the assertions below — there is no
        // suspension point between them. That is the point: the callback still
        // reports the last response while the on-demand snapshot has already
        // moved with the input.
        controller.updateText("H")

        XCTAssertEqual(controller.currentResult.query, "H")
        XCTAssertEqual(captured.values.count, 1)
        XCTAssertEqual(try XCTUnwrap(captured.values.last).query, "")
    }

    // MARK: - submit() parity

    func testSubmitResultCarriesTheSameIdentifiedParamsAndIsReady() async throws {
        let submitted = ResultBox()
        let mock = MockAutocompleteClient(default: .success(emptyResponse()))
        await mock.enqueue(.success(emptyResponse()))
        await mock.enqueue(.success(identifiedResponse()))

        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { submitted.values.append($0) }),
            client: mock
        )
        controller.start()
        try? await Task.sleep(for: .milliseconds(30))

        controller.updateText("Send email to Bob")
        await waitUntil { !controller.identifiedParams.isEmpty }

        controller.submit()

        let result = try XCTUnwrap(submitted.values.last)
        XCTAssertEqual(result.identifiedParams, [IdentifiedParam(parameter: "contact", text: "Bob")])
        XCTAssertTrue(result.isReady)
        XCTAssertEqual(result, controller.currentResult)
    }

    // MARK: - Helpers

    /// Polls `condition` on the main actor until it holds or `timeout`
    /// elapses. A fixed sleep races the controller's own tasks on a loaded CI
    /// runner (lessons.md, `[Concurrency]`).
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

// MARK: - Test doubles

/// Main-actor collector for callback payloads. The callbacks are `@MainActor`
/// and so is the test, so no synchronization is needed.
@MainActor
private final class ResultBox {
    var values: [AutocompleteResult] = []
}
