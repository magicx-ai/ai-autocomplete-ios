import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class SuggestionGridViewTests: XCTestCase {
    private func option(_ text: String, tappable: Bool = true) -> SuggestionOption {
        SuggestionOption(text: text, isTappable: tappable)
    }

    private func makeGrid() -> SuggestionGridView {
        let grid = SuggestionGridView(appearance: .default)
        grid.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        grid.layoutIfNeeded()
        return grid
    }

    // MARK: - Row entrance order (JS optionEnterDelayMs)

    func testRowsEnterFromTheTopBelowTheInput() {
        let delays = (0..<5).map {
            SuggestionGridView.rowEnterDelay(item: $0, columns: 1, count: 5, placement: .below)
        }
        XCTAssertEqual(delays, [0, 0.04, 0.08, 0.12, 0.16], accuracy: 0.0001)
    }

    func testRowsEnterFromTheBottomAboveTheInput() {
        // The bottom row sits against the input there, so it goes first.
        let delays = (0..<5).map {
            SuggestionGridView.rowEnterDelay(item: $0, columns: 1, count: 5, placement: .above)
        }
        XCTAssertEqual(delays, [0.16, 0.12, 0.08, 0.04, 0], accuracy: 0.0001)
    }

    func testTheCellsOfOneRowShareAStart() {
        // Two columns, five options: three rows, the last one half full.
        let below = (0..<5).map {
            SuggestionGridView.rowEnterDelay(item: $0, columns: 2, count: 5, placement: .below)
        }
        XCTAssertEqual(below, [0, 0, 0.04, 0.04, 0.08], accuracy: 0.0001)
        let above = (0..<5).map {
            SuggestionGridView.rowEnterDelay(item: $0, columns: 2, count: 5, placement: .above)
        }
        XCTAssertEqual(above, [0.08, 0.08, 0.04, 0.04, 0], accuracy: 0.0001)
    }

    func testRendersOptionCount() {
        let grid = makeGrid()
        grid.update(options: [option("Email"), option("Slack"), option("SMS")], isLoading: false)
        XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 3)
    }

    func testShowsSkeletonsWhileLoadingWithNoOptions() {
        let grid = makeGrid()
        grid.update(options: [], isLoading: true)
        XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 4)
    }

    func testLoadingWithCachedOptionsShowsOptions() {
        let grid = makeGrid()
        grid.update(options: [option("Email")], isLoading: true)
        XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 1)
    }

    // MARK: - Picture rows

    func testPictureRowGrowsToFitItsTile() throws {
        let grid = makeGrid()
        let appearance = AIAutocompleteAppearance.default
        let plain = option("Email")
        let pictured = SuggestionOption(
            text: "Shoes", imageURL: "https://cdn.example/a.png", isTappable: true)

        grid.update(options: [plain], isLoading: false)
        grid.layoutIfNeeded()
        let plainHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        grid.update(options: [pictured], isLoading: false)
        grid.layoutIfNeeded()
        let picturedHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        XCTAssertEqual(
            picturedHeight,
            appearance.optionImageSize + appearance.optionVerticalPadding * 2,
            // Layout snaps to the device's pixel grid (1/3 pt on a 3x screen).
            accuracy: 1 / max(1, grid.traitCollection.displayScale))
        XCTAssertGreaterThan(picturedHeight, plainHeight)
    }

    // MARK: - Lining up rows without a picture

    /// An option with an icon but no picture. Leading visuals are
    /// all-or-nothing, so the row beside a pictured one must carry a visual of
    /// its own for the grid to draw any.
    private func iconedRow(_ text: String) -> SuggestionOption {
        SuggestionOption(text: text, icon: "tshirt", isTappable: true)
    }

    func testMixedGridReservesThePictureColumnForEveryRow() {
        let grid = makeGrid()
        grid.update(options: [option("Email"), option("Slack")], isLoading: false)
        XCTAssertFalse(grid.reservesImageColumn, "a grid with no pictures is unchanged")

        let pictured = SuggestionOption(
            text: "Shoes", imageURL: "https://cdn.example/a.png", isTappable: true)
        grid.update(options: [pictured, iconedRow("Apparel")], isLoading: false)
        XCTAssertTrue(
            grid.reservesImageColumn,
            "one pictured option makes the whole grid reserve the tile's column")
    }

    func testRowWithoutAPictureMatchesThePicturedRowsHeight() throws {
        let grid = makeGrid()
        let appearance = AIAutocompleteAppearance.default
        let pictured = SuggestionOption(
            text: "Shoes", imageURL: "https://cdn.example/a.png", isTappable: true)
        grid.update(options: [pictured, iconedRow("Apparel")], isLoading: false)
        grid.layoutIfNeeded()

        let tileRowHeight = appearance.optionImageSize + appearance.optionVerticalPadding * 2
        let unpicturedHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 1, section: 0))?.size.height)

        // Before this change the unpictured row stayed a line of text tall and
        // sat short next to its pictured neighbour.
        // Layout snaps to the device's pixel grid (1/3 pt on a 3x screen).
        XCTAssertEqual(unpicturedHeight, tileRowHeight, accuracy: 1 / max(1, grid.traitCollection.displayScale))
    }

    func testReservedColumnTakesRoomFromAnUnpicturedRowsText() {
        let font = AIAutocompleteAppearance.default.resolvedOptionFont
        let text = "Trail running shoes"
        let plain = SuggestionOption(text: text, isTappable: true)
        // A column the text just fits on one line, so any width taken from it
        // has to wrap — independent of the platform's font metrics.
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let columnWidth = textWidth + SuggestionCell.textHorizontalInset * 2 + 1

        let loose = SuggestionGridView.lineCount(for: plain, font: font, columnWidth: columnWidth)
        let reserved = SuggestionGridView.lineCount(
            for: plain, font: font, columnWidth: columnWidth, reservesImageColumn: true)

        // The cell indents this row by the tile, so the plan has to measure the
        // narrower box — otherwise the row is planned shorter than it renders.
        XCTAssertGreaterThan(reserved, loose)
    }

    func testPictureAndCountTakeRoomFromTheOptionsText() {
        let font = AIAutocompleteAppearance.default.resolvedOptionFont
        let text = "A reasonably long catalog option label"
        let plain = SuggestionOption(text: text, isTappable: true)
        let detailed = SuggestionOption(
            text: text, imageURL: "https://cdn.example/a.png", itemCount: 1200, isTappable: true)

        let plainLines = SuggestionGridView.lineCount(for: plain, font: font, columnWidth: 220)
        let detailedLines = SuggestionGridView.lineCount(for: detailed, font: font, columnWidth: 220)

        XCTAssertGreaterThan(detailedLines, plainLines)
    }

    func testRetuningOnlyTheImageSpacingRePlansTheRowHeight() throws {
        // The gap after the tile takes width from the text just as the tile
        // does, so it is a row-plan input in its own right. Widening only the
        // gap has to re-measure: the plan's guard skipping on an unchanged
        // tile size would leave the row planned for fewer lines than the cell
        // then renders.
        let grid = makeGrid()
        let pictured = SuggestionOption(
            text: "A reasonably long catalog option label that wraps across several lines "
                + "well before the row is anywhere near tall enough to hold all of it",
            imageURL: "https://cdn.example/a.png",
            isTappable: true)
        grid.update(options: [pictured], isLoading: false)
        grid.layoutIfNeeded()
        let tight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        var wide = AIAutocompleteAppearance.default
        wide.optionImageSpacing = AIAutocompleteAppearance.default.optionImageSpacing + 140
        grid.appearance = wide
        grid.layoutIfNeeded()
        let loose = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        XCTAssertGreaterThan(loose, tight)
    }

    // MARK: - Render switches

    func testPicturesOffPacksTheRowBackToTextHeight() throws {
        let grid = makeGrid()
        let pictured = SuggestionOption(
            text: "Shoes", imageURL: "https://cdn.example/a.png", isTappable: true)

        grid.update(options: [option("Email")], isLoading: false)
        grid.layoutIfNeeded()
        let plainHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        grid.update(options: [pictured], isLoading: false)
        grid.showsOptionImages = false
        grid.layoutIfNeeded()
        let height = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        // No tile means no height floor: the row is planned as the text row it
        // now renders, so the same number of rows fits before the list scrolls.
        XCTAssertEqual(height, plainHeight, accuracy: 0.01)
    }

    func testFlippingASwitchRePlansTheRowsAlreadyOnScreen() throws {
        // The switch moves after `update(options:)`, which is the order the
        // dropdown would hit if a consumer ever re-set it live: the plan has to
        // re-measure off the switch, not only off the options array.
        let grid = makeGrid()
        let pictured = SuggestionOption(
            text: "Shoes", imageURL: "https://cdn.example/a.png", isTappable: true)
        grid.update(options: [pictured], isLoading: false)
        grid.layoutIfNeeded()
        let withTile = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        grid.showsOptionImages = false
        grid.layoutIfNeeded()
        let withoutTile = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        XCTAssertLessThan(withoutTile, withTile)
    }

    func testAnUndrawnExtraTakesNoneOfTheTextsWidth() {
        let font = AIAutocompleteAppearance.default.resolvedOptionFont
        let text = "A reasonably long catalog option label"
        let plain = SuggestionOption(text: text, isTappable: true)
        let detailed = SuggestionOption(
            text: text, imageURL: "https://cdn.example/a.png", itemCount: 1200, isTappable: true)

        let plainLines = SuggestionGridView.lineCount(for: plain, font: font, columnWidth: 220)
        let bothOff = SuggestionGridView.lineCount(
            for: detailed, font: font, columnWidth: 220, showsImages: false, showsCounts: false)
        let countOnly = SuggestionGridView.lineCount(
            for: detailed, font: font, columnWidth: 220, showsImages: false)

        // With neither extra drawn the option wraps exactly as a bare one does.
        XCTAssertEqual(bothOff, plainLines)
        XCTAssertGreaterThanOrEqual(countOnly, bothOff)
    }

    func testCountUnitWordTakesRoomFromTheOptionsText() {
        // The unit is measured out of the text's width like the number it
        // follows, so a longer word wraps the option sooner.
        let font = AIAutocompleteAppearance.default.resolvedOptionFont
        let counted = SuggestionOption(
            text: "A reasonably long catalog option label", itemCount: 12, isTappable: true)
        var longer = AIAutocompleteAppearance.default
        longer.optionCountUnit = .init("items in stock")

        let stockLines = SuggestionGridView.lineCount(
            for: counted, font: font, columnWidth: 220, appearance: .default)
        let longerLines = SuggestionGridView.lineCount(
            for: counted, font: font, columnWidth: 220, appearance: longer)

        XCTAssertGreaterThan(longerLines, stockLines)
    }

    func testRetuningOnlyTheCountUnitRePlansTheRowHeight() throws {
        // Renaming the unit moves no number and no token the plan measured
        // before this change, so the plan's guard has to carry the unit itself
        // — otherwise the row stays planned for the width of the old word.
        let grid = makeGrid()
        let counted = SuggestionOption(
            text: "A reasonably long catalog option label that wraps well before "
                + "the row is anywhere near tall enough to hold all of it",
            itemCount: 12,
            isTappable: true)
        grid.update(options: [counted], isLoading: false)
        grid.layoutIfNeeded()
        let stock = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        var renamed = AIAutocompleteAppearance.default
        renamed.optionCountUnit = .init("catalog items in stock")
        grid.appearance = renamed
        grid.layoutIfNeeded()
        let verbose = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        // The longer word takes width the text had, so the option wraps to
        // more lines and the row grows.
        XCTAssertGreaterThan(verbose, stock)
    }

    // MARK: - Leading visuals are all-or-nothing

    private let iconed = SuggestionOption(text: "Mail", icon: "envelope", isTappable: true)
    private let pictured = SuggestionOption(
        text: "Shoes", imageURL: "https://cdn.example/b.jpg", isTappable: true)
    private let bare = SuggestionOption(text: "Other", isTappable: true)

    func testLeadingVisualsShowWhenEveryOptionHasOne() {
        XCTAssertTrue(SuggestionGridView.optionsShowLeadingVisuals([iconed, pictured]))
    }

    func testLeadingVisualsHideWhenOneOptionHasNeither() {
        XCTAssertFalse(SuggestionGridView.optionsShowLeadingVisuals([iconed, pictured, bare]))
    }

    func testUnresolvableIconOrRefusedPictureCountsAsMissing() {
        let unknownSymbol = SuggestionOption(text: "X", icon: "not.a.real.symbol.name", isTappable: true)
        let refused = SuggestionOption(text: "Y", imageURL: "javascript:alert(1)", isTappable: true)
        XCTAssertFalse(SuggestionGridView.optionsShowLeadingVisuals([iconed, unknownSymbol]))
        XCTAssertFalse(SuggestionGridView.optionsShowLeadingVisuals([iconed, refused]))
    }

    func testNonTappableOptionsDoNotCountForLeadingVisuals() {
        let header = SuggestionOption(text: "Header", isTappable: false)
        XCTAssertTrue(SuggestionGridView.optionsShowLeadingVisuals([iconed, header]))
    }

    func testTheVerdictOnlyCountsVisualsTheSwitchesAllow() {
        // JS passes `showIcons` / `showImages` into the same check: with icons
        // off, an icon-only option is an option without a visual.
        XCTAssertFalse(SuggestionGridView.optionsShowLeadingVisuals(
            [iconed, pictured], showIcons: false, showImages: true))
        XCTAssertTrue(SuggestionGridView.optionsShowLeadingVisuals(
            [pictured], showIcons: false, showImages: true))
        XCTAssertFalse(SuggestionGridView.optionsShowLeadingVisuals(
            [iconed], showIcons: false, showImages: false))
    }

    func testMixedListPlansPictureRowAtTextHeight() throws {
        // One option without a visual turns every row's tile off, so the
        // pictured row no longer grows to the tile's height.
        let grid = makeGrid()
        grid.update(options: [bare], isLoading: false)
        grid.layoutIfNeeded()
        let plainHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        grid.update(options: [pictured, bare], isLoading: false)
        grid.layoutIfNeeded()
        let mixedHeight = try XCTUnwrap(
            grid.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size.height)

        XCTAssertFalse(grid.drawsImages)
        XCTAssertEqual(mixedHeight, plainHeight, accuracy: 0.01)
    }

    func testFilteringAwayTheBareOptionBringsTheVisualsBack() {
        let grid = makeGrid()
        grid.update(options: [iconed, bare], isLoading: false)
        XCTAssertFalse(grid.drawsIcons)

        grid.update(options: [iconed], isLoading: false)
        XCTAssertTrue(grid.drawsIcons)
    }

    // MARK: - Reserved footer band

    func testReservedBandInsetsScrollContentOnTheFarEdge() {
        // The footer floats over the grid's bottom edge, so the band is reserved
        // as scroll content there: options scroll *under* the footer and the last
        // one can still be scrolled clear of it.
        let grid = makeGrid()
        grid.reservedBandInset = 25
        grid.update(options: [option("Email"), option("Slack")], isLoading: false)
        XCTAssertEqual(grid.collectionView.contentInset.bottom, 25)
        XCTAssertEqual(grid.collectionView.contentInset.top, 0)
    }

    func testReservedBandMovesToTheTopForAbovePlacement() {
        // `.above` reverses the card: the footer sits at the TOP, so the band and
        // the resting scroll offset mirror there.
        let grid = makeGrid()
        grid.reservedBandInset = 25
        grid.placement = .above
        grid.update(options: [option("Email"), option("Slack")], isLoading: false)
        XCTAssertEqual(grid.collectionView.contentInset.top, 25)
        XCTAssertEqual(grid.collectionView.contentInset.bottom, 0)
        XCTAssertEqual(grid.collectionView.contentOffset.y, -25, accuracy: 0.5)
    }

    func testBandIsIncludedInTheGridsHeight() {
        // The band is part of the grid's box (the footer contributes no row of its
        // own to the card), including with no options at all — a pill-only
        // dropdown still shows the brand row.
        let grid = makeGrid()
        let barePreferredHeight = { () -> CGFloat in
            let plain = SuggestionGridView(appearance: .default)
            plain.update(options: [option("Email")], isLoading: false)
            return plain.preferredContentHeight
        }()
        grid.reservedBandInset = 25
        grid.update(options: [option("Email")], isLoading: false)
        XCTAssertEqual(grid.preferredContentHeight, barePreferredHeight + 25, accuracy: 0.5)

        grid.update(options: [], isLoading: false)
        XCTAssertEqual(grid.preferredContentHeight, 25, accuracy: 0.5)
    }

    func testSelectionDoesNotSurviveGroupChangeForContentEqualOption() {
        // Item identity is option content + occurrence, so an option that
        // reappears content-equal in the NEXT group's set ("custom" offered for
        // consecutive parameters) keeps its cell across the snapshot. The tap's
        // `isSelected` must not ride along — it would render the semibold
        // selected face in a list where nothing is selected.
        let grid = makeGrid()
        grid.update(
            options: [option("custom"), option("reading streaks")],
            isLoading: false,
            groupKey: "metric")
        let tapped = IndexPath(item: 0, section: 0)
        // A real tap leaves the item selected in the collection view; nothing in
        // the tap path deselects it.
        grid.collectionView.selectItem(at: tapped, animated: false, scrollPosition: [])
        XCTAssertEqual(grid.collectionView.indexPathsForSelectedItems, [tapped])

        // Next parameter's options lead with a content-equal "custom".
        grid.update(
            options: [option("custom"), option("daily")],
            isLoading: false,
            groupKey: "goal")

        XCTAssertEqual(grid.collectionView.indexPathsForSelectedItems ?? [], [])
        grid.layoutIfNeeded()
        if let cell = grid.collectionView.cellForItem(at: tapped) {
            XCTAssertFalse(cell.isSelected)
        }
    }

    func testFrozenSkeletonPlanMirrorsLastShownOptionCount() {
        // Showing options freezes the loading plan; entering loading with no
        // fresh options then renders that many bars (not the cold-load default).
        let grid = makeGrid()
        grid.update(options: [option("Email"), option("Slack")], isLoading: false)
        grid.update(options: [], isLoading: true)
        XCTAssertEqual(grid.collectionView.numberOfItems(inSection: 0), 2)
    }

    /// Builds a grid sized to a capped, genuinely-scrollable height for the
    /// scroll-position tests. Sizing the frame to `preferredContentHeight` keeps
    /// the internal height constraint and the frame in agreement (no Auto Layout
    /// conflict), while the long option list overflows it.
    private func makeScrollableGrid(
        optionCount: Int = 15,
        groupKey: String = "task Type"
    ) -> SuggestionGridView {
        var appearance = AIAutocompleteAppearance.default
        appearance.dropdownMaxHeight = 100
        let grid = SuggestionGridView(appearance: appearance)
        grid.update(
            options: (0..<optionCount).map { option("Option \($0)") },
            isLoading: false,
            groupKey: groupKey)
        grid.frame = CGRect(x: 0, y: 0, width: 320, height: grid.preferredContentHeight)
        grid.layoutIfNeeded()
        return grid
    }

    func testScrollResetsToTopWhenSuggestionGroupChanges() {
        // A selection advances to the next parameter (or re-edit switches params):
        // the new list must open at its first option, not at wherever the previous
        // one was scrolled to.
        let grid = makeScrollableGrid()
        let cv = grid.collectionView
        cv.setContentOffset(CGPoint(x: 0, y: cv.contentSize.height - cv.bounds.height), animated: false)
        XCTAssertGreaterThan(cv.contentOffset.y, 0, "precondition: scrolled down from the top")

        grid.update(options: (0..<15).map { option("Other \($0)") }, isLoading: false, groupKey: "goal Goal")
        XCTAssertEqual(cv.contentOffset.y, 0, accuracy: 0.5)
    }

    func testScrollPreservedWhileFilteringWithinTheSameGroup() {
        // Typing narrows the *same* suggestion's list — the user keeps reading
        // where they were instead of being thrown back to the top.
        let grid = makeScrollableGrid()
        let cv = grid.collectionView
        cv.setContentOffset(CGPoint(x: 0, y: 40), animated: false)

        grid.update(options: (0..<12).map { option("Option \($0)") }, isLoading: false, groupKey: "task Type")
        XCTAssertEqual(cv.contentOffset.y, 40, accuracy: 0.5)
    }

    func testScrollPreservedWhenOptionSetUnchanged() {
        // An identical re-render (every observation tick is one) must leave the
        // user's scroll position alone — otherwise the dropdown can't be scrolled.
        let grid = makeScrollableGrid()
        let opts = (0..<15).map { option("Option \($0)") }
        let cv = grid.collectionView
        cv.setContentOffset(CGPoint(x: 0, y: 40), animated: false)
        let saved = cv.contentOffset.y

        grid.update(options: opts, isLoading: false, groupKey: "task Type")
        XCTAssertEqual(cv.contentOffset.y, saved, accuracy: 0.5)
    }

    func testFilteringToAShortListPullsThePreservedOffsetBackIntoContent() {
        // The preserved offset must still be a *valid* one: filtering 15 options
        // down to 2 leaves nothing to show at the old position.
        let grid = makeScrollableGrid()
        let cv = grid.collectionView
        cv.setContentOffset(CGPoint(x: 0, y: cv.contentSize.height - cv.bounds.height), animated: false)

        grid.update(options: [option("Option 1"), option("Option 2")], isLoading: false, groupKey: "task Type")
        XCTAssertLessThanOrEqual(
            cv.contentOffset.y,
            max(0, cv.collectionViewLayout.collectionViewContentSize.height - cv.bounds.height) + 0.5)
    }

    // MARK: - clampedOffsetY (pure clamp)

    func testClampedOffsetHoldsAValidPosition() {
        XCTAssertEqual(
            SuggestionGridView.clampedOffsetY(
                offsetY: 40, contentHeight: 300, viewportHeight: 100, topInset: 0, bottomInset: 0),
            40)
    }

    func testClampedOffsetPullsBackPastTheLastPage() {
        XCTAssertEqual(
            SuggestionGridView.clampedOffsetY(
                offsetY: 260, contentHeight: 150, viewportHeight: 100, topInset: 0, bottomInset: 0),
            50)
    }

    func testClampedOffsetCollapsesToTopWhenContentFits() {
        XCTAssertEqual(
            SuggestionGridView.clampedOffsetY(
                offsetY: 40, contentHeight: 80, viewportHeight: 100, topInset: 0, bottomInset: 0),
            0)
    }

    func testClampedOffsetRespectsInsets() {
        // A top inset moves the "top" offset negative; a bottom inset extends how
        // far the content can be scrolled.
        XCTAssertEqual(
            SuggestionGridView.clampedOffsetY(
                offsetY: -20, contentHeight: 300, viewportHeight: 100, topInset: 8, bottomInset: 0),
            -8)
        XCTAssertEqual(
            SuggestionGridView.clampedOffsetY(
                offsetY: 999, contentHeight: 150, viewportHeight: 100, topInset: 0, bottomInset: 25),
            75)
    }

    func testTapSelectionFiresCallback() {
        let grid = makeGrid()
        grid.update(options: [option("Email"), option("Slack")], isLoading: false)

        var selected: String?
        grid.onSelectOption = { selected = $0.text }
        grid.collectionView(grid.collectionView, didSelectItemAt: IndexPath(item: 1, section: 0))

        XCTAssertEqual(selected, "Slack")
    }

    // MARK: - multi_select

    func testCheckboxZoneRunsFromTheLeadingEdgeToJustPastTheBox() {
        let box = CGRect(x: 12, y: 9, width: 18, height: 18)
        func isCheckbox(_ x: CGFloat, rtl: Bool = false, frame: CGRect = box) -> Bool {
            SuggestionCell.isCheckboxTap(x: x, checkboxFrame: frame, rowWidth: 300, isRTL: rtl)
        }
        XCTAssertTrue(isCheckbox(0))
        XCTAssertTrue(isCheckbox(44), "never narrower than a 44pt target")
        XCTAssertFalse(isCheckbox(45))
        XCTAssertFalse(isCheckbox(200))
        // A box set further in: the zone ends 10pt past it.
        let inset = CGRect(x: 40, y: 9, width: 18, height: 18)
        XCTAssertTrue(isCheckbox(68, frame: inset))
        XCTAssertFalse(isCheckbox(69, frame: inset))
        // Right to left the zone hugs the trailing edge.
        let mirrored = CGRect(x: 270, y: 9, width: 18, height: 18)
        XCTAssertTrue(isCheckbox(299, rtl: true, frame: mirrored))
        XCTAssertTrue(isCheckbox(256, rtl: true, frame: mirrored))
        XCTAssertFalse(isCheckbox(255, rtl: true, frame: mirrored))
    }

    func testMultiSelectSelectionWithNoTouchOnRecordToggles() {
        // Keyboard, VoiceOver and programmatic selections carry no touch
        // point: they tick the row and wait for Done.
        let grid = makeGrid()
        grid.update(options: [option("Red"), option("Blue")], isLoading: false, picked: [])
        grid.layoutIfNeeded()

        var toggled: String?
        var committed: String?
        grid.onSelectOption = { toggled = $0.text }
        grid.onCommitOption = { committed = $0.text }
        grid.collectionView(grid.collectionView, didSelectItemAt: IndexPath(item: 1, section: 0))

        XCTAssertEqual(toggled, "Blue")
        XCTAssertNil(committed)
    }

    func testMultiSelectListIsCappedAtThreeRows() {
        XCTAssertEqual(SuggestionGridView.rowCap(configured: 5, isMultiSelect: true), 3)
        XCTAssertEqual(SuggestionGridView.rowCap(configured: nil, isMultiSelect: true), 3)
        XCTAssertEqual(SuggestionGridView.rowCap(configured: 0, isMultiSelect: true), 3)
        XCTAssertEqual(SuggestionGridView.rowCap(configured: 2, isMultiSelect: true), 2)
        XCTAssertEqual(SuggestionGridView.rowCap(configured: 5, isMultiSelect: false), 5)
        XCTAssertNil(SuggestionGridView.rowCap(configured: nil, isMultiSelect: false))
        XCTAssertNil(SuggestionGridView.rowCap(configured: 0, isMultiSelect: false))
    }

    func testMultiSelectListScrollsPastThreeRows() {
        var appearance = AIAutocompleteAppearance.default
        appearance.columns = 1
        let options = (0..<8).map { option("Option \($0)") }

        let ordinary = SuggestionGridView(appearance: appearance)
        ordinary.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        ordinary.update(options: options, isLoading: false)
        let multi = SuggestionGridView(appearance: appearance)
        multi.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        multi.update(options: options, isLoading: false, picked: [])

        // Five rows against three: the multi_select box is the shorter one.
        XCTAssertLessThan(multi.preferredContentHeight, ordinary.preferredContentHeight)
    }

    func testNonTappableNotSelectable() {
        let grid = makeGrid()
        grid.update(options: [option("Header", tappable: false)], isLoading: false)
        XCTAssertFalse(grid.collectionView(grid.collectionView, shouldSelectItemAt: IndexPath(item: 0, section: 0)))
    }

    func testKeyboardHighlightWrapsAndSkipsNonTappable() {
        let grid = makeGrid()
        grid.update(options: [
            option("Header", tappable: false),
            option("Email"),
            option("Slack")
        ], isLoading: false)

        grid.moveHighlight(by: 1)
        XCTAssertEqual(grid.highlightedIndex, 1) // skips the non-tappable header

        grid.moveHighlight(by: 1)
        XCTAssertEqual(grid.highlightedIndex, 2)

        grid.moveHighlight(by: 1)
        XCTAssertEqual(grid.highlightedIndex, 1) // wraps past the header

        var selected: String?
        grid.onSelectOption = { selected = $0.text }
        XCTAssertTrue(grid.selectHighlighted())
        XCTAssertEqual(selected, "Email")
    }

    func testClearHighlight() {
        let grid = makeGrid()
        grid.update(options: [option("Email")], isLoading: false)
        grid.moveHighlight(by: 1)
        XCTAssertNotNil(grid.highlightedIndex)
        grid.clearHighlight()
        XCTAssertNil(grid.highlightedIndex)
        XCTAssertTrue(
            grid.collectionView.indexPathsForSelectedItems?.isEmpty ?? true,
            "collection view should have no selected item after clearHighlight()"
        )
    }

    // MARK: - resolvedHeight (pure clamp)

    func testResolvedHeightUnboundedReturnsContentNoScroll() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 300, availableHeight: nil, maxHeight: nil, minRowHeight: 44)
        XCTAssertEqual(height, 300)
        XCTAssertFalse(scrolls)
    }

    func testResolvedHeightClampsToKeyboardAndScrolls() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 300, availableHeight: 180, maxHeight: nil, minRowHeight: 44)
        XCTAssertEqual(height, 180)
        XCTAssertTrue(scrolls)
    }

    func testResolvedHeightClampsToMaxHeightAndScrolls() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 300, availableHeight: nil, maxHeight: 120, minRowHeight: 44)
        XCTAssertEqual(height, 120)
        XCTAssertTrue(scrolls)
    }

    func testResolvedHeightUsesSmallerOfMaxAndAvailable() {
        let (height, _) = SuggestionGridView.resolvedHeight(
            contentHeight: 300, availableHeight: 100, maxHeight: 200, minRowHeight: 44)
        XCTAssertEqual(height, 100)
    }

    func testResolvedHeightNeverCollapsesBelowOneRow() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 300, availableHeight: 10, maxHeight: nil, minRowHeight: 44)
        XCTAssertEqual(height, 44)
        XCTAssertTrue(scrolls)
    }

    func testResolvedHeightEmptyContentCollapses() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 0, availableHeight: 100, maxHeight: 120, minRowHeight: 44)
        XCTAssertEqual(height, 0)
        XCTAssertFalse(scrolls)
    }

    func testResolvedHeightContentFitsExactlyDoesNotScroll() {
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: 120, availableHeight: 120, maxHeight: nil, minRowHeight: 44)
        XCTAssertEqual(height, 120)
        XCTAssertFalse(scrolls)
    }

    // MARK: - clampShrinkGate (pure shrink hysteresis)

    func testClampShrinkGateAppliesGrowthImmediately() {
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 259, current: 137, contentHeight: 259,
            pending: nil, now: 1.0, confirmation: 0.05)
        XCTAssertTrue(apply)
        XCTAssertNil(pending)
    }

    func testClampShrinkGateAppliesContentDrivenShrinkImmediately() {
        // Filtering shrank the content below the current box — no position
        // feedback involved, so the shrink lands on this recompute.
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 80, current: 259, contentHeight: 80,
            pending: nil, now: 1.0, confirmation: 0.05)
        XCTAssertTrue(apply)
        XCTAssertNil(pending)
    }

    func testClampShrinkGateDefersFirstClampDrivenShrink() {
        // Content still fills the box but the bound measured tighter: hold the
        // current height and arm the pending candidate.
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 137, current: 259, contentHeight: 259,
            pending: nil, now: 1.0, confirmation: 0.05)
        XCTAssertFalse(apply)
        XCTAssertEqual(pending?.height, 137)
        XCTAssertEqual(pending?.since, 1.0)
    }

    func testClampShrinkGateKeepsWaitingWithinConfirmation() {
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 137, current: 259, contentHeight: 259,
            pending: (height: 137, since: 1.0), now: 1.03, confirmation: 0.05)
        XCTAssertFalse(apply)
        XCTAssertEqual(pending?.since, 1.0, "an unconfirmed shrink keeps its original clock")
    }

    func testClampShrinkGateAppliesShrinkAfterConfirmation() {
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 137, current: 259, contentHeight: 259,
            pending: (height: 137, since: 1.0), now: 1.06, confirmation: 0.05)
        XCTAssertTrue(apply)
        XCTAssertNil(pending)
    }

    func testClampShrinkGateRestartsClockWhenTargetMoves() {
        let (apply, pending) = SuggestionGridView.clampShrinkGate(
            candidate: 90, current: 259, contentHeight: 259,
            pending: (height: 137, since: 1.0), now: 1.04, confirmation: 0.05)
        XCTAssertFalse(apply)
        XCTAssertEqual(pending?.height, 90)
        XCTAssertEqual(pending?.since, 1.04)
    }

    func testClampShrinkGateAbandonsPhantomDip() {
        // The `.above` lift-lag regression: one frame measures a phantom tighter
        // bound (deferred), the next frame the bound recovers — the growth back
        // to the true height applies immediately and clears the pending shrink,
        // so the phantom value is never written (and can never feed the
        // oscillation breaker a 2-cycle).
        let dip = SuggestionGridView.clampShrinkGate(
            candidate: 137, current: 259, contentHeight: 259,
            pending: nil, now: 1.0, confirmation: 0.05)
        XCTAssertFalse(dip.apply)
        let recovered = SuggestionGridView.clampShrinkGate(
            candidate: 259, current: 259, contentHeight: 259,
            pending: dip.pending, now: 1.016, confirmation: 0.05)
        XCTAssertTrue(recovered.apply)
        XCTAssertNil(recovered.pending)
    }

    func testMaxHeightShrinkAppliesWithoutHysteresis() {
        // The hysteresis gate is scoped to position-derived (`.above`
        // available-space) bounds — an appearance-driven shrink like a live
        // `dropdownMaxHeight` edit carries no position feedback and must land
        // on the same recompute, not ~50ms later.
        var appearance = AIAutocompleteAppearance.default
        let grid = SuggestionGridView(appearance: appearance)
        grid.update(options: (0..<20).map { option("Option \($0)") }, isLoading: false)
        let unclamped = grid.preferredContentHeight
        appearance.dropdownMaxHeight = 100
        grid.appearance = appearance
        XCTAssertLessThanOrEqual(grid.preferredContentHeight, 100)
        XCTAssertLessThan(grid.preferredContentHeight, unclamped)
    }

    // MARK: - displayedHeightScrolls (post-lock scroll decision)

    func testDisplayedHeightScrollsWhenShorterThanContent() {
        // A locked-short (or clamped) box hiding rows must scroll, whatever the
        // pre-lock resolution concluded.
        XCTAssertTrue(SuggestionGridView.displayedHeightScrolls(height: 137, contentHeight: 259))
    }

    func testDisplayedHeightDoesNotScrollAtContentHeight() {
        XCTAssertFalse(SuggestionGridView.displayedHeightScrolls(height: 259, contentHeight: 259))
        XCTAssertFalse(SuggestionGridView.displayedHeightScrolls(height: 259, contentHeight: 259.4))
    }

    func testBandKeepsItsHeightWhileTheOptionsScroll() {
        // The footer is no longer evicted when the list overflows — that's the
        // whole point of the band: rows scroll behind it and dissolve into its
        // fade. So a clamped grid still reserves the band and still scrolls.
        var appearance = AIAutocompleteAppearance.default
        appearance.dropdownMaxHeight = 100
        let grid = SuggestionGridView(appearance: appearance)
        grid.reservedBandInset = 25
        grid.update(options: (0..<20).map { option("Option \($0)") }, isLoading: false)
        XCTAssertEqual(grid.collectionView.contentInset.bottom, 25)
        XCTAssertTrue(grid.collectionView.isScrollEnabled)
        XCTAssertLessThanOrEqual(grid.preferredContentHeight, 100)
    }

    // MARK: - stackedHeight (pure row-stack math)

    func testStackedHeightCountsRowsSpacingInsetsAndBand() {
        let rowHeight: CGFloat = 30
        let rowSpacing: CGFloat = 2
        let verticalInset: CGFloat = 8
        let bandInset: CGFloat = 31
        let height = SuggestionGridView.stackedHeight(
            rows: 3, rowHeight: rowHeight, rowSpacing: rowSpacing,
            verticalInset: verticalInset, bandInset: bandInset)
        // 3 rows + 2 gaps + both insets + the band.
        let expected = rowHeight * 3 + rowSpacing * 2 + verticalInset * 2 + bandInset
        XCTAssertEqual(height, expected)
    }

    func testStackedHeightWithNoRowsCollapsesToTheBand() {
        // A pill-only dropdown still shows the brand row.
        let height = SuggestionGridView.stackedHeight(
            rows: 0, rowHeight: 30, rowSpacing: 2, verticalInset: 8, bandInset: 31)
        XCTAssertEqual(height, 31)
    }

    func testStackedHeightSingleRowHasNoInterRowSpacing() {
        let rowHeight: CGFloat = 30
        let verticalInset: CGFloat = 8
        let height = SuggestionGridView.stackedHeight(
            rows: 1, rowHeight: rowHeight, rowSpacing: 2, verticalInset: verticalInset, bandInset: 0)
        let expected = rowHeight + verticalInset * 2
        XCTAssertEqual(height, expected)
    }

    // MARK: - maxVisibleOptionRows (row cap composed into the clamp)

    func testRowCapClampsALongListToFiveRowsAndScrolls() {
        // Twelve options at the default cap: the grid must size to five rows and
        // scroll, not grow to its full twelve-row content height.
        let fiveRows = SuggestionGridView.stackedHeight(
            rows: 5, rowHeight: 30, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        let twelveRows = SuggestionGridView.stackedHeight(
            rows: 12, rowHeight: 30, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: twelveRows,
            availableHeight: nil,
            maxHeight: fiveRows,
            minRowHeight: 30 + 16 + 31)
        XCTAssertEqual(height, fiveRows)
        XCTAssertTrue(scrolls)
    }

    func testRowCapDoesNotClampAListShorterThanTheCap() {
        // Three options under a five-row cap: no cap is applied at all, so the
        // grid keeps its content height and does not scroll.
        let threeRows = SuggestionGridView.stackedHeight(
            rows: 3, rowHeight: 30, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: threeRows,
            availableHeight: nil,
            maxHeight: nil,
            minRowHeight: 30 + 16 + 31)
        XCTAssertEqual(height, threeRows)
        XCTAssertFalse(scrolls)
    }

    func testRowCapLosesToASmallerDropdownMaxHeight() {
        // Both caps set: the smaller one wins, matching how the keyboard bound
        // already composes with `dropdownMaxHeight`.
        let fiveRows = SuggestionGridView.stackedHeight(
            rows: 5, rowHeight: 30, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        let dropdownMaxHeight: CGFloat = 100
        XCTAssertLessThan(dropdownMaxHeight, fiveRows)
        let (height, scrolls) = SuggestionGridView.resolvedHeight(
            contentHeight: fiveRows * 2,
            availableHeight: nil,
            maxHeight: [dropdownMaxHeight, fiveRows].min(),
            minRowHeight: 30 + 16 + 31)
        XCTAssertEqual(height, dropdownMaxHeight, "an explicit dropdownMaxHeight below the row cap must win")
        XCTAssertTrue(scrolls)
    }

    func testRowCapScalesWithTheOptionFontRatherThanAFixedHeight() {
        // The cap is expressed in rows, so a larger option font makes five rows
        // taller instead of showing fewer of them.
        let smallRowHeight: CGFloat = 30
        let largeRowHeight: CGFloat = 44
        let small = SuggestionGridView.stackedHeight(
            rows: 5, rowHeight: smallRowHeight, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        let large = SuggestionGridView.stackedHeight(
            rows: 5, rowHeight: largeRowHeight, rowSpacing: 0, verticalInset: 8, bandInset: 31)
        XCTAssertGreaterThan(large, small)
        XCTAssertEqual(large - small, (largeRowHeight - smallRowHeight) * 5)
    }

    // MARK: - snappedToWholeRows (pure rounding)

    func testSnapRoundsClampedHeightDownToWholeRows() {
        // 190pt window, 16pt total inset → 174 available; 40pt rows → 4 whole
        // rows (160) + insets = 176, never a partially-clipped 5th row.
        let height = SuggestionGridView.snappedToWholeRows(
            height: 190, rowHeight: 40, rowSpacing: 0, verticalInset: 8)
        XCTAssertEqual(height, 176)
    }

    func testSnapKeepsExactRowBoundaryUnchanged() {
        let height = SuggestionGridView.snappedToWholeRows(
            height: 176, rowHeight: 40, rowSpacing: 0, verticalInset: 8)
        XCTAssertEqual(height, 176)
    }

    func testSnapAccountsForRowSpacing() {
        // 3 rows of 40 + 2×6 spacing + 2×8 inset = 148; anything between that
        // and a 4th row (194) snaps back to 148.
        let height = SuggestionGridView.snappedToWholeRows(
            height: 180, rowHeight: 40, rowSpacing: 6, verticalInset: 8)
        XCTAssertEqual(height, 148)
    }

    func testSnapNeverDropsBelowOneRow() {
        let height = SuggestionGridView.snappedToWholeRows(
            height: 30, rowHeight: 40, rowSpacing: 0, verticalInset: 8)
        XCTAssertEqual(height, 56)  // one full row + insets
    }

    // MARK: - Two-line rows (variable-height plan)

    func testStackedHeightWithMixedRowHeights() {
        let rows: [CGFloat] = [30, 52, 30]
        let height = SuggestionGridView.stackedHeight(
            rowHeights: rows[...], rowSpacing: 2, verticalInset: 8, bandInset: 31)
        // 30 + 52 + 30 rows, 2×2 spacing, 2×8 insets, 31 band.
        XCTAssertEqual(height, 163)
    }

    func testStackedHeightWithEmptyPlanCollapsesToTheBand() {
        let rows: [CGFloat] = []
        let height = SuggestionGridView.stackedHeight(
            rowHeights: rows[...], rowSpacing: 2, verticalInset: 8, bandInset: 31)
        XCTAssertEqual(height, 31)
    }

    func testSnapWithMixedRowHeightsStopsAtThePrefixThatFits() {
        // 100pt window, 16pt insets → 84 available; rows 30 + 52 = 82 fit, the
        // next 30 would overflow — snap to the two-row prefix.
        let rows: [CGFloat] = [30, 52, 30]
        let height = SuggestionGridView.snappedToWholeRows(
            height: 100, rowHeights: rows[...], rowSpacing: 0, verticalInset: 8)
        XCTAssertEqual(height, 82 + 16)
    }

    func testSnapWithMixedRowHeightsNeverDropsBelowTheFirstRow() {
        let rows: [CGFloat] = [52, 30]
        let height = SuggestionGridView.snappedToWholeRows(
            height: 30, rowHeights: rows[...], rowSpacing: 0, verticalInset: 8)
        XCTAssertEqual(height, 52 + 16)
    }

    func testLineCountWrapsWideTextAcrossMultipleLines() {
        let font = UIFont.systemFont(ofSize: 16)
        XCTAssertEqual(
            SuggestionGridView.lineCount(for: option("Games"), font: font, columnWidth: 200), 1)
        XCTAssertGreaterThanOrEqual(
            SuggestionGridView.lineCount(
                for: option("Build a habit tracking application with streaks and reminders"),
                font: font, columnWidth: 200),
            2)
    }

    func testIconColumnWidthIsSharedByTheRowPlanAndTheLoadingPlan() {
        // One measurement of the icon column feeds both the text box the row
        // wraps in and the room the loading bar holds open, so the bar a row
        // shows and the text that replaces it can't start at different x.
        let withIcon = SuggestionOption(text: "Email", icon: "envelope", isTappable: true)
        let plain = SuggestionOption(text: "Email", isTappable: true)
        let column = SuggestionGridView.iconColumnWidth(for: withIcon, showsIcon: true)

        XCTAssertGreaterThan(column, SuggestionCell.elementSpacing)
        XCTAssertEqual(SuggestionGridView.iconColumnWidth(for: plain, showsIcon: true), 0)
        // Icons switched off: no icon is drawn, so no column is held.
        XCTAssertEqual(SuggestionGridView.iconColumnWidth(for: withIcon, showsIcon: false), 0)
    }

    func testLoadingRowKeepsTheIconColumnOfTheOptionItReplaces() throws {
        // The frozen plan is captured from the options on screen, so a row that
        // flips into loading draws its bar past the column its own icon held.
        let grid = makeGrid()
        let icons = [SuggestionOption(text: "Email", icon: "envelope", isTappable: true)]
        grid.update(options: icons, isLoading: false)
        grid.collectionView.layoutIfNeeded()
        grid.update(options: icons, isLoading: true)
        grid.collectionView.layoutIfNeeded()

        let cell = grid.collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
        let skeleton = try XCTUnwrap(cell as? SuggestionCell)
        skeleton.layoutIfNeeded()
        XCTAssertTrue(skeleton.isSkeleton)
        XCTAssertEqual(
            skeleton.skeletonBar.frame.minX,
            SuggestionGridView.iconColumnWidth(for: icons[0], showsIcon: true),
            accuracy: 0.5)
    }

    func testLineCountReservesWidthForTrailingIcon() {
        // A string sized to fit exactly one line at this width must be planned
        // as two once the trailing marker narrows the label box — otherwise
        // the rendered label clips where the plan said one line.
        let font = UIFont.systemFont(ofSize: 16)
        let text = "incorporating voice challenges for quick fixes"
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
            + SuggestionCell.textHorizontalInset * 2 + 2
        XCTAssertEqual(
            SuggestionGridView.lineCount(for: option(text), font: font, columnWidth: width), 1)
        XCTAssertGreaterThanOrEqual(
            SuggestionGridView.lineCount(
                for: option(text), font: font, columnWidth: width, trailingIcon: "flame"),
            2)
    }

    func testPartialLastRowEmitsFramesOnlyForRealItems() {
        // 5 options across 2 columns = 3 planned rows but only 5 real items —
        // the custom group's frame table must cap at the item count, never
        // emit a phantom 6th frame for the empty last-row slot.
        var appearance = AIAutocompleteAppearance.default
        appearance.columns = 2
        let grid = SuggestionGridView(appearance: appearance)
        grid.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        grid.layoutIfNeeded()
        grid.update(options: (0..<5).map { option("Option \($0)") }, isLoading: false)
        grid.collectionView.layoutIfNeeded()
        let cells = (grid.collectionView.collectionViewLayout.layoutAttributesForElements(
            in: CGRect(x: 0, y: 0, width: 320, height: 10_000)) ?? [])
            .filter { $0.representedElementCategory == .cell }
        XCTAssertEqual(cells.count, 5)
        XCTAssertEqual(cells.map(\.indexPath.item).max(), 4)
    }

    func testShrinkingIntoTheSameRowPlanStillRebuildsTheFrameTable() {
        // 6 -> 5 options at 2 columns keeps the SAME row plan (3 single-line
        // rows), so the plan comparison alone would skip the rebuild and leave
        // a stale 6-frame table over 5 items — the item count must participate
        // in the rebuild guard.
        var appearance = AIAutocompleteAppearance.default
        appearance.columns = 2
        let grid = SuggestionGridView(appearance: appearance)
        grid.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        grid.layoutIfNeeded()
        grid.update(options: (0..<6).map { option("Option \($0)") }, isLoading: false)
        grid.collectionView.layoutIfNeeded()
        grid.update(options: (0..<5).map { option("Option \($0)") }, isLoading: false)
        grid.collectionView.layoutIfNeeded()
        let cells = (grid.collectionView.collectionViewLayout.layoutAttributesForElements(
            in: CGRect(x: 0, y: 0, width: 320, height: 10_000)) ?? [])
            .filter { $0.representedElementCategory == .cell }
        XCTAssertEqual(cells.count, 5)
    }

    func testTwoLineOptionGrowsThePlannedHeight() {
        // Same option list, one long entry: at a laid-out width the grid's
        // planned height must exceed the all-short plan by exactly one extra
        // line — the wrapped row is two lines tall, the rest stay single-line.
        let grid = SuggestionGridView(appearance: .default)
        grid.frame = CGRect(x: 0, y: 0, width: 240, height: 400)
        grid.layoutIfNeeded()
        grid.update(options: [option("Short"), option("Tiny")], isLoading: false)
        let singleLine = grid.preferredContentHeight
        grid.update(
            options: [
                option("Short"),
                option("A very long option that cannot possibly fit on one line at this width")
            ],
            isLoading: false)
        XCTAssertGreaterThan(grid.preferredContentHeight, singleLine)
    }

    // MARK: - Live-match prefix

    func testMatchQuerySetsThePrefixOnlyWhenATappableOptionStartsWithIt() {
        let grid = makeGrid()
        let options = [option("Email"), option("Slack"), option("Header", tappable: false)]

        grid.update(options: options, isLoading: false, matchQuery: " em")
        XCTAssertEqual(grid.liveMatchPrefix, "em")

        grid.update(options: options, isLoading: false, matchQuery: "ack") // substring, not prefix
        XCTAssertNil(grid.liveMatchPrefix)

        grid.update(options: options, isLoading: false, matchQuery: "Head") // non-tappable only
        XCTAssertNil(grid.liveMatchPrefix)

        grid.update(options: options, isLoading: false)
        XCTAssertNil(grid.liveMatchPrefix)
    }

    // MARK: - Content inset: the dropdown starts under the typed text

    /// Where the input's typed text starts inside the input surface, for the
    /// given appearance — the line the dropdown's content aligns itself to.
    private func inputTextLeadingEdge(_ appearance: AIAutocompleteAppearance) -> CGFloat {
        let applied = max(SuggestionGridView.minimumInputLeadingInset, appearance.inputInsets.left)
        return applied + PillTextView.textLeadingOffset
    }

    func testDefaultOptionLeadingInsetDerivesToTheStockValue() {
        // Unchanged default look: 10pt input inset + 9pt text offset = 19pt,
        // which the 8pt card and 6pt cell insets leave 5pt of.
        XCTAssertNil(AIAutocompleteAppearance.default.optionLeadingInset)
        XCTAssertEqual(SuggestionGridView.resolvedOptionLeadingInset(for: .default), 5)
    }

    func testOptionTextFollowsAPaddedInputField() {
        // A host padding the field to clear a leading icon of its own: the
        // option text moves with the typed text rather than staying put.
        var appearance = AIAutocompleteAppearance.default
        appearance.inputInsets = UIEdgeInsets(top: 10, left: 34, bottom: 10, right: 10)
        XCTAssertEqual(
            SuggestionGridView.optionTextLeadingInset(for: appearance),
            inputTextLeadingEdge(appearance),
            "the option text must start on the input's typed text")
    }

    func testPinnedOptionLeadingInsetIgnoresTheInput() {
        // An explicit value opts out of the alignment and is used verbatim.
        var appearance = AIAutocompleteAppearance.default
        appearance.optionLeadingInset = 0
        appearance.inputInsets = UIEdgeInsets(top: 10, left: 34, bottom: 10, right: 10)
        XCTAssertEqual(SuggestionGridView.resolvedOptionLeadingInset(for: appearance), 0)
        appearance.optionLeadingInset = -8
        XCTAssertEqual(
            SuggestionGridView.resolvedOptionLeadingInset(for: appearance), 0,
            "a negative pin clamps rather than pulling the text out of the card")
    }

    func testTightInputInsetFloorsInsteadOfDiverging() {
        // Below the floor the card's padding would have to go negative, so the
        // applied input margin floors there and the two surfaces stay on one
        // line (`AIAutocompleteView.styleInputContainer` applies the same max).
        var appearance = AIAutocompleteAppearance.default
        appearance.inputInsets = .zero
        XCTAssertEqual(SuggestionGridView.resolvedOptionLeadingInset(for: appearance), 0)
        XCTAssertEqual(
            SuggestionGridView.optionTextLeadingInset(for: appearance),
            inputTextLeadingEdge(appearance))
    }
}

private func XCTAssertEqual(
    _ lhs: [Double], _ rhs: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertEqual(lhs.count, rhs.count, file: file, line: line)
    for (left, right) in zip(lhs, rhs) {
        XCTAssertEqual(left, right, accuracy: accuracy, file: file, line: line)
    }
}
