import UIKit
import XCTest
@testable import AIAutocompleteUIKit

@MainActor
final class PillAttachmentTests: XCTestCase {
    func testAttachmentStoresData() {
        let attachment = PillAttachment(
            pillText: "[type]",
            suggestionParameter: "task",
            actionableIndex: 2,
            appearance: .default,
            isActive: true
        )
        XCTAssertEqual(attachment.pillText, "[type]")
        XCTAssertEqual(attachment.suggestionParameter, "task")
        XCTAssertEqual(attachment.actionableIndex, 2)
        XCTAssertTrue(attachment.isActive)
    }

    func testChipRendersTextAndStyle() {
        var appearance = AIAutocompleteAppearance.default
        appearance.pillCornerRadius = 9
        let chip = PillChipView(text: "[goal]", appearance: appearance, actionableIndex: 0, isActive: false)

        let label = chip.subviews.compactMap { $0 as? UILabel }.first
        // Param labels render as small-caps: uppercased, via attributedText so
        // the tracking applies (the color rides in the attributed run too).
        let attributed = label?.attributedText
        XCTAssertEqual(attributed?.string, "[GOAL]")
        let color = attributed?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        XCTAssertEqual(color, appearance.pillTextColor)
        XCTAssertEqual(chip.backgroundColor, appearance.pillBackgroundColor)
        XCTAssertEqual(chip.layer.cornerRadius, 9)
        XCTAssertEqual(chip.layer.borderWidth, 0)
    }

    func testPillsFadeByPositionalTier() {
        // Positional emphasis ladder (design system Pill component / React's
        // PILL_OPACITY): leading pill 70%, second 40%, the rest 20%. The dashed
        // outline (Figma "ParamPill") is a CAShapeLayer sublayer, so the solid
        // `layer.borderWidth` stays 0.
        let first = PillChipView(text: "[type]", appearance: .default, actionableIndex: 0, isActive: true)
        XCTAssertEqual(first.alpha, 0.7, accuracy: 0.001)
        XCTAssertEqual(first.layer.borderWidth, 0)

        let next = PillChipView(text: "[goal]", appearance: .default, actionableIndex: 1, isActive: false)
        XCTAssertEqual(next.alpha, 0.4, accuracy: 0.001)
        XCTAssertEqual(next.layer.borderWidth, 0)

        let last = PillChipView(text: "[when]", appearance: .default, actionableIndex: 2, isActive: false)
        XCTAssertEqual(last.alpha, 0.2, accuracy: 0.001)
        XCTAssertEqual(
            PillChipView(text: "[where]", appearance: .default, actionableIndex: 3, isActive: false).alpha,
            last.alpha)
    }

    func testChipIntrinsicSizeExceedsLabel() {
        let chip = PillChipView(text: "Email", appearance: .default, actionableIndex: 0, isActive: false)
        let size = chip.intrinsicContentSize
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)

        let label = chip.subviews.compactMap { $0 as? UILabel }.first
        let labelWidth = label?.intrinsicContentSize.width ?? 0
        XCTAssertGreaterThan(size.width, labelWidth) // padding adds horizontal inset
    }

    func testDashedBorderStyleDrawsDashedOutlineNotSolidFill() {
        // Figma "ParamPill": transparent fill + dashed outline — opted into
        // explicitly (the stock style is `.solid`). The outline is a stroked
        // CAShapeLayer sublayer (dashed strokes need a shape layer —
        // `layer.borderColor` can't dash). The chip is active: the stock
        // active-only border scoping skips inactive chips.
        var appearance = AIAutocompleteAppearance.default
        appearance.pillBorderStyle = .dashed
        let chip = PillChipView(text: "[goal]", appearance: appearance, actionableIndex: 0, isActive: true)
        XCTAssertEqual(chip.backgroundColor, UIColor.clear)
        chip.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        chip.layoutIfNeeded()
        let outline = chip.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first
        XCTAssertNotNil(outline?.path, "expected a stroked outline path")
        XCTAssertNotNil(outline?.lineDashPattern, "outline should be dashed")
        XCTAssertNotNil(outline?.strokeColor)
        XCTAssertEqual(chip.layer.borderWidth, 0, "no solid border — the dash is a sublayer")
    }

    func testNoneBorderStyleDrawsNoOutline() {
        // The default `.none` style draws no outline sublayer at all — the pill is
        // plain tracked small-caps text with a clear fill.
        let chip = PillChipView(text: "[goal]", appearance: .default, actionableIndex: 0, isActive: false)
        XCTAssertEqual(chip.backgroundColor, UIColor.clear)
        chip.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        chip.layoutIfNeeded()
        let outline = chip.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first
        XCTAssertNil(outline, "default .none style draws no outline sublayer")
        XCTAssertEqual(chip.layer.borderWidth, 0)
    }

    func testSolidBorderStyleStrokesOutlineWithoutDashPattern() {
        // `pillBorderStyle = .solid` (the stock style) strokes the CAShapeLayer
        // outline with no dash pattern, so the border draws as one continuous
        // line. Active chip — the stock scoping skips inactive ones.
        var appearance = AIAutocompleteAppearance.default
        appearance.pillBorderStyle = .solid
        let chip = PillChipView(text: "[goal]", appearance: appearance, actionableIndex: 0, isActive: true)
        chip.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        chip.layoutIfNeeded()
        let outline = chip.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first
        XCTAssertNotNil(outline?.path, "expected a stroked outline path")
        XCTAssertNil(outline?.lineDashPattern, "solid style should not set a dash pattern")
        XCTAssertNotNil(outline?.strokeColor)
    }

    func testInactiveChipSkipsOutlineUnderStockActiveOnlyScoping() {
        // The stock `showsInactivePillBorders == false` reserves the outline
        // for the active param: an inactive chip draws no border sublayer even
        // with a border style set; opting back in outlines it.
        let inactive = PillChipView(
            text: "[goal]", appearance: .default, actionableIndex: 1, isActive: false)
        inactive.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        inactive.layoutIfNeeded()
        XCTAssertNil(
            inactive.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first?.path)

        var outlined = AIAutocompleteAppearance.default
        outlined.showsInactivePillBorders = true
        let chip = PillChipView(
            text: "[goal]", appearance: outlined, actionableIndex: 1, isActive: false)
        chip.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        chip.layoutIfNeeded()
        XCTAssertNotNil(
            chip.layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first?.path)
    }

    func testLoadingSkeletonHasNoOutline() {
        // Loading skeletons paint a solid pulsing fill, not the dashed outline.
        let chip = PillChipView(
            text: "[type]", appearance: .default, actionableIndex: 0, isActive: false, isLoading: true)
        chip.frame = CGRect(x: 0, y: 0, width: 80, height: 28)
        chip.layoutIfNeeded()
        let strokedOutline = chip.layer.sublayers?
            .compactMap { $0 as? CAShapeLayer }
            .first { $0.lineDashPattern != nil }
        XCTAssertNil(strokedOutline, "loading skeleton should not draw a dashed outline")
    }

    func testChipIsAccessibleAsButton() {
        let chip = PillChipView(text: "[type]", appearance: .default, actionableIndex: 0, isActive: false)
        XCTAssertTrue(chip.isAccessibilityElement)
        XCTAssertEqual(chip.accessibilityLabel, "[type]")
        XCTAssertTrue(chip.accessibilityTraits.contains(.button))
    }

    func testSentenceCaseLabelIsCapitalizedAndUntracked() {
        // The options box header reads "Task", not "TASK", with no letter-spacing.
        let base = UIFont.systemFont(ofSize: 16)
        let label = PillChipView.styledLabel("task", baseFont: base, color: .black, sentenceCase: true)
        XCTAssertEqual(label.string, "Task")
        XCTAssertNil(label.attribute(.kern, at: 0, effectiveRange: nil))
        let caps = PillChipView.styledLabel("task", baseFont: base, color: .black)
        XCTAssertEqual(caps.string, "TASK")
        XCTAssertNotNil(caps.attribute(.kern, at: 0, effectiveRange: nil))
    }
}
