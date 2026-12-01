import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

/// The empty box's cycling hint (JS `render/startingHint.ts`).
@MainActor
final class StartingHintViewTests: XCTestCase {
    private let options: [StartingHintView.Option] = [
        .init(text: "a table", icon: nil),
        .init(text: "a date spot", icon: "heart"),
        .init(text: "trending restaurants", icon: nil)
    ]
    private let font = UIFont.systemFont(ofSize: 16, weight: .light)

    private func makeHint() -> StartingHintView {
        let hint = StartingHintView(frame: CGRect(x: 0, y: 0, width: 300, height: 20))
        return hint
    }

    func testShowsTheLeadWordAndTheFirstOption() {
        let hint = makeHint()
        XCTAssertTrue(hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: false))
        XCTAssertTrue(hint.isShowing)
        XCTAssertFalse(hint.isHidden)
        XCTAssertFalse(hint.isUserInteractionEnabled)
        XCTAssertEqual(hint.shownText, "Find a table")
    }

    func testCyclesThroughTheFirstThreeOptionsThenLoops() {
        let hint = makeHint()
        hint.sync(lead: "Find", options: options + [.init(text: "brunch", icon: nil)],
                  font: font, color: .gray, animated: true)
        hint.advance()
        XCTAssertEqual(hint.shownText, "Find a date spot")
        hint.advance()
        XCTAssertEqual(hint.shownText, "Find trending restaurants")
        hint.advance()
        XCTAssertEqual(hint.shownText, "Find a table")
    }

    func testKeepsTheWordsBothLinesShareAsTheSameViews() {
        let hint = makeHint()
        hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: true)
        let before = hint.subviews
        hint.advance()
        XCTAssertTrue(hint.subviews.contains(before[0]), "the lead stays")
        XCTAssertTrue(hint.subviews.contains(before[1]), "the shared article stays")
    }

    func testDoesNotShowWithFewerThanTwoOptions() {
        let hint = makeHint()
        XCTAssertFalse(hint.sync(lead: "Find", options: [options[0]], font: font, color: .gray, animated: true))
        XCTAssertFalse(hint.isShowing)
        XCTAssertTrue(hint.isHidden)
    }

    func testHidesWhenOptionsGoAway() {
        let hint = makeHint()
        hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: false)
        hint.sync(lead: "Find", options: [], font: font, color: .gray, animated: false)
        XCTAssertFalse(hint.isShowing)
        XCTAssertTrue(hint.subviews.isEmpty)
    }

    func testIsIdempotentAndRestartsForNewOptions() {
        let hint = makeHint()
        hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: true)
        hint.advance()
        hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: true)
        XCTAssertEqual(hint.shownText, "Find a date spot", "the same options keep their place")
        hint.sync(lead: "Book", options: [.init(text: "a flight", icon: nil), .init(text: "a hotel", icon: nil)],
                  font: font, color: .gray, animated: true)
        XCTAssertEqual(hint.shownText, "Book a flight")
    }

    func testHoldsOnTheFirstOptionWithoutMotion() async {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let hint = makeHint()
        window.addSubview(hint)
        hint.sync(lead: "Find", options: options, font: font, color: .gray, animated: false)
        try? await Task.sleep(for: .seconds(StartingHintView.holdSeconds + 0.3))
        XCTAssertEqual(hint.shownText, "Find a table")
    }

    func testTokensSplitTheLeadAndAnArticleAndDropARepeatedLead() {
        XCTAssertEqual(StartingHintView.tokens(.init(text: "Find a date spot", icon: nil), lead: "Find").map(\.text),
                       ["Find", "a", "date spot"])
        let trending = StartingHintView.tokens(.init(text: "trending restaurants", icon: nil), lead: "Find")
        XCTAssertEqual(trending.map(\.text), ["Find", "trending restaurants"])
    }

    func testTokensKeepOneArticleTheOptionsOwnWhenItHasOne() {
        let cases = [
            ("Find a", "a table", "Find a table"),
            ("Create a", "a logo", "Create a logo"),
            ("Find the", "a table", "Find a table"),
            ("Find a", "an apple", "Find an apple"),
            ("Find a", "some flowers", "Find some flowers"),
            ("Women's shoes in", "red", "Women's shoes in red")
        ]
        for (lead, text, line) in cases {
            let tokens = StartingHintView.tokens(.init(text: text, icon: nil), lead: lead)
            XCTAssertEqual(tokens.map(\.text).joined(separator: " "), line)
        }
    }

    func testOptionsComeFromTheFirstQuestionSkippingTraditionalAutocomplete() {
        let options = StartingHintView.options(from: [
            Suggestion(parameter: "placeholder", text: "Find", required: false, options: nil),
            Suggestion(parameter: "q", text: "", required: false,
                       options: [SuggestionOption(text: "nope", isTappable: true)],
                       type: SuggestionType(kind: "traditional_autocomplete")),
            Suggestion(parameter: "what", text: "[what]", required: true, options: [
                SuggestionOption(text: "a table", icon: "fork.knife", isTappable: true),
                SuggestionOption(text: " ", isTappable: true),
                SuggestionOption(text: "a date spot", isTappable: true),
                SuggestionOption(text: "brunch", isTappable: true),
                SuggestionOption(text: "drinks", isTappable: true)
            ])
        ])
        XCTAssertEqual(options, [
            .init(text: "a table", icon: "fork.knife"),
            .init(text: "a date spot", icon: nil),
            .init(text: "brunch", icon: nil)
        ])
    }

    func testTheEmptyInputShowsTheHintAndTypingHidesIt() async {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        controller.suggestions = [Suggestion(parameter: "what", text: "[what]", required: true, options: [
            SuggestionOption(text: "a table", isTappable: true),
            SuggestionOption(text: "a date spot", isTappable: true)
        ])]
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(view.startingHint.isShowing)
        XCTAssertEqual(view.startingHint.shownText, "a table")

        controller.updateText("p")
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(view.startingHint.isShowing, "typed text drops the hint")
    }

    func testAMarkedCompositionHidesTheHint() async {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        controller.suggestions = [Suggestion(parameter: "what", text: "[what]", required: true, options: [
            SuggestionOption(text: "a table", isTappable: true),
            SuggestionOption(text: "a date spot", isTappable: true)
        ])]
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(view.startingHint.isShowing)

        view.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0))
        XCTAssertFalse(view.startingHint.isShowing, "a composition hides the hint")
    }

    func testDuplicateWordKeysDoNotTrap() {
        let hint = makeHint()
        hint.sync(lead: "My", options: [.init(text: "my plans", icon: nil), .init(text: "my my notes", icon: nil)],
                  font: font, color: .gray, animated: true)
        hint.advance()
        hint.advance()
        XCTAssertTrue(hint.isShowing)
    }
}
