import XCTest
@testable import AIAutocompleteCore

/// Pure-function coverage for `Filtering`. Mirrors React's
/// `tests/utils/filtering.test.ts` test cases (so the two SDKs stay in lockstep
/// on filter behavior) plus Swift-specific UTF-16 edge cases.
final class FilteringTests: XCTestCase {

    // MARK: - Fixtures

    private func opt(_ text: String, tappable: Bool = true) -> SuggestionOption {
        SuggestionOption(text: text, isTappable: tappable)
    }

    // MARK: - effectiveFilterBase

    func testEffectiveFilterBaseReturnsUnchangedWhenAlreadySet() {
        XCTAssertEqual(
            Filtering.effectiveFilterBase(text: "Create a task", filterBase: 9, placeholderText: "Create a"),
            9
        )
    }

    func testEffectiveFilterBaseReturnsUnchangedWhenPlaceholderEmpty() {
        XCTAssertEqual(
            Filtering.effectiveFilterBase(text: "anything", filterBase: 0, placeholderText: ""),
            0
        )
    }

    func testEffectiveFilterBasePromotesWhenTextStartsWithPlaceholder() {
        XCTAssertEqual(
            Filtering.effectiveFilterBase(text: "Create a task", filterBase: 0, placeholderText: "Create a"),
            8
        )
    }

    func testEffectiveFilterBaseIsCaseInsensitive() {
        XCTAssertEqual(
            Filtering.effectiveFilterBase(text: "CREATE A task", filterBase: 0, placeholderText: "Create a"),
            8
        )
    }

    func testEffectiveFilterBaseReturnsZeroWhenTextDoesntStartWithPlaceholder() {
        XCTAssertEqual(
            Filtering.effectiveFilterBase(text: "Send an email", filterBase: 0, placeholderText: "Create a"),
            0
        )
    }

    // MARK: - isTypingPlaceholderPrefix
    // (mirrors React `utils/filtering.test.ts` — the shared predicate behind
    // both the §7.1 placeholder-prefix suppression and the dropdown's
    // "this isn't a filter query" exception.)

    func testIsTypingPlaceholderPrefixTrueForAPartialLeadIn() {
        XCTAssertTrue(
            Filtering.isTypingPlaceholderPrefix(
                text: "Cre", completedParamCount: 0, placeholderText: "Create a"
            )
        )
    }

    func testIsTypingPlaceholderPrefixIsCaseInsensitive() {
        XCTAssertTrue(
            Filtering.isTypingPlaceholderPrefix(
                text: "cRe", completedParamCount: 0, placeholderText: "Create a"
            )
        )
    }

    func testIsTypingPlaceholderPrefixFalseOnceTheTextDeviates() {
        XCTAssertFalse(
            Filtering.isTypingPlaceholderPrefix(
                text: "Ema", completedParamCount: 0, placeholderText: "Create a"
            )
        )
    }

    func testIsTypingPlaceholderPrefixFalseWhenAParamIsCompleted() {
        // Once a param is filled the user is past the lead-in, so typed text
        // is a filter query again even if it happens to prefix the placeholder.
        XCTAssertFalse(
            Filtering.isTypingPlaceholderPrefix(
                text: "Cre", completedParamCount: 1, placeholderText: "Create a"
            )
        )
    }

    func testIsTypingPlaceholderPrefixFalseForEmptyTextOrPlaceholder() {
        XCTAssertFalse(
            Filtering.isTypingPlaceholderPrefix(
                text: "", completedParamCount: 0, placeholderText: "Create a"
            )
        )
        XCTAssertFalse(
            Filtering.isTypingPlaceholderPrefix(
                text: "Cre", completedParamCount: 0, placeholderText: ""
            )
        )
    }

    // MARK: - extractFilterQuery

    func testExtractFilterQueryWithFilterBaseAtZeroReturnsFullText() {
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "hello world", filterBase: 0, isInProgress: false),
            "hello world"
        )
    }

    func testExtractFilterQueryReturnsFullRegionWhenInProgress() {
        // Even with no preceding space, in_progress means filter from filterBase.
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "abc def", filterBase: 1, isInProgress: true),
            "bc def"
        )
    }

    func testExtractFilterQueryReturnsFullRegionWhenPrevIsSpace() {
        // "Create a task" — filterBase=9 lands right after the space.
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "Create a task", filterBase: 9, isInProgress: false),
            "task"
        )
    }

    func testExtractFilterQuerySkipsMidWordTextUntilFirstSpace() {
        // "abc def" — filterBase=1 inside "abc", no in_progress.
        // Returns everything after the first space inside the region: "def".
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "abc def", filterBase: 1, isInProgress: false),
            "def"
        )
    }

    func testExtractFilterQueryReturnsEmptyWhenMidWordWithNoSpace() {
        // filterBase inside a word and no space follows → empty.
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "abcdef", filterBase: 1, isInProgress: false),
            ""
        )
    }

    func testExtractFilterQueryHandlesOutOfRangeFilterBase() {
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "abc", filterBase: 99, isInProgress: false),
            ""
        )
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "abc", filterBase: -1, isInProgress: false),
            ""
        )
    }

    func testExtractFilterQueryHandlesEmptyTextAtZero() {
        XCTAssertEqual(
            Filtering.extractFilterQuery(text: "", filterBase: 0, isInProgress: false),
            ""
        )
    }

    // MARK: - findPrefixOverlap (ported from React's test cases)

    func testFindPrefixOverlapMultiWordWithTrailingSpace() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(
                prefix: "Create an email to onboard new users who didn't ",
                optionText: "who didn't sign in"
            ),
            11
        )
    }

    func testFindPrefixOverlapMultiWordWithoutTrailingSpace() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "users who didn't", optionText: "who didn't sign in"),
            10
        )
    }

    func testFindPrefixOverlapSingleWordWithTrailingSpace() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "Create a ", optionText: "a campaign"),
            2
        )
    }

    func testFindPrefixOverlapMidWordPartialNoTrailingSpace() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "Create a campa", optionText: "campaign"),
            5
        )
    }

    func testFindPrefixOverlapReturnsZeroWhenNoOverlap() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "Create a ", optionText: "email"),
            0
        )
    }

    func testFindPrefixOverlapReturnsZeroForEmptyPrefix() {
        XCTAssertEqual(Filtering.findPrefixOverlap(prefix: "", optionText: "anything"), 0)
    }

    func testFindPrefixOverlapReturnsZeroForEmptyOptionText() {
        XCTAssertEqual(Filtering.findPrefixOverlap(prefix: "some prefix", optionText: ""), 0)
    }

    func testFindPrefixOverlapIsCaseInsensitive() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "WHO DIDN'T ", optionText: "who didn't sign in"),
            11
        )
    }

    func testFindPrefixOverlapFindsLongestMatchGreedy() {
        // "a b c" overlaps (length 5), not just "c" (length 1).
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "x a b c ", optionText: "a b c d"),
            6
        )
    }

    func testFindPrefixOverlapDetectsFullWordOverlap() {
        XCTAssertEqual(
            Filtering.findPrefixOverlap(prefix: "Create email ", optionText: "email campaign"),
            6
        )
    }

    // MARK: - filter

    func testFilterReturnsAllOptionsForEmptyQuery() {
        let options = [opt("Email"), opt("Slack"), opt("Section", tappable: false)]
        XCTAssertEqual(Filtering.filter(options, matching: ""), options)
    }

    func testFilterReturnsAllOptionsForWhitespaceOnlyQuery() {
        let options = [opt("Email"), opt("Slack")]
        XCTAssertEqual(Filtering.filter(options, matching: "   "), options)
    }

    func testFilterMatchesSubstringCaseInsensitively() {
        let options = [opt("Email campaign"), opt("Slack message"), opt("Email blast")]
        let result = Filtering.filter(options, matching: "EMAIL")
        XCTAssertEqual(result.map(\.text), ["Email campaign", "Email blast"])
    }

    func testFilterIgnoresLeadingWhitespaceInQuery() {
        let options = [opt("Email"), opt("Slack")]
        let result = Filtering.filter(options, matching: "  email")
        XCTAssertEqual(result.map(\.text), ["Email"])
    }

    func testFilterAlwaysIncludesNonTappableOptions() {
        // Non-tappable rows (headers, info) pass through unconditionally so
        // section structure remains stable across keystrokes.
        let options = [
            opt("Channels", tappable: false),
            opt("Email"),
            opt("Slack")
        ]
        let result = Filtering.filter(options, matching: "email")
        XCTAssertEqual(result.map(\.text), ["Channels", "Email"])
    }

    func testFilterReturnsOnlyNonTappableWhenNothingMatches() {
        let options = [
            opt("Section", tappable: false),
            opt("Email"),
            opt("Slack")
        ]
        XCTAssertEqual(Filtering.filter(options, matching: "zzz").map(\.text), ["Section"])
    }

    // MARK: - findExactMatch

    func testFindExactMatchReturnsOptionWhenTextEquals() {
        let options = [opt("Email"), opt("Slack")]
        XCTAssertEqual(Filtering.findExactMatch(in: options, matching: "email")?.text, "Email")
    }

    func testFindExactMatchTrimsWhitespace() {
        let options = [opt("Email")]
        XCTAssertEqual(Filtering.findExactMatch(in: options, matching: "  Email  ")?.text, "Email")
    }

    func testFindExactMatchReturnsNilForPartialMatch() {
        let options = [opt("Email campaign")]
        XCTAssertNil(Filtering.findExactMatch(in: options, matching: "Email"))
    }

    func testFindExactMatchReturnsNilForEmptyQuery() {
        let options = [opt("Email")]
        XCTAssertNil(Filtering.findExactMatch(in: options, matching: ""))
        XCTAssertNil(Filtering.findExactMatch(in: options, matching: "   "))
    }

    func testFindExactMatchSkipsNonTappable() {
        // A non-tappable row whose text exactly equals the query must not be
        // promoted — promotion implies selection, which non-tappable rows can't
        // accept (matches React's `is_tappable` gate).
        let options = [
            opt("Email", tappable: false),
            opt("Email blast")
        ]
        XCTAssertNil(Filtering.findExactMatch(in: options, matching: "email"))
    }

    func testFindExactMatchReturnsFirstMatchWhenDuplicatesExist() {
        let options = [opt("Email"), opt("EMAIL")]
        // Both compare equal under .lowercased(); first wins.
        XCTAssertEqual(Filtering.findExactMatch(in: options, matching: "email")?.text, "Email")
    }

    // MARK: - findTypedExactMatch (meta.phrase_exact_match)

    // "Pantalones" was the in-progress word the last request ended in; the
    // response cut it, so `filterBase` sits mid-word and the filter query is
    // only what follows the next space ("de mujer").
    private let phraseText = "Pantalones de mujer"
    private let phraseBase = 3  // inside "Pantalones"

    func testFindTypedExactMatchComparesThePhraseFromTheCutWordWhenSwitchOn() {
        let options = [opt("Pantalones de mujer"), opt("Pantalones cortos")]
        let match = Filtering.findTypedExactMatch(
            in: options, text: phraseText, filterBase: phraseBase,
            isInProgress: false, phraseExactMatch: true
        )
        XCTAssertEqual(match?.text, "Pantalones de mujer")
    }

    func testFindTypedExactMatchIgnoresThePhraseWhenSwitchOff() {
        let options = [opt("Pantalones de mujer")]
        let match = Filtering.findTypedExactMatch(
            in: options, text: phraseText, filterBase: phraseBase,
            isInProgress: false, phraseExactMatch: false
        )
        XCTAssertNil(match)
    }

    func testFindTypedExactMatchPrefersTheFilterQueryMatch() {
        let options = [opt("de mujer"), opt("Pantalones de mujer")]
        let match = Filtering.findTypedExactMatch(
            in: options, text: phraseText, filterBase: phraseBase,
            isInProgress: false, phraseExactMatch: true
        )
        XCTAssertEqual(match?.text, "de mujer")
    }

    func testFindTypedExactMatchNeverMatchesALoneCutWord() {
        // Nothing typed after the cut word: the filter query is empty, so the
        // phrase compare must not fire on "Pantalones" alone.
        let options = [opt("Pantalones")]
        let match = Filtering.findTypedExactMatch(
            in: options, text: "Pantalones", filterBase: phraseBase,
            isInProgress: false, phraseExactMatch: true
        )
        XCTAssertNil(match)
    }

    func testFindTypedExactMatchSkipsThePhraseWhenNoWordWasCut() {
        // `filterBase` right after a space: the filter query is the whole
        // region, so there is no cut word to widen to.
        let options = [opt("Pantalones de mujer")]
        let match = Filtering.findTypedExactMatch(
            in: options, text: phraseText, filterBase: 11,
            isInProgress: false, phraseExactMatch: true
        )
        XCTAssertNil(match)
    }
}
