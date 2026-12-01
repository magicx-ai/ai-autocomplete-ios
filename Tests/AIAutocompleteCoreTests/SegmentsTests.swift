import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `Segments.derive` and `Segments.reconcile`. They
/// share the same forward-cursor walk, so the cases here exercise the
/// boundary semantics — params at the start / middle / end of text,
/// consecutive vs. separated, missing / duplicated / out-of-order — once per
/// function. Mirrors React's `utils/segments.ts` behavior.
final class SegmentsTests: XCTestCase {

    // MARK: - Fixtures

    private func param(
        id: UUID = UUID(),
        parameter: String = "task",
        text: String
    ) -> CompletedParamState {
        CompletedParamState(
            id: id,
            placeholder: "",
            parameter: parameter,
            text: text,
            suggestionParameter: parameter,
            suggestionPlaceholder: "",
            options: []
        )
    }

    // MARK: - derive

    func testDeriveReturnsEmptyForEmptyTextAndNoParams() {
        XCTAssertEqual(Segments.derive(text: "", completedParams: []), [])
    }

    func testDeriveReturnsSingleTextSegmentWhenNoParams() {
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: []),
            [.text("Create an automation")]
        )
    }

    func testDeriveWrapsParamWithSurroundingTextSegments() {
        let pill = param(text: "automation")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation today", completedParams: [pill]),
            [.text("Create an "), .completed(value: "automation", param: pill), .text(" today")]
        )
    }

    func testDeriveDoesNotEmitEmptyLeadingTextWhenParamIsAtStart() {
        let pill = param(text: "Create")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [pill]),
            [.completed(value: "Create", param: pill), .text(" an automation")]
        )
    }

    func testDeriveDoesNotEmitEmptyTrailingTextWhenParamIsAtEnd() {
        let pill = param(text: "automation")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [pill]),
            [.text("Create an "), .completed(value: "automation", param: pill)]
        )
    }

    func testDeriveEmitsConsecutiveCompletedSegmentsWithNoTextBetween() {
        let alpha = param(text: "Create")
        let beta = param(parameter: "scope", text: " an")
        // No gap between matches → no .text segment between them.
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [alpha, beta]),
            [
                .completed(value: "Create", param: alpha),
                .completed(value: " an", param: beta),
                .text(" automation")
            ]
        )
    }

    func testDeriveAdvancesCursorPastEachMatch() {
        // Two identical-text params; each match should advance past the
        // previous, so both are placed at their distinct occurrences.
        let id1 = UUID()
        let id2 = UUID()
        let alpha = param(id: id1, text: "email")
        let beta = param(id: id2, text: "email")
        XCTAssertEqual(
            Segments.derive(text: "Send email about email updates", completedParams: [alpha, beta]),
            [
                .text("Send "),
                .completed(value: "email", param: alpha),
                .text(" about "),
                .completed(value: "email", param: beta),
                .text(" updates")
            ]
        )
    }

    func testDeriveSkipsParamWhoseTextCannotBeFoundAtOrAfterCursor() {
        // First param matches → cursor lands past "automation".
        // Second param's text is "Create" which exists *before* the cursor —
        // skipped silently (the cursor never backtracks).
        let alpha = param(text: "automation")
        let beta = param(text: "Create")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [alpha, beta]),
            [.text("Create an "), .completed(value: "automation", param: alpha)]
        )
    }

    func testDeriveSkipsParamWhoseTextIsMissingEntirely() {
        let alpha = param(text: "automation")
        let beta = param(text: "missing")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [alpha, beta]),
            [.text("Create an "), .completed(value: "automation", param: alpha)]
        )
    }

    func testDeriveHandlesEmojiBoundaries() {
        // String.range(of:) works on grapheme clusters, so the cursor advances
        // by characters and doesn't slice through the emoji.
        let pill = param(text: "automation")
        XCTAssertEqual(
            Segments.derive(text: "🎉 Create automation 🎉", completedParams: [pill]),
            [.text("🎉 Create "), .completed(value: "automation", param: pill), .text(" 🎉")]
        )
    }

    // MARK: - reconcile

    func testReconcileReturnsAllValidWhenEachParamMatchesInOrder() {
        let alpha = param(text: "automation")
        let beta = param(text: "new users")
        let result = Segments.reconcile(
            text: "Create an automation for new users",
            completedParams: [alpha, beta]
        )
        XCTAssertEqual(result, .init(valid: [alpha, beta], invalid: []))
    }

    func testReconcileFlagsParamWhoseTextIsMissing() {
        let alpha = param(text: "automation")
        let missing = param(text: "ghost")
        let result = Segments.reconcile(
            text: "Create an automation",
            completedParams: [alpha, missing]
        )
        XCTAssertEqual(result, .init(valid: [alpha], invalid: [missing]))
    }

    func testReconcileFlagsOutOfOrderParam() {
        // Second param's text "Create" exists, but only before the cursor
        // left by the first match → flagged invalid.
        let alpha = param(text: "automation")
        let beta = param(text: "Create")
        let result = Segments.reconcile(
            text: "Create an automation",
            completedParams: [alpha, beta]
        )
        XCTAssertEqual(result, .init(valid: [alpha], invalid: [beta]))
    }

    func testReconcileReturnsEmptySplitWhenInputIsEmpty() {
        let result = Segments.reconcile(text: "", completedParams: [])
        XCTAssertEqual(result, .init(valid: [], invalid: []))
    }

    func testReconcileFlagsAllAsInvalidWhenTextIsCleared() {
        let alpha = param(text: "automation")
        let beta = param(text: "new users")
        let result = Segments.reconcile(text: "", completedParams: [alpha, beta])
        XCTAssertEqual(result, .init(valid: [], invalid: [alpha, beta]))
    }

    func testReconcilePreservesDeclarationOrderAcrossSplit() {
        // Interleave invalid params throughout — both arrays should reflect
        // the input order, never a different sort.
        let alpha = param(text: "automation")
        let bad1 = param(text: "ghost1")
        let beta = param(text: "new users")
        let bad2 = param(text: "ghost2")
        let result = Segments.reconcile(
            text: "Create an automation for new users",
            completedParams: [alpha, bad1, beta, bad2]
        )
        XCTAssertEqual(result, .init(valid: [alpha, beta], invalid: [bad1, bad2]))
    }

    // MARK: - Identified params

    private func identified(
        id: UUID = UUID(),
        parameter: String = "contact",
        text: String
    ) -> IdentifiedParamState {
        IdentifiedParamState(id: id, parameter: parameter, text: text)
    }

    func testDeriveEmitsIdentifiedSegmentsInTextOrder() {
        let pill = identified(text: "Bob")
        XCTAssertEqual(
            Segments.derive(text: "Send email to Bob", completedParams: [], identifiedParams: [pill]),
            [.text("Send email to "), .identified(value: "Bob", param: pill)]
        )
    }

    func testDeriveInterleavesCompletedAndIdentifiedByPosition() {
        // The two walks run independently; the merge must order by start
        // offset, not by kind — the identified span sits *before* the
        // completed one here.
        let contact = identified(text: "Bob")
        let task = param(text: "reminder")
        XCTAssertEqual(
            Segments.derive(
                text: "Ping Bob with a reminder",
                completedParams: [task],
                identifiedParams: [contact]
            ),
            [
                .text("Ping "),
                .identified(value: "Bob", param: contact),
                .text(" with a "),
                .completed(value: "reminder", param: task)
            ]
        )
    }

    func testDeriveSkipsAnIdentifiedOccurrenceInsideACompletedParam() {
        // "Bob" occurs only inside the completed "Bob Smith" — identified
        // params never override or overlap completed coverage, so it's
        // dropped rather than splitting the completed run.
        let contact = identified(text: "Bob")
        let recipient = param(text: "Bob Smith")
        XCTAssertEqual(
            Segments.derive(
                text: "Email Bob Smith",
                completedParams: [recipient],
                identifiedParams: [contact]
            ),
            [.text("Email "), .completed(value: "Bob Smith", param: recipient)]
        )
    }

    func testDeriveUsesTheNextFreeOccurrenceWhenTheFirstIsCovered() {
        // First "Bob" is inside the completed param; the walk keeps scanning
        // and pills the second, uncovered one.
        let contact = identified(text: "Bob")
        let recipient = param(text: "Bob Smith")
        XCTAssertEqual(
            Segments.derive(
                text: "Email Bob Smith about Bob",
                completedParams: [recipient],
                identifiedParams: [contact]
            ),
            [
                .text("Email "),
                .completed(value: "Bob Smith", param: recipient),
                .text(" about "),
                .identified(value: "Bob", param: contact)
            ]
        )
    }

    func testDeriveWithoutIdentifiedParamsIsUnchanged() {
        // The parameter defaults to empty, so every existing call site keeps
        // its exact previous output.
        let pill = param(text: "automation")
        XCTAssertEqual(
            Segments.derive(text: "Create an automation", completedParams: [pill]),
            Segments.derive(text: "Create an automation", completedParams: [pill], identifiedParams: [])
        )
    }

    func testReconcileIdentifiedKeepsParamsThatStillLocate() {
        let contact = identified(text: "Bob")
        let result = Segments.reconcileIdentified(
            text: "Send email to Bob",
            completedParams: [],
            identifiedParams: [contact]
        )
        XCTAssertEqual(result, .init(valid: [contact], invalid: []))
    }

    func testReconcileIdentifiedDropsParamWhoseTextWasEditedAway() {
        let contact = identified(text: "Bob")
        let result = Segments.reconcileIdentified(
            text: "Send email to Bo",
            completedParams: [],
            identifiedParams: [contact]
        )
        XCTAssertEqual(result, .init(valid: [], invalid: [contact]))
    }

    func testReconcileIdentifiedDropsParamNowCoveredByACompletedParam() {
        // A selection (or exact-match promotion) claimed the span the
        // identified param occupied — it must not survive as a second pill.
        let contact = identified(text: "Bob")
        let recipient = param(text: "Bob")
        let result = Segments.reconcileIdentified(
            text: "Email Bob",
            completedParams: [recipient],
            identifiedParams: [contact]
        )
        XCTAssertEqual(result, .init(valid: [], invalid: [contact]))
    }

    func testReconcileIdentifiedPreservesDeclarationOrderAcrossSplit() {
        let alpha = identified(text: "Bob")
        let ghost = identified(text: "Nobody")
        let beta = identified(text: "Friday")
        let result = Segments.reconcileIdentified(
            text: "Remind Bob on Friday",
            completedParams: [],
            identifiedParams: [alpha, ghost, beta]
        )
        XCTAssertEqual(result, .init(valid: [alpha, beta], invalid: [ghost]))
    }

    // MARK: - identifiedChip(in:endingAt:)

    func testIdentifiedChipFindsTheChipEndingAtTheOffset() throws {
        let contact = identified(text: "Bob")
        let segments = Segments.derive(
            text: "Send email to Bob today",
            completedParams: [],
            identifiedParams: [contact]
        )
        let hit = try XCTUnwrap(Segments.identifiedChip(in: segments, endingAt: 17))
        XCTAssertEqual(hit.param, contact)
        XCTAssertEqual(hit.start, 14)
        XCTAssertEqual(hit.end, 17)
    }

    func testIdentifiedChipIgnoresOffsetsInsideOrOutsideTheChip() {
        let contact = identified(text: "Bob")
        let segments = Segments.derive(
            text: "Send email to Bob today",
            completedParams: [],
            identifiedParams: [contact]
        )
        // Only the trailing edge counts — the caret never enters a chip.
        XCTAssertNil(Segments.identifiedChip(in: segments, endingAt: 14))
        XCTAssertNil(Segments.identifiedChip(in: segments, endingAt: 16))
        XCTAssertNil(Segments.identifiedChip(in: segments, endingAt: 23))
    }

    func testIdentifiedChipDoesNotMatchACompletedChipsTrailingEdge() {
        // Completed chips delete through the re-edit lifecycle instead.
        let pill = param(text: "Bob")
        let segments = Segments.derive(text: "Send email to Bob today", completedParams: [pill])
        XCTAssertNil(Segments.identifiedChip(in: segments, endingAt: 17))
    }

    func testIdentifiedChipOffsetsAreUTF16CodeUnits() {
        let contact = identified(text: "Bob")
        // "👋" is two UTF-16 code units, so "Hi 👋 to " spans 9 of them and the
        // chip sits at [9, 12) — not [8, 11), which a Character count would give.
        let segments = Segments.derive(
            text: "Hi 👋 to Bob now",
            completedParams: [],
            identifiedParams: [contact]
        )
        XCTAssertNil(Segments.identifiedChip(in: segments, endingAt: 11))
        XCTAssertNotNil(Segments.identifiedChip(in: segments, endingAt: 12))
    }

    // MARK: - Answers that share text (whole words first)

    func testDerivePutsAShortAnswerOnItsStandaloneWordNotInsideAnEarlierWord() {
        // A size "m" belongs on the standalone "m", not the "m" of "Women's".
        let size = param(parameter: "size", text: "m")
        let material = param(parameter: "material", text: "mesh")
        XCTAssertEqual(
            Segments.derive(text: "Women's shoes in m mesh ", completedParams: [size, material]),
            [
                .text("Women's shoes in "),
                .completed(value: "m", param: size),
                .text(" "),
                .completed(value: "mesh", param: material),
                .text(" ")
            ]
        )
    }

    func testDeriveSkipsTheLetterAfterAnApostropheForAWholeWord() {
        let size = param(parameter: "size", text: "s")
        XCTAssertEqual(
            Segments.derive(text: "Women's shoes in s ", completedParams: [size]),
            [.text("Women's shoes in "), .completed(value: "s", param: size), .text(" ")]
        )
    }

    func testDeriveFallsBackToAnInWordOccurrenceWhenNoWholeWordExists() {
        // No word breaks at all (CJK): locates exactly as the plain search did.
        let size = param(parameter: "size", text: "M")
        XCTAssertEqual(
            Segments.derive(text: "红色M码的鞋", completedParams: [size]),
            [.text("红色"), .completed(value: "M", param: size), .text("码的鞋")]
        )
    }

    func testCompletedParamsEndIsTheUTF16OffsetPastTheLastLocatedAnswer() {
        let size = param(parameter: "size", text: "m")
        XCTAssertEqual(
            Segments.completedParamsEnd(text: "Women's shoes in m me", completedParams: [size]),
            18
        )
        XCTAssertEqual(Segments.completedParamsEnd(text: "Women's shoes", completedParams: []), 0)
    }
}
