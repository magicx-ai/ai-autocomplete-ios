import XCTest
@testable import AIAutocompleteCore

/// Coverage for `submit()`, `reset()`, and the wire telemetry firing
/// across the six call sites. The headline assertion is that the
/// per-event payload shape matches what
/// `DefaultAutocompleteClient.sendTelemetry` serializes onto the wire
/// (snake_case keys, plus the per-event fields the React SDK already sends).
@MainActor
final class AIAutocompleteControllerSubmitResetTests: XCTestCase {

    // MARK: - Fixtures

    private func makeConfig(
        maskCompletedText: Bool = false,
        resetOnSubmit: Bool = true,
        telemetrySource: TelemetryEvent.Source = .headlessSDK,
        onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil
    ) -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            maskCompletedText: maskCompletedText,
            resetOnSubmit: resetOnSubmit,
            telemetrySource: telemetrySource,
            onSubmit: onSubmit
        )
    }

    private func makeResponse() -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [
                    Suggestion(parameter: "placeholder", text: "Create a", required: false, options: nil),
                    Suggestion(parameter: "task", text: "[type]", required: true, options: [
                        SuggestionOption(text: "Email", isTappable: true),
                        SuggestionOption(text: "Slack", isTappable: true)
                    ]),
                    Suggestion(parameter: "audience", text: "[audience]", required: true, options: [
                        SuggestionOption(text: "vip users", isTappable: true)
                    ])
                ],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-05-28T00:00:00Z")
        )
    }

    // MARK: - submit()

    func testSubmitFiresOnSubmitWithBuiltResult() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(
                onSubmit: { captured.value = $0 }
            ),
            client: client
        )

        controller.start()
        await drain()

        // Drive through a selection so completedParams is populated.
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))

        XCTAssertEqual(controller.text, "Create a Email ")

        controller.submit()

        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.query, "Create a Email")          // trimmed
        // `rawQuery` is built off the raw input text — which carries the
        // trailing space `selectOption` appends after every pill so the
        // caret can sit there. Only `query` is trimmed; `rawQuery` is
        // preserved verbatim for replay (tdb.md §4.5 / Models/AutocompleteResult).
        XCTAssertEqual(result.rawQuery, "Create a {{TASK_1}} ")
        XCTAssertEqual(result.completedParams.map(\.text), ["Email"])
        XCTAssertEqual(result.completedParams.map(\.parameter), ["task"])

        // Headless controller does not auto-reset after submit (tdb.md §2).
        // Tier 1 view wrappers call reset() themselves.
        XCTAssertEqual(controller.text, "Create a Email ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
    }

    func testSubmitIsNoOpWhenInputIsEmpty() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { captured.value = $0 }),
            client: client
        )

        controller.submit()  // before start() — text empty, params empty

        XCTAssertNil(captured.value, "Submit with nothing to submit must not fire onSubmit")
    }

    // MARK: - submitAndReset()

    func testSubmitAndResetSubmitsClearsAndRefetches() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { captured.value = $0 }),
            client: client
        )
        controller.start()
        await drain()
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))
        let priorSessionID = await client.lastSeenSessionID

        controller.submitAndReset()

        // submit() fired with the built result …
        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.query, "Create a Email")
        XCTAssertEqual(result.completedParams.map(\.text), ["Email"])

        // … reset() cleared the input state …
        XCTAssertEqual(controller.text, "")
        XCTAssertEqual(controller.completedParams, [])

        // … and start() re-fetched initial suggestions under a rotated session.
        await drain()
        XCTAssertFalse(controller.suggestions.isEmpty)
        let newSessionID = await client.lastSeenSessionID
        XCTAssertNotNil(priorSessionID)
        XCTAssertNotNil(newSessionID)
        XCTAssertNotEqual(priorSessionID, newSessionID)
    }

    func testSubmitAndResetIsNoOpWhenInputIsEmpty() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { captured.value = $0 }),
            client: client
        )
        controller.start()
        await drain()
        XCTAssertFalse(controller.suggestions.isEmpty)

        controller.submitAndReset()  // nothing typed, nothing selected

        XCTAssertNil(captured.value, "Nothing to submit — onSubmit must not fire")
        XCTAssertFalse(
            controller.suggestions.isEmpty,
            "An accidental submit must not blank the dropdown via reset()"
        )
    }

    // MARK: - submitFromTier1() / resetOnSubmit

    func testSubmitFromTier1ResetsByDefault() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(onSubmit: { captured.value = $0 }),
            client: client
        )
        controller.start()
        await drain()
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))
        let priorSessionID = await client.lastSeenSessionID

        controller.submitFromTier1()

        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.query, "Create a Email")
        XCTAssertEqual(controller.text, "")
        XCTAssertEqual(controller.completedParams, [])
        await drain()
        let newSessionID = await client.lastSeenSessionID
        XCTAssertNotNil(newSessionID)
        XCTAssertNotEqual(priorSessionID, newSessionID)
    }

    func testSubmitFromTier1KeepsQueryAndSessionWhenResetOnSubmitIsOff() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(resetOnSubmit: false, onSubmit: { captured.value = $0 }),
            client: client
        )
        controller.start()
        await drain()
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))
        let priorSessionID = await client.lastSeenSessionID

        controller.submitFromTier1()
        await drain()

        // onSubmit still fires with the built result …
        let result = try XCTUnwrap(captured.value)
        XCTAssertEqual(result.query, "Create a Email")
        // … but the query, its params and the session all stay in place.
        XCTAssertEqual(controller.text, "Create a Email ")
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])
        let sessionAfterSubmit = await client.lastSeenSessionID
        XCTAssertEqual(priorSessionID, sessionAfterSubmit)

        // The consumer still owns a fresh session when it wants one.
        controller.reset()
        XCTAssertEqual(controller.text, "")
    }

    func testSubmitFromTier1IsNoOpWhenInputIsEmptyWithResetOnSubmitOff() async throws {
        let captured = Box<AutocompleteResult?>(nil)
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(resetOnSubmit: false, onSubmit: { captured.value = $0 }),
            client: client
        )
        controller.start()
        await drain()

        controller.submitFromTier1()

        XCTAssertNil(captured.value, "Nothing to submit — onSubmit must not fire")
        XCTAssertFalse(controller.suggestions.isEmpty)
    }

    // MARK: - reset()

    func testResetClearsAllObservableStateAndRotatesSessionID() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(),
            client: client
        )
        controller.start()
        await drain()
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        try? await Task.sleep(for: .milliseconds(600))

        // Capture the session id used in the bootstrap fetch.
        let priorSessionID = await client.lastSeenSessionID

        controller.reset()

        XCTAssertEqual(controller.text, "")
        XCTAssertEqual(controller.completedParams, [])
        XCTAssertEqual(controller.suggestions, [])
        XCTAssertEqual(controller.segments, [])
        XCTAssertFalse(controller.isLoading)
        XCTAssertFalse(controller.isReady)
        XCTAssertFalse(controller.inSelectionAnimation)
        XCTAssertNil(controller.placeholder)
        XCTAssertNil(controller.newParamID)
        XCTAssertNil(controller.editingParam)

        // Next fetch (after a fresh start) should carry a *different*
        // session id — reset rotates the UUID.
        controller.start()
        await drain()
        let newSessionID = await client.lastSeenSessionID
        XCTAssertNotNil(priorSessionID)
        XCTAssertNotNil(newSessionID)
        XCTAssertNotEqual(priorSessionID, newSessionID)
    }

    // MARK: - Telemetry: selectOption (normal path)

    func testSelectOptionFiresOptionTelemetryWithPayload() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(telemetrySource: .fullSDK),
            client: client
        )
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        // Wait for the fire-and-forget telemetry Task to land.
        let events = await waitForTelemetry(from: client) { $0.type == .option }
        let optionEvent = try XCTUnwrap(events.first { $0.type == .option })
        XCTAssertEqual(optionEvent.source, .fullSDK)
        XCTAssertEqual(optionEvent.sessionId, UUID(uuidString: optionEvent.sessionId)?.uuidString)

        // Payload shape — keys snake_cased by the encoder, but we inspect
        // the JSONValue object directly here.
        let payload = try XCTUnwrap(optionEvent.queryData)
        guard case let .object(fields) = payload else {
            XCTFail("queryData should be an object, got \(payload)")
            return
        }
        if case let .string(selected) = fields["selected_option"] {
            XCTAssertEqual(selected, "Email")
        } else {
            XCTFail("selected_option missing or wrong type")
        }
        if case let .array(others) = fields["other_options"] {
            let texts = others.compactMap { json -> String? in
                if case let .string(value) = json { return value }
                return nil
            }
            XCTAssertEqual(texts, ["Slack"])
        } else {
            XCTFail("other_options missing or wrong type")
        }
        XCTAssertNotNil(fields["raw_query"])
    }

    // MARK: - Telemetry: maskCompletedText (tdb.md §5.3.1, §11.5)

    func testMaskCompletedTextWithholdsOptionTextsFromTelemetry() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(maskCompletedText: true),
            client: client
        )
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        let events = await waitForTelemetry(from: client) { $0.type == .option }
        let optionEvent = try XCTUnwrap(events.first { $0.type == .option })
        let payload = try XCTUnwrap(optionEvent.queryData)
        guard case let .object(fields) = payload else {
            XCTFail("queryData should be an object, got \(payload)")
            return
        }
        XCTAssertNotNil(fields["raw_query"], "raw_query carries only tokens — kept under masking")
        XCTAssertNil(fields["selected_option"], "selected option becomes completed text — masked")
        XCTAssertNil(fields["other_options"], "sibling option texts are masked alongside")
    }

    func testMaskCompletedTextKeepsPillLabelsInTelemetry() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(maskCompletedText: true),
            client: client
        )
        controller.start()
        await drain()

        controller.setActivePill(1)

        let events = await waitForTelemetry(from: client) { $0.type == .pill }
        let pillEvent = try XCTUnwrap(events.first { $0.type == .pill })
        let payload = try XCTUnwrap(pillEvent.queryData)
        guard case let .object(fields) = payload else {
            XCTFail("queryData should be an object")
            return
        }
        // Pill texts are server-provided suggestion labels, not completed
        // values — the wire likewise always sends placeholder + type.
        if case let .string(selected) = fields["selected_pill"] {
            XCTAssertEqual(selected, "[audience]")
        } else {
            XCTFail("selected_pill missing")
        }
    }

    // MARK: - Telemetry: setActivePill

    func testSetActivePillFiresPillTelemetryWithPayload() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(
            configuration: makeConfig(),
            client: client
        )
        controller.start()
        await drain()

        controller.setActivePill(1)  // promote "audience" to active

        let events = await waitForTelemetry(from: client) { $0.type == .pill }
        let pillEvent = try XCTUnwrap(events.first { $0.type == .pill })
        XCTAssertEqual(pillEvent.source, .headlessSDK)

        let payload = try XCTUnwrap(pillEvent.queryData)
        guard case let .object(fields) = payload else {
            XCTFail("queryData should be an object")
            return
        }
        if case let .string(selected) = fields["selected_pill"] {
            XCTAssertEqual(selected, "[audience]")
        } else {
            XCTFail("selected_pill missing")
        }
        if case let .array(others) = fields["other_pills"] {
            let texts = others.compactMap { json -> String? in
                if case let .string(value) = json { return value }
                return nil
            }
            XCTAssertEqual(texts, ["[type]"])
        } else {
            XCTFail("other_pills missing")
        }
    }

    // Telemetry events carry the same language `/suggest` sends.
    func testTelemetryEventsCarryTheControllerLanguage() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(configuration: makeConfig(), client: client)
        controller.language = "es"
        controller.start()
        await drain()

        controller.setActivePill(1)

        let events = await waitForTelemetry(from: client) { $0.type == .pill }
        let pillEvent = try XCTUnwrap(events.first { $0.type == .pill })
        XCTAssertEqual(pillEvent.language, "es")
    }

    func testTelemetryLanguageFallsBackToTheDeviceLanguage() async throws {
        let client = TelemetryRecordingClient(response: makeResponse())
        let controller = AIAutocompleteController(configuration: makeConfig(), client: client)
        controller.start()
        await drain()

        controller.setActivePill(1)

        let events = await waitForTelemetry(from: client) { $0.type == .pill }
        let pillEvent = try XCTUnwrap(events.first { $0.type == .pill })
        XCTAssertEqual(pillEvent.language, Locale.current.identifier(.bcp47))
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Polls `client` until a telemetry event matching `predicate` lands (the
    /// controller fires telemetry fire-and-forget), or a timeout elapses,
    /// returning the events snapshot. A fixed sleep races on a loaded CI runner.
    private func waitForTelemetry(
        from client: TelemetryRecordingClient,
        timeout: Duration = .seconds(2),
        matching predicate: (TelemetryEvent) -> Bool
    ) async -> [TelemetryEvent] {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            let events = await client.telemetryEvents
            if events.contains(where: predicate) { return events }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await client.telemetryEvents
    }
}

// MARK: - Test doubles

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// Inline client that fixes `suggest` to a single canned response and
/// records every `sendTelemetry` call. Captures the most recent session id
/// seen on `meta.sessionId` so the `reset()` test can confirm rotation.
private actor TelemetryRecordingClient: AutocompleteClient {
    private(set) var telemetryEvents: [TelemetryEvent] = []
    private(set) var lastSeenSessionID: String?
    private let fixed: AutocompleteResponse

    init(response: AutocompleteResponse) { self.fixed = response }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        lastSeenSessionID = request.meta.sessionId
        return fixed
    }

    func sendTelemetry(_ event: TelemetryEvent) async {
        telemetryEvents.append(event)
    }
}
