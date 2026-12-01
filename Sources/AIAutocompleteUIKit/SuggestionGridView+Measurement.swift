import AIAutocompleteCore
import UIKit

// Pure row measurement shared by the grid's row-height plan and its loading
// plan: how many lines an option wraps to, and how much room the row's leading
// visual (picture or icon) takes. Split out of `SuggestionGridView.swift` to
// keep that file under the length limit; nothing here touches instance state.
extension SuggestionGridView {

    /// Rendered line count for `option` wrapping in a column of `columnWidth`.
    /// The box mirrors the cell's layout — the row's text margins less the icon
    /// and tag (and the spacing each adds), the multi_select checkbox when
    /// `checkbox` is set, and the trailing item count. Measured with the same
    /// word-wrap the label uses, so the planned row height matches what renders.
    ///
    /// `reservesImageColumn` is the grid-wide flag: when it is set, an option
    /// with no picture still loses the tile's width from its text box, because
    /// the cell reserves that column for it.
    ///
    /// `showsImages` / `showsCounts` mirror the render switches: an element the
    /// row is not drawing takes none of the text's width, so an option that
    /// wrapped because of a tile or a count is planned at its narrower height
    /// once that element is switched off.
    static func lineCount(
        for option: SuggestionOption, font: UIFont, columnWidth: CGFloat,
        checkbox: Bool = false, showsIcon: Bool = true, appearance: AIAutocompleteAppearance = .default,
        showsImages: Bool = true, showsCounts: Bool = true, reservesImageColumn: Bool = false,
        trailingIcon: String? = nil
    ) -> Int {
        let available = textBoxWidth(
            for: option, font: font, columnWidth: columnWidth, checkbox: checkbox, showsIcon: showsIcon,
            appearance: appearance, showsImages: showsImages, showsCounts: showsCounts,
            reservesImageColumn: reservesImageColumn, trailingIcon: trailingIcon)
        guard available > 0 else { return 1 }
        let bounding = (option.text as NSString).boundingRect(
            with: CGSize(width: available, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        return max(1, Int((bounding.height / font.lineHeight).rounded()))
    }

    /// The width `option`'s label wraps in: the column less the row's text
    /// margins and everything else the row draws beside the text (checkbox,
    /// icon or picture, count, tag, trailing marker). Shared by ``lineCount``
    /// and the multi_select Done's width, so both measure the same box.
    static func textBoxWidth(
        for option: SuggestionOption, font: UIFont, columnWidth: CGFloat,
        checkbox: Bool = false, showsIcon: Bool = true, appearance: AIAutocompleteAppearance = .default,
        showsImages: Bool = true, showsCounts: Bool = true, reservesImageColumn: Bool = false,
        trailingIcon: String? = nil
    ) -> CGFloat {
        var available = columnWidth - SuggestionCell.textHorizontalInset * 2
        if checkbox {
            available -= SuggestionCell.checkboxSize + SuggestionCell.checkboxSpacing
        }
        available -= Self.iconColumnWidth(
            for: option, showsIcon: showsIcon, showsImages: showsImages,
            reservesImageColumn: reservesImageColumn, appearance: appearance)
        if showsCounts, let count = option.itemCountLabel(unit: appearance.optionCountUnit) {
            let countFont = font.withSize(font.pointSize * SuggestionCell.countFontScale)
            available -= ceil((count as NSString).size(withAttributes: [.font: countFont]).width)
                + SuggestionCell.countLeadingSpacing
        }
        if let tag = option.tag, !tag.isEmpty {
            let tagFont = font.withSize(font.pointSize * SuggestionCell.tagFontScale)
            available -= ceil((tag as NSString).size(withAttributes: [.font: tagFont]).width)
                + SuggestionCell.elementSpacing
        }
        if let trailingIcon,
           let image = UIImage(systemName: trailingIcon, withConfiguration: UIImage.SymbolConfiguration(font: font)) {
            // Same font-pinned configuration the cell renders with, so the
            // subtracted width is exactly what the marker occupies.
            available -= image.size.width + SuggestionCell.elementSpacing
        }
        return available
    }

    /// Room `option`'s icon takes at the head of its row — the symbol's width
    /// plus the spacing before the text — or `0` when the row draws no icon.
    /// Shared by the row-height measurement and the loading plan, so the column
    /// the text is laid out against and the column the loading bar holds open
    /// can never drift apart.
    static func iconColumnWidth(
        for option: SuggestionOption, showsIcon: Bool, showsImages: Bool = true,
        reservesImageColumn: Bool = false, appearance: AIAutocompleteAppearance = .default
    ) -> CGFloat {
        // The thumbnail stands in for the icon, so only one of the two ever
        // takes width — mirroring what the cell draws. A row without a picture
        // in a pictured grid reserves the same column, icon or not
        // (`reservesImageColumn`), so it costs the same width.
        if (showsImages && option.hasImage) || reservesImageColumn {
            return max(0, appearance.optionImageSize) + appearance.optionImageSpacing
        }
        guard showsIcon, let icon = option.icon, let image = UIImage(systemName: icon) else { return 0 }
        return image.size.width + SuggestionCell.elementSpacing
    }

    /// Rows needed for `itemCount` items across `columns` columns.
    static func rowCount(for itemCount: Int, columns: Int) -> Int {
        itemCount == 0 ? 0 : Int(ceil(Double(itemCount) / Double(max(1, columns))))
    }

    // MARK: - Leading visuals

    /// Whether the rows draw their icon: the consumer's switch and the
    /// list-wide verdict.
    var drawsIcons: Bool { showsOptionIcons && showsLeadingVisuals }

    /// Whether the rows draw their picture: the consumer's switch and the
    /// list-wide verdict.
    var drawsImages: Bool { showsOptionImages && showsLeadingVisuals }

    /// Whether a list's rows may lead with their picture or icon at all.
    /// Leading visuals are all-or-nothing per list (JS `optionsShowLeadingVisuals`):
    /// if any tappable option would draw neither — no loadable picture (with
    /// pictures on) and no resolvable SF Symbol (with icons on) — no row draws
    /// one, so the dropdown never mixes rows with and without a visual before
    /// the text. Non-tappable rows don't count; they're informational and
    /// typically carry neither. An empty list passes.
    static func optionsShowLeadingVisuals(
        _ options: [SuggestionOption], showIcons: Bool = true, showImages: Bool = true
    ) -> Bool {
        guard showIcons || showImages else { return false }
        return options.allSatisfy { option in
            !option.isTappable
                || (showImages && option.hasImage)
                || (showIcons && option.icon.flatMap { UIImage(systemName: $0) } != nil)
        }
    }
}

// MARK: - multi_select checkbox

extension SuggestionGridView {
    /// The checkbox `option`'s row shows while a multi_select question is
    /// open with `picked`: `nil` (no box) for an ordinary list (`picked` is
    /// `nil`) and for a hint row that cannot be picked ("or type something
    /// else…" — not an answer to tick), else whether the box is ticked.
    static func checkboxState(for option: SuggestionOption, picked: [String]?) -> Bool? {
        guard let picked, option.isTappable else { return nil }
        return picked.contains(option.text)
    }

    /// Clamps a vertical scroll offset into the range a viewport of
    /// `viewportHeight` allows over `contentHeight` of content with the given
    /// insets: never above the top edge, never past the last full page (and never
    /// below the top when the content is shorter than the viewport). Pure for
    /// unit-testing.
    static func clampedOffsetY(
        offsetY: CGFloat,
        contentHeight: CGFloat,
        viewportHeight: CGFloat,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> CGFloat {
        let top = -topInset
        let bottom = max(top, contentHeight + bottomInset - viewportHeight)
        return min(max(offsetY, top), bottom)
    }
}
