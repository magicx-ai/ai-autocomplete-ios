import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class SmartSuggestionChipViewTests: XCTestCase {
    private let insets = UIEdgeInsets(top: 3.5, left: 6, bottom: 3.5, right: 6)

    private func header(text: String = "") -> Suggestion {
        Suggestion(
            parameter: "", text: text, required: false,
            options: [SuggestionOption(text: "Green", parameter: "color", isTappable: true)],
            type: SuggestionType(kind: SuggestionType.traditionalAutocompleteKind))
    }

    /// Every view of `type` under `view`, not looking inside a match.
    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { child -> [T] in
            if let match = child as? T { return [match] }
            return subviews(of: type, in: child)
        }
    }

    // MARK: - Strings

    func testHeaderFollowsTheWebLanguageRules() {
        XCTAssertEqual(UIStrings.smartSuggestion(language: "en-US"), "Smart Suggestion")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "es-MX"), "Sugerencia inteligente")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "pt-PT"), "Sugestão inteligente")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "nn-NO"), "Smart forslag")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "zh-Hans-CN"), "智能建议")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "zh-Hant-HK"), "智慧建議")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "zh_TW"), "智慧建議")
        XCTAssertEqual(UIStrings.smartSuggestion(language: "ru-RU"), "Smart Suggestion")
        XCTAssertEqual(UIStrings.smartSuggestion(language: ""), "Smart Suggestion")
    }

    func testUIWordsFollowTheExplicitLanguageAndDefaultToEnglish() {
        // JS `uiStringsFor(opts.language)`: no language means English, never the
        // device language.
        XCTAssertEqual(UIStrings.smartSuggestion(), "Smart Suggestion")
        XCTAssertEqual(UIStrings.skip(), "skip")
        XCTAssertEqual(UIStrings.submit(), "Submit")
        XCTAssertEqual(UIStrings.done(), "Done")

        XCTAssertEqual(UIStrings.skip(language: "es-MX"), "omitir")
        XCTAssertEqual(UIStrings.skipLabel(pill: "talla", language: "es"), "Omitir talla")
        XCTAssertEqual(UIStrings.skipLabel(pill: nil, language: "es"), "Omitir")
        XCTAssertEqual(UIStrings.submit(language: "es"), "Buscar")
        XCTAssertEqual(UIStrings.skip(language: "de-AT"), "überspringen")
        XCTAssertEqual(UIStrings.submit(language: "zh-Hant-TW"), "搜尋")
        XCTAssertEqual(UIStrings.skipLabel(pill: "Size", language: "xx"), "Skip Size")
    }

    func testThePillBarRedrawsItsSkipWordsWhenTheLanguageChanges() throws {
        let bar = DropdownPillBarView(appearance: .default, placement: .below)
        bar.update(
            suggestions: [Suggestion(parameter: "size", text: "talla", required: true, options: [])],
            inlineLoading: false, showSkipButton: true)
        let button = try XCTUnwrap(subviews(of: UIButton.self, in: bar).last)
        XCTAssertEqual(button.configuration?.attributedTitle.map { String($0.characters) }, "skip")

        bar.language = "es"
        XCTAssertEqual(button.configuration?.attributedTitle.map { String($0.characters) }, "omitir")
        XCTAssertEqual(button.accessibilityLabel, "Omitir talla")
    }

    func testOnlyAnEmptyTraditionalAutocompleteSuggestionIsLabelled() {
        let question = Suggestion(parameter: "color", text: "", required: true, options: nil)
        let labelled = DropdownPillBarView.labelTraditionalAutocomplete(
            [header(), header(text: "From server"), question], header: "Smart Suggestion")
        XCTAssertEqual(labelled.map(\.text), ["Smart Suggestion", "From server", ""])
        XCTAssertEqual(labelled[0].options, header().options)
        XCTAssertTrue(labelled[0].isTraditionalAutocomplete)
    }

    // MARK: - Chip

    func testWordsArePlainCaseMediumWeightAtNinetyPercentInMutedGrey() throws {
        let base = UIFont.systemFont(ofSize: 14)
        let chip = SmartSuggestionChipView(
            text: "Smart Suggestion", appearance: .default, actionableIndex: 0, isLoading: false,
            insets: insets, font: base)
        let words = try XCTUnwrap(subviews(of: UILabel.self, in: chip).first)
        XCTAssertEqual(words.attributedText?.string, "Smart Suggestion")
        let font = try XCTUnwrap(words.attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertEqual(font.pointSize, 12.6, accuracy: 0.01)
        let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        XCTAssertEqual(traits?[.weight] as? CGFloat ?? 0, UIFont.Weight.medium.rawValue, accuracy: 0.01)
        XCTAssertEqual(words.superview?.alpha ?? 0, 0.7, accuracy: 0.001)
        XCTAssertEqual(chip.alpha, 1, "a header never fades by position")
        XCTAssertEqual(chip.accessibilityLabel, "Smart Suggestion")
        XCTAssertTrue(chip.accessibilityTraits.contains(.header))
    }

    func testChipLeavesRoomForTheSparkleAfterTheWords() {
        let base = UIFont.systemFont(ofSize: 14)
        let size = SmartSuggestionChipView.chipSize(text: "Smart Suggestion", insets: insets, font: base)
        let words = SmartSuggestionChipView.styledLabel(
            "Smart Suggestion", font: SmartSuggestionChipView.headerFont(from: base), color: .clear).size()
        XCTAssertEqual(size.width, ceil(words.width) + 5 + ceil(12.6 * 1.15) + 12)
    }

    func testSparkleMatchesTheWebPaths() {
        // The web viewBox paths reach these extremes: the large star from 2.4 to 18
        // across and 3.2 to 18.8 down, the small one 16.3 to 21.7 and 1.8 to 7.2.
        let large = SmartSuggestionChipView.sparklePaths[0].bounds
        XCTAssertEqual(large.minX, 2.4, accuracy: 0.01)
        XCTAssertEqual(large.maxX, 18, accuracy: 0.01)
        XCTAssertEqual(large.minY, 3.2, accuracy: 0.01)
        XCTAssertEqual(large.maxY, 18.8, accuracy: 0.01)
        let small = SmartSuggestionChipView.sparklePaths[1].bounds
        XCTAssertEqual(small.minX, 16.3, accuracy: 0.01)
        XCTAssertEqual(small.maxX, 21.7, accuracy: 0.01)
        XCTAssertEqual(small.minY, 1.8, accuracy: 0.01)
        XCTAssertEqual(small.maxY, 7.2, accuracy: 0.01)
    }

    func testTwinkleAndShimmerRunOnScreenAndStopWithoutAnimations() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let moving = SmartSuggestionChipView(
            text: "Smart Suggestion", appearance: .default, actionableIndex: 0, isLoading: false,
            insets: insets, font: .systemFont(ofSize: 14))
        window.addSubview(moving)
        XCTAssertEqual(moving.isAnimating, AIAutocompleteAppearance.default.animationsEnabled)

        var still = AIAutocompleteAppearance.default
        still.animations = false
        let resting = SmartSuggestionChipView(
            text: "Smart Suggestion", appearance: still, actionableIndex: 0, isLoading: false,
            insets: insets, font: .systemFont(ofSize: 14))
        window.addSubview(resting)
        XCTAssertFalse(resting.isAnimating)
    }

    func testSkeletonShowsNoPurpleAndKeepsItsTier() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 100))
        let chip = SmartSuggestionChipView(
            text: "Smart Suggestion", appearance: .default, actionableIndex: 0, isLoading: true,
            insets: insets, font: .systemFont(ofSize: 14))
        window.addSubview(chip)
        XCTAssertFalse(chip.isAnimating)
        XCTAssertEqual(chip.alpha, PillChipView.emphasisOpacity(forActionableIndex: 0), accuracy: 0.001)
        XCTAssertTrue(subviews(of: UILabel.self, in: chip).allSatisfy { $0.superview?.isHidden == true })
        XCTAssertTrue(chip.layer.sublayers?.contains { $0.isHidden && $0.sublayers?.count == 2 } ?? false)
    }

    // MARK: - Pill bar

    func testPillBarDrawsTheHeaderWithNoTapAndNoSkip() throws {
        let bar = DropdownPillBarView(appearance: .default, placement: .below)
        bar.frame = CGRect(x: 0, y: 0, width: 320, height: 44)
        bar.update(suggestions: [header()], inlineLoading: false, showSkipButton: true)
        bar.layoutIfNeeded()

        let chip = try XCTUnwrap(subviews(of: SmartSuggestionChipView.self, in: bar).first)
        XCTAssertEqual(chip.accessibilityLabel, UIStrings.smartSuggestion())
        XCTAssertTrue(chip.gestureRecognizers?.isEmpty ?? true)
        XCTAssertTrue(subviews(of: PillChipView.self, in: bar).isEmpty)
        XCTAssertTrue(subviews(of: UIButton.self, in: bar).allSatisfy(\.isHidden))
        XCTAssertGreaterThan(bar.preferredHeight, 0)
    }
}
