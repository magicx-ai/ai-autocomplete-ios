import XCTest
@testable import AIAutocompleteCore

/// Coverage for the dropdown's product strip as controller state: the server's
/// matched items by default, a custom search when `Configuration.products` is
/// set, `showProducts`, `mapProducts`, selection, and the strip holding the
/// dropdown open. The card mapping itself is covered in `ProductTests`.
@MainActor
final class AIAutocompleteControllerProductsTests: XCTestCase {

    private typealias Config = AIAutocompleteController.Configuration
    private typealias Search = AIAutocompleteController.ProductsConfiguration

    // MARK: - Fixtures

    private final class Recorder: @unchecked Sendable {
        var queries: [String] = []
        var selected: [String] = []
        var errors: [AIAutocompleteError] = []
        var fail = false
    }

    private func makeConfig(_ edit: (inout Config) -> Void = { _ in }) -> Config {
        var config = Config(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")), language: "en-US")
        edit(&config)
        return config
    }

    private func item(_ id: String, price: String? = nil) -> MatchedItem {
        MatchedItem(sourceId: id, title: "Item \(id)", price: price, handle: id, currency: price == nil ? nil : "USD")
    }

    private func report(_ items: [MatchedItem]) -> CustomFieldsReport {
        CustomFieldsReport(
            appliedFilters: [],
            droppedFilters: [],
            items: MatchedItems(total: items.count, matched: items)
        )
    }

    private func response(
        _ customFields: CustomFieldsReport?,
        options: [SuggestionOption] = [SuggestionOption(text: "Email", isTappable: true)]
    ) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [Suggestion(parameter: "task", text: "[type]", required: true, options: options)],
                isReady: false,
                customFields: customFields
            ),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-09-14T10:00:00Z")
        )
    }

    private func card(_ id: String) -> Product {
        Product(id: id, title: "Card \(id)")
    }

    private func makeController(
        _ config: Config,
        responding customFields: CustomFieldsReport? = nil
    ) -> AIAutocompleteController {
        AIAutocompleteController(
            configuration: config,
            client: MockAutocompleteClient(default: .success(response(customFields)))
        )
    }

    // MARK: - The server's matched items (default)

    func testTheResponsesMatchedItemsBecomeTheStrip() async {
        let controller = makeController(makeConfig(), responding: report([item("a", price: "20.00"), item("b")]))

        controller.start()
        await waitUntil { !controller.products.isEmpty }

        XCTAssertEqual(controller.products.map(\.id), ["a", "b"])
        XCTAssertEqual(controller.products.first?.url, "/products/a")
        XCTAssertEqual(controller.products.first?.price, "$20.00", "formatted in the controller's language")
    }

    func testAResponseWithoutAReportEmptiesTheStrip() async {
        // The previous cards answered a previous query.
        let mock = MockAutocompleteClient(default: .success(response(nil)))
        await mock.enqueue(.success(response(report([item("a")]))))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)

        controller.start()
        await waitUntil { !controller.products.isEmpty }
        controller.updateText("shirts")
        await waitUntil { controller.products.isEmpty }

        XCTAssertTrue(controller.products.isEmpty)
    }

    func testShowProductsOffDrawsNoStripButKeepsTheReport() async {
        let controller = makeController(makeConfig { $0.showProducts = false }, responding: report([item("a")]))

        controller.start()
        await waitUntil { controller.customFields != nil }

        XCTAssertTrue(controller.products.isEmpty)
        XCTAssertEqual(controller.customFields?.items.matched.count, 1)
    }

    func testMapProductsRewritesTheCardsWithTheirItems() async {
        let seen = Box<[String]>([])
        let config = makeConfig {
            $0.mapProducts = { cards, items in
                seen.value = items.map(\.sourceId)
                return cards.reversed().map { card in
                    var card = card
                    card.title = card.title.uppercased()
                    return card
                }
            }
        }
        let controller = makeController(config, responding: report([item("a"), item("b")]))

        controller.start()
        await waitUntil { !controller.products.isEmpty }

        XCTAssertEqual(seen.value, ["a", "b"], "items arrive in card order")
        XCTAssertEqual(controller.products.map(\.title), ["ITEM B", "ITEM A"])
    }

    func testRefreshProductsRerunsTheMapperWithoutARequest() async {
        let marker = Box("first")
        let mock = MockAutocompleteClient(default: .success(response(report([item("a")]))))
        let config = makeConfig {
            $0.mapProducts = { cards, _ in
                cards.map { card in
                    var card = card
                    card.vendor = marker.value
                    return card
                }
            }
        }
        let controller = AIAutocompleteController(configuration: config, client: mock)
        controller.start()
        await waitUntil { !controller.products.isEmpty }
        let requests = await mock.receivedRequests.count

        marker.value = "second"
        controller.refreshProducts()

        XCTAssertEqual(controller.products.first?.vendor, "second")
        let after = await mock.receivedRequests.count
        XCTAssertEqual(after, requests, "a refresh sends nothing")
    }

    // MARK: - A custom search

    func testACustomSearchOwnsTheStripAndTheServersItemsAreNotDrawn() async {
        let recorder = Recorder()
        let config = makeConfig {
            $0.products = Search { query in
                recorder.queries.append(query)
                return [Product(id: "mine", title: "Mine")]
            }
        }
        let controller = makeController(config, responding: report([item("server")]))

        controller.updateText("running shoes")
        await waitUntil { !controller.products.isEmpty }
        await waitUntil { controller.customFields != nil }

        XCTAssertEqual(controller.products.map(\.id), ["mine"])
        XCTAssertEqual(recorder.queries.last, "running shoes")
        XCTAssertEqual(controller.customFields?.items.matched.first?.sourceId, "server", "still readable")
    }

    func testLimitCapsWhatTheSearchReturns() async {
        let cards = [card("a"), card("b"), card("c")]
        let controller = makeController(makeConfig { $0.products = Search(limit: 2) { _ in cards } })

        controller.updateText("shoes")
        await waitUntil { !controller.products.isEmpty }

        XCTAssertEqual(controller.products.map(\.id), ["a", "b"])
    }

    func testABlankQueryEmptiesTheStripWithoutAskingTheSearch() async {
        let recorder = Recorder()
        let cards = [card("a")]
        let config = makeConfig {
            $0.products = Search { query in
                recorder.queries.append(query)
                return cards
            }
        }
        let controller = makeController(config)

        controller.updateText("shoes")
        await waitUntil { !controller.products.isEmpty }
        controller.updateText("   ")
        await waitUntil { controller.products.isEmpty }

        XCTAssertTrue(controller.products.isEmpty)
        XCTAssertFalse(recorder.queries.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    func testAFailedSearchEmptiesTheStripAndLeavesTheSuggestionsAlone() async {
        struct SearchFailure: Error {}
        let recorder = Recorder()
        let cards = [card("a")]
        let config = makeConfig {
            $0.onError = { recorder.errors.append($0) }
            $0.products = Search { _ in
                if recorder.fail { throw SearchFailure() }
                return cards
            }
        }
        let controller = makeController(config)

        controller.updateText("shoes")
        await waitUntil { !controller.products.isEmpty }
        recorder.fail = true
        controller.updateText("boots")
        await waitUntil { controller.products.isEmpty }
        await waitUntil { !controller.isLoading }

        XCTAssertTrue(controller.products.isEmpty)
        XCTAssertNil(controller.error)
        XCTAssertTrue(recorder.errors.isEmpty)
    }

    func testShowProductsOffRunsNoCustomSearch() async {
        let recorder = Recorder()
        let config = makeConfig {
            $0.showProducts = false
            $0.products = Search { query in
                recorder.queries.append(query)
                return []
            }
        }
        let controller = makeController(config)

        controller.updateText("shoes")
        await waitUntil { !controller.isLoading && controller.suggestions.isEmpty == false }

        XCTAssertTrue(recorder.queries.isEmpty)
    }

    // MARK: - Lifecycle and selection

    func testResetEmptiesTheStripAndStopKeepsIt() async {
        let controller = makeController(makeConfig(), responding: report([item("a")]))
        controller.start()
        await waitUntil { !controller.products.isEmpty }

        controller.stop()
        XCTAssertFalse(controller.products.isEmpty, "stop() keeps state so a re-entered view doesn't flicker")

        controller.reset()
        XCTAssertTrue(controller.products.isEmpty)
    }

    func testSelectProductCallsTheHandlerAndNavigatesNowhere() {
        let recorder = Recorder()
        let controller = makeController(makeConfig { $0.onProductSelect = { recorder.selected.append($0.id) } })

        controller.selectProduct(card("a"))

        XCTAssertEqual(recorder.selected, ["a"])
    }

    // MARK: - Dropdown visibility

    func testProductsAloneHoldTheDropdownOpen() async {
        // Options that exist but are filtered to nothing close the panel; a
        // strip with cards keeps it open.
        let controller = makeController(makeConfig(), responding: report([item("a")]))
        controller.setFocused(true)
        controller.start()
        await waitUntil { !controller.products.isEmpty }

        controller.updateText("zzz")
        XCTAssertTrue(controller.filteredOptions.isEmpty)
        XCTAssertTrue(controller.isDropdownOpen)
    }

    func testProductsDoNotOverrideAHiddenTrigger() async {
        let controller = makeController(makeConfig { $0.dropdownTrigger = .hidden }, responding: report([item("a")]))
        controller.setFocused(true)
        controller.start()
        await waitUntil { !controller.products.isEmpty }

        XCTAssertFalse(controller.isDropdownOpen)
    }

    // MARK: - Filter-zone typing

    private let colors = [
        SuggestionOption(text: "Red", isTappable: true),
        SuggestionOption(text: "Reed", isTappable: true)
    ]

    private func requestsAfterTypingInTheFilterZone(strip: CustomFieldsReport?) async -> (before: Int, after: Int) {
        let mock = MockAutocompleteClient(default: .success(response(strip, options: colors)))
        let controller = AIAutocompleteController(configuration: makeConfig(), client: mock)
        controller.start()
        await waitUntil { !controller.suggestions.isEmpty }
        await waitUntil { !controller.isLoading }
        let before = await mock.receivedRequests.count

        // "re" matches both options and answers neither: the filter zone.
        controller.updateText("re")
        XCTAssertEqual(controller.filteredOptions.map(\.text), ["Red", "Reed"])
        try? await Task.sleep(for: .milliseconds(600))
        return (before, await mock.receivedRequests.count)
    }

    func testTheSlowTickRefreshesAStripWhileTheUserTypesInTheFilterZone() async {
        // JS `shouldRefreshProducts`: the cards must narrow to what is typed
        // rather than keep answering the previous query.
        let counts = await requestsAfterTypingInTheFilterZone(strip: report([item("a")]))
        XCTAssertEqual(counts.after, counts.before + 1)
    }

    func testWithoutCardsTheFilterZoneStillHoldsTheRequest() async {
        let counts = await requestsAfterTypingInTheFilterZone(strip: nil)
        XCTAssertEqual(counts.after, counts.before)
    }

    // MARK: - Helpers

    private func waitUntil(timeout: Duration = .seconds(2), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
