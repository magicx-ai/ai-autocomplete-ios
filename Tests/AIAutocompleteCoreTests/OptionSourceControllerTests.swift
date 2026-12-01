import XCTest
@testable import AIAutocompleteCore

/// The asking half of `optionOverrides`: when the consumer is asked, with what,
/// what happens to an answer that arrives late, and the miss memory that hands
/// a phrase to the server exactly once. Mirrors the JS SDK's
/// `AIAutocomplete.optionOverrides.test.ts`.
@MainActor
final class OptionSourceControllerTests: XCTestCase {

    // MARK: - Fixtures

    /// Records what the consumer was asked, across the concurrency boundary.
    private actor Asks {
        private(set) var queries: [String] = []
        func record(_ query: String) { queries.append(query) }
        var count: Int { queries.count }
    }

    private func option(_ text: String) -> SuggestionOption {
        SuggestionOption(text: text, isTappable: true)
    }

    private func suggestion(_ parameter: String = "task") -> Suggestion {
        Suggestion(parameter: parameter, text: "[\(parameter)]", required: true, options: [])
    }

    private func target(
        key: String = "pill:1",
        query: String = "",
        parameter: String = "task"
    ) -> OptionSourceController.Target {
        OptionSourceController.Target(
            mode: .pill,
            key: key,
            parameter: parameter,
            suggestion: suggestion(parameter),
            query: query
        )
    }

    /// Drains the main actor until `condition` holds — an ask answers on its
    /// own task, so nothing is synchronous with `sync`/`tick`.
    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Asking

    func testAsksWhenAPillComesOnScreenAndCommitsTheAnswer() async {
        let asks = Asks()
        let source = OptionSourceController(overrides: [
            "task": { query, _ in
                await asks.record(query)
                return [SuggestionOption(text: "Newsletter", isTappable: true)]
            }
        ])
        var committed: [SuggestionOption] = []
        source.onCommit = { _, answer in committed = answer }

        source.sync(target: target())

        await waitUntil { !committed.isEmpty }
        XCTAssertEqual(committed.map(\.text), ["Newsletter"])
        let asked = await asks.queries
        XCTAssertEqual(asked, [""], "A pill arriving is asked for its default list")
    }

    func testDoesNotReAskAPillItIsAlreadyAnswering() async {
        let asks = Asks()
        let source = OptionSourceController(overrides: [
            "task": { query, _ in
                await asks.record(query)
                return [SuggestionOption(text: "Newsletter", isTappable: true)]
            }
        ])
        var commits = 0
        source.onCommit = { _, _ in commits += 1 }

        source.sync(target: target())
        await waitUntil { commits == 1 }
        source.sync(target: target())
        source.sync(target: target())

        let count = await asks.count
        XCTAssertEqual(count, 1, "The same pill, re-synced, is not asked again")
    }

    func testReleasesTheSearchWhenNoPillIsOnScreen() async {
        let source = OptionSourceController(overrides: ["task": { _, _ in [] }])
        var latest: OptionSearch?
        var cleared = false
        source.onSearchChange = { search in
            latest = search
            if search == nil { cleared = true }
        }

        source.sync(target: target())
        await waitUntil { latest != nil }
        source.sync(target: nil)

        XCTAssertTrue(cleared, "Leaving the pill clears the consumer search with it")
        XCTAssertNil(latest)
    }

    // MARK: - Tick cadence

    func testFastTickWaitsForTwoCharactersOfChange() {
        let source = OptionSourceController(overrides: [
            "task": { _, _ in [SuggestionOption(text: "Newsletter", isTappable: true)] }
        ])
        // `sync` records the ask synchronously, so the delta below is measured
        // against `""` whether or not the answer has landed yet.
        source.sync(target: target())

        XCTAssertEqual(source.tick(target: target(query: "M"), minDiff: 2), .owns)
        XCTAssertEqual(source.tick(target: target(query: "Me"), minDiff: 2), .asked)
    }

    func testSlowTickTakesAnyChange() async {
        let source = OptionSourceController(overrides: [
            "task": { _, _ in [SuggestionOption(text: "Newsletter", isTappable: true)] }
        ])
        source.sync(target: target())

        XCTAssertEqual(source.tick(target: target(query: ""), minDiff: 1), .owns)
        XCTAssertEqual(source.tick(target: target(query: "M"), minDiff: 1), .asked)
    }

    func testATickForAPillWithoutAnOverrideIsTheServers() {
        let source = OptionSourceController(overrides: ["task": { _, _ in [] }])
        XCTAssertEqual(source.tick(target: nil, minDiff: 1), .no)
    }

    // MARK: - Miss memory

    func testAPhraseAnsweredEmptyIsHandedToTheServerAndNotReAsked() async {
        let asks = Asks()
        let source = OptionSourceController(overrides: [
            "task": { query, _ in
                await asks.record(query)
                return query == "zz" ? [] : [SuggestionOption(text: "Newsletter", isTappable: true)]
            }
        ])
        var misses = 0
        source.onCommit = { _, answer in if answer.isEmpty { misses += 1 } }

        source.sync(target: target())
        XCTAssertEqual(source.tick(target: target(query: "zz"), minDiff: 1), .asked)
        await waitUntil { misses == 1 }

        XCTAssertFalse(
            source.owns(parameter: "task", query: "zz"),
            "Once the consumer has said there is nothing for a phrase, the server owns it"
        )
        XCTAssertEqual(source.tick(target: target(query: "zz"), minDiff: 1), .no)
        XCTAssertTrue(source.owns(parameter: "task", query: "zzz"), "Only the missed phrase is released")
    }

    func testResetForgetsTheMiss() async {
        let source = OptionSourceController(overrides: ["task": { _, _ in [] }])
        var commits = 0
        source.onCommit = { _, _ in commits += 1 }

        source.sync(target: target(query: "zz"))
        await waitUntil { commits == 1 }
        XCTAssertFalse(source.owns(parameter: "task", query: "zz"))

        source.reset()
        XCTAssertTrue(source.owns(parameter: "task", query: "zz"), "A new session has missed nothing")
    }

    // MARK: - Superseding and failure

    func testASupersededAnswerNeverLands() async {
        let source = OptionSourceController(overrides: [
            "task": { query, _ in
                if query.isEmpty {
                    try? await Task.sleep(for: .milliseconds(120))
                    return [SuggestionOption(text: "stale", isTappable: true)]
                }
                return [SuggestionOption(text: "fresh", isTappable: true)]
            }
        ])
        var committed: [String] = []
        source.onCommit = { _, answer in committed.append(contentsOf: answer.map(\.text)) }

        source.sync(target: target())
        XCTAssertEqual(source.tick(target: target(query: "Me"), minDiff: 1), .asked)

        await waitUntil { !committed.isEmpty }
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(committed, ["fresh"], "The abandoned ask must not write over the newer one")
    }

    func testAThrowingOverrideReadsAsAnEmptyAnswer() async {
        struct Boom: Error {}
        let source = OptionSourceController(overrides: ["task": { _, _ in throw Boom() }])
        var commits: [[SuggestionOption]] = []
        source.onCommit = { _, answer in commits.append(answer) }

        source.sync(target: target())

        await waitUntil { !commits.isEmpty }
        XCTAssertEqual(commits.first?.isEmpty, true)
        XCTAssertFalse(
            source.owns(parameter: "task", query: ""),
            "A contained failure counts as the miss it looks like"
        )
    }

    // MARK: - Loading state

    func testAnAnswerInsideTheGraceNeverRaisesTheLoadingState() async {
        let source = OptionSourceController(overrides: [
            "task": { _, _ in [SuggestionOption(text: "Newsletter", isTappable: true)] }
        ])
        var loadingSeen = false
        source.onSearchChange = { if $0?.isLoading == true { loadingSeen = true } }
        var commits = 0
        source.onCommit = { _, _ in commits += 1 }

        source.sync(target: target())
        await waitUntil { commits == 1 }
        try? await Task.sleep(for: .milliseconds(80))

        XCTAssertFalse(loadingSeen, "A list that is already in memory must not flash the skeleton")
    }

    func testASlowAnswerRaisesTheLoadingStateAndClearsIt() async {
        let source = OptionSourceController(overrides: [
            "task": { _, _ in
                try? await Task.sleep(for: .milliseconds(120))
                return [SuggestionOption(text: "Newsletter", isTappable: true)]
            }
        ])
        var searches: [OptionSearch] = []
        source.onSearchChange = { if let search = $0 { searches.append(search) } }

        source.sync(target: target())

        await waitUntil { searches.contains { $0.isLoading } }
        await waitUntil { searches.contains { !$0.isLoading } }
        XCTAssertEqual(searches.last?.isLoading, false)
        XCTAssertEqual(searches.last?.query, "")
        XCTAssertEqual(searches.last?.parameter, "task")
    }

    // MARK: - Schema 1.0

    func testAnAnswerOptionWithoutAParameterTakesThePills() async {
        // Client-created options name no catalog parameter; they answer the
        // pill they were asked for (the same default the old sync path gave).
        let source = OptionSourceController(overrides: [
            "task": { _, _ in [
                SuggestionOption(text: "Newsletter", isTappable: true),
                SuggestionOption(text: "Other", parameter: "channel", isTappable: true)
            ] }
        ])
        var committed: [SuggestionOption] = []
        source.onCommit = { _, answer in committed = answer }

        source.sync(target: target())

        await waitUntil { !committed.isEmpty }
        XCTAssertEqual(committed.map(\.parameter), ["task", "channel"])
    }

    func testDisposeSettlesASearchLeftLoading() async {
        let source = OptionSourceController(overrides: [
            "task": { _, _ in
                try await Task.sleep(for: .seconds(5))
                return []
            }
        ])
        var latest: OptionSearch?
        source.onSearchChange = { latest = $0 }

        source.sync(target: target())
        await waitUntil { latest?.isLoading == true }
        source.dispose()

        XCTAssertEqual(latest?.isLoading, false, "stop() must not leave the skeleton up")
    }
}
