import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class SuggestionCellTests: XCTestCase {
    private func option(
        _ text: String,
        tappable: Bool = true,
        tag: String? = nil,
        icon: String? = nil
    ) -> SuggestionOption {
        SuggestionOption(text: text, icon: icon, tag: tag, isTappable: tappable)
    }

    private func label(in cell: SuggestionCell) -> UILabel? {
        cell.contentView
            .subviews
            .compactMap { $0 as? UIStackView }
            .first?
            .arrangedSubviews
            .compactMap { $0 as? UILabel }
            .first { $0.text != nil && !($0.text?.isEmpty ?? true) }
    }

    // MARK: - Pictures and counts

    private func detailedOption(
        _ text: String,
        imageURL: String? = nil,
        itemCount: Int? = nil,
        icon: String? = nil
    ) -> SuggestionOption {
        SuggestionOption(text: text, icon: icon, imageURL: imageURL, itemCount: itemCount, isTappable: true)
    }

    func testPictureReplacesIconRatherThanJoiningIt() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png", icon: "envelope"),
            appearance: .default)

        XCTAssertFalse(cell.thumbnailView.isHidden)
        XCTAssertTrue(cell.iconView.isHidden, "a row never leads with two visuals")
    }

    func testIconStillDrawsWhenThePictureURLWouldNotLoad() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "javascript:1", icon: "envelope"),
            appearance: .default)

        XCTAssertTrue(cell.thumbnailView.isHidden)
        XCTAssertFalse(cell.iconView.isHidden)
    }

    // MARK: - Lining up rows without a picture

    /// Constant of the icon's tile-wide box constraint, or `nil` while the row
    /// is not reserving the picture column.
    private func reservedColumnWidth(in cell: SuggestionCell) -> CGFloat? {
        cell.iconView.constraints.first { $0.firstAttribute == .width && $0.isActive }?.constant
    }

    func testIconCentresInATileWideBoxWhenTheGridHasPictures() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Apparel", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)

        XCTAssertFalse(cell.iconView.isHidden)
        XCTAssertEqual(reservedColumnWidth(in: cell), AIAutocompleteAppearance.default.optionImageSize)
        // Natural glyph size inside the wider box — not scaled up to the tile.
        XCTAssertEqual(cell.iconView.contentMode, .center)
    }

    func testIconInTheReservedColumnDrawsLargerThanAnInlineIcon() {
        let reserved = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        reserved.configure(
            with: detailedOption("Apparel", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)
        let inline = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        inline.configure(with: detailedOption("Apparel", icon: "envelope"), appearance: .default)

        // As in React: beside the pictures the glyph draws at 1.5x the option
        // font, so it no longer reads as a speck in its tile-wide box.
        XCTAssertNotNil(reserved.iconView.preferredSymbolConfiguration)
        XCTAssertNil(inline.iconView.preferredSymbolConfiguration, "a pictureless grid is unchanged")
        XCTAssertGreaterThan(
            reserved.iconView.intrinsicContentSize.height,
            inline.iconView.intrinsicContentSize.height)
    }

    func testTileIconSizeDefaultsToOneAndAHalfTimesTheOptionFont() {
        let font = UIFont.systemFont(ofSize: 14)
        let size = SuggestionCell.tileIconPointSize(appearance: .default, optionFont: font)

        XCTAssertEqual(size, 21, accuracy: 0.001)
    }

    func testTileIconSizeTokenOverridesTheDefaultButStaysInsideTheTile() {
        let font = UIFont.systemFont(ofSize: 14)
        let custom = AIAutocompleteAppearance(optionTileIconSize: 28)
        let oversized = AIAutocompleteAppearance(optionImageSize: 40, optionTileIconSize: 64)

        XCTAssertEqual(SuggestionCell.tileIconPointSize(appearance: custom, optionFont: font), 28)
        XCTAssertEqual(SuggestionCell.tileIconPointSize(appearance: oversized, optionFont: font), 40)
    }

    func testReusedCellDropsTheTileIconSize() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Apparel", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)
        cell.prepareForReuse()
        cell.configure(with: detailedOption("Email", icon: "envelope"), appearance: .default)

        XCTAssertNil(cell.iconView.preferredSymbolConfiguration)
    }

    func testReservedColumnOutranksTheIconsIntrinsicWidthAfterLayout() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Apparel", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)
        cell.layoutIfNeeded()

        // An SF Symbol's intrinsic width is far narrower than the tile, and the
        // image view hugs its content. Asserting the RESOLVED frame — not just
        // the constraint's constant — is what proves the reserved column wins
        // rather than being broken by Auto Layout as an unsatisfiable rule.
        XCTAssertEqual(
            cell.iconView.frame.width,
            AIAutocompleteAppearance.default.optionImageSize,
            accuracy: 0.5,
            "the reserved column must outrank the icon's own width")
    }

    func testRowWithNeitherPictureNorIconStillReservesTheColumn() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Apparel"), appearance: .default, reservesImageColumn: true)

        // The empty box is the indent that lines this row's text up with the
        // pictured rows above it.
        XCTAssertFalse(cell.iconView.isHidden)
        XCTAssertNil(cell.iconView.image)
        XCTAssertEqual(reservedColumnWidth(in: cell), AIAutocompleteAppearance.default.optionImageSize)
    }

    func testIconHugsItsGlyphWhenNoRowInTheGridHasAPicture() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(with: detailedOption("Apparel", icon: "envelope"), appearance: .default)

        XCTAssertFalse(cell.iconView.isHidden)
        XCTAssertNil(reservedColumnWidth(in: cell), "a pictureless grid is unchanged")
        XCTAssertEqual(cell.iconView.contentMode, .scaleAspectFit)
    }

    func testPicturedRowDoesNotAlsoReserveTheColumn() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)

        // The tile itself is the column here — the icon stays out of the row.
        XCTAssertFalse(cell.thumbnailView.isHidden)
        XCTAssertTrue(cell.iconView.isHidden)
        XCTAssertNil(reservedColumnWidth(in: cell))
    }

    func testReusedCellDropsTheReservedColumn() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Apparel", icon: "envelope"),
            appearance: .default,
            reservesImageColumn: true)
        cell.prepareForReuse()
        cell.configure(with: detailedOption("Email", icon: "envelope"), appearance: .default)

        XCTAssertNil(
            reservedColumnWidth(in: cell),
            "a recycled cell must not carry the previous grid's tile-wide icon box")
    }

    func testCountRendersAtTheTrailingEdgeAndInTheAccessibleName() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(with: detailedOption("Shoes", itemCount: 12), appearance: .default)

        XCTAssertFalse(cell.countLabel.isHidden)
        XCTAssertEqual(cell.countLabel.text, "12 items")
        XCTAssertEqual(cell.countLabel.alpha, AIAutocompleteAppearance.default.optionCountOpacity, accuracy: 0.001)
        // The count is read after the option's text, not as its value (the tag
        // keeps that slot).
        XCTAssertEqual(cell.accessibilityLabel, "Shoes, 12 items")
    }

    func testCountUnitWordComesFromTheAppearance() {
        var sneakers = AIAutocompleteAppearance.default
        sneakers.optionCountUnit = .init(one: "sneaker", other: "sneakers")
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))

        cell.configure(with: detailedOption("Air Max", itemCount: 12), appearance: sneakers)
        XCTAssertEqual(cell.countLabel.text, "12 sneakers")
        // The word is part of the name VoiceOver reads, as the web's generated
        // content is.
        XCTAssertEqual(cell.accessibilityLabel, "Air Max, 12 sneakers")

        cell.configure(with: detailedOption("Air Max", itemCount: 1), appearance: sneakers)
        XCTAssertEqual(cell.countLabel.text, "1 sneaker")
    }

    func testNumberOnlyCountUnitDrawsTheBareNumber() {
        var bare = AIAutocompleteAppearance.default
        bare.optionCountUnit = .numberOnly
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))

        cell.configure(with: detailedOption("Shoes", itemCount: 12), appearance: bare)

        XCTAssertFalse(cell.countLabel.isHidden)
        XCTAssertEqual(cell.countLabel.text, "12")
        XCTAssertEqual(cell.accessibilityLabel, "Shoes, 12")
    }

    func testCountIsAbsentWithoutItemCount() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(with: detailedOption("Shoes"), appearance: .default)

        XCTAssertTrue(cell.countLabel.isHidden)
        XCTAssertEqual(cell.accessibilityLabel, "Shoes")
    }

    // MARK: - Render switches

    func testPicturesOffHandsTheLeadBackToTheIcon() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png", icon: "envelope"),
            appearance: .default,
            showsImages: false)

        XCTAssertTrue(cell.thumbnailView.isHidden)
        // The web switch draws `icon_svg` for a row whose picture is off, and
        // so does this one — the row is not left with a gap where the tile was.
        XCTAssertFalse(cell.iconView.isHidden)
    }

    func testPicturesOffLeavesAnIconlessRowWithNeitherVisual() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png"),
            appearance: .default,
            showsImages: false)

        XCTAssertTrue(cell.thumbnailView.isHidden)
        XCTAssertTrue(cell.iconView.isHidden)
    }

    func testCountsOffHidesTheCountAndLeavesTheAccessibleName() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", itemCount: 12),
            appearance: .default,
            showsCounts: false)

        XCTAssertTrue(cell.countLabel.isHidden)
        // Hidden means hidden to VoiceOver too — a count that is not on screen
        // is not read out.
        XCTAssertEqual(cell.accessibilityLabel, "Shoes")
    }

    func testSwitchesDefaultToDrawingBothExtras() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png", itemCount: 12),
            appearance: .default)

        XCTAssertFalse(cell.thumbnailView.isHidden)
        XCTAssertFalse(cell.countLabel.isHidden)
    }

    func testReconfiguringAReusedCellTurnsTheExtrasBackOn() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        let option = detailedOption(
            "Shoes", imageURL: "https://cdn.example/a.png", itemCount: 12, icon: "envelope")
        cell.configure(with: option, appearance: .default, showsImages: false, showsCounts: false)
        cell.configure(with: option, appearance: .default)

        XCTAssertFalse(cell.thumbnailView.isHidden)
        XCTAssertTrue(cell.iconView.isHidden)
        XCTAssertFalse(cell.countLabel.isHidden)
    }

    func testCountInheritsTheRowsInkUnlessPinned() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(with: detailedOption("Shoes", itemCount: 3), appearance: .default)
        XCTAssertEqual(cell.countLabel.textColor, AIAutocompleteAppearance.default.optionTextColor)

        cell.isSelected = true
        XCTAssertEqual(cell.countLabel.textColor, AIAutocompleteAppearance.default.optionSelectedTextColor)

        var pinned = AIAutocompleteAppearance.default
        pinned.optionCountColor = .red
        cell.isSelected = false
        cell.configure(with: detailedOption("Shoes", itemCount: 3), appearance: pinned)
        XCTAssertEqual(cell.countLabel.textColor, .red)
    }

    func testReuseDropsThePictureAndTheCount() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 56))
        cell.configure(
            with: detailedOption("Shoes", imageURL: "https://cdn.example/a.png", itemCount: 4),
            appearance: .default)

        cell.prepareForReuse()

        XCTAssertTrue(cell.thumbnailView.isHidden)
        XCTAssertTrue(cell.countLabel.isHidden)
        XCTAssertNil(cell.countLabel.text)
    }

    func testCheckboxBorderFollowsALightDarkFlip() {
        let window = UIWindow(frame: .init(x: 0, y: 0, width: 200, height: 100))
        window.overrideUserInterfaceStyle = .light
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 160, height: 36))
        window.addSubview(cell)
        window.isHidden = false
        cell.configure(with: option("Red"), appearance: .default)
        cell.setChecked(false)
        let appearance = AIAutocompleteAppearance.default
        let light = SuggestionCell.uncheckedBorderColor(
            appearance, traits: UITraitCollection(userInterfaceStyle: .light)).cgColor
        let dark = SuggestionCell.uncheckedBorderColor(
            appearance, traits: UITraitCollection(userInterfaceStyle: .dark)).cgColor
        XCTAssertNotEqual(light, dark, "the stock border is a dynamic color")
        XCTAssertEqual(cell.checkbox.layer.borderColor, light)

        window.overrideUserInterfaceStyle = .dark
        window.layoutIfNeeded()
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.checkbox.layer.borderColor, dark, "the CGColor snapshot is re-resolved on the flip")
    }

    func testUncheckedCheckboxBorderIsTheOptionTextAt65PercentNotTheDropdownBorder() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 160, height: 36))
        var appearance = AIAutocompleteAppearance.default
        appearance.optionTextColor = .black
        appearance.dropdownBorderColor = .clear
        cell.configure(with: option("Red"), appearance: appearance)
        cell.setChecked(false)

        XCTAssertEqual(cell.checkbox.layer.borderWidth, 1.5)
        XCTAssertEqual(cell.checkbox.layer.borderColor, UIColor.black.withAlphaComponent(0.65).cgColor)
    }

    func testUncheckedCheckboxBorderTakesTheCheckboxBorderColorToken() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 160, height: 36))
        var appearance = AIAutocompleteAppearance.default
        appearance.checkboxBorderColor = .red
        cell.configure(with: option("Red"), appearance: appearance)
        cell.setChecked(false)
        XCTAssertEqual(cell.checkbox.layer.borderColor, UIColor.red.cgColor)

        cell.setChecked(true)
        XCTAssertEqual(
            cell.checkbox.layer.borderColor,
            appearance.confirmBackgroundColor.resolvedColor(with: cell.traitCollection).cgColor,
            "a ticked box keeps the confirm fill as its border")
    }

    func testConfigureRendersTappableOption() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)

        XCTAssertFalse(cell.isSkeleton)
        XCTAssertTrue(cell.isUserInteractionEnabled)
        XCTAssertEqual(cell.contentView.alpha, 1)
        XCTAssertEqual(label(in: cell)?.text, "Email")
    }

    func testNonTappableOptionDimmedAndInert() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Header", tappable: false), appearance: .default)

        XCTAssertEqual(cell.contentView.alpha, 0.5)
        XCTAssertFalse(cell.isUserInteractionEnabled)
    }

    func testSkeletonShimmers() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configureAsSkeleton(appearance: .default)

        XCTAssertTrue(cell.isSkeleton)
        XCTAssertFalse(cell.isUserInteractionEnabled)
        XCTAssertFalse(cell.skeletonBar.isHidden)
        XCTAssertEqual(cell.skeletonBar.backgroundColor, AIAutocompleteAppearance.default.shimmerColor)
        XCTAssertNotNil(cell.skeletonBar.layer.mask) // shimmer sweep installed
    }

    func testSkeletonBarIsInsetCapsuleNeverPointy() {
        // The bar sits inset within the cell (where the text would be), and its
        // radius is clamped to half its own smaller side — laid out from the
        // final bounds, so a stale configure-time frame can't leave it pointy.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configureAsSkeleton(appearance: .default)
        cell.layoutIfNeeded()

        let bar = cell.skeletonBar
        XCTAssertLessThan(bar.bounds.height, cell.contentView.bounds.height)
        XCTAssertLessThanOrEqual(
            bar.layer.cornerRadius,
            min(bar.bounds.width, bar.bounds.height) / 2)
    }

    func testSkeletonBarUsesProvidedWidth() {
        // The bar takes the explicit width the grid decided (so the loader
        // mirrors the option that was there), clamped to the row's text box.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 80)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.bounds.width, 80, accuracy: 0.5)
    }

    func testSkeletonBarWidthClampsToTextBox() {
        // A width wider than the cell can't overflow it.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 100, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 9_999)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.bounds.width, cell.contentView.bounds.width, accuracy: 0.5)
    }

    func testSkeletonBarWithoutWidthFillsTextBox() {
        // Cold load (no plan to mirror): the bar spans the full text box.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 200, height: 36))
        cell.configureAsSkeleton(appearance: .default)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.bounds.width, cell.contentView.bounds.width, accuracy: 0.5)
    }

    func testSkeletonBarHoldsTheReplacedOptionsIconColumn() {
        // An option with an icon keeps that icon's column while it loads: the bar
        // starts where the text will, so the row doesn't slide sideways when the
        // response lands and the icon comes back.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 80, leadingInset: 24)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.frame.minX, 24, accuracy: 0.5)
        XCTAssertEqual(cell.skeletonBar.bounds.width, 80, accuracy: 0.5)
    }

    func testSkeletonBarWithoutAnIconStartsAtTheTextBoxEdge() {
        // The counterpart: with no icon there is no column to hold, so the bar
        // keeps its left edge on the content box (aligned with the pill bar's
        // loading chips above).
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 80)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.frame.minX, 0, accuracy: 0.5)
    }

    func testSkeletonBarIconColumnDoesNotOverflowTheRow() {
        // A column wider than the row can't push the bar off the end: the inset
        // is clamped so the bar always keeps at least its own height of width.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 100, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 9_999, leadingInset: 9_999)
        cell.layoutIfNeeded()

        XCTAssertGreaterThan(cell.skeletonBar.bounds.width, 0)
        XCTAssertLessThanOrEqual(
            cell.skeletonBar.frame.maxX, cell.contentView.bounds.width + 0.5)
    }

    func testPrepareForReuseClearsTheIconColumn() {
        // A recycled cell must not keep the previous bar's column, or an option
        // with no icon would render its bar indented.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 36))
        cell.configureAsSkeleton(appearance: .default, barWidth: 80, leadingInset: 24)
        cell.layoutIfNeeded()
        cell.prepareForReuse()
        cell.configureAsSkeleton(appearance: .default, barWidth: 80)
        cell.layoutIfNeeded()

        XCTAssertEqual(cell.skeletonBar.frame.minX, 0, accuracy: 0.5)
    }

    func testPrepareForReuseClearsState() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configureAsSkeleton(appearance: .default)
        cell.prepareForReuse()

        XCTAssertFalse(cell.isSkeleton)
        XCTAssertTrue(cell.skeletonBar.isHidden)
        XCTAssertNil(cell.skeletonBar.layer.mask)
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
    }

    func testPressShowsShadeWithoutScalingWhenAnimationsOn() {
        // The press cue is the shade behind the row plus the sibling dim the
        // grid drives off `onPress`. The row never scales, so nothing under
        // the finger moves.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)
        var pressed = false
        cell.onPress = { pressed = true }

        cell.isHighlighted = true
        XCTAssertTrue(pressed, "the grid's sibling dim hangs off onPress")
        XCTAssertEqual(
            cell.contentView.backgroundColor, AIAutocompleteAppearance.default.optionHighlightBackgroundColor)
        XCTAssertNil(cell.contentView.layer.animationKeys())
        XCTAssertTrue(CATransform3DIsIdentity(cell.contentView.layer.transform))

        cell.isHighlighted = false
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
    }

    func testSelectionFillAppliesWithAnimationsOff() {
        var appearance = AIAutocompleteAppearance.default
        appearance.animations = false
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: appearance)
        var pressed = false
        cell.onPress = { pressed = true }

        cell.isHighlighted = true
        XCTAssertFalse(pressed, "no sibling dim with animations off")
        XCTAssertEqual(cell.contentView.backgroundColor, appearance.optionHighlightBackgroundColor)

        cell.isHighlighted = false
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
    }

    func testCheckboxTickShowsNoShadeAndDimsNothing() {
        // A tick on a multi_select checkbox only changes the box: the row
        // stays at rest and the other options keep their strength.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 44))
        cell.configure(with: option("Email"), appearance: .default)
        cell.setChecked(false)
        cell.layoutIfNeeded()
        var pressed = false
        cell.onPress = { pressed = true }
        let box = cell.checkbox.convert(cell.checkbox.bounds, to: cell)
        cell.touchDownX = box.midX

        cell.isHighlighted = true
        XCTAssertFalse(pressed)
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
    }

    func testCheckboxChangePopsOnlyTheBox() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "Reduce Motion turns the pop off")
        let window = UIWindow(frame: .init(x: 0, y: 0, width: 320, height: 200))
        window.isHidden = false
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 240, height: 44))
        window.addSubview(cell)
        cell.configure(with: option("Email"), appearance: .default)
        cell.setChecked(false)
        cell.layoutIfNeeded()

        cell.setChecked(true)
        XCTAssertNotNil(cell.checkbox.layer.animation(forKey: "aia.checkboxPop"))
        XCTAssertNotNil(cell.checkbox.layer.animation(forKey: kCATransition))
        XCTAssertNotNil(cell.checkmark.animation(forKey: "aia.tickFade"), "the tick fades in with the fill")
        XCTAssertNil(cell.contentView.layer.animationKeys())

        cell.prepareForReuse()
        XCTAssertNil(cell.checkbox.layer.animation(forKey: "aia.checkboxPop"))
        XCTAssertNil(cell.checkbox.layer.animation(forKey: kCATransition))
        XCTAssertNil(cell.checkmark.animation(forKey: "aia.tickFade"))
    }

    // MARK: - Accessibility (tdb.md §2, §11.3)

    func testTappableOptionIsAccessibleButton() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email", tag: "popular"), appearance: .default)

        XCTAssertTrue(cell.isAccessibilityElement)
        XCTAssertEqual(cell.accessibilityLabel, "Email")
        XCTAssertEqual(cell.accessibilityValue, "popular")
        XCTAssertTrue(cell.accessibilityTraits.contains(.button))
    }

    func testNonTappableOptionReadsAsStaticText() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Header", tappable: false), appearance: .default)

        XCTAssertTrue(cell.isAccessibilityElement)
        XCTAssertTrue(cell.accessibilityTraits.contains(.staticText))
        XCTAssertFalse(cell.accessibilityTraits.contains(.button))
    }

    func testSkeletonIsInvisibleToVoiceOver() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)   // first render as a real option
        cell.configureAsSkeleton(appearance: .default)

        XCTAssertFalse(cell.isAccessibilityElement)
        XCTAssertNil(cell.accessibilityLabel)
    }

    func testSelectedOptionBoldsToSemiboldAndRestores() {
        // The Mobile frame's selected row renders semibold; deselecting must
        // restore the exact configured regular face.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)
        let regular = label(in: cell)?.font

        cell.isSelected = true
        let selected = label(in: cell)?.font
        let traits = selected?.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        let weight = traits?[.weight] as? CGFloat
        XCTAssertEqual(weight ?? .nan, UIFont.Weight.semibold.rawValue, accuracy: 0.001)
        XCTAssertEqual(selected?.pointSize, regular?.pointSize)

        cell.isSelected = false
        XCTAssertEqual(label(in: cell)?.font, regular)
    }

    func testOptionFontScalesWithCellContentSizeCategory() {
        // The label font comes from `scaledOptionFont(for: traitCollection)` —
        // at the test's default category it must match that same resolution, so
        // the cell and the grid's row-height math can never disagree.
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)

        let expected = AIAutocompleteAppearance.default.scaledOptionFont(for: cell.traitCollection)
        XCTAssertEqual(label(in: cell)?.font.pointSize, expected.pointSize)
    }

    func testLastOptionTrailingIconShownOnlyWhenOptedInAndLast() {
        var appearance = AIAutocompleteAppearance.default
        appearance.lastOptionTrailingIcon = "flame"
        let option = SuggestionOption(text: "Email", isTappable: true)

        func trailingIcon(_ cell: SuggestionCell) -> UIImageView? {
            cell.contentView.subviews
                .compactMap { $0 as? UIStackView }.first?
                .arrangedSubviews.compactMap { $0 as? UIImageView }.last
        }

        let last = SuggestionCell(frame: .zero)
        last.configure(with: option, appearance: appearance, isLastOption: true)
        XCTAssertEqual(trailingIcon(last)?.isHidden, false)
        XCTAssertNotNil(trailingIcon(last)?.image)

        let notLast = SuggestionCell(frame: .zero)
        notLast.configure(with: option, appearance: appearance, isLastOption: false)
        XCTAssertEqual(trailingIcon(notLast)?.isHidden, true)

        let optedOut = SuggestionCell(frame: .zero)
        optedOut.configure(with: option, appearance: .default, isLastOption: true)
        XCTAssertEqual(trailingIcon(optedOut)?.isHidden, true)
    }

    // MARK: - Live-match cue

    func testLiveMatchLiftsAMatchingRowAndDimsTheRest() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Email"), appearance: .default)

        cell.setLiveMatch(true, animated: false)
        XCTAssertEqual(cell.contentView.backgroundColor, AIAutocompleteAppearance.default.optionMatchBackgroundColor)
        XCTAssertEqual(cell.contentView.alpha, 1)

        cell.setLiveMatch(false, animated: false)
        XCTAssertEqual(cell.contentView.alpha, SuggestionCell.unmatchedAlpha, accuracy: 0.001)

        cell.setLiveMatch(nil, animated: false)
        XCTAssertEqual(cell.contentView.alpha, 1)
        XCTAssertEqual(cell.contentView.backgroundColor, .clear)
    }

    func testLiveMatchLeavesANonTappableRowAtHalf() {
        let cell = SuggestionCell(frame: .init(x: 0, y: 0, width: 120, height: 36))
        cell.configure(with: option("Header", tappable: false), appearance: .default)

        cell.setLiveMatch(false, animated: false)
        XCTAssertEqual(cell.contentView.alpha, 0.5)
    }
}
