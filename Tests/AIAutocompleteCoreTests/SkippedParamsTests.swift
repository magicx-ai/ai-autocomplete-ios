import XCTest
@testable import AIAutocompleteCore

/// Coverage for the pure `SkippedParams` engine: the wire fold and the
/// raced-skip response reconciliation. Mirrors React's
/// `utils/skippedParams.ts` tests plus the reconciliation branch of
/// `controllers/fetchController.ts`.
final class SkippedParamsTests: XCTestCase {

    // MARK: - Fixtures

    private func skip(_ parameter: String, id: UUID = UUID()) -> SkippedParamState {
        SkippedParamState(id: id, parameter: parameter, suggestionPlaceholder: "[\(parameter)]")
    }

    private func filled(_ parameter: String, _ text: String) -> CompletedParam {
        CompletedParam(placeholder: "{{\(parameter.uppercased())_1}}", parameter: parameter, text: text)
    }

    private func suggestion(_ parameter: String) -> Suggestion {
        Suggestion(parameter: parameter, text: "[\(parameter)]", required: true, options: nil)
    }

    // MARK: - folded(into:skipped:)

    func testFoldReturnsCompletedUnchangedWhenNothingWasSkipped() {
        let completed = [filled("task", "Email")]

        let result = SkippedParams.folded(into: completed, skipped: [])

        XCTAssertEqual(result, completed)
    }

    func testFoldAppendsOneSentinelEntryPerSkip() {
        let completed = [filled("task", "Email")]

        let result = SkippedParams.folded(
            into: completed,
            skipped: [skip("goal"), skip("audience")]
        )

        XCTAssertEqual(result.map(\.parameter), ["task", "goal", "audience"])
        XCTAssertEqual(result.map(\.text), ["Email", "skipped", "skipped"])
    }

    /// Skips carry no placeholder: nothing was substituted into `raw_query`,
    /// so a `{{TYPE_N}}` token would point at text that doesn't exist.
    func testSkippedEntriesCarryAnEmptyPlaceholder() {
        let result = SkippedParams.folded(into: [], skipped: [skip("goal")])

        XCTAssertEqual(result.map(\.placeholder), [""])
    }

    /// Sending both would tell the server the parameter is simultaneously
    /// answered and declined.
    func testFoldDropsASkipWhoseTypeEndedUpFilled() {
        let completed = [filled("goal", "grow revenue")]

        let result = SkippedParams.folded(into: completed, skipped: [skip("goal")])

        XCTAssertEqual(result, completed)
    }

    func testFoldKeepsUnrelatedSkipsWhenOneTypeIsFilled() {
        let completed = [filled("goal", "grow revenue")]

        let result = SkippedParams.folded(
            into: completed,
            skipped: [skip("goal"), skip("audience")]
        )

        XCTAssertEqual(result.map(\.parameter), ["goal", "audience"])
        XCTAssertEqual(result.map(\.text), ["grow revenue", "skipped"])
    }

    // MARK: - reconciled(_:skippedAtRequest:skippedNow:placeholderParameter:)

    func testReconcileIsANoOpWhenNoSkipRacedTheRequest() {
        let carried = skip("goal")
        let suggestions = [suggestion("goal"), suggestion("audience")]

        let result = SkippedParams.reconciled(
            suggestions,
            skippedAtRequest: [carried],
            skippedNow: [carried],
            placeholderParameter: "placeholder"
        )

        XCTAssertEqual(result, suggestions)
    }

    /// The request didn't carry this skip, so the server had no way to know —
    /// dropping it client-side is what keeps the pill from resurrecting.
    func testReconcileDropsASuggestionSkippedWhileTheRequestWasInFlight() {
        let raced = skip("goal")

        let result = SkippedParams.reconciled(
            [suggestion("goal"), suggestion("audience")],
            skippedAtRequest: [],
            skippedNow: [raced],
            placeholderParameter: "placeholder"
        )

        XCTAssertEqual(result.map(\.parameter), ["audience"])
    }

    /// The server wins on a skip it was actually told about: if it re-suggests
    /// that type anyway (a required param it refuses to drop), the pill comes
    /// back.
    func testReconcileKeepsASuggestionForASkipTheRequestCarried() {
        let carried = skip("goal")
        let raced = skip("audience")

        let result = SkippedParams.reconciled(
            [suggestion("goal"), suggestion("audience")],
            skippedAtRequest: [carried],
            skippedNow: [carried, raced],
            placeholderParameter: "placeholder"
        )

        XCTAssertEqual(result.map(\.parameter), ["goal"])
    }

    /// Placeholder rows carry the input's placeholder text, not a skippable
    /// parameter — they are never filtered, even on a type collision.
    func testReconcileNeverDropsPlaceholderRows() {
        let raced = SkippedParamState(parameter: "placeholder", suggestionPlaceholder: "Create a")

        let result = SkippedParams.reconciled(
            [suggestion("placeholder"), suggestion("goal")],
            skippedAtRequest: [],
            skippedNow: [raced],
            placeholderParameter: "placeholder"
        )

        XCTAssertEqual(result.map(\.parameter), ["placeholder", "goal"])
    }

    /// Same type, different identity: matching on `id` (not `parameter`) is what
    /// tells a carried skip apart from one recorded mid-flight.
    func testReconcileMatchesTheSnapshotByIdentityNotType() {
        let carried = skip("goal")
        let recordedAgain = skip("goal")

        let result = SkippedParams.reconciled(
            [suggestion("goal")],
            skippedAtRequest: [carried],
            skippedNow: [carried, recordedAgain],
            placeholderParameter: "placeholder"
        )

        XCTAssertTrue(result.isEmpty)
    }
}
