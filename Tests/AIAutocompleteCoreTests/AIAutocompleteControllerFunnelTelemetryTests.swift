import XCTest
@testable import AIAutocompleteCore

/// Coverage for the search-funnel telemetry ported from the JS SDK (#310,
/// #313): the server switch, `search_started` / `impression` / `submit`, the
/// visitor and request ids, and the option event's `key` / `position`.
@MainActor
final class AIAutocompleteControllerFunnelTelemetryTests: XCTestCase {

    // MARK: - Fixtures

    private func makeController(
        funnel: Bool?,
        visibleImpression: Bool? = nil,
        visitorCalls: VisitorCallCounter? = nil,
        mask: Bool = false,
        customFields: CustomFieldsReport? = nil
    ) -> (AIAutocompleteController, FunnelRecordingClient) {
        let client = FunnelRecordingClient(
            response: Self.response(funnel: funnel, visibleImpression: visibleImpression, customFields: customFields)
        )
        var config = AIAutocompleteController.Configuration(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        config.maskCompletedText = mask
        if let visitorCalls {
            config.visitorId = {
                visitorCalls.count += 1
                return "5f0c6a8e-7a52-4c55-9d3c-2f8f1a2b3c4d"
            }
        }
        return (AIAutocompleteController(configuration: config, client: client), client)
    }

    private static func response(
        funnel: Bool?,
        visibleImpression: Bool? = nil,
        customFields: CustomFieldsReport? = nil
    ) -> AutocompleteResponse {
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
                isReady: true,
                customFields: customFields
            ),
            meta: AutocompleteResponse.Meta(
                requestId: "server-echo",
                requestAt: "2026-10-07T00:00:00Z",
                funnelTelemetry: funnel,
                visibleImpression: visibleImpression
            )
        )
    }

    // MARK: - Switch off

    func testFunnelOffSendsNoFunnelEventsAndKeepsOptionPayload() async throws {
        let counter = VisitorCallCounter()
        let (controller, client) = makeController(funnel: nil, visitorCalls: counter)
        controller.start()
        await drain()

        controller.updateText("C")
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        controller.submit()

        let events = await waitForTelemetry(from: client) { $0.type == .option }
        await settle()
        let all = await client.telemetryEvents
        XCTAssertEqual(all.map(\.type), [.option], "Funnel events stay home while the switch is off")
        let optionEvent = try XCTUnwrap(events.first { $0.type == .option })
        XCTAssertNil(optionEvent.visitorId)
        XCTAssertNil(optionEvent.requestId)
        let fields = try XCTUnwrap(optionEvent.queryData?.objectValue)
        XCTAssertNil(fields["key"], "key is a funnel field")
        XCTAssertNil(fields["position"], "position is a funnel field")
        XCTAssertNil(fields["chip_origin"], "chip_origin is a funnel field")
        XCTAssertEqual(counter.count, 0, "visitorId is never called while the switch is off")
    }

    // MARK: - Switch on

    func testImpressionCarriesPillsAndRequestId() async throws {
        let counter = VisitorCallCounter()
        let (controller, client) = makeController(funnel: true, visitorCalls: counter)
        controller.start()

        let events = await waitForTelemetry(from: client) { $0.type == .impression }
        let impression = try XCTUnwrap(events.first { $0.type == .impression })
        let sentRequestId = await client.requestIds.first
        XCTAssertEqual(impression.requestId, sentRequestId, "Echoes the request the SDK sent")
        XCTAssertEqual(impression.visitorId, "5f0c6a8e-7a52-4c55-9d3c-2f8f1a2b3c4d")
        let fields = try XCTUnwrap(impression.queryData?.objectValue)
        XCTAssertEqual(fields["pills"], .array([
            .object(["key": .string("task"), "options": .array([.string("Email"), .string("Slack")])]),
            .object(["key": .string("audience"), "options": .array([.string("vip users")])])
        ]))
        XCTAssertEqual(fields["product_ids"], .array([]))
        XCTAssertGreaterThan(counter.count, 0)
    }

    private static let strip = CustomFieldsReport(
        appliedFilters: [],
        droppedFilters: [],
        items: MatchedItems(total: 2, matched: [
            MatchedItem(sourceId: "s1", title: "Tee", originId: "gid://shopify/Product/1"),
            MatchedItem(sourceId: "s2", title: "Hoodie")
        ])
    )

    func testImpressionListsTheProductStripsCards() async throws {
        let (controller, client) = makeController(funnel: true, customFields: Self.strip)
        controller.start()

        let events = await waitForTelemetry(from: client) { $0.type == .impression }
        let fields = try XCTUnwrap(events.first { $0.type == .impression }?.queryData?.objectValue)
        XCTAssertEqual(fields["product_ids"], .array([.string("s1"), .string("s2")]))
    }

    func testProductClickNamesTheCardItsCatalogIdAndPosition() async throws {
        let (controller, client) = makeController(funnel: true, customFields: Self.strip)
        controller.start()
        _ = await waitForTelemetry(from: client) { $0.type == .impression }
        controller.updateText("tee")
        XCTAssertEqual(controller.products.count, 2)
        guard controller.products.count == 2 else { return }

        controller.selectProduct(controller.products[0])
        controller.selectProduct(controller.products[1])
        controller.selectProduct(Product(id: "elsewhere", title: "Not on screen"))

        let events = await waitForTelemetry(from: client) {
            $0.type == .productClick && $0.queryData?.objectValue?["product_id"] == .string("elsewhere")
        }
        let clicks = events.filter { $0.type == .productClick }.compactMap(\.queryData?.objectValue)
        XCTAssertEqual(clicks.count, 3)
        XCTAssertEqual(clicks[0], [
            "query": .string("tee"), "product_id": .string("s1"),
            "origin_id": .string("gid://shopify/Product/1"), "position": .int(1)
        ])
        XCTAssertNil(clicks[1]["origin_id"], "s2 has no catalog id")
        XCTAssertEqual(clicks[1]["position"], .int(2))
        XCTAssertEqual(clicks[2]["position"], .null)
    }

    func testIdenticalResponseDoesNotResendImpression() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        _ = await waitForTelemetry(from: client) { $0.type == .impression }

        controller.fetchNow()
        await settle()
        let impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertEqual(impressions.count, 1)
    }

    // MARK: - Visible impression

    func testWithoutVisibleImpressionAClosedDropdownStillGetsAnImpression() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()

        _ = await waitForTelemetry(from: client) { $0.type == .impression }
        XCTAssertFalse(controller.isDropdownOpen, "Unfocused: the dropdown is closed")
        let impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertEqual(impressions.count, 1, "Without the signal, one per response as before")
    }

    func testVisibleImpressionWaitsForTheDropdownToOpen() async throws {
        let (controller, client) = makeController(funnel: true, visibleImpression: true)
        controller.start()
        await drain()
        await settle()
        XCTAssertFalse(controller.isDropdownOpen)
        var impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertTrue(impressions.isEmpty, "A response that lands while the dropdown is closed sends none")

        controller.setFocused(true)
        XCTAssertTrue(controller.isShowingContent)
        let events = await waitForTelemetry(from: client) { $0.type == .impression }
        let impression = try XCTUnwrap(events.first { $0.type == .impression })
        let sentRequestId = await client.requestIds.first
        XCTAssertEqual(impression.requestId, sentRequestId, "Opening reports what the dropdown shows")
        await settle()
        impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertEqual(impressions.count, 1, "Opening sends exactly one")
    }

    func testClosingTheDropdownLetsTheNextShowingCountAgain() async throws {
        let (controller, client) = makeController(funnel: true, visibleImpression: true)
        controller.start()
        await drain()
        controller.setFocused(true)
        _ = await waitForTelemetry(from: client) { $0.type == .impression }

        controller.setFocused(false)
        await drain()
        controller.setFocused(true)
        await settle()
        let impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertEqual(impressions.count, 2, "The same options shown again after a close count again")
    }

    func testVisibleImpressionStillDedupesAResponseWhileOpen() async throws {
        let (controller, client) = makeController(funnel: true, visibleImpression: true)
        controller.start()
        await drain()
        controller.setFocused(true)
        _ = await waitForTelemetry(from: client) { $0.type == .impression }

        controller.fetchNow()
        await settle()
        let impressions = await client.telemetryEvents.filter { $0.type == .impression }
        XCTAssertEqual(impressions.count, 1, "An identical response while open is not resent")
    }

    func testSearchStartedHeldUntilFirstResponseAndSentOncePerSession() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        controller.updateText("C")
        controller.updateText("")
        controller.updateText("Cr")

        _ = await waitForTelemetry(from: client) { $0.type == .searchStarted }
        await settle()
        var starts = await client.telemetryEvents.filter { $0.type == .searchStarted }
        XCTAssertEqual(starts.count, 1, "Once per session, however often the field empties")

        controller.reset()
        controller.start()
        await drain()
        controller.updateText("E")
        await settle()
        starts = await client.telemetryEvents.filter { $0.type == .searchStarted }
        XCTAssertEqual(starts.count, 2, "A new session reports its own start")
    }

    func testPrefillTextIsNotASearchStart() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        await drain()

        controller.prefillText("Create a")
        await settle()
        XCTAssertEqual(controller.text, "Create a")
        let starts = await client.telemetryEvents.filter { $0.type == .searchStarted }
        XCTAssertTrue(starts.isEmpty, "Text filled from code is not the user starting a search")
    }

    func testPickingAnOptionIntoAnEmptyFieldStartsASearch() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.last)
        controller.selectOption(option, in: active)

        let events = await waitForTelemetry(from: client) { $0.type == .searchStarted }
        XCTAssertTrue(events.contains { $0.type == .searchStarted })
        let optionEvent = try XCTUnwrap(events.first { $0.type == .option })
        let fields = try XCTUnwrap(optionEvent.queryData?.objectValue)
        XCTAssertEqual(fields["key"], .string("task"))
        XCTAssertEqual(fields["position"], .int(2), "1-based rank in the server's list")
        XCTAssertEqual(fields["chip_origin"], .string("tap"), "a picked option is a tapped chip")
    }

    // A chip made by typing an exact match reports `chip_origin: typed`.
    func testTypedExactMatchReportsTypedChipOrigin() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        await drain()

        controller.updateText("Email")

        let events = await waitForTelemetry(from: client) { $0.type == .option }
        let optionEvent = try XCTUnwrap(events.first { $0.type == .option })
        let fields = try XCTUnwrap(optionEvent.queryData?.objectValue)
        XCTAssertEqual(fields["selected_option"], .string("Email"))
        XCTAssertEqual(fields["key"], .string("task"))
        XCTAssertEqual(fields["chip_origin"], .string("typed"))
    }

    func testImpressionWithholdsCompletedTextUnderMask() async throws {
        let (controller, client) = makeController(funnel: true, mask: true)
        controller.start()
        await drain()
        // The answer's response shows a different pill, so it earns its own impression.
        await client.respond(with: AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [
                Suggestion(parameter: "audience", text: "[audience]", required: true, options: [
                    SuggestionOption(text: "vip users", isTappable: true)
                ])
            ], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r2", requestAt: "2026-10-07T00:00:00Z", funnelTelemetry: true)
        ))
        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)

        let events = await waitForTelemetry(from: client) { event in
            event.type == .impression
                && !(event.queryData?.objectValue?["query"]?.stringValue ?? "").isEmpty
        }
        let impression = try XCTUnwrap(events.last { $0.type == .impression })
        let query = try XCTUnwrap(impression.queryData?.objectValue?["query"]?.stringValue)
        XCTAssertFalse(query.contains("Email"), "a masked impression must not carry the answer: \(query)")
        XCTAssertTrue(query.contains("{{"), "it sends the tokenized raw query instead: \(query)")
    }

    func testSubmitPromotionReportsTypedChipOrigin() async throws {
        let (controller, client) = makeController(funnel: true)
        await client.respond(with: AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [
                Suggestion(
                    parameter: "", text: "", required: false,
                    options: [SuggestionOption(text: "shoes", parameter: "product", isTappable: true)],
                    type: SuggestionType(kind: SuggestionType.traditionalAutocompleteKind)
                )
            ], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r1", requestAt: "2026-10-07T00:00:00Z", funnelTelemetry: true)
        ))
        controller.start()
        await drain()
        controller.updateText("shoes")
        controller.submit()

        let events = await waitForTelemetry(from: client) { $0.type == .option }
        let fields = try XCTUnwrap(events.last { $0.type == .option }?.queryData?.objectValue)
        XCTAssertEqual(fields["key"], .string("product"))
        XCTAssertEqual(fields["chip_origin"], .string("typed"), "a completion promoted at submit was typed")
    }

    func testIdentifiedDatePickReportsTapChipOrigin() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        await drain()
        controller.text = "Fly on september 5th"
        let identified = IdentifiedParamState(
            parameter: "travel_date", text: "september 5th", type: SuggestionType(kind: "date"))
        controller.identifiedParams = [identified]
        controller.refreshSegments()
        XCTAssertTrue(controller.startEditingIdentified(identified.id))

        controller.commitIdentifiedDate(SuggestionOption(text: "September 5 2026", isTappable: true))

        let events = await waitForTelemetry(from: client) { $0.type == .option }
        let fields = try XCTUnwrap(events.last { $0.type == .option }?.queryData?.objectValue)
        XCTAssertEqual(fields["key"], .string("travel_date"))
        XCTAssertEqual(fields["chip_origin"], .string("tap"))
        XCTAssertEqual(fields["position"], .null, "a calendar day has no list position")
        XCTAssertEqual(fields["other_options"], .array([]))
    }

    func testSubmitRecordsQueryAndFilledPills() async throws {
        let (controller, client) = makeController(funnel: true)
        controller.start()
        await drain()

        let active = try XCTUnwrap(controller.suggestions.first { $0.parameter == "task" })
        let option = try XCTUnwrap(active.options?.first)
        controller.selectOption(option, in: active)
        controller.submit()

        let events = await waitForTelemetry(from: client) { $0.type == .submit }
        let submit = try XCTUnwrap(events.first { $0.type == .submit })
        let fields = try XCTUnwrap(submit.queryData?.objectValue)
        XCTAssertEqual(fields["query"], .string("Create a Email"))
        XCTAssertEqual(fields["completed_pills"], .array([
            .object(["key": .string("task"), "value": .string("Email")])
        ]))
    }

    // MARK: - Helpers

    private func drain() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(15))
    }

    /// Long enough for fire-and-forget telemetry Tasks and a debounce tier to land.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(400))
    }

    private func waitForTelemetry(
        from client: FunnelRecordingClient,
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

/// Counts `visitorId` calls. Main-actor isolated, so the `@Sendable` closure
/// can capture it.
@MainActor
private final class VisitorCallCounter {
    var count = 0
}

/// Returns one canned response for every `suggest` and records each request
/// id sent and each telemetry event.
private actor FunnelRecordingClient: AutocompleteClient {
    private(set) var telemetryEvents: [TelemetryEvent] = []
    private(set) var requestIds: [String] = []
    private var fixed: AutocompleteResponse

    init(response: AutocompleteResponse) { self.fixed = response }

    /// Answers every later request with `response` instead.
    func respond(with response: AutocompleteResponse) { fixed = response }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        requestIds.append(request.meta.requestId)
        return fixed
    }

    func sendTelemetry(_ event: TelemetryEvent) async {
        telemetryEvents.append(event)
    }
}
