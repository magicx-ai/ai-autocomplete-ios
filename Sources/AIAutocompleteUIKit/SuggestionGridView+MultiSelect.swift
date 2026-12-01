import AIAutocompleteCore
import UIKit

// The multi_select rules that are the grid's own: how many rows show before
// the list scrolls, and whether a row tap toggles or answers. Split out of
// `SuggestionGridView.swift` to keep that file under the length limit.
extension SuggestionGridView {

    /// The most rows a multi_select list shows before it scrolls, so the Done
    /// button under it stays in view.
    static let multiSelectMaxVisibleRows = 3

    /// The row cap in force: `configured` for an ordinary list, and never more
    /// than ``multiSelectMaxVisibleRows`` for a multi_select one (which is
    /// always capped, even when the host turned the cap off).
    static func rowCap(configured: Int?, isMultiSelect: Bool) -> Int? {
        let base = configured.flatMap { $0 > 0 ? $0 : nil }
        guard isMultiSelect else { return base }
        return min(base ?? multiSelectMaxVisibleRows, multiSelectMaxVisibleRows)
    }

    /// Routes a tap on a multi_select row. Near the checkbox the row only
    /// toggles and waits for Done. Anywhere else on it answers right away.
    /// VoiceOver and Switch Control activate a row with a synthetic touch at
    /// its centre, so they always toggle. So does a selection with no touch on
    /// record, or one whose cell is offscreen.
    func tapMultiSelectRow(_ option: SuggestionOption, at indexPath: IndexPath) {
        let cell = collectionView.cellForItem(at: indexPath) as? SuggestionCell
        let outsideCheckbox = cell?.takeTapOutsideCheckbox() ?? false
        let assistive = UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        if outsideCheckbox, !assistive, let onCommitOption {
            onCommitOption(option)
        } else {
            onSelectOption?(option)
        }
    }

    /// How far the widest option reaches from the grid's leading edge: the
    /// column's start, the row's leading margin, the checkbox and icon, the
    /// label's own width (capped at its wrap box), the count and tag beside
    /// it, and the trailing margin. The multi_select Done is sized to it, so a
    /// short list gets a compact button and a long or two-column one a wide
    /// one (web `fitMultiSelectDone`). `nil` before the grid has a width or
    /// while it shows no options.
    var widestOptionExtent: CGFloat? {
        let columnWidth = perColumnContentWidth()
        guard columnWidth > 0, !options.isEmpty, !showsSkeleton else { return nil }
        let font = appearance.scaledOptionFont(for: traitCollection)
        let columns = max(1, appearance.columns)
        let leading = Self.sectionHorizontalInset + Self.resolvedOptionLeadingInset(for: appearance)
        let reservesColumn = reservesImageColumn
        var extent: CGFloat = 0
        for (index, option) in options.enumerated() {
            let box = Self.textBoxWidth(
                for: option, font: font, columnWidth: columnWidth,
                checkbox: Self.checkboxState(for: option, picked: picked) != nil,
                showsIcon: drawsIcons, appearance: appearance,
                showsImages: drawsImages, showsCounts: showsOptionCounts,
                reservesImageColumn: reservesColumn,
                trailingIcon: index == options.count - 1 ? appearance.lastOptionTrailingIcon : nil)
            guard box > 0 else { return nil }
            let text = ceil((option.text as NSString).size(withAttributes: [.font: font]).width)
            // Everything in the row but the label's unused room.
            let used = columnWidth - (box - min(text, box))
            let column = CGFloat(index % columns)
            extent = max(extent, leading + column * (columnWidth + Self.columnSpacing) + used)
        }
        return extent > 0 ? extent : nil
    }
}
