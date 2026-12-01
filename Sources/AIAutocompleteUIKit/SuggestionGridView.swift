import AIAutocompleteCore
import UIKit

// The option grid: a UICollectionView with a compositional layout of
// `appearance.columns` columns. Renders the dropdown's filtered options, or a
// row of shimmering skeleton cells while a fetch is in flight with no cached
// options. Selection is reported via `onSelectOption`; the parent
// (AIAutocompleteDropdownView) wires that to the controller.
//
// Backed by a diffable data source so an updated option list reconfigures only
// the cells that actually changed (and animates inserts/removals), instead of
// rebuilding every visible cell on each keystroke via `reloadData()`.

/// Grid of `SuggestionCell`s laid out in `appearance.columns` columns.
final class SuggestionGridView: UIView {
    /// Number of skeleton cells shown during a cold load (before any options
    /// have been rendered, so there's no plan to mirror).
    private static let skeletonCount = 4

    /// Floor for a word-proportional skeleton bar, so a one- or two-character
    /// option still reads as a bar rather than a dot.
    private static let skeletonBarMinWidth: CGFloat = 24

    /// How long the skeleton takes to appear and to go away. Matches the JS
    /// SDK's `SKELETON_FADE_MS` and the 100ms `magicx-aia-skeleton-in` /
    /// `magicx-aia-skeleton-out` keyframes, which the stylesheets keep in step
    /// with it. Short enough to stay out of the way of a fast response and long
    /// enough that the swap reads as a dissolve rather than a jump cut.
    static let skeletonFadeDuration: TimeInterval = 0.1

    /// One rendered row. An option's diffable identity is the full
    /// `SuggestionOption` (already `Hashable`) plus an occurrence index, so two
    /// options that hash equal can't collapse into one identifier — which would
    /// trip the diffable data source's uniqueness requirement. Because identity
    /// carries the option's content, an unchanged option keeps its cell with no
    /// reconfigure, and a changed one is a delete+insert that re-renders.
    enum Item: Hashable {
        case option(SuggestionOption, occurrence: Int)
        case skeleton(Int)
    }

    var appearance: AIAutocompleteAppearance {
        didSet {
            // Re-plan row heights first — the scaled option font moves both the
            // single- and two-line row heights — then rebuild the compositional
            // layout if the plan (or column count / item count / leading inset)
            // moved. Both calls gate on their real inputs (`RowPlanInputs`, the
            // layout guard), so a color-only appearance change stays a repaint:
            // no text re-measurement, no fresh layout.
            refreshRowPlan()
            rebuildLayoutIfNeeded()
            // A font / column / max-height change makes a fresh height legitimate, so
            // release any oscillation lock before re-clamping.
            resetHeightStabilization()
            // Always recompute: a `dropdownMaxHeight` change (with the same
            // columns/font) must still re-clamp the grid.
            updateHeight()
            // The font / column count may have moved the stored bar widths.
            refreshSkeletonPlan()
            reconfigureAllItems()
        }
    }

    /// Whether the dropdown sits below or above the input. This flips the axis
    /// the keyboard-aware clamp measures along: `.below` bounds the height by the
    /// space *down* to the keyboard / safe-area bottom; `.above` bounds it by the
    /// space *up* to the top safe-area inset (the keyboard is irrelevant — the
    /// input sits between the dropdown and the keyboard). Set by the host
    /// `AIAutocompleteDropdownView` from the controller's configuration.
    var placement: AIAutocompleteController.OptionsPosition = .below {
        didSet {
            guard placement != oldValue else { return }
            // The reserved band lives on the grid's far edge, which just flipped.
            applyReservedBand()
            resetHeightStabilization()
            updateHeight()
        }
    }

    /// Whether option rows draw their picture (`Configuration.showOptionImages`).
    /// Switching it off hands the row's lead visual back to the option's icon
    /// and lets the rows pack back to text height, so it re-plans as well as
    /// repaints.
    var showsOptionImages = true {
        didSet {
            guard showsOptionImages != oldValue else { return }
            refreshOptionRowRendering()
        }
    }

    /// Whether option rows show their item count (`Configuration.showOptionCounts`).
    /// The count takes width from the option text, so hiding it can change how
    /// many lines a row wraps to — hence a re-plan, not just a repaint.
    var showsOptionCounts = true {
        didSet {
            guard showsOptionCounts != oldValue else { return }
            refreshOptionRowRendering()
        }
    }

    /// Re-measures and redraws the option rows after a render switch moved.
    /// Mirrors the layout-affecting half of the `appearance` setter: the plan
    /// gates on `RowPlanInputs` (which both switches are part of), so this is
    /// a no-op for anything the rows don't actually draw.
    private func refreshOptionRowRendering() {
        showsLeadingVisuals = Self.optionsShowLeadingVisuals(
            options, showIcons: showsOptionIcons, showImages: showsOptionImages)
        refreshRowPlan()
        rebuildLayoutIfNeeded()
        resetHeightStabilization()
        updateHeight()
        reconfigureAllItems()
    }

    /// Whether an option row draws its ``SuggestionOption/icon``. Mirrors the
    /// React SDK's `showOptionIcons`; `false` renders every row as text only,
    /// and the row-height plan measures the text against the full column width
    /// (no icon to make room for). Set once by the host
    /// `AIAutocompleteDropdownView` from the controller's configuration, before
    /// any options arrive — the configuration is immutable, so it never
    /// re-syncs.
    var showsOptionIcons = true

    /// Height of the dropdown's brand footer, which sits *over* the grid's far
    /// edge — the edge away from the input — rather than beside it. The grid
    /// reserves it as scroll-content inset on that edge, so the option list runs
    /// under the footer and dissolves into its gradient while mid-scroll, and the
    /// last option can still be scrolled fully clear of it. Mirrors the web SDK's
    /// footer band (`--aia-grid-scroll-bottom` reserved as padding,
    /// `--aia-grid-overlap-bottom` pulling the footer over it). Set once by the
    /// host dropdown view; `0` for a grid used without a footer.
    var reservedBandInset: CGFloat = 0 {
        didSet {
            guard reservedBandInset != oldValue else { return }
            applyReservedBand()
            // The band is part of the content the clamp measures — a legitimate
            // re-clamp, so release any oscillation lock first.
            resetHeightStabilization()
            updateHeight()
        }
    }

    /// Height of what the dropdown stacks past the grid's free edge (the
    /// product strip), taken off the space the grid may grow into so the whole
    /// card stays clear of the keyboard.
    var trailingChromeHeight: CGFloat = 0 {
        didSet {
            guard trailingChromeHeight != oldValue else { return }
            resetHeightStabilization()
            updateHeight()
        }
    }

    /// Reports a changed `usableHeight()`: the card's room before the product strip's share.
    var onUsableHeightChange: (@MainActor (CGFloat?) -> Void)?
    private var lastUsableHeight: CGFloat?

    /// Invoked when a tappable option is selected (tap or `selectHighlighted`).
    /// `@MainActor`: a closure type does not inherit the view's actor isolation,
    /// so annotate it explicitly — both call sites fire on the main actor.
    var onSelectOption: (@MainActor (SuggestionOption) -> Void)?

    /// Invoked when a multi_select row is tapped outside its checkbox: answer
    /// with that option (and anything already ticked) without waiting for
    /// Done. Unset, such a tap falls back to `onSelectOption` (a toggle).
    var onCommitOption: (@MainActor (SuggestionOption) -> Void)?

    let collectionView: UICollectionView
    private(set) var options: [SuggestionOption] = []
    private var isLoading = false
    /// The list-wide leading-visual verdict (`optionsShowLeadingVisuals`),
    /// folded into `drawsIcons` / `drawsImages`; recomputed on every update.
    var showsLeadingVisuals = true

    /// Identity of the suggestion whose options are currently rendered — the
    /// `"<type> <text>"` key the host passes to
    /// `update(options:isLoading:groupKey:)`. When it changes, the grid is now
    /// showing a *different* parameter's options (a selection advanced the pill,
    /// or re-edit moved to another param) and the scroll position starts fresh at
    /// the top; re-rendering the same group — the user typed and the list
    /// filtered down — keeps the position. `nil` until the first render.
    private var renderedGroupKey: String?

    /// One frozen loading bar: where it starts and how wide it is.
    struct SkeletonBar {
        /// Room held for the option's icon column, so the bar starts where the
        /// text it stands in for will. `0` for an option with no icon.
        var leadingInset: CGFloat
        /// The bar's width, out to the trailing edge of the word it replaces.
        var width: CGFloat
    }

    /// Frozen loading plan: one entry per bar, holding its leading inset and its
    /// width. Captured from the options last rendered (`refreshSkeletonPlan`), so
    /// the loading state shows the same number of bars at the same lengths the
    /// options had — and each bar's geometry is decided up front here, not
    /// measured per-cell as it appears (which read transient bounds and made bars
    /// grow into place). Empty until options have been shown at least once; a cold
    /// load then falls back to `skeletonCount` full-width bars.
    private var skeletonBars: [SkeletonBar] = []

    /// Drives the grid's height. A `UICollectionView` (a scroll view) has no
    /// intrinsic height, so we set it explicitly to the clamped height computed in
    /// `updateHeight()` — deterministic, no layout-pass dependency. The grid sizes
    /// to this; the input above is never stretched.
    private var heightConstraint: NSLayoutConstraint?

    /// The last two heights written to `heightConstraint`, newest last — backs the
    /// oscillation breaker's 2-cycle detection in `updateHeight`.
    private var heightHistory: [CGFloat] = []

    /// Locked height once `updateHeight` detects a 2-cycle — a self-sizing host (or
    /// the `.above` clamp near the screen edge) can turn the clamp into positive
    /// feedback that hangs the app. Released by `resetHeightStabilization` on a real
    /// input change.
    private var oscillationLockHeight: CGFloat?

    /// A clamp-driven shrink waiting to be confirmed — see the hysteresis gate in
    /// `updateHeight`. `height` is the candidate target; `since` is when it was
    /// first proposed (`CACurrentMediaTime`).
    private var pendingClampShrink: (height: CGFloat, since: CFTimeInterval)?

    /// How long a clamp-driven shrink must persist before it's applied. The SwiftUI
    /// `.above` host positions the dropdown with a measured lift that lags its
    /// height by one layout pass, so a single-frame mis-position reads as a
    /// transiently tighter bound — 50ms (a few frames at 60–120Hz) outlives any
    /// such flicker while staying imperceptible against keyboard/animation moves.
    static let clampShrinkConfirmation: CFTimeInterval = 0.05

    /// The in-flight post-lock release `Task`, held so it can be cancelled when the
    /// view leaves its window (or a re-arm supersedes it) rather than leaking into the
    /// concurrency runtime until its sleep fires. Re-armed on every lock formation —
    /// see the breaker in `updateHeight`.
    private var mountReleaseTask: Task<Void, Never>?

    /// The grid's current clamped height — the value the dropdown view reports as
    /// its `intrinsicContentSize` so SwiftUI can size it.
    var preferredContentHeight: CGFloat { heightConstraint?.constant ?? 0 }

    /// Called whenever `preferredContentHeight` changes, so the host dropdown view
    /// can `invalidateIntrinsicContentSize()` and let SwiftUI re-measure it.
    /// `@MainActor` to match `onSelectOption` and keep the callback main-actor-
    /// isolated under strict concurrency — both set and called from this view.
    var onPreferredHeightChange: (@MainActor () -> Void)?

    /// Called when `widestOptionExtent` may have moved: the options changed or
    /// the grid was laid out at a new width. The dropdown re-fits its
    /// multi-select Done button from it, since neither change is guaranteed to
    /// run the dropdown's own `layoutSubviews`.
    var onOptionExtentChange: (@MainActor () -> Void)?

    /// Token for the keyboard-frame observer, removed on window detach.
    private var keyboardObserver: NSObjectProtocol?

    /// Last keyboard end-frame seen app-wide (screen coords). Static so a grid that
    /// enters the hierarchy while the keyboard is *already* up — and thus receives
    /// no `keyboardWillChangeFrame` of its own — can still bound itself from the
    /// frame a previous keyboard event recorded.
    @MainActor private static var lastKnownKeyboardScreenFrame: CGRect?

    /// False until the first content snapshot is applied, so the initial fill
    /// doesn't animate in.
    private(set) var hasRenderedContent = false
    /// Lowercased typed text the live-match cue compares option prefixes
    /// against; `nil` when nothing is typed or no tappable option starts with
    /// it (then every row rests). Set per `update`.
    private(set) var liveMatchPrefix: String?

    /// The keyboard-navigation highlight, or `nil` when nothing is highlighted.
    private(set) var highlightedIndex: Int?

    /// Per-row heights for the currently rendered items (options or skeleton
    /// bars), decided up front by `refreshRowPlan` — never by self-sizing cells,
    /// which deadlock at zero height (see lessons.md). An option whose text
    /// overflows its column gets a two-line row; the layout and the height
    /// clamp both consume this same plan, so they always agree.
    private var rowHeightsPlan: [CGFloat] = []

    /// Everything the row plan is computed from. `refreshRowPlan` re-measures
    /// only when this signature moves, so an appearance write that changes
    /// nothing layout-affecting (a color edit — including a live style editor
    /// or an animated theme streaming writes per gesture tick) never re-runs
    /// the per-option `boundingRect` text measurement on the main thread.
    private struct RowPlanInputs: Equatable {
        var font: UIFont
        var trailingIcon: String?  // the last row's marker narrows its text box
        var columns: Int
        var columnWidth: CGFloat
        var verticalPadding: CGFloat
        /// Part of the plan because a picture row's height follows the tile.
        var imageSize: CGFloat
        /// Also part of the plan: `lineCount` subtracts the tile *and* the gap
        /// after it from the text's width, so retuning the gap alone can move
        /// how many lines an option wraps to.
        var imageSpacing: CGFloat
        /// Both render switches are plan inputs: turning pictures off drops the
        /// tile's height floor *and* gives its width back to the text, and
        /// turning counts off gives the count's width back the same way.
        var showsImages: Bool
        var showsCounts: Bool
        /// Likewise: the count's unit word is measured out of the text's width,
        /// so renaming the unit — `"items"` → `"sneakers"`, or away entirely —
        /// re-measures even though no number moved.
        var countUnit: SuggestionOption.ItemCountUnit
        var showsSkeleton: Bool
        var skeletonCount: Int
        var options: [SuggestionOption]
        var showsCheckboxes: Bool
    }

    /// The open multi_select question's picks, or `nil` for an ordinary list.
    /// Non-nil gives every row a checkbox (ticked for the texts listed).
    private(set) var picked: [String]?

    /// The inputs the current `rowHeightsPlan` was computed from; `nil` until
    /// the first plan.
    private var lastPlanInputs: RowPlanInputs?

    /// Single-line row height for the current scaled font, cached because
    /// `updateHeight` runs per frame from the dropdown's position-tracking
    /// display link and font resolution allocates. Kept current by
    /// `refreshRowPlan`.
    private var singleLineRowHeight: CGFloat

    /// The collection-view width the row plan was last measured against, so
    /// `layoutSubviews` can re-plan when the laid-out width changes (line
    /// wrapping is width-dependent).
    private var lastPlannedWidth: CGFloat = 0

    /// The row plan / column count the current compositional layout was built
    /// with, so `rebuildLayoutIfNeeded` rebuilds only on a real change — the
    /// plan moves with content, the Dynamic Type content size category, and the
    /// laid-out width, not just the appearance font.
    private var layoutRowHeights: [CGFloat] = []
    private(set) var layoutColumns: Int
    /// The item count the current layout's frame table was capped to (see
    /// `makeLayout` — one frame per real item, never per row slot).
    private var layoutItemCount: Int = 0
    /// The extra leading inset the current layout was built with (see
    /// `appearance.optionLeadingInset`), so a change to it rebuilds the layout.
    private var layoutLeadingInset: CGFloat

    lazy var dataSource = makeDataSource()

    init(appearance: AIAutocompleteAppearance) {
        self.appearance = appearance
        // Built against the unscaled font — `traitCollection` isn't available
        // before `super.init`. The trait-change registration below re-resolves
        // against the real content size category as soon as the view lands in a
        // hierarchy whose traits differ.
        let rowHeight = Self.rowHeight(
            for: appearance.resolvedOptionFont, verticalPadding: appearance.optionVerticalPadding)
        let columns = max(1, appearance.columns)
        let leadingInset = Self.resolvedOptionLeadingInset(for: appearance)
        singleLineRowHeight = rowHeight
        layoutColumns = columns
        layoutLeadingInset = leadingInset
        let layout = Self.makeLayout(columns: columns, rowHeights: [], itemCount: 0, leadingInset: leadingInset)
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)

        // Dynamic Type: a content-size-category change rescales the option font,
        // which moves the fixed row height and every cell's label (tdb.md §11.3).
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: SuggestionGridView, _) in
            view.refreshRowPlan()
            view.rebuildLayoutIfNeeded()
            // A Dynamic Type change moves the row height (a legitimate re-clamp), so
            // release any oscillation lock first.
            view.resetHeightStabilization()
            view.updateHeight()
            view.refreshSkeletonPlan()
            view.reconfigureAllItems()
        }

        collectionView.backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.register(SuggestionCell.self, forCellWithReuseIdentifier: SuggestionCell.reuseIdentifier)
        collectionView.delegate = self
        collectionView.allowsSelection = true
        collectionView.keyboardDismissMode = .none
        collectionView.isScrollEnabled = false
        addSubview(collectionView)
        let height = collectionView.heightAnchor.constraint(equalToConstant: 0)
        // Lowest in the chain (below the chrome at `.required - 1`): the grid is the
        // shock absorber, yielding first to a transient host frame instead of breaking.
        height.priority = .required - 2
        heightConstraint = height
        NSLayoutConstraint.activate([
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            height
        ])

        // Force lazy init so the diffable data source becomes the collection
        // view's data source before its first layout pass.
        applySnapshot(animated: false)
        updateHeight()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("SuggestionGridView is created programmatically and does not support NSCoding")
    }

    // MARK: - Height

    // Vertical padding around each row's text is the consumer-tunable
    // `appearance.optionVerticalPadding` (per side); the cell applies the same
    // token as its layout margins, so the grid's row heights and the cell's
    // margins can't drift.
    /// Spacing between rows beyond their own padding — zero, because the rows'
    /// 6.5pt halves alone produce the 13pt text-to-text gap.
    private static let rowSpacing: CGFloat = 0
    /// Horizontal spacing between columns when `columns > 1`, so side-by-side
    /// highlight fills don't touch.
    static let columnSpacing: CGFloat = 8
    /// Section inset along the grid's vertical edges — the card's vertical
    /// padding around the option stack (the Mobile frame's edge padding).
    private static let sectionVerticalInset: CGFloat = 8
    /// Section inset along the horizontal edges — the Mobile frame's 8pt card
    /// padding; with the cells' 6pt margins the option text sits 14pt from the
    /// dropdown edge, aligned with the pill bar's chip text.
    static let sectionHorizontalInset: CGFloat = 8
    /// Gap kept between the grid's bottom and the keyboard top when bounding.
    private static let keyboardMargin: CGFloat = 8

    /// Leading offset of an option row's *text* from the dropdown's leading edge:
    /// the section inset, the resolved `optionLeadingInset`, and the cell's own
    /// text margin. The dropdown pill bar aligns its chips to this so the two
    /// columns line up (see `DropdownPillBarView`).
    static func optionTextLeadingInset(for appearance: AIAutocompleteAppearance) -> CGFloat {
        sectionHorizontalInset + resolvedOptionLeadingInset(for: appearance)
            + SuggestionCell.textHorizontalInset
    }

    /// The tightest `inputInsets.left` the dropdown's content can still follow:
    /// the card and cell insets an option's text already carries, less the
    /// input's own text offset. Below it the card's padding would have to go
    /// negative, so `AIAutocompleteView` floors the applied margin here instead
    /// and the two surfaces stay on one line.
    static var minimumInputLeadingInset: CGFloat {
        sectionHorizontalInset + SuggestionCell.textHorizontalInset - PillTextView.textLeadingOffset
    }

    /// The option list's extra leading inset, resolved against the input.
    ///
    /// An explicit `appearance.optionLeadingInset` pins it (clamped at `0`, and
    /// the option text then sits wherever that puts it). `nil` — the default —
    /// derives the inset that lands the option text on the input's typed text:
    /// where that text starts inside the input surface, less the card and cell
    /// insets the option already carries. A host that pads the field to clear a
    /// leading icon therefore moves the dropdown's content with it.
    static func resolvedOptionLeadingInset(for appearance: AIAutocompleteAppearance) -> CGFloat {
        if let pinned = appearance.optionLeadingInset { return max(0, pinned) }
        let inputTextEdge = max(minimumInputLeadingInset, appearance.inputInsets.left)
            + PillTextView.textLeadingOffset
        return max(0, inputTextEdge - sectionHorizontalInset - SuggestionCell.textHorizontalInset)
    }

    /// An option row's height: `lines` lines of the font plus the row's
    /// vertical padding (per side, so it contributes twice).
    static func rowHeight(for font: UIFont, lines: Int = 1, verticalPadding: CGFloat) -> CGFloat {
        ceil(font.lineHeight) * CGFloat(max(1, lines)) + verticalPadding * 2
    }

    // MARK: - Row plan

    /// Recomputes `rowHeightsPlan` — one height per rendered row, decided up
    /// front so the layout and the height clamp stay deterministic (the grid
    /// never self-sizes; see lessons.md). An option's text wraps to however
    /// many lines it needs — never shrinks or truncates — and its row is made
    /// exactly that many lines tall. A row spanning several columns takes the
    /// tallest of its options. Skeleton rows are always single-line (they
    /// render bars, not text). Before the grid has a laid-out width every row
    /// is single-line; the width-change re-plan in `layoutSubviews` corrects
    /// the plan once a real width arrives.
    private func refreshRowPlan() {
        let font = appearance.scaledOptionFont(for: traitCollection)
        let verticalPadding = appearance.optionVerticalPadding
        singleLineRowHeight = Self.rowHeight(for: font, verticalPadding: verticalPadding)
        let columns = max(1, appearance.columns)
        // Skip the re-measure when nothing the plan depends on moved — array
        // equality over a handful of options is microseconds; per-option
        // `boundingRect` is not. This is what keeps color-only appearance
        // writes repaint-cheap.
        let inputs = RowPlanInputs(
            font: font,
            trailingIcon: appearance.lastOptionTrailingIcon,
            columns: columns,
            columnWidth: perColumnContentWidth(),
            verticalPadding: verticalPadding,
            imageSize: appearance.optionImageSize,
            imageSpacing: appearance.optionImageSpacing,
            showsImages: drawsImages,
            showsCounts: showsOptionCounts,
            countUnit: appearance.optionCountUnit,
            showsSkeleton: showsSkeleton,
            skeletonCount: showsSkeleton ? skeletonItemCount : 0,
            options: showsSkeleton ? [] : options,
            showsCheckboxes: picked != nil)
        guard inputs != lastPlanInputs else { return }
        lastPlanInputs = inputs
        if showsSkeleton {
            rowHeightsPlan = Array(
                repeating: singleLineRowHeight,
                count: Self.rowCount(for: skeletonItemCount, columns: columns))
            return
        }
        guard !options.isEmpty else {
            rowHeightsPlan = []
            return
        }
        let columnWidth = perColumnContentWidth()
        // A row in a pictured grid is as tall as the tile plus the row's own
        // padding — the tile is taller than a line of text (React moves
        // `--aia-option-row-height` to the tile's size for the same reason).
        let pictureRowHeight = max(0, appearance.optionImageSize) + verticalPadding * 2
        // Grid-scoped, not row-scoped: once any option carries a picture every
        // row keeps the tile's column and the tile's height, so the rows line
        // up instead of the unpictured ones starting a tile further left and
        // sitting short. React scopes the same rules to the group
        // (`[data-aia-group]:has(.magicx-aia-option-image)`).
        let reservesColumn = reservesImageColumn
        var plan: [CGFloat] = []
        plan.reserveCapacity(Self.rowCount(for: options.count, columns: columns))
        var index = 0
        while index < options.count {
            let rowEnd = min(index + columns, options.count)
            var lines = 1
            for optionIndex in index..<rowEnd where columnWidth > 0 {
                lines = max(
                    lines,
                    Self.lineCount(
                        for: options[optionIndex], font: font, columnWidth: columnWidth,
                        checkbox: Self.checkboxState(for: options[optionIndex], picked: picked) != nil,
                        showsIcon: drawsIcons, appearance: appearance,
                        showsImages: drawsImages, showsCounts: showsOptionCounts,
                        reservesImageColumn: reservesColumn,
                        // The last option can carry the appearance's trailing
                        // marker, which narrows its label box.
                        trailingIcon: optionIndex == options.count - 1
                            ? appearance.lastOptionTrailingIcon : nil))
            }
            let textHeight = lines == 1
                ? singleLineRowHeight
                : Self.rowHeight(for: font, lines: lines, verticalPadding: verticalPadding)
            plan.append(reservesColumn ? max(textHeight, pictureRowHeight) : textHeight)
            index = rowEnd
        }
        rowHeightsPlan = plan
    }

    /// Whether the rendered rows keep a picture-sized leading column. True as
    /// soon as *any* option in the grid carries a thumbnail: the rows without
    /// one then centre their icon in a tile-wide box (or leave that box empty),
    /// so every option's text starts at the same x. A grid with no pictures at
    /// all is unchanged — its icons hug their glyphs. Mirrors React's
    /// group-scoped `[data-aia-group]:has(.magicx-aia-option-image)` rules.
    /// Off with `showsOptionImages`: no row draws a picture then, so there is
    /// no column to line up with.
    var reservesImageColumn: Bool {
        drawsImages && options.contains { $0.hasImage }
    }

    /// Clears the oscillation breaker's state so the next `updateHeight` re-clamps
    /// freely. Called on every legitimate input change (options, placement,
    /// appearance, Dynamic Type, keyboard, window) so the lock can only ever suppress
    /// a tight, self-driven feedback loop, never a real re-clamp.
    private func resetHeightStabilization() {
        heightHistory.removeAll(keepingCapacity: true)
        oscillationLockHeight = nil
        pendingClampShrink = nil
    }

    /// Recomputes the grid's height from the row count, clamped to the space above
    /// the keyboard and any `dropdownMaxHeight`, and toggles scrolling when the
    /// content overflows the clamp.
    ///
    /// Also called from `layoutSubviews` because the keyboard bound is measured
    /// from the grid's window position, which shifts when the input grows (a newly
    /// added pill or a long string wraps to a second line) with no option change to
    /// trigger a recompute. Note that input growth *moves* the grid (origin change)
    /// without resizing it, so UIKit doesn't call `layoutSubviews` on its own — the
    /// pass is requested explicitly via `setNeedsLayout()` after a content update
    /// and via `recomputeHeightForCurrentPosition()` from the enclosing view. By the
    /// time it runs, the grid is positioned, so the read is current. The set is
    /// guarded on an actual change so the recompute settles instead of re-triggering
    /// layout. The grid's input-anchored edge (top when `.below`, bottom when
    /// `.above`) is fixed by the host (input and dropdown are separate views), so
    /// its position is independent of its own height — changing the height moves
    /// only the free edge and can't feed back here.
    private func updateHeight() {
        let availableHeight = gridAvailableHeight()
        // `rowHeightsPlan` holds one height per rendered row, kept current by
        // every content / appearance / Dynamic Type / width path before this
        // runs. It's consumed as slices (never copied) because this method runs
        // per frame from the dropdown's position-tracking display link while
        // visible, and an array copy would allocate.
        let rows = rowHeightsPlan.count
        // The footer's band is part of the grid's box: it's reserved as scroll
        // content on the far edge and the footer is drawn over it, so it belongs
        // in the height the card sizes to — including when there are no options
        // at all (a pill-only dropdown still shows the brand row).
        let contentHeight = Self.stackedHeight(
            rowHeights: rowHeightsPlan[...],
            rowSpacing: Self.rowSpacing,
            verticalInset: Self.sectionVerticalInset,
            bandInset: reservedBandInset)
        // One usable row means one row the footer isn't sitting on, so the floor
        // carries the band too. The first row stands in for "a row" — it's the
        // one at the rest position the floor exists to keep visible.
        let minRowHeight = (rowHeightsPlan.first ?? singleLineRowHeight)
            + Self.sectionVerticalInset * 2 + reservedBandInset
        // Cap the box at `maxVisibleOptionRows` whole rows, so a long option list
        // scrolls instead of growing the card to fill the space above the
        // keyboard. Derived from the plan's actual row heights rather than a
        // fixed point value, so the cap follows the option font, Dynamic Type,
        // and two-line rows alike.
        var maxHeight = appearance.dropdownMaxHeight
        if let maxRows = Self.rowCap(configured: appearance.maxVisibleOptionRows, isMultiSelect: picked != nil),
           rows > maxRows {
            let rowCap = Self.stackedHeight(
                rowHeights: rowHeightsPlan.prefix(maxRows),
                rowSpacing: Self.rowSpacing,
                verticalInset: Self.sectionVerticalInset,
                bandInset: reservedBandInset)
            maxHeight = min(maxHeight ?? rowCap, rowCap)
        }
        let resolved = Self.resolvedHeight(
            contentHeight: contentHeight,
            availableHeight: availableHeight,
            maxHeight: maxHeight,
            minRowHeight: minRowHeight)
        var height = resolved.height
        if resolved.scrolls {
            // A clamped height rarely lands on a row boundary, which would leave a
            // partially-visible row clipped mid-glyph at the dropdown's edge —
            // reading as content escaping the card. Snap down to whole rows
            // (measured from the top of the list, the scrolled-to-top rest
            // position) so the resting edge shows only complete rows; mid-drag
            // partial rows remain normal scrolling — and, with the footer
            // overlapping the band, dissolve into it. The band is excluded
            // from the snap and added back, so what's snapped is the row area the
            // footer is *not* covering.
            height = Self.snappedToWholeRows(
                height: height - reservedBandInset,
                rowHeights: rowHeightsPlan[...],
                rowSpacing: Self.rowSpacing,
                verticalInset: Self.sectionVerticalInset) + reservedBandInset
        }
        // Clamp-shrink hysteresis. A shrink caused by a tighter *position-derived*
        // bound must persist for `clampShrinkConfirmation` before it's applied:
        // the SwiftUI `.above` host positions the dropdown with a measured lift
        // that lags its height by one layout pass, so for a frame after any
        // height change the grid sits mis-placed and `usableHeight()`
        // reads transiently short. Writing that phantom value is what fed the
        // oscillation breaker a 2-cycle (grow → phantom shrink → grow …) and
        // froze a locked-short dropdown. The gate is scoped to exactly the
        // suspect measurements: `.above` (the only placement whose bound is
        // measured from the grid's own free edge, so the only one the lift lag
        // can distort — `.below` reads down from the input-anchored top edge),
        // and only while the available bound — not `dropdownMaxHeight` /
        // `maxVisibleOptionRows` — is the binding constraint. Content- and
        // appearance-driven shrinks (filtering, a live maxHeight/font edit)
        // carry no position feedback and apply immediately in both placements.
        // Deliberately classified by the *measurement*, not the applied value: a
        // dip deep enough that `resolvedHeight`'s one-row floor catches it still
        // originated from the lagged position read, so it must defer too —
        // exempting "floor-driven" shrinks would let a deep phantom dip write
        // through and hand the oscillation breaker its 2-cycle back.
        let boundIsPositionDerived = placement == .above
            && (availableHeight ?? .greatestFiniteMagnitude)
                < min(maxHeight ?? .greatestFiniteMagnitude, contentHeight)
        if boundIsPositionDerived {
            let gate = Self.clampShrinkGate(
                candidate: height,
                current: heightConstraint?.constant ?? 0,
                contentHeight: contentHeight,
                pending: pendingClampShrink,
                now: CACurrentMediaTime())
            pendingClampShrink = gate.pending
            guard gate.apply else { return }
        } else {
            pendingClampShrink = nil
        }
        // Oscillation breaker. The `.above` clamp can oscillate at the screen-edge
        // boundary (shrinking stops the clip → grow → clips again → shrink → …),
        // pegging the main thread until the watchdog kills the app (`0x8BADF00D`) —
        // including in plain native UIKit at a *static* position, and again after a
        // state change (an option selection / tab switch resets the lock, so the
        // loop must be re-caught). Lock onto the smaller (overflow-safe) value on the
        // *first* detected 2-cycle (a candidate equal to the value written two writes
        // ago, differing from the last) until a real input change releases it.
        // Eager is deliberate: a messy loop may never string together a "persistent"
        // run of clean cycles (a counter with decay lets it escape and freeze), but
        // it always trips a single 2-cycle, and a hang must be caught.
        if let lock = oscillationLockHeight {
            height = lock
        } else if heightHistory.count == 2,
                  abs(height - heightHistory[0]) <= 0.5,
                  abs(height - heightHistory[1]) > 0.5 {
            let lock = min(height, heightHistory[1])
            oscillationLockHeight = lock
            height = lock
            // A lock is usually a transient layout flicker, not a real runaway.
            // Schedule a release once the layout settles — re-armed (debounced) on
            // every formation, so a transient lock is always rescued: if it was a
            // flicker, the dropdown frees to its correct height; if a true loop is
            // still live, `updateHeight` re-locks within ~3 height writes, so each
            // release/relock episode costs a couple of frames per 60ms — a bounded
            // duty cycle, never the pegged main thread the breaker exists to stop.
            mountReleaseTask?.cancel()
            mountReleaseTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                self?.resetHeightStabilization()
                self?.updateHeight()
            }
        }
        // Guard the writes so a `layoutSubviews`-driven recompute that lands on the
        // same value doesn't re-trigger layout indefinitely.
        if let heightConstraint, abs(heightConstraint.constant - height) > 0.5 {
            heightConstraint.constant = height
            heightHistory.append(height)
            if heightHistory.count > 2 { heightHistory.removeFirst() }
            // Tell the host dropdown view its intrinsic height changed so SwiftUI
            // re-measures it.
            onPreferredHeightChange?()
        }
        // Scrolling is decided from the height actually on screen (post-lock, not
        // the pre-lock resolution): any state where the box shows less than the
        // full content — a legitimate clamp OR a locked-short flicker — must stay
        // scrollable, or the hidden rows are unreachable.
        let scrolls = Self.displayedHeightScrolls(height: height, contentHeight: contentHeight)
        if collectionView.isScrollEnabled != scrolls {
            collectionView.isScrollEnabled = scrolls
        }
    }

    /// Applies `reservedBandInset` as scroll-content inset on the grid's far edge
    /// — the bottom when the dropdown opens below the input, the top when it
    /// floats above (where the reversed stack puts the footer). Using
    /// `contentInset` rather than a shorter grid is what lets the last option be
    /// scrolled fully clear of the footer while mid-scroll rows still pass behind
    /// it.
    private func applyReservedBand() {
        let inset = UIEdgeInsets(
            top: placement == .above ? reservedBandInset : 0,
            left: 0,
            bottom: placement == .below ? reservedBandInset : 0,
            right: 0)
        guard collectionView.contentInset != inset else { return }
        collectionView.contentInset = inset
        // A top inset moves where "the top" is (to `-inset.top`) without moving
        // the offset, which would park the first option under the footer. This
        // runs on setup / a placement flip, never mid-scroll, so landing on the
        // new resting offset is safe.
        collectionView.setContentOffset(CGPoint(x: 0, y: -inset.top), animated: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Two-line rows make the row plan width-dependent: re-plan when the
        // laid-out width changes (first layout, rotation, host resize). Width
        // comes from the host and never depends on the grid's height, so this
        // can't feed the clamp loop the oscillation breaker exists for.
        if abs(collectionView.bounds.width - lastPlannedWidth) > 0.5 {
            lastPlannedWidth = collectionView.bounds.width
            let previousPlan = rowHeightsPlan
            refreshRowPlan()
            if rowHeightsPlan != previousPlan {
                rebuildLayoutIfNeeded()
                // A width change legitimately moves the content height.
                resetHeightStabilization()
            }
            onOptionExtentChange?()
        }
        // Re-clamp against the grid's current window position. This fires for
        // size changes and keyboard-animation frames, but a pure *move* (the input
        // grows and pushes the grid down without resizing it) does not trigger
        // `layoutSubviews` — that path is covered by the `setNeedsLayout()` in
        // `update(options:isLoading:groupKey:)` and `recomputeHeightForCurrentPosition()`.
        // Recomputing here on every pass is intentional: `usableHeight()`
        // is a single window-coordinate conversion (cheap at frame rate) and the
        // write is guarded on a real change, so this isn't a hot-path concern and
        // shouldn't be gated. It also can't feed back: the grid's input-anchored
        // edge is fixed by the host, not by its own height, so re-clamping never
        // moves the grid.
        updateHeight()
    }

    /// Height of a grid box stacking rows of the given heights: the rows and the
    /// spacing between them, plus the section insets and the reserved footer
    /// band. With no rows the box collapses to the band alone — a pill-only
    /// dropdown still shows the brand row. Takes a slice so the per-frame
    /// display-link recompute can pass prefixes without copying. Pure for
    /// unit-testing.
    static func stackedHeight(
        rowHeights: ArraySlice<CGFloat>,
        rowSpacing: CGFloat,
        verticalInset: CGFloat,
        bandInset: CGFloat
    ) -> CGFloat {
        guard !rowHeights.isEmpty else { return bandInset }
        var rowsHeight: CGFloat = 0
        for rowHeight in rowHeights { rowsHeight += rowHeight }
        return rowsHeight
            + CGFloat(rowHeights.count - 1) * rowSpacing
            + verticalInset * 2
            + bandInset
    }

    /// Uniform-row convenience over the slice variant.
    static func stackedHeight(
        rows: Int,
        rowHeight: CGFloat,
        rowSpacing: CGFloat,
        verticalInset: CGFloat,
        bandInset: CGFloat
    ) -> CGFloat {
        stackedHeight(
            rowHeights: ArraySlice(repeating: rowHeight, count: max(0, rows)),
            rowSpacing: rowSpacing,
            verticalInset: verticalInset,
            bandInset: bandInset)
    }

    /// Rounds a clamped (scrolling) grid height DOWN to the largest height that
    /// shows a whole number of rows measured from the top of the list (the
    /// scrolled-to-top rest position), so the clipped edge never cuts a row
    /// mid-glyph there. Never returns less than one full row. Pure for
    /// unit-testing.
    static func snappedToWholeRows(
        height: CGFloat,
        rowHeights: ArraySlice<CGFloat>,
        rowSpacing: CGFloat,
        verticalInset: CGFloat
    ) -> CGFloat {
        guard let firstRow = rowHeights.first else { return height }
        let available = height - verticalInset * 2
        // Walk the prefix sums: the tallest run of whole rows that fits.
        var fitted = firstRow
        var candidate = firstRow
        for rowHeight in rowHeights.dropFirst() {
            candidate += rowSpacing + rowHeight
            if candidate > available { break }
            fitted = candidate
        }
        return fitted + verticalInset * 2
    }

    /// Uniform-row convenience over the slice variant.
    static func snappedToWholeRows(
        height: CGFloat,
        rowHeight: CGFloat,
        rowSpacing: CGFloat,
        verticalInset: CGFloat
    ) -> CGFloat {
        let rowPitch = rowHeight + rowSpacing
        guard rowPitch > 0 else { return height }
        // Enough uniform rows to overfill `height`, so the walk hits its cap.
        let rows = max(1, Int((height / rowPitch).rounded(.up)) + 1)
        return snappedToWholeRows(
            height: height,
            rowHeights: ArraySlice(repeating: rowHeight, count: rows),
            rowSpacing: rowSpacing,
            verticalInset: verticalInset)
    }

    /// Hysteresis gate for a clamp-driven shrink — the policy behind
    /// `pendingClampShrink` (see the call site in `updateHeight` for why the
    /// gate exists). Returns whether `candidate` may be written now, plus the
    /// pending state to carry into the next recompute:
    ///
    /// - Growth, and shrinks explained by the content itself getting shorter
    ///   (`contentHeight` no longer fills the `current` box), apply immediately.
    /// - A shrink whose only cause is a tighter measured bound must persist for
    ///   `confirmation` seconds before it's applied; a candidate that changes
    ///   target restarts the clock, and one that goes away is abandoned.
    ///
    /// Pure (no view/clock state) so the policy is unit-testable.
    static func clampShrinkGate(
        candidate: CGFloat,
        current: CGFloat,
        contentHeight: CGFloat,
        pending: (height: CGFloat, since: CFTimeInterval)?,
        now: CFTimeInterval,
        confirmation: CFTimeInterval = clampShrinkConfirmation
    ) -> (apply: Bool, pending: (height: CGFloat, since: CFTimeInterval)?) {
        guard candidate < current - 0.5, contentHeight > current - 0.5 else { return (true, nil) }
        guard let pending, abs(pending.height - candidate) <= 0.5 else {
            return (false, (candidate, now))
        }
        guard now - pending.since >= confirmation else { return (false, pending) }
        return (true, nil)
    }

    /// Whether a grid displaying `height` of `contentHeight` is hiding rows —
    /// the scroll decision, made from the height actually on screen (post-lock,
    /// post-snap) so hidden content is always reachable by scrolling. Pure for
    /// unit-testing.
    static func displayedHeightScrolls(height: CGFloat, contentHeight: CGFloat) -> Bool {
        height < contentHeight - 0.5
    }

    /// Clamps `contentHeight` to the smaller of the keyboard-available height and
    /// an optional fixed max, never below one row while content exists, and
    /// reports whether the result scrolls. Pure (no view/window/keyboard state) so
    /// the sizing math is unit-testable.
    static func resolvedHeight(
        contentHeight: CGFloat,
        availableHeight: CGFloat?,
        maxHeight: CGFloat?,
        minRowHeight: CGFloat
    ) -> (height: CGFloat, scrolls: Bool) {
        guard contentHeight > 0 else { return (0, false) }
        let cap = min(
            maxHeight ?? .greatestFiniteMagnitude,
            availableHeight ?? .greatestFiniteMagnitude)
        let height = min(contentHeight, max(minRowHeight, cap))
        return (height, height < contentHeight - 0.5)
    }

    // MARK: - Keyboard-aware bounds

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        if keyboardObserver == nil {
            keyboardObserver = NotificationCenter.default.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                // `queue: .main` runs this on the main thread.
                MainActor.assumeIsolated {
                    Self.lastKnownKeyboardScreenFrame = frame
                    // A keyboard frame change genuinely moves the available space —
                    // release the oscillation lock so the grid re-clamps to it.
                    self?.resetHeightStabilization()
                    self?.updateHeight()
                }
            }
        }
        // The keyboard may already be up (no fresh event for this view) — re-clamp
        // now that we're in a window, using the app-wide last-known frame. A fresh
        // window position is a legitimate change, so clear any stale lock first —
        // including any release still pending from the previous appearance (a direct
        // window→window move reaches here without `willMove(toWindow: nil)`).
        resetHeightStabilization()
        mountReleaseTask?.cancel()
        mountReleaseTask = nil
        updateHeight()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        guard newWindow == nil else { return }
        // Leaving the window: cancel the in-flight post-mount release so it doesn't
        // outlive the appearance (a fresh attach re-arms and re-schedules it).
        mountReleaseTask?.cancel()
        mountReleaseTask = nil
        // Same for a pending sibling-dim restore (see `releasePressDim`).
        releasePressDim()
        if let keyboardObserver {
            NotificationCenter.default.removeObserver(keyboardObserver)
            self.keyboardObserver = nil
        }
    }

    /// The grid's share: `usableHeight()` less the trailing chrome. Reports a changed
    /// `.below` reading first (`.above` reads short while a SwiftUI host lifts the input).
    private func gridAvailableHeight() -> CGFloat? {
        let usable = usableHeight()
        let report = placement == .below ? usable : nil
        if report != lastUsableHeight { lastUsableHeight = report; onUsableHeightChange?(report) }
        return usable.map { max(0, $0 - trailingChromeHeight) }
    }

    /// The space available along the grid's growth axis — shared by the grid and
    /// any far-edge chrome (the chrome-aware `resolvedHeight` decides the split) —
    /// or `nil` when not in a window or that space is non-positive. The axis
    /// depends on `placement`, and in both cases is measured from the grid's
    /// *fixed* edge (the one anchored to the input) toward the variable edge — so
    /// clamping the height moves only the free edge and can't feed back into this
    /// measurement.
    ///
    /// - `.below`: from the grid's top down to the lower of the window's safe-area
    ///   bottom and the keyboard top, less a margin. Bounding by the window bottom
    ///   — not the keyboard alone — keeps this robust: the dropdown is *never*
    ///   unbounded, so it can't overflow the screen even in the window where no
    ///   keyboard frame is known yet (e.g. re-focusing by tapping a completed
    ///   param, before the keyboard's `willChangeFrame` fires). The keyboard, when
    ///   up, only tightens the bound.
    /// - `.above`: from the grid's bottom up to the top of the usable content area
    ///   (the host view controller's safe-area top, which includes any nav bar /
    ///   large title; the window's safe area is the fallback), less a margin. The
    ///   keyboard never enters the calculation — the input sits between the dropdown
    ///   and the keyboard, so the only bound is the top of the content area.
    private func usableHeight() -> CGFloat? {
        guard let window else { return nil }
        switch placement {
        case .below:
            // Window's usable bottom (above the home indicator) in this view's space.
            let usableBottomY = window.bounds.maxY - window.safeAreaInsets.bottom
            var limit = convert(CGPoint(x: 0, y: usableBottomY), from: window).y
            // Tighten to the keyboard top when one is present.
            if let screen = window.windowScene?.screen, let keyboardFrame = Self.lastKnownKeyboardScreenFrame {
                limit = min(limit, convert(keyboardFrame, from: screen.coordinateSpace).minY)
            }
            let available = (limit - Self.keyboardMargin).rounded()
            return available > 0 ? available : nil
        case .above:
            // Top edge of the usable content area in this view's space; the grid
            // grows upward from its (input-anchored) bottom toward it. Prefer the
            // enclosing view controller's safe-area top — unlike the window's safe
            // area (status bar / notch only), it accounts for navigation bars and
            // large titles, so the dropdown stops just below them instead of growing
            // up *under* the nav chrome (where the title would draw over the top
            // options). Falls back to the window's safe area when there's no host
            // controller.
            let topInWindow: CGFloat
            if let hostView = nearestViewController?.viewIfLoaded, hostView.window === window {
                topInWindow = hostView.convert(CGPoint(x: 0, y: hostView.safeAreaInsets.top), to: window).y
            } else {
                topInWindow = window.safeAreaInsets.top
            }
            let topLimit = convert(CGPoint(x: 0, y: topInWindow), from: window).y
            let available = (bounds.maxY - topLimit - Self.keyboardMargin).rounded()
            return available > 0 ? available : nil
        }
    }

    /// The nearest ancestor view controller in the responder chain, or `nil` if the
    /// grid isn't hosted by one yet. Its view's `safeAreaInsets` reflect navigation
    /// bars / large titles (which the window's safe area doesn't), giving `.above`
    /// the true top of the usable content area.
    private var nearestViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let viewController = current as? UIViewController { return viewController }
            responder = current.next
        }
        return nil
    }

    // MARK: - Data

    /// Replaces the rendered options. While `isLoading`, the rows render as
    /// skeleton cells instead (count mirroring the cached options when present).
    ///
    /// - Parameter groupKey: Identity of the suggestion these options belong to
    ///   (see `AIAutocompleteDropdownView.optionGroupKey(for:)`). The scroll
    ///   position resets to the top when it changes and is preserved when it
    ///   doesn't, mirroring the JS SDK's `resetScrollOnNewGroup`.
    /// - Parameter picked: The open multi_select question's picks (rows get a
    ///   checkbox), or `nil` for an ordinary list.
    func update(
        options: [SuggestionOption], isLoading: Bool, groupKey: String = "",
        matchQuery: String = "", picked: [String]? = nil
    ) {
        // A toggle changes no option, so the snapshot diff below would leave
        // every cell as it was: repaint the visible checkboxes directly.
        if picked != self.picked {
            self.picked = picked
            refreshVisibleCheckboxes()
        }
        let wasSkeleton = showsSkeleton
        let prefix = matchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        liveMatchPrefix = !prefix.isEmpty && options.contains {
            $0.isTappable && $0.text.lowercased().hasPrefix(prefix)
        } ? prefix : nil
        // Whether the options on screen now belong to a *different* suggestion
        // than the last render — a selection advanced to the next parameter, or
        // re-edit switched params. Only that starts the list fresh at the top:
        // filtering within the same suggestion (the user typed a character and
        // the list narrowed) keeps the position the user scrolled to, so a long
        // list doesn't jump under them mid-read.
        let groupChanged = groupKey != renderedGroupKey
        renderedGroupKey = groupKey
        // Tapping an option leaves its cell `isSelected` (nothing ever
        // deselects — the selected face normally dies with the cell when the
        // next group's snapshot deletes the item). But item identity is option
        // *content* + occurrence, so an option that reappears content-equal in
        // the next group's set — "custom" offered for consecutive parameters —
        // keeps its cell with no reconfigure, and the stale `isSelected` keeps
        // rendering the semibold selected face in a list where nothing is
        // selected. Clear selection on every group switch, before the snapshot
        // applies, so a kept cell repaints through its `isSelected` observer.
        if groupChanged {
            collectionView.indexPathsForSelectedItems?.forEach {
                collectionView.deselectItem(at: $0, animated: false)
            }
        }
        // A change in the option *set* — narrower than a group change: it also
        // covers filtering and a fresh response for the same pill. Drives the
        // height re-clamp and the offset clamp below. Guarded on a real change so
        // identical re-renders (every observation tick) are inert.
        let optionsChanged = options != self.options
        let loadingChanged = isLoading != self.isLoading
        self.options = options
        self.isLoading = isLoading
        // Icons and pictures are all-or-nothing across the list. Item identity
        // is option content, so a filter that flips the verdict keeps the
        // surviving cells — they are reconfigured after the snapshot below.
        let leadingVisuals = Self.optionsShowLeadingVisuals(
            options, showIcons: showsOptionIcons, showImages: showsOptionImages)
        let leadingVisualsFlipped = leadingVisuals != showsLeadingVisuals
        showsLeadingVisuals = leadingVisuals
        // Freeze the loading plan from whatever options are present, so the next
        // time we show skeletons the count and bar lengths are already decided.
        // Keeps the last plan when `options` is momentarily empty.
        refreshSkeletonPlan()
        // Drop the highlight if its slot vanished or turned non-tappable.
        // moveHighlight assumes highlightedIndex always points to a tappable
        // option, so a stale non-tappable index would silently reset key-nav
        // to position 0 on the next press.
        if let idx = highlightedIndex, idx >= options.count || !options[idx].isTappable {
            highlightedIndex = nil
        }
        // Re-plan row heights for the new content — the plan is content-derived
        // (each option's text is measured for line wrap) — and rebuild the
        // layout if it moved. Same-turn with the snapshot apply below, so no
        // frame renders between the layout swap and the item diff.
        refreshRowPlan()
        rebuildLayoutIfNeeded()
        // A new group starts at the top (the reset below). When that actually
        // moves the viewport — we were scrolled down, e.g. re-editing a
        // different parameter from the bottom of a long list — suppress the
        // diffable cross-dissolve too: animating the item swap while the offset
        // snaps to 0 reads as the list fighting itself. A change made while
        // already at the top (and every same-group filter, which no longer
        // scrolls at all) keeps the animation, since the snap is a no-op there.
        // (An empty diff — unchanged options — never animates regardless, so
        // this only gates real changes.)
        let scrollTop = -collectionView.adjustedContentInset.top
        let resettingScroll = groupChanged && collectionView.contentOffset.y > scrollTop + 0.5
        // Animate option→option changes (the common filtering case). Skip the
        // first fill, any skeleton transition (full identifier swaps that don't
        // read well animated), and a context switch that jumps the scroll.
        let animate = hasRenderedContent && !wasSkeleton && !showsSkeleton
            && window != nil && !resettingScroll
        applyOptionsSnapshot(
            animate: animate, groupChanged: groupChanged, wasSkeleton: wasSkeleton,
            resettingScroll: resettingScroll)
        if leadingVisualsFlipped && !showsSkeleton { reconfigureAllItems() }
        refreshVisibleLiveMatch()
        if groupChanged {
            // Top is `scrollTop` (0 with no extra insets), always a valid offset
            // regardless of the new content size. No animation — this is a
            // context switch, not a scroll.
            collectionView.setContentOffset(CGPoint(x: 0, y: scrollTop), animated: false)
        } else if optionsChanged {
            // Same group, fewer options: the held scroll position can now sit
            // past the end of the shortened list, which would park the grid on
            // blank space. The browser clamps `scrollTop` for the JS SDK on its
            // own; UIKit only does so on some paths, so make it explicit.
            clampScrollOffsetIntoContent()
        }
        if optionsChanged {
            // A new option set changes the content height — a legitimate reason to
            // re-clamp, so drop any oscillation lock from the previous set.
            resetHeightStabilization()
        }
        // `updateHeight()` here clamps against the grid's *current* window position.
        // But this runs on the observation tick that also grows the input (a newly
        // added pill wraps the field to a second line) — and that growth hasn't laid
        // out yet, so the position read here is stale (too high → height too tall →
        // bottom ends up behind the keyboard). Force a layout pass: by the time
        // `layoutSubviews` runs, the ancestor has grown the input and moved the grid
        // to its final (lower) position, so the re-clamp there lands correctly. We
        // must request it explicitly because the grid only *moves* (origin change) —
        // its bounds don't change, so UIKit wouldn't call `layoutSubviews` otherwise.
        updateHeight()
        setNeedsLayout()
        hasRenderedContent = true
        // Skeletons hide the extent, so a loading flip moves it as much as new options.
        if optionsChanged || loadingChanged { onOptionExtentChange?() }
    }

    /// Pulls `contentOffset` back inside the current content — used when the
    /// option set shrank underneath a *preserved* scroll position (a same-group
    /// filter), where the held offset can end up past the last full page.
    ///
    /// Reads the layout's `collectionViewContentSize` rather than
    /// `collectionView.contentSize` for the same reason the height math does: it
    /// prepares on demand, so it reflects the snapshot just applied.
    private func clampScrollOffsetIntoContent() {
        let inset = collectionView.adjustedContentInset
        let clamped = Self.clampedOffsetY(
            offsetY: collectionView.contentOffset.y,
            contentHeight: collectionView.collectionViewLayout.collectionViewContentSize.height,
            viewportHeight: collectionView.bounds.height,
            topInset: inset.top,
            bottomInset: inset.bottom)
        guard abs(clamped - collectionView.contentOffset.y) > 0.5 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: clamped), animated: false)
    }

    /// Re-clamps the grid height against its current window position. Called by an
    /// enclosing view (the Tier 1 `AIAutocompleteView`) from its own `layoutSubviews`
    /// once it has grown the input and repositioned the grid, so input growth that
    /// doesn't change the option list (a long typed string wrapping a line) still
    /// re-clamps the dropdown above the keyboard. Idempotent — the write inside is
    /// guarded on a real change.
    func recomputeHeightForCurrentPosition() {
        updateHeight()
    }

    /// Show the loading skeleton whenever a fetch is in flight — including when
    /// there are cached options. While loading, the rows render as skeleton bars
    /// rather than selectable options (matching React's per-item loading state),
    /// so options are never re-shown mid-fetch.
    var showsSkeleton: Bool { isLoading }

    /// Number of skeleton rows: the frozen plan's bar count when options have
    /// been shown, otherwise a default placeholder count for a cold load.
    private var skeletonItemCount: Int {
        skeletonBars.isEmpty ? Self.skeletonCount : skeletonBars.count
    }

    /// Recomputes the frozen skeleton plan — one bar per current option — using
    /// the scaled option font and the laid-out per-column width. Each bar is the
    /// word's measured width plus the cell's text offset, floored so short words
    /// still read as bars and clamped to the room left in the column. An option
    /// with an icon keeps that icon's column while it loads, so its bar starts
    /// where its text will: the row draws a bar and then text at the same x
    /// instead of sliding sideways when the response lands. A no-op when
    /// `options` is empty, so a momentary empty list (or a cold load) keeps the
    /// last plan rather than dropping back to placeholder bars. Called on every
    /// `update`, and on appearance / Dynamic Type changes that move the font.
    private func refreshSkeletonPlan() {
        guard !options.isEmpty else { return }
        let font = appearance.scaledOptionFont(for: traitCollection)
        let columnWidth = perColumnContentWidth()
        skeletonBars = options.map { option in
            let leadingInset = Self.iconColumnWidth(
                for: option, showsIcon: drawsIcons, showsImages: drawsImages,
                reservesImageColumn: reservesImageColumn, appearance: appearance)
            let textWidth = (option.text as NSString).size(withAttributes: [.font: font]).width
            // The text sits `SuggestionCell.textHorizontalInset` in from the bar's
            // left edge; extend the bar to the word's trailing edge. Shared
            // constant so the two can't drift.
            let width = max(ceil(textWidth) + SuggestionCell.textHorizontalInset, Self.skeletonBarMinWidth)
            let available = columnWidth - leadingInset
            return SkeletonBar(
                leadingInset: leadingInset,
                width: available > 0 ? min(width, available) : width)
        }
    }

    /// The content width of a single option column — the collection view's width
    /// less the section's horizontal insets and the inter-column spacing, divided
    /// by the column count. `0` before the grid has a laid-out width, in which
    /// case `refreshSkeletonPlan` leaves the bars unclamped (their intrinsic word
    /// width), re-clamping once a real width arrives.
    func perColumnContentWidth() -> CGFloat {
        let columns = CGFloat(max(1, appearance.columns))
        let usable = collectionView.bounds.width
            - Self.sectionHorizontalInset * 2
            - Self.resolvedOptionLeadingInset(for: appearance)
            - (columns - 1) * Self.columnSpacing
        return max(0, usable / columns)
    }

    private func makeDataSource() -> UICollectionViewDiffableDataSource<Int, Item> {
        UICollectionViewDiffableDataSource<Int, Item>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SuggestionCell.reuseIdentifier,
                for: indexPath
            )
            guard let self, let suggestionCell = cell as? SuggestionCell else { return cell }
            switch item {
            case .option(let option, _):
                suggestionCell.configure(
                    with: option,
                    appearance: self.appearance,
                    showsIcon: self.drawsIcons,
                    showsImages: self.drawsImages,
                    showsCounts: self.showsOptionCounts,
                    reservesImageColumn: self.reservesImageColumn,
                    // Last row of this suggestion's option list — skeletons
                    // never take this path, so the count is the live options'.
                    isLastOption: indexPath.item == self.options.count - 1)
                suggestionCell.setChecked(Self.checkboxState(for: option, picked: self.picked))
                suggestionCell.onPress = { [weak self, weak suggestionCell] in
                    guard let self, let suggestionCell else { return }
                    self.dimSiblings(of: suggestionCell)
                }
                suggestionCell.setLiveMatch(self.liveMatch(for: option), animated: false)
            case .skeleton(let index):
                // Geometry comes from the frozen plan (decided up front in
                // `refreshSkeletonPlan`); `nil` for a cold-load placeholder bar,
                // which fills the cell and holds no icon column.
                let bar = index < self.skeletonBars.count ? self.skeletonBars[index] : nil
                suggestionCell.configureAsSkeleton(
                    appearance: self.appearance,
                    barWidth: bar?.width,
                    leadingInset: bar?.leadingInset ?? 0)
            }
            return suggestionCell
        }
    }

    /// The pending sibling-dim restore. A fresh press supersedes (cancels) the
    /// previous one so an earlier press's restore can't prematurely undim a
    /// later press's siblings.
    var pressDimRestoreTask: Task<Void, Never>?

    func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        if showsSkeleton {
            // One bar per entry in the frozen plan (mirroring the last options),
            // or `skeletonCount` placeholder bars on a cold load.
            snapshot.appendItems((0..<skeletonItemCount).map(Item.skeleton))
        } else {
            var seen: [SuggestionOption: Int] = [:]
            let items = options.map { option -> Item in
                let occurrence = seen[option, default: 0]
                seen[option] = occurrence + 1
                return .option(option, occurrence: occurrence)
            }
            snapshot.appendItems(items)
        }
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    // MARK: - Keyboard navigation

    func setHighlight(_ index: Int?) {
        highlightedIndex = index
        let path = index.map { IndexPath(item: $0, section: 0) }
        collectionView.selectItem(at: path, animated: false, scrollPosition: .centeredVertically)
        // Announce the newly active option so VoiceOver focus follows keyboard
        // navigation (tdb.md §2, §11.3). `selectItem` moves `contentOffset`
        // synchronously but defers cell dequeue to the next layout pass, so
        // force it — otherwise `cellForItem` returns nil for any item that
        // just scrolled into view and the announcement is dropped.
        collectionView.layoutIfNeeded()
        if let path, let cell = collectionView.cellForItem(at: path) {
            UIAccessibility.post(notification: .layoutChanged, argument: cell)
        }
    }

    /// Rebuilds the compositional layout when the row plan, column count, item
    /// count, or leading inset differs from what the current layout was built
    /// with — callers refresh the plan first (`refreshRowPlan`). The item count
    /// participates in the guard because the frame table is capped to it: with
    /// multiple columns, a different item count can produce the *same* row plan
    /// (6 → 5 items at 2 columns is 3 rows either way) while still needing one
    /// fewer frame. Cheap to call speculatively — a no-op unless something real
    /// changed.
    private func rebuildLayoutIfNeeded() {
        let columns = max(1, appearance.columns)
        let leadingInset = Self.resolvedOptionLeadingInset(for: appearance)
        let itemCount = showsSkeleton ? skeletonItemCount : options.count
        guard rowHeightsPlan != layoutRowHeights
            || columns != layoutColumns
            || leadingInset != layoutLeadingInset
            || itemCount != layoutItemCount else { return }
        layoutRowHeights = rowHeightsPlan
        layoutColumns = columns
        layoutLeadingInset = leadingInset
        layoutItemCount = itemCount
        // Pin the offset across the swap: `setCollectionViewLayout` may adjust
        // it while the outgoing item set still exceeds the incoming plan (the
        // snapshot applies after this), and the same-group filtering contract is
        // "the scroll position is preserved". The group-change and shrink paths
        // in `update` re-set / re-clamp the offset explicitly afterward.
        let offset = collectionView.contentOffset
        collectionView.setCollectionViewLayout(
            Self.makeLayout(
                columns: columns, rowHeights: rowHeightsPlan, itemCount: itemCount,
                leadingInset: leadingInset),
            animated: false)
        collectionView.contentOffset = offset
    }

    // MARK: - Layout

    /// Re-renders existing cells against the current appearance without a diff.
    private func reconfigureAllItems() {
        var snapshot = dataSource.snapshot()
        guard !snapshot.itemIdentifiers.isEmpty else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    static func makeLayout(
        columns: Int, rowHeights: [CGFloat], itemCount: Int, leadingInset: CGFloat = 0
    ) -> UICollectionViewLayout {
        let columnCount = max(1, columns)
        // Fixed (absolute) per-row heights from the caller's plan: the grid's
        // height constraint is computed from the same plan, so the two always
        // agree and there's no dependency on self-sizing cell measurement
        // (which deadlocks at zero height). A custom group is used because the
        // repeating-group model can't vary row heights within one section; its
        // item provider lays out every rendered item at a frame derived from
        // the plan.
        var rowsHeight = CGFloat(max(0, rowHeights.count - 1)) * rowSpacing
        for rowHeight in rowHeights { rowsHeight += rowHeight }
        let group = NSCollectionLayoutGroup.custom(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1.0),
                // A zero-height group is a compositional-layout error; the empty
                // plan renders no items, so the placeholder height is inert.
                heightDimension: .absolute(max(rowsHeight, 1))
            )
        ) { environment in
            // The horizontal insets are baked into the frames rather than set as
            // section `contentInsets`: the environment's container width for a
            // custom group does NOT reliably reflect the section's horizontal
            // insets, which made cells wider than the width `refreshRowPlan`
            // measured against — options lost their trailing margin and rows
            // planned as two-line rendered one centered line (uneven spacing).
            // Computing the column width here with the same formula as
            // `perColumnContentWidth()` keeps the plan and the render in
            // lockstep.
            let leadingTotalInset = sectionHorizontalInset + max(0, leadingInset)
            let usableWidth = environment.container.contentSize.width
                - leadingTotalInset - sectionHorizontalInset
            // Clamped like `perColumnContentWidth()` — a host narrower than the
            // insets (Slide Over, a large optionLeadingInset) must degrade to
            // zero-width frames, matching the plan's own 0-width fallback,
            // never emit negative-width ones.
            let columnWidth = max(0, (usableWidth - CGFloat(columnCount - 1) * columnSpacing) / CGFloat(columnCount))
            // One frame per REAL item, never per slot: a partial last row (item
            // count not a multiple of the column count) must not emit phantom
            // frames past the data source's items — the repeating-group layout
            // this replaced handled that automatically; a custom group has to.
            var frames: [NSCollectionLayoutGroupCustomItem] = []
            frames.reserveCapacity(itemCount)
            var rowY: CGFloat = 0
            for rowHeight in rowHeights {
                for column in 0..<columnCount where frames.count < itemCount {
                    frames.append(NSCollectionLayoutGroupCustomItem(frame: CGRect(
                        x: leadingTotalInset + CGFloat(column) * (columnWidth + columnSpacing),
                        y: rowY,
                        width: columnWidth,
                        height: rowHeight)))
                }
                rowY += rowHeight + rowSpacing
            }
            return frames
        }
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = rowSpacing
        // Vertical insets only — horizontal insets live in the item frames (see
        // the provider above).
        section.contentInsets = NSDirectionalEdgeInsets(
            top: sectionVerticalInset, leading: 0,
            bottom: sectionVerticalInset, trailing: 0)
        return UICollectionViewCompositionalLayout(section: section)
    }
}

// MARK: - Delegate

extension SuggestionGridView: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        !showsSkeleton && indexPath.item < options.count && options[indexPath.item].isTappable
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard !showsSkeleton, indexPath.item < options.count else { return }
        let option = options[indexPath.item]
        guard option.isTappable else { return }
        highlightedIndex = indexPath.item
        // A multi_select row is a toggle: its checkbox carries the state, so
        // the tap must not leave the row in the selected (answered) face.
        guard picked != nil else {
            onSelectOption?(option)
            return
        }
        collectionView.deselectItem(at: indexPath, animated: false)
        tapMultiSelectRow(option, at: indexPath)
    }

    /// Re-ticks the checkbox of every visible option row from `picked`.
    private func refreshVisibleCheckboxes() {
        for path in collectionView.indexPathsForVisibleItems {
            guard case .option(let option, _) = dataSource.itemIdentifier(for: path),
                  let cell = collectionView.cellForItem(at: path) as? SuggestionCell else { continue }
            cell.setChecked(Self.checkboxState(for: option, picked: picked))
        }
    }
}
