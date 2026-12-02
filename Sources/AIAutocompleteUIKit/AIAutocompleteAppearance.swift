import AIAutocompleteCore
import UIKit

// Visual configuration for the UIKit (and, transitively, SwiftUI) views.
// Lives in the UIKit module — not Core — because it stores `UIColor` / `UIFont`
// and Core never reads it (the controller and engine are render-agnostic).
// Default tokens follow the design system's Mobile frame (Figma "AI Autocomplete
// — Official" › 📱 Client › Mobile): a Dynamic-Type-scaled 16pt input font with
// 14pt dropdown options (pill chips match whichever container they render in).
// Surfaces: 6pt input and dropdown corners, a dropdown with no stroke or
// shadow by default, and rounded-rectangle pills (the radius is clamped to half
// the chip height, so a short chip never rounds into a pointy lens).
// Colors mirror the React SDK's stock
// palette (appearance.css, itself built from the same Figma primitives) and
// adapt to light/dark via dynamic `UIColor`s keyed on `userInterfaceStyle`, the
// way React keys its two palettes on `prefers-color-scheme` (tdb.md §11.6);
// where the Mobile frame's values diverge from React's desktop palette
// (borders, pill fill/text, fonts, shadow opacity), the frame wins.
// It imports Core for one type — `SuggestionOption.ItemCountUnit`, the unit
// word the option rows print after a count. That word is a display decision,
// so it belongs to a token here; the type it is spelled with lives next to the
// count it names, where a consumer drawing its own rows can reach it too. The
// dependency stays one-way: Core still never reads this struct.

/// Theme tokens applied to `AIAutocompleteView` and `AIAutocompleteDropdownView`.
///
/// A value type — mutate a copy and assign it back to a view's `appearance`
/// property, or build one up front and pass it in. SwiftUI consumers apply it
/// via the `.aiAutocompleteAppearance(_:)` modifier.
///
/// Default colors adapt to light/dark mode automatically: each is a dynamic
/// `UIColor` resolving to the design system's light palette under `.light` and
/// its dark palette under `.dark` (see `DefaultPalette`), so the input and
/// dropdown track `UITraitCollection.userInterfaceStyle` with no consumer work
/// — the native analogue of React's `prefers-color-scheme` switch.
///
/// `Equatable` (synthesized over the stored tokens) so the SwiftUI wrapper can
/// skip re-applying an unchanged appearance on every `updateUIView` pass. The
/// comparison is value equality on `UIColor` / `UIFont` (via `NSObject`) plus
/// the scalars — cheap, and it triggers no rendering.
public struct AIAutocompleteAppearance: Sendable, Equatable {

    /// Interface style for this widget only; `.auto` inherits its surrounding traits.
    /// Changing mode selects a dynamic color palette without replacing stored colors.
    public var mode: Mode

    /// The widget's interface-style preference, independent of its host window.
    public enum Mode: Sendable, Equatable {
        /// Follow the surrounding view's interface style.
        case auto
        /// Use the light palette for this widget and its children.
        case light
        /// Use the dark palette for this widget and its children.
        case dark

        var userInterfaceStyle: UIUserInterfaceStyle {
            switch self {
            case .auto: return .unspecified
            case .light: return .light
            case .dark: return .dark
            }
        }
    }

    /// Prompt for the first date-range endpoint. Supply localized text from your app.
    public var dateRangeStartPrompt: String

    /// Prompt for the second date-range endpoint. Supply localized text from your app.
    public var dateRangeEndPrompt: String

    /// Confirmation title for the first date-range endpoint. Supply localized text from your app.
    public var dateRangeStartButtonTitle: String

    /// Confirmation title for the second date-range endpoint. Supply localized text from your app.
    public var dateRangeEndButtonTitle: String
    /// Base font for input text and completed params (regular weight — the
    /// completed-param chip carries the emphasis), and the fallback for pills
    /// and options when `pillFont` / `optionFont` are `nil`.
    /// Defaults to a 16pt system font that scales with Dynamic Type via the
    /// body metric (the Mobile frame's input text size).
    public var font: UIFont

    /// Weight of the free-typed text (and the empty-input placeholder) in the
    /// input, applied through `font`'s descriptor so a custom face keeps its
    /// family and size. Completed and identified params keep `font` (and
    /// `completedParamEmphasis`), so a heavier or lighter query never restyles
    /// the chips. `nil` (the default) uses `font` as-is. Mirrors the web SDK's
    /// `--aia-written-text-font-weight`.
    public var writtenTextFontWeight: UIFont.Weight?

    /// Maximum number of text lines the input grows to before it stops growing
    /// and scrolls internally. `nil` lets the input grow without bound (the input
    /// never scrolls). The default caps it at a handful of lines so a long query
    /// can't push the rest of the UI (or, in `.above` placement, the dropdown) off
    /// screen — past the cap the input scrolls instead. Counts rendered lines
    /// (typed text + inline pills), not characters.
    public var maxInputLines: Int?

    /// Color of free-typed text and completed-param chip text in the input.
    public var textColor: UIColor

    /// Color of placeholder text and unfilled placeholder pills.
    public var placeholderColor: UIColor

    /// Color of the empty box's starting hint ("Find a table" → "Find a date
    /// spot"), a little darker than the placeholder. Mirrors the JS SDK's
    /// `--aia-hint-color` (#999).
    public var startingHintColor: UIColor

    /// Fill color of inline pills (unfilled suggestion parameters). Per the
    /// updated Figma "ParamPill", the stock suggestion pill no longer paints a
    /// fill — it's a transparent chip with a dashed `pillBorderColor` outline —
    /// so this defaults to `.clear`. Retained so a consumer can still opt back
    /// into a solid fill. Mirrors React's `--aia-pill-bg`.
    public var pillBackgroundColor: UIColor

    /// Outline color of inline suggestion pills — the active param's hollow
    /// capsule. Mirrors React's `--aia-pill-border`.
    public var pillBorderColor: UIColor

    /// Width of the outline drawn around inline suggestion pills.
    /// Defaults to the Figma "ParamPill" 1pt stroke.
    public var pillBorderWidth: CGFloat

    /// The pill outline style: a continuous `.solid` stroke (the default — the
    /// active param reads as a hollow slot awaiting its answer), `.dashed` (the
    /// Figma "ParamPill" look), or `.none` (no outline; the pill reads as plain
    /// tracked small-caps text). Applies to both inline pills and the dropdown
    /// pill-bar chips. With `.none` the pill text aligns to the option column;
    /// a bordered pill aligns its border edge there instead.
    public var pillBorderStyle: PillBorderStyle

    /// Text color inside inline pills.
    public var pillTextColor: UIColor

    /// Which emphases completed params get in the input — the Figma
    /// "RichTextPill" chip fill, semibold text, both, or neither (`[]` renders
    /// them as plain text). The chips' reserved horizontal room only applies
    /// when `.highlight` is present. Defaults to `.highlight` alone, matching
    /// the React SDK's chip (regular-weight text on the fill).
    public var completedParamEmphasis: CompletedParamEmphasis

    /// Fill behind a completed param's text when `completedParamEmphasis`
    /// contains `.highlight` — the resting chip. Defaults to a solid
    /// high-contrast capsule (black on light, white on dark; see
    /// `DefaultPalette.completedPill`) with `completedParamTextColor` carrying
    /// the inverse ink. Unused otherwise.
    /// Mirrors React's `--aia-completed-pill-bg`.
    public var completedParamBackgroundColor: UIColor

    /// Fill behind a completed param while it's the hover/tapped (re-edit)
    /// target — the solid fill lifted toward the surface so the pill under
    /// re-edit reads as active. Mirrors React's `--aia-completed-pill-bg-active`.
    public var completedParamActiveBackgroundColor: UIColor

    /// Corner radius of the completed-param chip fill (resting and re-edit).
    /// The 6pt default matches React's rounded-rectangle chip (`border-radius:
    /// 6px` on `.magicx-aia-segment--completed`) — deliberately not a capsule,
    /// unlike the unfilled pills' capsule clamp. Clamped to half the chip's
    /// shorter side, so an oversized value degrades to a capsule rather than
    /// a pointy lens; negative values degrade to square corners.
    public var completedParamCornerRadius: CGFloat

    /// Text color of completed-param (and identified-param) chips. Defaults to
    /// the inverse of the solid chip fill (white on light, black on dark);
    /// `nil` falls back to `textColor` — the flat look, where the chip carries
    /// the primary written-text color.
    /// Mirrors React's `--aia-completed-pill-color`.
    public var completedParamTextColor: UIColor?

    /// Horizontal padding of the completed-param chip fill on each side of its
    /// text, in points. The same amount is reserved as whitespace around the
    /// chip, so the padded capsule never overlaps neighbouring text or an
    /// adjacent chip.
    public var completedParamHorizontalPadding: CGFloat

    /// Band tint of the promotion glint swept across a just-completed param.
    /// An overlay glint only reads where it contrasts what's beneath it, so
    /// `nil` (the default) follows the surface behind the param's glyphs:
    /// `completedParamBackgroundColor` while the `.highlight` emphasis draws
    /// the capsule (the glint washes the chip's ink toward its own fill and
    /// stays invisible over it — dark over the light-mode dark chip, light
    /// over the dark-mode light chip), falling back to `inputBackgroundColor`
    /// when chips are off.
    public var completedParamShimmerColor: UIColor?

    /// Whether pills other than the active one (the param the dropdown is
    /// filling next) draw their `pillBorderStyle` outline. `false` (the
    /// default) reserves the outline for the active pill alone, so the queue
    /// reads as "one outlined slot being filled, the rest waiting"; `true`
    /// outlines every pill. Inert when `pillBorderStyle == .none`.
    public var showsInactivePillBorders: Bool

    /// Vertical padding of the completed-param chip fill above and below the
    /// line's typographic height, in points. The capsule expands into the
    /// inter-line gap, so keep it at or below half of `lineSpacing` — beyond
    /// that, a wrapped param's chips overlap the line above. `0` collapses the
    /// capsule to exactly the line height.
    public var completedParamVerticalPadding: CGFloat

    /// Corner radius of pill chips (inline and in the dropdown pill bar).
    /// Chips clamp it to half their height, so a short chip still rounds cleanly
    /// rather than into a pointy lens. The 6pt default reads as a rounded
    /// rectangle (not a full capsule). Option cells don't use this; their
    /// highlight radius is `optionCornerRadius`.
    public var pillCornerRadius: CGFloat

    /// Corner radius of the dropdown container card. Distinct from
    /// `pillCornerRadius` so the card and the pills/cells round independently,
    /// and from `inputCornerRadius` so the two surfaces round independently.
    public var dropdownCornerRadius: CGFloat

    /// Corner radius of the input surface. Defaults to the same 6pt as the
    /// dropdown card, but the two are independent tokens.
    public var inputCornerRadius: CGFloat

    /// Optional hard cap on the dropdown option grid's height, in points. `nil`
    /// (the default) applies no fixed cap — the grid grows to its content height,
    /// bounded only by the space available above the keyboard, and overflow
    /// scrolls. Set a value to additionally cap the height the way React's
    /// `--aia-grid-max-height` does. The keyboard bound always applies, with or
    /// without this set.
    public var dropdownMaxHeight: CGFloat?

    /// How many option rows stay visible before the grid scrolls. Defaults to
    /// `5`, matching the web SDK's phone-width policy — the option list shows
    /// five rows and scrolls past them, so the dropdown never grows to swallow
    /// the screen just because a suggestion returned a long option list.
    ///
    /// The cap is expressed in *rows*, not points, so it tracks the option
    /// font: raising `optionFont` or Dynamic Type makes five rows taller rather
    /// than showing fewer of them. `nil` removes the row cap entirely (the grid
    /// then grows to its content height, bounded only by the keyboard and
    /// `dropdownMaxHeight`). Values `<= 0` are treated the same as `nil` — the
    /// grid always shows at least one row, so there is no "cap to zero rows".
    ///
    /// A multi-select question is always capped at three rows, even when this
    /// is larger, `nil` or `<= 0`, so its Done button stays in view; a smaller
    /// value here still wins.
    ///
    /// Applied together with `dropdownMaxHeight` and the keyboard bound — the
    /// smallest of the three wins.
    public var maxVisibleOptionRows: Int?

    /// Extra leading inset for the option list, added to the dropdown's stock
    /// 8pt card padding. Raising it moves the option text (and its highlight
    /// fill) further in from the leading edge; the trailing edge is unchanged.
    /// The width available for each option shrinks by the same amount, so long
    /// options wrap sooner.
    ///
    /// `nil` (the default) **derives** the inset from ``inputInsets``, so the
    /// dropdown's content — the pill bar's parameter label and the option text
    /// — starts on the same line as the input's typed text however the field is
    /// padded. Pad the field to clear a leading icon of your own and the
    /// dropdown follows. At the stock `10pt` input inset the derived value is
    /// `5` (`8` card + `6` cell + `5` = `19pt`, matching the input's `10`
    /// margin + `4` container + `5` line-fragment padding), so the default look
    /// is unchanged.
    ///
    /// Set an explicit value to pin the inset instead and opt out of the
    /// alignment — `0` gives the pre-alignment look, where option text lined up
    /// with the dropdown pill bar. Negative values clamp to `0`.
    ///
    /// See ``inputInsets`` for the floor (currently `5pt`) that keeps the two surfaces from
    /// diverging when the field is padded more tightly than the dropdown's own
    /// card can follow.
    public var optionLeadingInset: CGFloat?

    /// Background color of the dropdown surface (in `.solid` mode; `.glass`
    /// supplies its own material). Defaults to the same surface as the input,
    /// but the two are independent tokens.
    public var dropdownBackgroundColor: UIColor

    /// Background color of the input surface. Defaults to the same surface as
    /// the dropdown, but the two are independent tokens.
    public var inputBackgroundColor: UIColor

    /// Border color drawn around the input surface. The default is the Mobile
    /// frame's mid grey — strong enough to outline the input as a field against
    /// the host background.
    public var inputBorderColor: UIColor

    /// Border color drawn around the dropdown surface (in `.solid` mode;
    /// `.glass` draws its own rim). The default is fainter than the input
    /// border — a half-alpha hairline that crisps the edge of the flat card
    /// (there is no `dropdownShadow` by default).
    public var dropdownBorderColor: UIColor

    /// Width of the border drawn around the input surface. Defaults to the
    /// Mobile frame's sub-point hairline.
    public var inputBorderWidth: CGFloat

    /// Width of the border drawn around the dropdown surface (in `.solid` mode;
    /// `.glass` draws its own rim). Defaults to 0: the card floats with no
    /// stroke and no shadow.
    public var dropdownBorderWidth: CGFloat

    /// Text color of dropdown option cells.
    public var optionTextColor: UIColor

    /// Base color of the shimmer / skeleton sweep shown while a fetch is in
    /// flight and on newly promoted params.
    public var shimmerColor: UIColor

    /// Side of the square thumbnail an option draws for its `image_url`, in
    /// points. The row grows to fit it. Mirrors React's
    /// `--aia-option-image-size`.
    public var optionImageSize: CGFloat

    /// Corner radius of that thumbnail. Mirrors React's
    /// `--aia-option-image-radius`; `0` squares it off.
    public var optionImageCornerRadius: CGFloat

    /// Gap between the thumbnail and the option text — wider than the icon's
    /// gap, because the tile is a heavier element. Mirrors React's
    /// `--aia-option-image-gap`.
    public var optionImageSpacing: CGFloat

    /// Corner radius of a loaded picture narrower than its tile (a tall one),
    /// which is fitted to the tile's height and rounded on its own corners. A
    /// picture that fills the tile takes the tile's larger
    /// ``optionImageCornerRadius``. A wide picture is letterboxed inside the
    /// tile's full width, so this radius rounds that box rather than the image
    /// and the image's visible corners stay square (as in React, where the
    /// radius clips an `object-fit: contain` image's box). Mirrors React's
    /// `--aia-option-picture-radius`.
    public var optionPictureCornerRadius: CGFloat

    /// Placeholder fill of a thumbnail: shown until its picture loads, and left
    /// in place if it never does, so a failed load leaves a neutral square
    /// rather than a gap and the rows stay aligned. Once the picture loads the
    /// tile turns transparent, so a picture that does not fill it sits on the
    /// dropdown's own background. `nil` inherits ``shimmerColor``, mirroring
    /// React's `--aia-option-image-bg`, which falls back to the pill fill.
    public var optionImagePlaceholderColor: UIColor?

    /// Color of the trailing `item_count` label. `nil` inherits the row's own
    /// text color — including the selected color while the row is active —
    /// mirroring React's `--aia-option-count-color`, which defaults to
    /// `inherit`.
    public var optionCountColor: UIColor?

    /// Opacity of the trailing `item_count` label, which keeps the count
    /// quieter than the option text it follows. Mirrors React's
    /// `--aia-option-count-opacity`.
    public var optionCountOpacity: CGFloat

    /// The word printed after an option's `item_count` — what is being
    /// counted. The default reads `"12 items"`; a catalog of shoes sets
    /// `.init("sneakers")` or `.init(one: "sneaker", other: "sneakers")`, and
    /// `.numberOnly` leaves the bare number. Mirrors React's
    /// `--aia-option-count-unit` / `--aia-option-count-unit-one` pair, where
    /// the unit is likewise the view's to name rather than a render option.
    public var optionCountUnit: SuggestionOption.ItemCountUnit

    /// Point size of an icon row's SF Symbol in a grid where other rows carry
    /// a picture — the row keeps the picture's column, and a glyph at its
    /// one-text-line size would look lost beside the tiles. `nil` draws it at
    /// 1.5× the scaled option font (21pt at the stock 14pt option font), so it
    /// still follows Dynamic Type. Capped at ``optionImageSize`` so the glyph
    /// never spills out of the column it centres in. Grids without pictures
    /// are unaffected. Mirrors React's `--aia-option-tile-icon-size`.
    public var optionTileIconSize: CGFloat?

    /// Fill of the location search field (a location parameter answered by
    /// searching places). `nil` uses ``optionSelectedTextColor`` at 6%.
    /// Mirrors React's `--aia-location-field-bg`.
    public var locationFieldBackgroundColor: UIColor?

    /// Corner radius of the location search field. Mirrors React's
    /// `--aia-location-field-radius` (10px).
    public var locationFieldCornerRadius: CGFloat

    /// Font of the location field's text and of each place's name. `nil` uses
    /// ``optionFont``, else ``font``. Scaled for Dynamic Type like the options.
    /// Mirrors React's `--aia-location-font-size`.
    public var locationFont: UIFont?

    /// Fill of the highlighted (or pressed) place row. `nil` uses
    /// ``optionSelectedTextColor`` at 8%. Mirrors React's
    /// `--aia-location-row-bg-highlighted`.
    public var locationHighlightedRowBackgroundColor: UIColor?

    /// Number of columns in the dropdown grid. Clamped to `>= 1` by the grid.
    public var columns: Int

    /// Master switch for all SDK animations — the selection streak, shimmer,
    /// dropdown open/close fades, and option press effects. When `false`, views
    /// render final state with no transitions. ANDed with the system Reduce
    /// Motion setting at runtime, which always wins (see `animationsEnabled`).
    public var animations: Bool

    /// Dynamic Type cap for dropdown option text. Option fonts
    /// scale with the user's content size category via `UIFontMetrics` up to
    /// this category and no further. Defaults to `.accessibilityExtraLarge`
    /// (SwiftUI's `.accessibility3`).
    public var maximumContentSizeCategory: UIContentSizeCategory

    /// Fill of a ticked multi-select checkbox (the Done buttons use
    /// `doneBackgroundColor`). Mirrors the web's `--aia-confirm-bg`: a near-black grey on
    /// light, a soft grey on dark (never a glaring white).
    public var confirmBackgroundColor: UIColor = DefaultPalette.confirmBackground

    /// The confirm fill while pressed. Mirrors `--aia-confirm-bg-hover`.
    public var confirmPressedBackgroundColor: UIColor = DefaultPalette.confirmPressedBackground

    /// The checkbox tick, drawn on `confirmBackgroundColor`.
    /// Mirrors `--aia-confirm-color`: white on light, black on dark.
    public var confirmTextColor: UIColor = DefaultPalette.confirmText

    /// Border of an unticked multi-select checkbox (a ticked box uses
    /// `confirmBackgroundColor`). `nil` uses ``optionTextColor`` at 65%, so the
    /// box stays visible when ``dropdownBorderColor`` is faint or clear.
    /// Mirrors the web's `--aia-checkbox-border`.
    public var checkboxBorderColor: UIColor?

    /// Fill of a picker's Done button (multi-select and time picker). Mirrors
    /// the web's `--aia-done-bg`: a soft blue-gray on light, the confirm grey
    /// on dark.
    public var doneBackgroundColor: UIColor = DefaultPalette.doneBackground

    /// The Done button's fill while pressed. Mirrors `--aia-done-bg-hover`.
    public var donePressedBackgroundColor: UIColor = DefaultPalette.donePressedBackground

    /// The Done label. Mirrors `--aia-done-color`: dark navy on light, black on
    /// dark.
    public var doneTextColor: UIColor = DefaultPalette.doneText

    /// Text color of the highlighted / selected dropdown option (and its icon).
    /// Mirrors React's `--aia-option-color-selected`.
    public var optionSelectedTextColor: UIColor

    /// Background fill of the highlighted / selected dropdown option. With
    /// animations on it fades in/out on press; with them off it applies
    /// instantly. Mirrors React's `--aia-option-bg`.
    public var optionHighlightBackgroundColor: UIColor

    /// Background of the option the typed text is heading toward — the row
    /// whose text starts with what's been typed so far. It lifts (this fill,
    /// medium weight) while every other row dims, so the choice locks in
    /// before the word is finished. Defaults to `#F3F4F6` on light.
    public var optionMatchBackgroundColor: UIColor

    /// Resting text color of the pill bar's "skip" button. Deliberately quiet
    /// chrome — it must read as an escape hatch, not as another parameter — so
    /// it follows React's `--aia-skip-color` (`#505050`) rather than the pill
    /// ink. On press it brightens to ``pillTextColor`` over a
    /// ``optionHighlightBackgroundColor`` fill, mirroring React's `:hover`
    /// rule, which derives both from the same two tokens.
    public var skipButtonTextColor: UIColor

    /// Color of the text caret in the input. Mirrors React's `--aia-caret-color`,
    /// which defaults to the written-text color.
    public var caretColor: UIColor

    /// Background color of the built-in default submit button. Mirrors React's
    /// `--aia-submit-bg`. Ignored when a custom submit button is supplied.
    public var submitButtonBackgroundColor: UIColor

    /// Glyph (foreground) color of the built-in default submit button. Mirrors
    /// React's `--aia-submit-color`. Ignored when a custom submit button is supplied.
    public var submitButtonForegroundColor: UIColor

    /// Fill of the built-in submit button while the query isn't ready yet
    /// (`controller.isReady == false`). Once it is, the button eases to
    /// ``submitButtonBackgroundColor`` and scales up slightly. Defaults to a
    /// quiet `#F1F2F4` on light.
    public var submitButtonIdleBackgroundColor: UIColor

    /// Glyph color of the built-in submit button while the query isn't ready
    /// (see ``submitButtonIdleBackgroundColor``). Defaults to `#9A9DA5`.
    public var submitButtonIdleForegroundColor: UIColor

    /// Font for pill chips. `nil` (the default) makes each chip follow the
    /// container it renders in — inline pills track the input's `font`, the
    /// dropdown pill bar tracks the dropdown's option font — so a chip always
    /// matches the text around it. Set a font to pin one explicit pill size in
    /// both places. Mirrors React's `--aia-pill-font-size`.
    public var pillFont: UIFont?

    /// Font for dropdown option cells. Defaults to a 16pt Dynamic-Type-scaled
    /// system font matching the input text (and the dropdown pills, which follow
    /// it); `nil` falls back to `font`. Mirrors React's `--aia-option-font-size`.
    public var optionFont: UIFont?

    /// How the dropdown (and input) surface is rendered — a solid fill or system
    /// Liquid Glass. Mirrors React's dropdown "Bg type" (Solid / Glass).
    public var dropdownSurface: DropdownSurface

    /// Extra spacing between wrapped lines in the input, in points. Gives inline
    /// pills on stacked lines breathing room so a pill above and a pill below
    /// don't nearly touch.
    public var lineSpacing: CGFloat

    /// Corner radius of the highlighted / selected option's fill (and the press
    /// streak). Distinct from `pillCornerRadius` — the design system rounds the
    /// option highlight at 4pt while pills use their own rounded-rectangle radius.
    public var optionCornerRadius: CGFloat

    /// Vertical padding above and below each dropdown option's text (and its
    /// highlight fill), in points — the text-to-text gap between adjacent
    /// options is twice this. A row's height is its option's line count × the
    /// option font's line height, plus twice this value.
    public var optionVerticalPadding: CGFloat

    /// SF Symbol name rendered at the trailing edge of the *last* option row
    /// of every suggestion (after the tag, far right). `nil` (the default)
    /// renders nothing. iOS-only appearance extra — no React counterpart.
    public var lastOptionTrailingIcon: String?

    /// Tint for ``lastOptionTrailingIcon``. `nil` (the default) falls back to
    /// `placeholderColor`, matching the tag's muted treatment.
    public var lastOptionTrailingIconColor: UIColor?

    /// Whether the "Powered by Intent-1" footer renders at the dropdown's far
    /// edge (away from the input). Hiding it also releases the scroll band the
    /// option list reserves beneath it, so the card shrinks by the footer's
    /// height.
    public var showBrandFooter: Bool

    /// Font weight of the highlighted / selected option's text — the regular
    /// face is restored on deselect. Applied through the font's descriptor, so
    /// a custom `optionFont` keeps its family. The Mobile frame uses semibold.
    public var optionSelectedFontWeight: UIFont.Weight

    /// Drop shadow cast by the dropdown card (in `.solid` mode; `.glass`
    /// supplies its own depth). `nil` — the default — draws no shadow, so the
    /// card sits flat on the page like the web SDK's. `Shadow.default` is the
    /// Mobile frame's soft `0 8px 12px rgba(0, 0, 0, 0.05)` for callers who
    /// want the old elevation back.
    public var dropdownShadow: Shadow?

    /// Diameter of the built-in circular submit button. Ignored when a custom
    /// submit button is supplied.
    public var submitButtonSize: CGFloat

    /// Horizontal gap between the input text and the submit button (built-in or
    /// custom). Mirrors the React input wrapper's row gap.
    public var submitButtonSpacing: CGFloat

    /// Padding between the input surface's edge and its content (text, pills,
    /// and the submit button).
    ///
    /// The `left` inset is also the line the dropdown's content aligns to (see
    /// ``optionLeadingInset``), and it is applied with a floor (currently `5pt`): the
    /// dropdown's own card padding cannot go below zero, so a tighter field
    /// would pull the typed text left of the options — the misalignment the
    /// derivation exists to prevent. The stored value is whatever you set; only
    /// the applied margin floors.
    public var inputInsets: UIEdgeInsets

    /// Vertical gap between the input and the dropdown, in points. Mirrors
    /// React's dropdown margin.
    public var dropdownGap: CGFloat

    /// Master switch for the SDK's haptic feedback (the light selection tick on
    /// a completed-param promotion). Independent of `animations`, so Reduce
    /// Motion can disable the visuals while the haptic cue stays.
    public var haptics: Bool

    // MARK: - Product strip

    /// Width of a product card in the dropdown's product strip. The card's
    /// square image tile derives from it, so a wider card grows the picture
    /// too. Mirrors the web's `--aia-product-card-width` (116px).
    public var productCardWidth: CGFloat = 116

    /// Corner radius of a product card's pressed fill — the web's 10px.
    public var productCardCornerRadius: CGFloat = 10

    /// Fill of a pressed product card. The web paints it on hover
    /// (`--aia-product-bg-active`); a touch surface shows it while the finger
    /// is down.
    public var productCardHighlightBackgroundColor: UIColor = DefaultPalette.optionHighlight

    /// Corner radius of a product card's image tile — the web's 8px. A loaded
    /// picture that is taller than wide is rounded on its own corners too.
    public var productImageCornerRadius: CGFloat = 8

    /// Fill of a product card's image tile while its picture loads, and behind
    /// the "no picture" placeholder. `nil` (the default) uses ``shimmerColor``,
    /// as the web's `--aia-product-media-bg` falls back to the skeleton color.
    public var productImageBackgroundColor: UIColor?

    /// Color of a product card's title — the web's `--aia-product-title-color`,
    /// which follows the selected-option color.
    public var productTitleColor: UIColor = DefaultPalette.optionSelected

    /// Color of a product card's price; the struck price before a markdown
    /// draws in it at 60% opacity. The web's `--aia-product-price-color`.
    public var productPriceColor: UIColor = DefaultPalette.optionSelected

    /// Color of a product card's vendor line and of the strip's section label —
    /// the web's `--aia-product-vendor-color` / `--aia-products-label-color`,
    /// which follow the option color.
    public var productVendorColor: UIColor = DefaultPalette.optionText

    /// A product card's title font — the web's 12px.
    public var productTitleFont: UIFont = DefaultTypography.productTitle

    /// A product card's price font — the web's 11px at weight 500.
    public var productPriceFont: UIFont = DefaultTypography.productPrice

    /// A product card's vendor font — the web's 10px.
    public var productVendorFont: UIFont = DefaultTypography.productVendor

    /// The strip's section label font ("Best match") — the web's 11px at
    /// weight 500.
    public var productSectionLabelFont: UIFont = DefaultTypography.productSectionLabel

    /// Fill of the "Sold out" badge over an unavailable product's picture — the
    /// web's `--aia-product-badge-bg`, a light chip that reads on any photo.
    public var productBadgeBackgroundColor: UIColor = DefaultPalette.productBadgeBackground

    /// Text color of the "Sold out" badge — the web's `--aia-product-badge-color`.
    public var productBadgeTextColor: UIColor = DefaultPalette.productBadgeText

    /// The title initial a product tile shows under
    /// `productImageFallback: .initial` — the web's 24px at weight 600. It
    /// shrinks to fit a smaller tile (a list row's thumbnail) rather than
    /// following Dynamic Type: it stands in for a picture, and VoiceOver reads
    /// the title instead.
    public var productInitialFont: UIFont = DefaultTypography.productInitial

    /// The tallest the product list gets under `productsLayout: .list` before
    /// it scrolls — the web's `--aia-product-list-max-height` (320px).
    public var productListMaxHeight: CGFloat = 320

    /// Side of a list row's square thumbnail under `productsLayout: .list` —
    /// the web's `--aia-product-list-media-size` (44px).
    public var productListImageSize: CGFloat = 44

    /// Fill of the "Sold out" banner across a list row's thumbnail — the web's
    /// `--aia-product-badge-list-bg`, a dark scrim: a light banner at a tile's
    /// edge would merge with a light panel and read as a cropped photo.
    public var productListBadgeBackgroundColor: UIColor = DefaultPalette.productListBadgeBackground

    /// Text color of the "Sold out" banner in a list row — the web's
    /// `--aia-product-badge-list-color`.
    public var productListBadgeTextColor: UIColor = DefaultPalette.productListBadgeText

    /// Resolved product image tile fill — ``productImageBackgroundColor`` when
    /// set, otherwise ``shimmerColor``.
    var resolvedProductImageBackgroundColor: UIColor { productImageBackgroundColor ?? shimmerColor }

    /// Resolved font for inline pills — `pillFont` if set, otherwise the
    /// input's `font` (the container the chips sit in).
    var resolvedInlinePillFont: UIFont { pillFont ?? font }

    /// Resolved font for the dropdown pill bar's chips — `pillFont` if set,
    /// otherwise the dropdown's option font (the container the chips sit in).
    var resolvedDropdownPillFont: UIFont { pillFont ?? resolvedOptionFont }

    /// Resolved font for dropdown options — `optionFont` if set, otherwise `font`.
    var resolvedOptionFont: UIFont { optionFont ?? font }

    /// Resolved font for free-typed text and the placeholder — `font` at
    /// `writtenTextFontWeight` when set, otherwise `font` unchanged.
    var resolvedWrittenTextFont: UIFont {
        guard let writtenTextFontWeight else { return font }
        // Merge into the existing traits so a custom font's symbolic traits
        // (italic, for example) survive the weight change.
        let existing = font.fontDescriptor.object(forKey: .traits)
        var traits = existing as? [UIFontDescriptor.TraitKey: Any] ?? [:]
        traits[.weight] = writtenTextFontWeight
        let descriptor = font.fontDescriptor.addingAttributes([.traits: traits])
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    /// `animations` ANDed with the system Reduce Motion setting. Every
    /// animation gate reads this, never `animations` directly, so Reduce
    /// Motion always wins. Read it from your own code to keep custom effects
    /// in step with the SDK's.
    public var animationsEnabled: Bool {
        animations && !UIAccessibility.isReduceMotionEnabled
    }

    /// `resolvedOptionFont` scaled for Dynamic Type against `traitCollection`'s
    /// content size category, clamped at `maximumContentSizeCategory`.
    /// The grid derives its fixed row height from the same call,
    /// so cell text and row sizing can never disagree.
    func scaledOptionFont(for traitCollection: UITraitCollection) -> UIFont {
        scaledFont(resolvedOptionFont, for: traitCollection)
    }

    /// `base` at `traitCollection`'s content size category, clamped at
    /// `maximumContentSizeCategory` — the option font's rule, shared with the
    /// product strip's fonts.
    func scaledFont(_ base: UIFont, for traitCollection: UITraitCollection) -> UIFont {
        let current = traitCollection.preferredContentSizeCategory
        let clamped = current > maximumContentSizeCategory ? maximumContentSizeCategory : current
        let traits = UITraitCollection(preferredContentSizeCategory: clamped)

        // Known unscaled references preserve UIKit's font rounding without re-scaling a metrics product.
        let metrics = UIFontMetrics(forTextStyle: .body)
        if let reference = DefaultTypography.reference(for: base) {
            return metrics.scaledFont(for: reference, compatibleWith: traits)
        }

        // A `preferredFont(forTextStyle:)` re-resolves from its text style.
        // Guard the prefix: `.textStyle` reads the descriptor's usage attribute,
        // which plain system fonts also carry with non-style values like
        // "CTFontRegularUsage" — `preferredFont(forTextStyle:)` answers those
        // with its 12pt fallback. Only genuine text styles re-resolve.
        if let styleRaw = base.fontDescriptor.fontAttributes[.textStyle] as? String,
           styleRaw.hasPrefix("UICTFontTextStyle") {
            return UIFont.preferredFont(
                forTextStyle: UIFont.TextStyle(rawValue: styleRaw),
                compatibleWith: traits
            )
        }
        // Any other already-scaled font (a consumer-supplied `UIFontMetrics`
        // product) shouldn't gain the metric twice. Pass it through — it still
        // tracks Dynamic Type via the views, just without the clamp. Best-effort:
        // the stamp doesn't survive every path (e.g. an NSKeyedArchiver round
        // trip drops it), which is why the fallback below must never throw.
        if base.fontDescriptor.fontAttributes[Self.sizeCategoryAttribute] != nil {
            return base
        }
        // Scale the point size through the body metric. `scaledValue(for:)`
        // (unlike `scaledFont(for:)`) accepts any font: UIKit marks metrics
        // products internally — beyond the descriptor stamp above — and
        // `scaledFont` throws on them even when the stamp is absent.
        return base.withSize(metrics.scaledValue(for: base.pointSize, compatibleWith: traits))
    }

    /// Descriptor attribute `UIFontMetrics` stamps on its scaled fonts — the
    /// detection seam for "already scaled, don't re-scale".
    private static let sizeCategoryAttribute =
        UIFontDescriptor.AttributeName(rawValue: "NSCTFontSizeCategoryAttribute")

    /// Emphases applied to completed params in the input. Combinable — an
    /// empty set renders them as plain text.
    public struct CompletedParamEmphasis: OptionSet, Sendable, Hashable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// Figma "RichTextPill": a faint `completedParamBackgroundColor` chip
        /// fill behind the param's text, with horizontal room reserved around
        /// each param so adjacent chips read as distinct.
        public static let highlight = CompletedParamEmphasis(rawValue: 1 << 0)

        /// Semibold text — the React SDK's `strong` weight (600).
        public static let bold = CompletedParamEmphasis(rawValue: 1 << 1)
    }

    /// How a pill's outline is stroked.
    public enum PillBorderStyle: Sendable, Equatable, Hashable {
        /// A dashed outline — the Figma "ParamPill" default.
        case dashed
        /// A continuous, unbroken outline.
        case solid
        /// No outline at all. With a clear `pillBackgroundColor` (the default)
        /// the pill is plain text; its text then aligns to the option column
        /// (there's no border edge to align instead).
        case none
    }

    /// How the dropdown surface is rendered.
    public enum DropdownSurface: Sendable, Equatable, Hashable {
        /// A solid fill using `dropdownBackgroundColor`.
        case solid
        /// System Liquid Glass (iOS 26+), falling back to a system blur material
        /// on earlier versions. The material provides the surface, so
        /// `dropdownBackgroundColor` applies only in `.solid` mode.
        case glass
    }

    /// A drop shadow under a surface, in `CALayer` terms.
    public struct Shadow: Sendable, Equatable {
        /// Shadow color, opacity included — the design tokens fold the shadow's
        /// alpha into the color (React's `--aia-dropdown-shadow` rgba), so the
        /// layer renders it at full `shadowOpacity`.
        public var color: UIColor

        /// Offset of the shadow from the surface, in points. The default casts
        /// straight down.
        public var offset: CGSize

        /// `CALayer.shadowRadius`-style blur. Note the unit difference from the
        /// web tokens: a CSS `box-shadow` blur reads roughly twice Core
        /// Animation's Gaussian radius, so the design system's 12px blur is the
        /// 6pt default here.
        public var radius: CGFloat

        public init(color: UIColor, offset: CGSize, radius: CGFloat) {
            self.color = color
            self.offset = offset
            self.radius = radius
        }

        /// The Mobile frame's `0 8px 12px rgba(0, 0, 0, 0.05)`. Not applied
        /// by default (the card is flat); assign it to `dropdownShadow` to
        /// opt back in.
        public static let `default` = Shadow(
            color: DefaultPalette.shadow,
            offset: CGSize(width: 0, height: 8),
            radius: 6
        )
    }

    /// Memberwise initializer. Every parameter defaults to its stock value, so
    /// callers override only the tokens they care about. The defaults are the
    /// single source of truth for `.default`, which is just a no-arg call.
    public init(
        font: UIFont = DefaultTypography.text,
        maxInputLines: Int? = 5,
        textColor: UIColor = DefaultPalette.text,
        placeholderColor: UIColor = DefaultPalette.placeholder,
        startingHintColor: UIColor = DefaultPalette.startingHint,
        pillBackgroundColor: UIColor = .clear,
        pillBorderColor: UIColor = DefaultPalette.pillBorder,
        pillBorderWidth: CGFloat = 1,
        pillBorderStyle: PillBorderStyle = .solid,
        pillTextColor: UIColor = DefaultPalette.pillText,
        completedParamEmphasis: CompletedParamEmphasis = .highlight,
        completedParamBackgroundColor: UIColor = DefaultPalette.completedPill,
        completedParamActiveBackgroundColor: UIColor = DefaultPalette.completedPillActive,
        completedParamCornerRadius: CGFloat = 6,
        pillCornerRadius: CGFloat = 6,
        dropdownCornerRadius: CGFloat = 6,
        dropdownMaxHeight: CGFloat? = nil,
        maxVisibleOptionRows: Int? = 5,
        optionLeadingInset: CGFloat? = nil,
        dropdownBackgroundColor: UIColor = DefaultPalette.surface,
        inputBackgroundColor: UIColor = DefaultPalette.surface,
        inputBorderColor: UIColor = DefaultPalette.border,
        dropdownBorderColor: UIColor = DefaultPalette.dropdownBorder,
        optionTextColor: UIColor = DefaultPalette.optionText,
        shimmerColor: UIColor = DefaultPalette.shimmer,
        columns: Int = 1,
        animations: Bool = true,
        maximumContentSizeCategory: UIContentSizeCategory = .accessibilityExtraLarge,
        optionSelectedTextColor: UIColor = DefaultPalette.optionSelected,
        optionHighlightBackgroundColor: UIColor = DefaultPalette.optionHighlight,
        skipButtonTextColor: UIColor = DefaultPalette.skipButtonText,
        caretColor: UIColor = DefaultPalette.text,
        submitButtonBackgroundColor: UIColor = DefaultPalette.submitBackground,
        submitButtonForegroundColor: UIColor = DefaultPalette.submitForeground,
        pillFont: UIFont? = nil,
        optionFont: UIFont? = DefaultTypography.small,
        dropdownSurface: DropdownSurface = .solid,
        inputBorderWidth: CGFloat = 0.8,
        dropdownBorderWidth: CGFloat = 0,
        lineSpacing: CGFloat = 9,
        optionCornerRadius: CGFloat = 4,
        submitButtonSize: CGFloat = 28,
        inputInsets: UIEdgeInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
        dropdownGap: CGFloat = 6,
        haptics: Bool = true,
        inputCornerRadius: CGFloat = 6,
        submitButtonSpacing: CGFloat = 12,
        dropdownShadow: Shadow? = nil,
        optionVerticalPadding: CGFloat = 9.75,
        showBrandFooter: Bool = false,
        optionSelectedFontWeight: UIFont.Weight = .semibold,
        completedParamTextColor: UIColor? = DefaultPalette.completedPillText,
        completedParamHorizontalPadding: CGFloat = 7,
        completedParamVerticalPadding: CGFloat = 2.5,
        showsInactivePillBorders: Bool = false,
        completedParamShimmerColor: UIColor? = nil,
        dateRangeStartPrompt: String = "Select the start date",
        dateRangeEndPrompt: String = "Select the end date",
        dateRangeStartButtonTitle: String = "Use start date",
        dateRangeEndButtonTitle: String = "Use end date",
        mode: Mode = .auto,
        writtenTextFontWeight: UIFont.Weight? = nil,
        optionImageSize: CGFloat = 40,
        optionImageCornerRadius: CGFloat = 12,
        optionImageSpacing: CGFloat = 12,
        optionImagePlaceholderColor: UIColor? = nil,
        optionPictureCornerRadius: CGFloat = 6,
        optionCountColor: UIColor? = nil,
        optionCountOpacity: CGFloat = 0.6,
        optionCountUnit: SuggestionOption.ItemCountUnit = .default,
        optionTileIconSize: CGFloat? = nil,
        optionMatchBackgroundColor: UIColor = DefaultPalette.optionMatch,
        submitButtonIdleBackgroundColor: UIColor = DefaultPalette.submitIdleBackground,
        submitButtonIdleForegroundColor: UIColor = DefaultPalette.submitIdleForeground,
        locationFieldBackgroundColor: UIColor? = nil,
        locationFieldCornerRadius: CGFloat = 10,
        locationFont: UIFont? = nil,
        locationHighlightedRowBackgroundColor: UIColor? = nil
    ) {
        self.mode = mode
        self.optionMatchBackgroundColor = optionMatchBackgroundColor
        self.submitButtonIdleBackgroundColor = submitButtonIdleBackgroundColor
        self.submitButtonIdleForegroundColor = submitButtonIdleForegroundColor
        self.font = font
        self.writtenTextFontWeight = writtenTextFontWeight
        self.maxInputLines = maxInputLines
        self.textColor = textColor
        self.placeholderColor = placeholderColor
        self.startingHintColor = startingHintColor
        self.pillBackgroundColor = pillBackgroundColor
        self.pillBorderColor = pillBorderColor
        self.pillBorderWidth = pillBorderWidth
        self.pillBorderStyle = pillBorderStyle
        self.pillTextColor = pillTextColor
        self.completedParamEmphasis = completedParamEmphasis
        self.completedParamBackgroundColor = completedParamBackgroundColor
        self.completedParamActiveBackgroundColor = completedParamActiveBackgroundColor
        self.completedParamCornerRadius = completedParamCornerRadius
        self.pillCornerRadius = pillCornerRadius
        self.dropdownCornerRadius = dropdownCornerRadius
        self.dropdownMaxHeight = dropdownMaxHeight
        self.maxVisibleOptionRows = maxVisibleOptionRows
        self.optionLeadingInset = optionLeadingInset
        self.dropdownBackgroundColor = dropdownBackgroundColor
        self.inputBackgroundColor = inputBackgroundColor
        self.inputBorderColor = inputBorderColor
        self.dropdownBorderColor = dropdownBorderColor
        self.optionTextColor = optionTextColor
        self.shimmerColor = shimmerColor
        self.columns = columns
        self.animations = animations
        self.maximumContentSizeCategory = maximumContentSizeCategory
        self.optionSelectedTextColor = optionSelectedTextColor
        self.optionHighlightBackgroundColor = optionHighlightBackgroundColor
        self.skipButtonTextColor = skipButtonTextColor
        self.caretColor = caretColor
        self.submitButtonBackgroundColor = submitButtonBackgroundColor
        self.submitButtonForegroundColor = submitButtonForegroundColor
        self.pillFont = pillFont
        self.optionFont = optionFont
        self.dropdownSurface = dropdownSurface
        self.inputBorderWidth = inputBorderWidth
        self.dropdownBorderWidth = dropdownBorderWidth
        self.lineSpacing = lineSpacing
        self.optionCornerRadius = optionCornerRadius
        self.submitButtonSize = submitButtonSize
        self.inputInsets = inputInsets
        self.dropdownGap = dropdownGap
        self.haptics = haptics
        self.inputCornerRadius = inputCornerRadius
        self.submitButtonSpacing = submitButtonSpacing
        self.dropdownShadow = dropdownShadow
        self.optionVerticalPadding = optionVerticalPadding
        self.showBrandFooter = showBrandFooter
        self.optionSelectedFontWeight = optionSelectedFontWeight
        self.completedParamTextColor = completedParamTextColor
        self.completedParamHorizontalPadding = completedParamHorizontalPadding
        self.completedParamVerticalPadding = completedParamVerticalPadding
        self.showsInactivePillBorders = showsInactivePillBorders
        self.completedParamShimmerColor = completedParamShimmerColor
        self.dateRangeStartPrompt = dateRangeStartPrompt
        self.dateRangeEndPrompt = dateRangeEndPrompt
        self.dateRangeStartButtonTitle = dateRangeStartButtonTitle
        self.dateRangeEndButtonTitle = dateRangeEndButtonTitle
        self.optionImageSize = optionImageSize
        self.optionImageCornerRadius = optionImageCornerRadius
        self.optionImageSpacing = optionImageSpacing
        self.optionImagePlaceholderColor = optionImagePlaceholderColor
        self.optionPictureCornerRadius = optionPictureCornerRadius
        self.optionCountColor = optionCountColor
        self.optionCountOpacity = optionCountOpacity
        self.optionCountUnit = optionCountUnit
        self.optionTileIconSize = optionTileIconSize
        self.locationFieldBackgroundColor = locationFieldBackgroundColor
        self.locationFieldCornerRadius = locationFieldCornerRadius
        self.locationFont = locationFont
        self.locationHighlightedRowBackgroundColor = locationHighlightedRowBackgroundColor
    }

    /// Resolved completed-param chip text color — `completedParamTextColor`
    /// when set, otherwise `textColor`.
    var resolvedCompletedParamTextColor: UIColor { completedParamTextColor ?? textColor }

    /// Resolved thumbnail placeholder fill — `optionImagePlaceholderColor`
    /// when set, otherwise `shimmerColor`.
    var resolvedOptionImagePlaceholderColor: UIColor { optionImagePlaceholderColor ?? shimmerColor }

    /// The stock appearance. Design-system Mobile-frame tokens (16pt input /
    /// 14pt option Dynamic-Type-scaled fonts, 6pt input + dropdown
    /// corners, no dropdown stroke or shadow, single option column), animations on —
    /// i.e. the `init` defaults.
    public static let `default` = AIAutocompleteAppearance()
}

// MARK: - Default typography

/// The stock fonts, sized per the Mobile frame: 16pt for input text and
/// completed params, and 16pt for dropdown options — both wrapped in
/// `UIFontMetrics` so they still scale with the user's Dynamic Type setting.
/// Shared instances for the same `Equatable`-stability reason as
/// `DefaultPalette` below.
///
/// `@usableFromInline` (not `public`) for the same reason as `DefaultPalette`:
/// named in the public memberwise initializer's default-argument values, which
/// the library-evolution interface serializes.
@usableFromInline
enum DefaultTypography {
    /// The unscaled 16pt reference `text` derives from. Kept so
    /// `scaledOptionFont(for:)` can re-resolve the stock font at a *specific*
    /// (clamped) content size category — `UIFontMetrics` throws when asked to
    /// re-scale an already-scaled font.
    @usableFromInline static let textReference = UIFont.systemFont(ofSize: 16)

    /// Input text + completed params.
    @usableFromInline static let text =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: textReference)

    /// The unscaled 14pt reference `small` derives from — see `textReference`.
    @usableFromInline static let smallReference = UIFont.systemFont(ofSize: 14)

    /// Dropdown options, sized to match the input font. The dropdown's pill
    /// chips follow it via the container fallback; inline pills follow `text`.
    @usableFromInline static let small =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: smallReference)

    /// Product card title — the web's 12px.
    @usableFromInline static let productTitleReference = UIFont.systemFont(ofSize: 12)
    @usableFromInline static let productTitle =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productTitleReference)

    /// Product card price — the web's 11px at weight 500.
    @usableFromInline static let productPriceReference = UIFont.systemFont(ofSize: 11, weight: .medium)
    @usableFromInline static let productPrice =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productPriceReference)

    /// Product card vendor line — the web's 10px.
    @usableFromInline static let productVendorReference = UIFont.systemFont(ofSize: 10)
    @usableFromInline static let productVendor =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productVendorReference)

    /// The product strip's section label — the web's 11px at weight 500.
    @usableFromInline static let productSectionLabelReference = UIFont.systemFont(ofSize: 11, weight: .medium)
    @usableFromInline static let productSectionLabel =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productSectionLabelReference)

    /// The "Sold out" badge — the web's 9px at weight 600.
    static let productBadgeReference = UIFont.systemFont(ofSize: 9, weight: .semibold)
    static let productBadge =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productBadgeReference)

    /// A product tile's title initial — the web's 24px at weight 600.
    @usableFromInline static let productInitial = UIFont.systemFont(ofSize: 24, weight: .semibold)

    /// The "Sold out" banner in a list row — the web's 7px at weight 600.
    static let productListBadgeReference = UIFont.systemFont(ofSize: 7, weight: .semibold)
    static let productListBadge =
        UIFontMetrics(forTextStyle: .body).scaledFont(for: productListBadgeReference)

    /// The unscaled reference a stock scaled font was built from, so it can be
    /// re-scaled at a specific (clamped) size category; `nil` for any other font.
    static func reference(for font: UIFont) -> UIFont? {
        references.first { $0.scaled == font }?.reference
    }

    private static let references: [(scaled: UIFont, reference: UIFont)] = [
        (text, textReference), (small, smallReference),
        (productTitle, productTitleReference), (productPrice, productPriceReference),
        (productVendor, productVendorReference), (productSectionLabel, productSectionLabelReference),
        (productBadge, productBadgeReference), (productListBadge, productListBadgeReference)
    ]
}

// MARK: - Default palette

/// The stock light/dark color tokens, mirroring the React SDK's two palettes in
/// `appearance.css`. Held as shared instances (not rebuilt per `init` call) so
/// the memberwise-init defaults are identity-equal to `.default`'s — which keeps
/// `AIAutocompleteAppearance`'s synthesized `Equatable` stable (two distinct
/// dynamic `UIColor`s never compare equal even with identical closures).
///
/// `@usableFromInline` (not `public`): these are named in the public memberwise
/// initializer's default-argument values, which a library-evolution module
/// serializes — so the symbols must be visible to the generated interface
/// without becoming public API surface.
@usableFromInline
enum DefaultPalette {
    /// Free-typed text + completed params — the Mobile frame's `--text-primary`:
    /// black on light, white on dark.
    @usableFromInline static let text = UIColor.aiaDynamic(light: .aia(0, 0, 0), dark: .aia(255, 255, 255))
    /// Placeholder / muted text — the Mobile frame's `#b0b0b0` (neutral-700)
    /// on light; React's dark `--aia-color-text-muted` on dark.
    @usableFromInline static let placeholder = UIColor.aiaDynamic(light: .aia(176, 176, 176), dark: .aia(193, 196, 203))
    /// The starting hint — JS `--aia-hint-color: #999` on light, the muted
    /// text color on dark.
    @usableFromInline static let startingHint = UIColor.aiaDynamic(
        light: .aia(153, 153, 153), dark: .aia(193, 196, 203))
    /// Pill chip outline (the active param's capsule) — a mid gray that reads
    /// as "an empty slot awaiting an answer" against the solid completed chip,
    /// lifted slightly on dark so it clears the black surface.
    @usableFromInline static let pillBorder = UIColor.aiaDynamic(
        light: .aia(128, 128, 128), dark: .aia(154, 154, 154))
    /// "skip" button ink — React's `--aia-skip-color` `#505050` on light; the
    /// muted text tone on dark, where `#505050` would sink into the surface.
    @usableFromInline static let skipButtonText = UIColor.aiaDynamic(
        light: .aia(80, 80, 80), dark: .aia(193, 196, 203))
    /// Pill chip text — matches the option text (the chip labels head the
    /// options they filter, and share their ink).
    @usableFromInline static let pillText = UIColor.aiaDynamic(light: .aia(26, 27, 29), dark: .aia(231, 231, 231))
    /// Completed-param chip fill: a solid high-contrast capsule — black on
    /// light, white on dark — so a filled answer reads as settled against the
    /// typed text. (`completedPillText` carries the inverse ink.)
    @usableFromInline static let completedPill = UIColor.aiaDynamic(
        light: .aia(0, 0, 0), dark: .aia(255, 255, 255))
    /// Completed-param chip fill while re-editing — the solid fill lifted
    /// toward the surface so the chip under re-edit reads as active without
    /// losing its ink's contrast (light stays just dark enough for the white
    /// chip text to clear ~4.5:1).
    @usableFromInline static let completedPillActive = UIColor.aiaDynamic(
        light: .aia(115, 115, 115), dark: .aia(178, 178, 178))
    /// Completed-param chip text — the inverse of `completedPill`'s solid fill.
    @usableFromInline static let completedPillText = UIColor.aiaDynamic(
        light: .aia(255, 255, 255), dark: .aia(0, 0, 0))
    /// Input + dropdown surface — React `--aia-surface` (white on light, black on dark).
    @usableFromInline static let surface = UIColor.aiaDynamic(light: .aia(255, 255, 255), dark: .aia(0, 0, 0))
    /// Input border — `--border-strong`: the Mobile frame's `#bdbdbd`
    /// (neutral-750) on light; a whisper-dark `#262626` on dark — barely a
    /// step off the black surface, so the field reads by its shape rather
    /// than a visible outline.
    @usableFromInline static let border = UIColor.aiaDynamic(light: .aia(189, 189, 189), dark: .aia(38, 38, 38))
    /// Dropdown border — the Mobile frame's `--border-default`: faint `#d8dbe0`
    /// on light (the card separates via its shadow, not its edge), `#333539`
    /// (neutral-300) on dark. Both are drawn at half strength (0.5 alpha),
    /// mirroring React's move to a half-alpha hairline: the stroke lands
    /// exactly halfway between its own color and the surface behind it, so the
    /// card's edge is crisped rather than outlined in both themes.
    @usableFromInline static let dropdownBorder = UIColor.aiaDynamic(
        light: .aia(216, 219, 224, 0.5), dark: .aia(51, 53, 57, 0.5))
    /// Dropdown shadow — the Mobile frame's `rgba(0, 0, 0, 0.05)`, the same in
    /// both modes (a shadow only darkens).
    @usableFromInline static let shadow = UIColor.aia(0, 0, 0, 0.05)
    /// Dropdown option text — React `--aia-option-color` (bigger + darker than
    /// the small-caps param labels): neutral-150 on light, neutral-900 on dark.
    @usableFromInline static let optionText = UIColor.aiaDynamic(light: .aia(26, 27, 29), dark: .aia(231, 231, 231))
    /// Skeleton / shimmer base — React `--aia-skeleton-bg`. Sits well below the
    /// contrast of the surrounding chrome so the loading bars read as a
    /// placeholder, not as content: light takes `rgba(189,189,189,0.51)` down to
    /// `0.083` — a third of the old `0.25` — while dark is unchanged, stepping
    /// `#333539` (neutral-300) down to `#1a1b1d` (neutral-150). The light value
    /// was lightened alongside the JS token so a screenful of bars reads as an
    /// absence rather than as a block of filled rows.
    @usableFromInline static let shimmer = UIColor.aiaDynamic(
        light: .aia(189, 189, 189, 0.083), dark: .aia(26, 27, 29))
    /// Selected / highlighted option text — React `--aia-option-color-selected`.
    @usableFromInline static let optionSelected = UIColor.aiaDynamic(light: .aia(0, 0, 0), dark: .aia(255, 255, 255))
    /// Highlighted option background — React `--aia-option-bg` on light; on
    /// dark the `#1c1c1c` page-canvas grey, so the selected row reads as the
    /// page color showing through the black card.
    @usableFromInline static let optionHighlight = UIColor.aiaDynamic(
        light: .aia(238, 242, 255), dark: .aia(28, 28, 28))
    /// Picker Done / ticked checkbox fill — web `--aia-confirm-bg`.
    @usableFromInline static let confirmBackground = UIColor.aiaDynamic(
        light: .aia(38, 38, 38), dark: .aia(166, 166, 166))
    /// Pressed Done fill — web `--aia-confirm-bg-hover`.
    @usableFromInline static let confirmPressedBackground = UIColor.aiaDynamic(
        light: .aia(64, 64, 64), dark: .aia(184, 184, 184))
    /// The "Sold out" badge's light chip and dark text — the web's
    /// `rgba(255, 255, 255, 0.94)` / `#1f2328`, the same in both modes so the
    /// chip reads on any photo.
    @usableFromInline static let productBadgeBackground = UIColor.aia(255, 255, 255, 0.94)
    @usableFromInline static let productBadgeText = UIColor.aia(31, 35, 40)
    @usableFromInline static let productListBadgeBackground = UIColor.aia(17, 17, 17, 0.72)
    @usableFromInline static let productListBadgeText = UIColor.white
    /// Done label / checkbox tick — web `--aia-confirm-color`.
    @usableFromInline static let confirmText = UIColor.aiaDynamic(light: .aia(255, 255, 255), dark: .aia(0, 0, 0))
    /// Picker Done fill — web `--aia-done-bg` (dark: the confirm grey).
    @usableFromInline static let doneBackground = UIColor.aiaDynamic(
        light: .aia(228, 232, 240), dark: .aia(166, 166, 166))
    /// Pressed Done fill — web `--aia-done-bg-hover`.
    @usableFromInline static let donePressedBackground = UIColor.aiaDynamic(
        light: .aia(216, 221, 232), dark: .aia(184, 184, 184))
    /// Done label — web `--aia-done-color`.
    @usableFromInline static let doneText = UIColor.aiaDynamic(light: .aia(42, 49, 80), dark: .aia(0, 0, 0))
    /// Live-match option background — the motion spec's `#F3F4F6` row lift.
    @usableFromInline static let optionMatch = UIColor.aiaDynamic(light: .aia(243, 244, 246), dark: .aia(38, 38, 40))
    /// Not-yet-ready submit button fill / glyph (motion spec step 6).
    @usableFromInline static let submitIdleBackground = UIColor.aiaDynamic(
        light: .aia(241, 242, 244), dark: .aia(44, 44, 46))
    @usableFromInline static let submitIdleForeground = UIColor.aiaDynamic(
        light: .aia(154, 157, 165), dark: .aia(142, 142, 147))
    /// Default submit button fill — React `--aia-submit-bg` (black on light, white on dark).
    @usableFromInline static let submitBackground = UIColor.aiaDynamic(light: .aia(0, 0, 0), dark: .aia(255, 255, 255))
    /// Default submit button glyph — React `--aia-submit-color` (white on light, black on dark).
    @usableFromInline static let submitForeground = UIColor.aiaDynamic(light: .aia(255, 255, 255), dark: .aia(0, 0, 0))
}

// Module-internal (not file-private): the design-system color idiom is shared
// with the other views that carry palette values (e.g. the brand footer), so
// the SDK has exactly one way to spell a light/dark token.
extension UIColor {
    /// A light/dark dynamic color from two fixed palettes — the native analogue
    /// of the React SDK keying its two palettes on `prefers-color-scheme`.
    /// Resolves to `dark` under `.dark`, otherwise `light`.
    static func aiaDynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    /// sRGB color from 0–255 components (alpha 0–1), matching the hex/rgba values
    /// in the React SDK's `appearance.css`.
    static func aia(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> UIColor {
        UIColor(red: red / 255, green: green / 255, blue: blue / 255, alpha: alpha)
    }
}
