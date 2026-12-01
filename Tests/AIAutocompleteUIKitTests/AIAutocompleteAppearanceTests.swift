import UIKit
import XCTest
@testable import AIAutocompleteUIKit

final class AIAutocompleteAppearanceTests: XCTestCase {
    func testModeDefaultsAndEqualityPreserveExistingTokens() {
        let original = AIAutocompleteAppearance.default
        XCTAssertEqual(original.mode, .auto)
        XCTAssertEqual(original, AIAutocompleteAppearance())
        var pinned = original
        pinned.mode = .dark
        XCTAssertNotEqual(pinned, original)
        XCTAssertEqual(pinned.font, original.font)
        XCTAssertEqual(pinned.inputCornerRadius, 6)
        XCTAssertEqual(pinned.inputBackgroundColor, original.inputBackgroundColor)
        XCTAssertEqual(pinned.inputBorderColor, original.inputBorderColor)
        XCTAssertEqual(pinned.textColor, original.textColor)
        pinned.mode = .auto
        XCTAssertEqual(pinned, original)
    }

    func testDefaultScalars() {
        let appearance = AIAutocompleteAppearance.default
        XCTAssertEqual(appearance.columns, 1)
        XCTAssertEqual(appearance.pillCornerRadius, 6)  // rounded rectangle (clamped to half height)
        XCTAssertEqual(appearance.completedParamCornerRadius, 6)  // React's rounded-rect chip, not a capsule
        XCTAssertEqual(appearance.dropdownCornerRadius, 6)
        XCTAssertEqual(appearance.inputCornerRadius, 6)
        XCTAssertEqual(appearance.optionCornerRadius, 4)
        XCTAssertEqual(appearance.inputBorderWidth, 0.8)
        XCTAssertEqual(appearance.dropdownBorderWidth, 0, "the options box floats: no stroke")
        XCTAssertEqual(appearance.lineSpacing, 9)
        XCTAssertEqual(appearance.submitButtonSize, 28)
        XCTAssertEqual(appearance.submitButtonSpacing, 12)
        XCTAssertEqual(appearance.inputInsets, UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10))
        XCTAssertEqual(appearance.dropdownGap, 6)
        XCTAssertTrue(appearance.animations)
        XCTAssertTrue(appearance.haptics)
        XCTAssertEqual(appearance.pillBorderWidth, 1)
        // Web SDK's phone-width policy: five option rows visible, then scroll.
        XCTAssertEqual(appearance.maxVisibleOptionRows, 5)
        // The Mobile frame's 6.5pt row padding scaled 1.5× for breathing room.
        XCTAssertEqual(appearance.optionVerticalPadding, 9.75)
        XCTAssertFalse(appearance.showBrandFooter)
        XCTAssertEqual(appearance.optionSelectedFontWeight, .semibold)
        XCTAssertNotNil(appearance.completedParamTextColor, "stock chip text is the fill's inverse ink")
        XCTAssertEqual(appearance.completedParamHorizontalPadding, 7)
        XCTAssertEqual(appearance.completedParamVerticalPadding, 2.5)
        XCTAssertFalse(appearance.showsInactivePillBorders)
    }

    func testCompletedParamTextColorFallsBackToTextColorWhenNil() {
        var appearance = AIAutocompleteAppearance.default
        appearance.completedParamTextColor = nil
        XCTAssertEqual(appearance.resolvedCompletedParamTextColor, appearance.textColor)
        appearance.completedParamTextColor = .white
        XCTAssertEqual(appearance.resolvedCompletedParamTextColor, .white)
    }

    func testOptionVerticalPaddingDrivesRowHeight() {
        let font = UIFont.systemFont(ofSize: 16)
        let tight = SuggestionGridView.rowHeight(for: font, verticalPadding: 5)
        let roomy = SuggestionGridView.rowHeight(for: font, verticalPadding: 12)
        XCTAssertEqual(roomy - tight, 14, "padding is per side, so it contributes twice")
    }

    func testWrittenTextFontWeightDefaultsToTheBaseFont() {
        // Unset, the written text is exactly `font` — no default look changes.
        let appearance = AIAutocompleteAppearance.default
        XCTAssertNil(appearance.writtenTextFontWeight)
        XCTAssertEqual(appearance.resolvedWrittenTextFont, appearance.font)
    }

    func testWrittenTextFontWeightKeepsSizeAndParticipatesInEquality() {
        var appearance = AIAutocompleteAppearance.default
        appearance.writtenTextFontWeight = .medium
        XCTAssertNotEqual(appearance, .default)
        let written = appearance.resolvedWrittenTextFont
        XCTAssertEqual(written.pointSize, appearance.font.pointSize)
        let traits = written.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let weight = traits?[.weight] as? CGFloat
        XCTAssertEqual(weight ?? 0, UIFont.Weight.medium.rawValue, accuracy: 0.01)
        // Changing mode never resets the override.
        appearance.mode = .dark
        XCTAssertEqual(appearance.writtenTextFontWeight, .medium)
    }

    func testMaxVisibleOptionRowsIsOverridableAndNillable() {
        var appearance = AIAutocompleteAppearance.default
        appearance.maxVisibleOptionRows = 3
        XCTAssertEqual(appearance.maxVisibleOptionRows, 3)
        appearance.maxVisibleOptionRows = nil
        XCTAssertNil(appearance.maxVisibleOptionRows, "nil must remove the row cap entirely")
    }

    func testDefaultPillIsHollowWithSolidActiveOnlyBorder() {
        // The stock suggestion pill paints no fill: a solid mid-gray outline is
        // its boundary, and only the active param draws it — the queue reads as
        // one hollow slot being filled.
        let appearance = AIAutocompleteAppearance.default
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(appearance.pillBackgroundColor, UIColor.clear)
        XCTAssertEqual(appearance.pillBorderStyle, .solid)
        XCTAssertFalse(appearance.showsInactivePillBorders)
        XCTAssertEqual(
            appearance.pillBorderColor.resolvedColor(with: light),
            UIColor.aia(128, 128, 128).resolvedColor(with: light))
        XCTAssertEqual(
            appearance.pillBorderColor.resolvedColor(with: dark),
            UIColor.aia(154, 154, 154).resolvedColor(with: dark))
    }

    func testDefaultSkeletonFillIsLightenedOnLightAndUnchangedOnDark() {
        // A screenful of loading bars should read as an absence, not as a block
        // of filled rows — so the light fill sits at a third of its former
        // alpha (JS `--aia-skeleton-bg`: 0.25 → 0.083). Dark mode already read
        // correctly and is deliberately untouched.
        let appearance = AIAutocompleteAppearance.default
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(
            appearance.shimmerColor.resolvedColor(with: light),
            UIColor.aia(189, 189, 189, 0.083).resolvedColor(with: light))
        XCTAssertEqual(
            appearance.shimmerColor.resolvedColor(with: dark),
            UIColor.aia(26, 27, 29).resolvedColor(with: dark))
    }

    func testDefaultCompletedParamPillTokens() {
        // A filled answer reads as settled: a solid high-contrast capsule
        // (black on light, white on dark) with the inverse ink, lifting toward
        // the surface while re-edited (lighter gray in light mode, kept just
        // dark enough for the white ink to clear ~4.5:1).
        let appearance = AIAutocompleteAppearance.default
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(
            appearance.completedParamBackgroundColor.resolvedColor(with: light),
            UIColor.aia(0, 0, 0).resolvedColor(with: light))
        XCTAssertEqual(
            appearance.completedParamBackgroundColor.resolvedColor(with: dark),
            UIColor.aia(255, 255, 255).resolvedColor(with: dark))
        XCTAssertEqual(
            appearance.completedParamActiveBackgroundColor.resolvedColor(with: light),
            UIColor.aia(115, 115, 115).resolvedColor(with: light))
        XCTAssertEqual(
            appearance.completedParamActiveBackgroundColor.resolvedColor(with: dark),
            UIColor.aia(178, 178, 178).resolvedColor(with: dark))
        XCTAssertEqual(
            appearance.completedParamTextColor?.resolvedColor(with: light),
            UIColor.aia(255, 255, 255).resolvedColor(with: light))
        XCTAssertEqual(
            appearance.completedParamTextColor?.resolvedColor(with: dark),
            UIColor.aia(0, 0, 0).resolvedColor(with: dark))
    }

    func testDefaultDropdownShadowIsNilAndStockShadowMatchesMobileFrame() {
        // Flat by default, like the web SDK. The Mobile frame's
        // `0 8px 12px rgba(0, 0, 0, 0.05)` stays available as `Shadow.default`
        // — a 12px CSS blur is ~6pt of CALayer shadowRadius.
        XCTAssertNil(AIAutocompleteAppearance.default.dropdownShadow)
        let shadow = AIAutocompleteAppearance.Shadow.default
        XCTAssertEqual(shadow.offset, CGSize(width: 0, height: 8))
        XCTAssertEqual(shadow.radius, 6)
        XCTAssertEqual(shadow.color, UIColor(red: 0, green: 0, blue: 0, alpha: 0.05))
    }

    func testDropdownShadowParticipatesInEquality() {
        var custom = AIAutocompleteAppearance.default
        custom.dropdownShadow = .default
        XCTAssertNotEqual(custom, .default)

        var same = AIAutocompleteAppearance.default
        same.dropdownShadow = .default
        XCTAssertEqual(custom, same)
    }

    func testDropdownMaxHeightDefaultsToNil() {
        // No fixed cap by default — the grid is bounded only by the space above
        // the keyboard until a consumer opts into a hard max.
        XCTAssertNil(AIAutocompleteAppearance.default.dropdownMaxHeight)
    }

    func testDropdownMaxHeightParticipatesInEquality() {
        var custom = AIAutocompleteAppearance.default
        custom.dropdownMaxHeight = 120
        XCTAssertNotEqual(custom, .default)

        var same = AIAutocompleteAppearance.default
        same.dropdownMaxHeight = 120
        XCTAssertEqual(custom, same)
    }

    func testDefaultColorsAdaptToLightAndDark() {
        // Dynamic tokens resolve to the design system's light palette under
        // `.light` and its dark palette under `.dark` (the React appearance.css
        // primitives, with the Mobile frame's dark deltas), so the SDK tracks
        // `userInterfaceStyle` out of the box — the analogue of React keying its
        // two palettes on `prefers-color-scheme`.
        let appearance = AIAutocompleteAppearance.default
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)

        XCTAssertEqual(
            appearance.textColor.resolvedColor(with: light),
            UIColor(red: 0, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(
            appearance.textColor.resolvedColor(with: dark),
            UIColor(red: 1, green: 1, blue: 1, alpha: 1))

        XCTAssertEqual(
            appearance.dropdownBackgroundColor.resolvedColor(with: light),
            UIColor(red: 1, green: 1, blue: 1, alpha: 1))
        XCTAssertEqual(
            appearance.dropdownBackgroundColor.resolvedColor(with: dark),
            UIColor(red: 0, green: 0, blue: 0, alpha: 1))

        // Input and dropdown borders are independent tokens: the input outlines
        // itself with the frame's mid grey at full strength, while the
        // dropdown's faint edge is drawn at half alpha and leans on the shadow
        // for separation (React's half-alpha hairline).
        XCTAssertEqual(
            appearance.inputBorderColor.resolvedColor(with: light),
            UIColor(red: 189 / 255, green: 189 / 255, blue: 189 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.inputBorderColor.resolvedColor(with: dark),
            UIColor(red: 38 / 255, green: 38 / 255, blue: 38 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.dropdownBorderColor.resolvedColor(with: light),
            UIColor(red: 216 / 255, green: 219 / 255, blue: 224 / 255, alpha: 0.5))
        XCTAssertEqual(
            appearance.dropdownBorderColor.resolvedColor(with: dark),
            UIColor(red: 51 / 255, green: 53 / 255, blue: 57 / 255, alpha: 0.5))
        XCTAssertEqual(appearance.inputBackgroundColor, appearance.dropdownBackgroundColor)

        XCTAssertEqual(
            appearance.placeholderColor.resolvedColor(with: light),
            UIColor(red: 176 / 255, green: 176 / 255, blue: 176 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.placeholderColor.resolvedColor(with: dark),
            UIColor(red: 193 / 255, green: 196 / 255, blue: 203 / 255, alpha: 1))

        // Pill text shares the option ink — the chip labels head the options
        // they filter.
        XCTAssertEqual(
            appearance.pillTextColor.resolvedColor(with: light),
            UIColor(red: 26 / 255, green: 27 / 255, blue: 29 / 255, alpha: 1))
        XCTAssertEqual(
            appearance.pillTextColor.resolvedColor(with: dark),
            UIColor(red: 231 / 255, green: 231 / 255, blue: 231 / 255, alpha: 1))
    }

    func testDefaultFontsMatchMobileFrameAndPillsFollowContainer() {
        // The stock text sizes (both wrapped in UIFontMetrics so they track
        // Dynamic Type): 16pt input text, 14pt dropdown options.
        let appearance = AIAutocompleteAppearance.default
        XCTAssertEqual(appearance.font.pointSize, 16)
        XCTAssertEqual(appearance.optionFont?.pointSize, 14)
        // Pills follow the container they render in: inline chips track the
        // input's font, dropdown chips track the option font.
        XCTAssertNil(appearance.pillFont)
        XCTAssertEqual(appearance.resolvedInlinePillFont, appearance.font)
        XCTAssertEqual(appearance.resolvedDropdownPillFont, appearance.optionFont)

        // An explicit pillFont pins both contexts.
        var pinned = appearance
        pinned.pillFont = .systemFont(ofSize: 9)
        XCTAssertEqual(pinned.resolvedInlinePillFont.pointSize, 9)
        XCTAssertEqual(pinned.resolvedDropdownPillFont.pointSize, 9)

        // Nil-ing optionFont falls back to `font` everywhere, so one token can
        // still drive all SDK text.
        var unified = appearance
        unified.optionFont = nil
        XCTAssertEqual(unified.resolvedOptionFont, unified.font)
        XCTAssertEqual(unified.resolvedDropdownPillFont, unified.font)
    }

    func testMemberwiseInitFallsBackToDefaults() {
        // Overriding one token leaves every other at its `.default` value.
        let appearance = AIAutocompleteAppearance(columns: 3)
        XCTAssertEqual(appearance.columns, 3)
        XCTAssertEqual(appearance.pillCornerRadius, AIAutocompleteAppearance.default.pillCornerRadius)
        XCTAssertEqual(appearance.textColor, AIAutocompleteAppearance.default.textColor)
        XCTAssertEqual(appearance.animations, AIAutocompleteAppearance.default.animations)
    }

    func testMaximumContentSizeCategoryDefaultsToAccessibilityExtraLarge() {
        // tdb.md §11.3: Dynamic Type clamped at SwiftUI's `.accessibility3`,
        // i.e. UIKit's `.accessibilityExtraLarge`, configurable.
        XCTAssertEqual(AIAutocompleteAppearance.default.maximumContentSizeCategory, .accessibilityExtraLarge)
    }

    func testAnimationsEnabledFollowsAnimationsToken() {
        // `animationsEnabled` = `animations` AND NOT Reduce Motion. Reduce
        // Motion is off in the test environment, so the token passes through;
        // the Reduce Motion AND itself is a system setting we can't toggle here.
        var appearance = AIAutocompleteAppearance.default
        XCTAssertEqual(appearance.animationsEnabled, !UIAccessibility.isReduceMotionEnabled)
        appearance.animations = false
        XCTAssertFalse(appearance.animationsEnabled)
    }

    func testScaledOptionFontClampsAtMaximumContentSizeCategory() {
        // A fixed (non-Dynamic-Type) font wraps via UIFontMetrics: it must grow
        // with the category, and stop growing past the configured maximum.
        var appearance = AIAutocompleteAppearance.default
        appearance.optionFont = .systemFont(ofSize: 17)

        let base = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .large))
        let clampCategory = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge))
        let pastClamp = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge))

        XCTAssertGreaterThan(clampCategory.pointSize, base.pointSize)
        XCTAssertEqual(pastClamp.pointSize, clampCategory.pointSize, accuracy: 0.01)
    }

    func testScaledOptionFontHandlesAlreadyScaledDefaultFont() {
        // The stock option font is itself a UIFontMetrics product (the 14pt
        // body-metric wrap) — it must re-resolve from its unscaled 14pt
        // reference at the requested category so the body metric isn't applied
        // twice.
        let appearance = AIAutocompleteAppearance.default
        let scaled = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        let expected = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 14),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        XCTAssertEqual(scaled.pointSize, expected.pointSize)
    }

    func testScaledOptionFontHandlesStockTextFontAsOptionFont() {
        // A consumer pointing `optionFont` at the stock 16pt `font` (e.g. to
        // unify sizes) hits the other stock-font swap: it must re-resolve from
        // the unscaled 16pt reference, not double-scale.
        var appearance = AIAutocompleteAppearance.default
        appearance.optionFont = appearance.font
        let scaled = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        let expected = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .systemFont(ofSize: 16),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        XCTAssertEqual(scaled.pointSize, expected.pointSize)
    }

    func testScaledOptionFontHandlesPreferredFontWithoutCrashing() {
        // A consumer-supplied `.preferredFont(forTextStyle:)` is already
        // Dynamic-Type-tracking; it must re-resolve from its text style at the
        // requested category instead of being re-wrapped.
        var appearance = AIAutocompleteAppearance.default
        appearance.optionFont = .preferredFont(forTextStyle: .body)
        let scaled = appearance.scaledOptionFont(
            for: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        let expected = UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraExtraLarge))
        XCTAssertEqual(scaled.pointSize, expected.pointSize)
    }

    func testScaledOptionFontHandlesArchiveRoundTrippedMetricsFont() throws {
        // Regression: a `UIFontMetrics` product that round-tripped through
        // NSKeyedArchiver (the demo persists the appearance to UserDefaults)
        // loses its size-category descriptor stamp but keeps the system usage
        // attribute ("CTFontRegularUsage") — which shares a descriptor key with
        // `.textStyle`. Misreading that usage value as a text style sent
        // `preferredFont(forTextStyle:)` to its 12pt fallback; and UIKit still
        // marks the font as scaled internally, so `scaledFont(for:)` throws on
        // it. The font must come back at its own size, scaled, crash-free.
        // A fractional 18.5pt input stays distinct from both stock fonts,
        // so the stock-font equality branches cannot mask the unarchived path.
        let traits = UITraitCollection(preferredContentSizeCategory: .large)
        let original = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .systemFont(ofSize: 18.5), compatibleWith: traits)
        let data = try NSKeyedArchiver.archivedData(
            withRootObject: original, requiringSecureCoding: true)
        let unarchived = try XCTUnwrap(
            NSKeyedUnarchiver.unarchivedObject(ofClass: UIFont.self, from: data))

        var appearance = AIAutocompleteAppearance.default
        appearance.optionFont = unarchived
        let scaled = appearance.scaledOptionFont(for: traits)
        // UIFontMetrics can round fractional inputs, so compare against the actual pre-archive font.
        XCTAssertEqual(unarchived.pointSize, original.pointSize, accuracy: 0.01)
        XCTAssertEqual(scaled.pointSize, original.pointSize, accuracy: 0.01)
    }

    func testValueSemantics() {
        var copy = AIAutocompleteAppearance.default
        copy.columns = 4
        copy.animations = false
        XCTAssertEqual(copy.columns, 4)
        XCTAssertFalse(copy.animations)
        // The shared default is untouched.
        XCTAssertEqual(AIAutocompleteAppearance.default.columns, 1)
        XCTAssertTrue(AIAutocompleteAppearance.default.animations)
    }

    func testMotionTokenDefaults() {
        let appearance = AIAutocompleteAppearance.default
        XCTAssertEqual(appearance.optionMatchBackgroundColor, DefaultPalette.optionMatch)
        XCTAssertEqual(appearance.submitButtonIdleBackgroundColor, DefaultPalette.submitIdleBackground)
        XCTAssertEqual(appearance.submitButtonIdleForegroundColor, DefaultPalette.submitIdleForeground)
    }
}
