import AIAutocompleteCore
import UIKit

// The editable surface of Tier 1: a TextKit 2 UITextView that renders the
// controller's `segments` (free text + completed params, the latter chipped as
// Figma "RichTextPill" fills behind their text) and appends the unfilled
// suggestions as inline `PillAttachment` chips (tdb.md §6.1–6.2).
//
// Source of truth is `controller.text`; this view extracts the typed text by
// stripping attachment characters (U+FFFC), so the trailing pills never leak
// into the value sent to the server. Selection / IME / re-edit are routed back
// to the controller through its caret + edit-mode API (§6.5, §7.6).

extension NSAttributedString.Key {
    /// Stamps a completed-param run with its `CompletedParamState.id` so the
    /// chip renderer can find it and `deleteBackward` can detect a backspace into
    /// a completed param and enter re-edit instead of deleting a character.
    static let pillParamID = NSAttributedString.Key("aiAutocomplete.pillParamID")

    /// Stamps an identified-param run with its `IdentifiedParamState.id`, so the
    /// chip renderer can find it. Deliberately a *separate* key from
    /// `.pillParamID`: identified params carry no cached options and are not
    /// re-editable, so the Backspace / tap paths that look for `.pillParamID`
    /// must never see one (a shared key would swallow a Backspace at an
    /// identified run's trailing edge).
    static let identifiedParamID = NSAttributedString.Key("aiAutocomplete.identifiedParamID")

    /// Marks a layout-only space between the typed text and the trailing pills.
    /// It gives the line a whitespace break opportunity there — so a wrap keeps
    /// the caret on the text's line instead of jumping to the wrapped pill — and
    /// is stripped by `extractPlainText`, so it never reaches `controller.text`.
    static let pillSeparator = NSAttributedString.Key("aiAutocomplete.pillSeparator")

    /// Marks the server-suggested placeholder run shown as ghost text while the
    /// input is empty (e.g. "Create a" ahead of the `[type]` pill). Like
    /// `.pillSeparator`, it's a display-only run that `extractPlainText` strips,
    /// so it never reaches `controller.text`.
    static let placeholderGhost = NSAttributedString.Key("aiAutocomplete.placeholderGhost")
}

/// `UITextView` subclass hosting inline pills and chip-backed completed params.
final class PillTextView: UITextView {

    // MARK: - Properties

    let controller: AIAutocompleteController

    var appearance: AIAutocompleteAppearance {
        didSet { renderFromModel() }
    }

    private let observation = ObservationBridge()
    /// Guards the delegate callbacks from re-entering while we apply a
    /// model-driven update (setting `attributedText` fires change/selection
    /// callbacks we must ignore).
    private var isApplyingModelUpdate = false

    /// True while a typing edit applies. UIKit fires the selection callback first, so
    /// it defers to `handleCaretAfterInput` instead of wrongly exiting re-edit.
    private var isProcessingTextChange = false

    /// Whether the most recent render produced a trailing inline pill. Gates the
    /// one-shot bottom-pill reveal in `revealBottomPillIfNeeded`.
    /// Chip (completed + identified param) count at the last render, so a fresh
    /// chip can arm the bottom reveal (see `renderFromModel`).
    private var lastRenderedChipCount = 0
    /// Intrinsic height after the last render, so `easeHeightChange` can tell
    /// when a render moved it.
    var renderedHeight: CGFloat = 0

    /// The unfilled suggestions (pills) from the last render. When this changes a
    /// new pill has appeared / the set shifted, which arms a one-shot reveal so the
    /// bottom-most pill is brought into view. `Suggestion` is `Equatable`.
    private var lastRenderedPills: [Suggestion] = []

    /// Set when the pill set changes; consumed once by `revealBottomPillIfNeeded`
    /// on the next layout pass. A one-shot, NOT a continuous pin — so a freshly
    /// added pill is revealed, but the user can still scroll the field freely
    /// afterward and ordinary typing leaves the scroll position alone.
    private var needsPillReveal = false
    /// Types the placeholder in a character at a time (display state only).
    let placeholderTypewriter = PlaceholderTypewriter()
    /// The empty box's cycling hint, laid over the first line (display only).
    let startingHint = StartingHintView()
    /// The pending hop that restores the hint after a composition; each call
    /// cancels the last, and its weak self needs no deinit.
    var hintRestoreTask: Task<Void, Never>?

    /// Set when the *model* moved the caret (option select, re-edit entry, a
    /// date pick) rather than the user; consumed once by `revealCaretIfNeeded`
    /// on the next layout pass, where the post-swap glyph geometry is settled.
    /// UIKit reveals the insertion point for typed input only, so a
    /// script-placed caret past the `maxInputLines` cap needs revealing here.
    /// Internal rather than private only because the reveal itself lives in
    /// `PillTextView+CaretReveal.swift`.
    var needsCaretReveal = false

    /// A light-band sweep overlaid on the just-promoted param during the
    /// post-promotion window, so a freshly completed param glints. Positioned
    /// over the param's text rect each render; idle (hidden) otherwise.
    private let paramShimmer = TextShimmerView()
    /// The promoted-param id the shimmer is currently playing for, so the sweep
    /// arms once per promotion instead of restarting on every render.
    private var shimmeredParamID: UUID?
    /// Set when a promotion arms the sweep; consumed on the first render where the
    /// param's per-line geometry is laid out, so the line-by-line bands are built
    /// against real rects rather than an empty/zero layout.
    private var pendingShimmerStart = false
    /// Auto-clears `newParamID` 650ms after a promotion (matching React's
    /// shimmer window), which ends the shimmer. Superseded on each new promotion.
    private var newParamClearTask: Task<Void, Never>?

    /// Host view (behind the text) for the completed-param pill fills. Spans the
    /// text view's content; the fills themselves are drawn by the two shape
    /// layers below. Non-interactive — the text reads over the faint chips.
    private let editHighlight = UIView()
    /// Paints the resting Figma "RichTextPill" fill behind every completed param
    /// — one capsule per line fragment, so a param whose text wraps is chipped on
    /// each line rather than only its first.
    private let completedPillsShape = CAShapeLayer()
    /// Paints the stronger fill behind the completed param currently being
    /// re-edited (the hover/tapped state). Layered above `completedPillsShape`.
    private let editHighlightShape = CAShapeLayer()
    /// Paints the chip that just formed (`freshChipID`) on its own layer, so
    /// its fill can fade in over 300 ms (motion spec step 3) without
    /// re-fading the chips already on screen. Same fill as the resting chips.
    let freshChipShape = CAShapeLayer()
    /// The most recently formed chip — drawn on `freshChipShape`.
    var freshChipID: UUID?
    /// Chip ids painted on the last pass, so a newly formed one is detected once.
    var paintedChipIDs: Set<UUID> = []
    // The chip's symmetric horizontal padding is the consumer-tunable
    // `appearance.completedParamHorizontalPadding` (stock 4pt): drawn around the
    // glyphs AND reserved as `.kern` whitespace on the param-facing side of each
    // neighbouring separator (see `makeAttributedText`), so the padded capsules
    // never overlap each other or the surrounding text. Vertical growth comes
    // from `appearance.completedParamVerticalPadding` (stock 0) and expands the
    // capsule into the `lineSpacing` gap — it must stay at or below half of
    // `lineSpacing`, or a wrapped param's chips overlap the line above.
    /// Extra whitespace reserved (via `.kern`) between two adjacent completed-param
    /// capsules, on top of the natural separator width — so back-to-back chips read
    /// as distinctly spaced rather than nearly touching.
    private static let completedPillGap: CGFloat = 0.5
    /// Horizontal padding for the active re-edit capsule when the chip highlight
    /// is off (`.bold` / `.none`). Those modes reserve no room around params, so
    /// the full `completedPillPadding` would run the capsule into the
    /// neighbouring text — this is the pre-chip re-edit highlight's tighter pad.
    private static let reEditTightPadding: CGFloat = 2
    /// This pass's chip icons, keyed by param id (see `PillTextView+CompletedIcons`).
    ///
    /// Built once per render by `renderFromModel` — the only place segments,
    /// appearance or configuration can change the set — and read by BOTH halves
    /// of the feature: the `.kern` room `makeAttributedText` reserves and the
    /// glyphs `updateCompletedPills` draws into it. Sharing the map is what keeps
    /// reservation and drawing from ever disagreeing, and it keeps symbol
    /// resolution out of the post-layout chip re-pin, which runs again on every
    /// layout pass without the segments having changed.
    private var chipIcons: [UUID: UIImage] = [:]

    /// Horizontal padding between the text view's own edge and its text container.
    static let textContainerHorizontalInset: CGFloat = 4
    /// The text container's line-fragment padding — UIKit's stock `5`, left as
    /// the default, which inserts one more gap before the first glyph.
    static let lineFragmentPadding: CGFloat = 5
    /// Leading offset of the *typed text* from this view's own leading edge.
    ///
    /// Added to `appearance.inputInsets.left` this is where the query text
    /// starts inside the input surface — the line the dropdown's content aligns
    /// itself to (see `SuggestionGridView.resolvedOptionLeadingInset(for:)`).
    static let textLeadingOffset: CGFloat = textContainerHorizontalInset + lineFragmentPadding

    // MARK: - Init

    init(controller: AIAutocompleteController, appearance: AIAutocompleteAppearance) {
        self.controller = controller
        self.appearance = appearance

        // TextKit 2: a UITextView is TextKit-2-backed when constructed with a
        // default text container on iOS 16+. Using the (frame:textContainer:)
        // initializer with `nil` opts into the TextKit 2 layout manager.
        super.init(frame: .zero, textContainer: nil)

        delegate = self
        font = appearance.resolvedWrittenTextFont
        textColor = appearance.textColor
        backgroundColor = .clear
        isScrollEnabled = false                 // grow with content (Tier 1)
        textContainerInset = .init(
            top: 6, left: Self.textContainerHorizontalInset,
            bottom: 6, right: Self.textContainerHorizontalInset)
        autocorrectionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        spellCheckingType = .no
        // The input is a single-line query field — multi-line growth comes from
        // wrapping, never literal newlines (`shouldChangeTextIn` turns the
        // return key into submit and flattens pasted line breaks). Surface
        // that on the keyboard: a search key.
        returnKeyType = .search
        adjustsFontForContentSizeCategory = true

        addSubview(paramShimmer)
        addSubview(startingHint)
        editHighlight.isUserInteractionEnabled = false
        editHighlight.isHidden = true
        editHighlight.backgroundColor = .clear
        // Base pills first (bottom), the re-edit fill on top. A param is only ever
        // in one set, so the two paths never overlap — order just keeps intent.
        editHighlight.layer.addSublayer(completedPillsShape)
        editHighlight.layer.addSublayer(freshChipShape)
        editHighlight.layer.addSublayer(editHighlightShape)
        insertSubview(editHighlight, at: 0)
        addPillTapRecognizer()
        startObserving()
        renderFromModel()

        // Re-render on a light/dark flip so colors baked into non-auto-resolving
        // places refresh: the re-edit highlight's `CAShapeLayer.fillColor` (a
        // CGColor snapshot) and the attributed text's foreground colors. Dynamic
        // `UIColor`s on plain view properties (the inline pills' fill/text) already
        // self-resolve; this catches the rest.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PillTextView, _) in
            // The hint's icons bake their tint in; rebuild them in the new style.
            view.startingHint.stop()
            view.renderFromModel()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PillTextView is created programmatically and does not support NSCoding")
    }

    // The ObservationBridge is owned by this view and captures `self` weakly,
    // so it tears down when the view deallocs — no deinit cleanup needed (and
    // a nonisolated deinit can't touch the main-actor bridge anyway).

    // MARK: - Observation & rendering

    private func startObserving() {
        observation.start { [weak self] in
            self?.renderFromModel()
        }
    }

    /// Rebuilds `attributedText` from the controller, preserving the caret, then
    /// refreshes the overlay cues (shimmer + re-edit highlight).
    func renderFromModel() {
        // Read tracked properties so the observation loop re-fires on change.
        // Pills render inline only when `pillPlacement == .inline`. Under
        // `.dropdown` the dropdown's pill bar shows them; under `.hidden` they
        // show nowhere. Either way, suppress the inline attachments by feeding
        // an empty suggestion list — segments (typed text + completed params)
        // and the placeholder ghost still render normally.
        // The traditional autocomplete suggestion only heads the dropdown's options,
        // so it is never an inline pill.
        let pills = controller.configuration.pillPlacement == .inline
            ? Self.unfilledSuggestions(controller.suggestions).filter { !$0.isTraditionalAutocomplete }
            : []
        // The active pill is always the first actionable suggestion (the one the
        // dropdown fills), matching React's renderPills(activePillIndex: 0), and is
        // suppressed while inline-loading. `controller.activeIndex` is the dropdown's
        // keyboard-highlight index — not the active pill — so it is intentionally not
        // used here. `inlineLoading` (tracked) only drives that active/loading state,
        // so read it only when inline pills exist; with none it's dead computation
        // and a needless observation dependency.
        let inlineLoading = pills.isEmpty ? false : controller.inlineLoading
        // Resolve the chip icons once for this pass and hand the same map to the
        // reservation below and to `updateCompletedPills` (which draws from
        // `chipIcons` and never rebuilds it).
        chipIcons = Self.completedIcons(
            in: controller.segments,
            appearance: appearance,
            enabled: controller.configuration.showChipIcons)
        // Only an empty input shows the phrase, so typing drops it at once.
        // Marked text never reaches the controller, so an IME composition
        // leaves `segments` empty and the phrase still typing: a frame then
        // would rewrite the storage under the composition and wipe it. The
        // sequence ends instead, with no redraw.
        let empty = controller.segments.isEmpty
        let hintShown = syncStartingHint(empty: empty, pillsShown: !pills.isEmpty)
        let ghost = placeholderTypewriter.sync(
            empty && !hintShown ? controller.placeholder : nil,
            animated: appearance.animationsEnabled
        ) { [weak self] in
            guard let self else { return }
            guard self.markedTextRange == nil else { return self.placeholderTypewriter.finish() }
            self.renderFromModel()
        }
        let attributed = reservingChipRemoveRoom(in: Self.makeAttributedText(
            segments: controller.segments,
            unfilledSuggestions: pills,
            activeIndex: inlineLoading ? -1 : 0,
            loadingIndex: inlineLoading ? 0 : -1,
            appearance: appearance,
            placeholder: ghost.text,
            placeholderAlpha: ghost.alpha,
            chipIcons: chipIcons
        ))

        let previousCaret = selectedRange
        isApplyingModelUpdate = true
        // Edit the backing storage in place rather than assigning `attributedText`.
        // The `attributedText`/`text` setter resets the selection to the document
        // end (after the trailing pills); once the input is scrollable, that
        // end-selection is revealed for a frame — flashing the caret at the last
        // pill before we restore it, which is the flicker. A `textStorage` edit
        // preserves the selection across the swap, so the caret never visits the
        // document end and there's nothing to flash.
        textStorage.beginEditing()
        textStorage.setAttributedString(attributed)
        textStorage.endEditing()
        // The `attributedText` setter used to reset typing attributes; the storage
        // edit doesn't, so set them explicitly — the next typed character must be
        // plain base text, not inherit bold/pill styling from wherever it lands.
        typingAttributes = [
            .font: appearance.resolvedWrittenTextFont,
            .foregroundColor: appearance.textColor,
            .paragraphStyle: Self.paragraphStyle(lineSpacing: appearance.lineSpacing)
        ]
        // Restore the caret/selection after the storage rebuild. Prefer the
        // controller's explicit caret target (set on option-select / re-edit) as
        // a collapsed caret. With none, preserve the view's prior selection —
        // including an active *ranged* selection (double-tap word-select / drag),
        // which must survive an incidental re-render (e.g. a fetch landing) so
        // selection mode isn't collapsed. Either way, clamp into the typed region
        // (before the trailing pills).
        let textLength = (controller.text as NSString).length
        if let target = controller.caretOffset {
            let clamped = min(max(0, target), textLength)
            let placed = NSRange(location: clamped, length: 0)
            // Arm the caret reveal only when this actually *moves* the caret.
            // The controller also republishes `caretOffset` to echo a caret the
            // user just placed themselves (typing, a tap), and the view already
            // sits there — revealing on those would re-anchor the scroll on
            // every incidental render and fight a manual scroll. A genuine
            // script placement (option select, re-edit entry, a date pick) does
            // differ, and past the `maxInputLines` cap can land off-screen.
            if placed != previousCaret {
                needsCaretReveal = true
            }
            selectedRange = placed
        } else {
            let location = min(max(0, previousCaret.location), textLength)
            let length = min(previousCaret.length, textLength - location)
            selectedRange = NSRange(location: location, length: length)
        }
        isApplyingModelUpdate = false

        // Arm a one-shot reveal only when the pill set actually changes — a new
        // pill appeared, or the set shifted after a selection. That keeps a freshly
        // added pill in view, while ordinary typing (pills unchanged) leaves the
        // scroll alone, so the system's normal caret-follow drives typing and the
        // user can scroll up freely. The reveal runs in `layoutSubviews`, where the
        // capped geometry is final.
        if pills != lastRenderedPills {
            lastRenderedPills = pills
            needsPillReveal = true
        }
        // Also arm it when a chip was just added (a completed or identified
        // param): completing a param can wrap the input to a fresh line, and
        // the system's caret reveal only guarantees the caret's own line rect —
        // leaving the line's descent, the bottom container inset, and the chip
        // capsule's vertical overhang clipped at the input's bottom edge.
        let chipCount = controller.completedParams.count + controller.identifiedParams.count
        if chipCount > lastRenderedChipCount {
            needsPillReveal = true
        }
        lastRenderedChipCount = chipCount
        // Always request a layout pass after the storage swap: the chip capsules
        // (and shimmer) drawn below read glyph geometry that can be stale in the
        // same runloop turn as the swap (`ensureLayout` is necessary, not
        // sufficient), and `layoutSubviews` re-pins both once layout settles.
        // Without this, an edit that changes glyph positions but not the pill
        // set or the intrinsic height — e.g. Backspacing the separator space in
        // front of a completed param, which shifts the param under its already-
        // painted capsule — could keep a mispositioned chip fill indefinitely.
        setNeedsLayout()
        invalidateIntrinsicContentSize()
        updateParamShimmer()
        updateCompletedPills()
        updateCaretVisibility()
        easeHeightChange()
    }

    // MARK: - Height (max-lines cap)

    // The input grows with its content (it doesn't scroll) until that content
    // exceeds `appearance.maxInputLines`; past the cap it stops growing and scrolls
    // internally. For content under the cap this is exactly the prior behavior
    // (`isScrollEnabled == false`, intrinsic height tracks the content); the cap
    // only engages once the content is taller than the limit.

    override var intrinsicContentSize: CGSize {
        // Before the first layout there's no width to measure against — defer to
        // UITextView's own non-scrolling intrinsic size. Safe because scrolling is
        // only ever enabled once content exceeds the cap, which can't happen until
        // a layout pass has given the view a width.
        guard bounds.width > 0 else { return super.intrinsicContentSize }
        let content = fittingContentHeight()
        let height = maxContentHeight.map { min(content, $0) } ?? content
        return CGSize(width: UIView.noIntrinsicMetric, height: height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncScrollState()
        revealBottomPillIfNeeded()
        // After the bottom reveal, so the coarse "show the new pill/chip line"
        // scroll lands first and the caret reveal only corrects when the caret
        // ended up outside the visible box. Usually a no-op: the caret sits just
        // before the trailing pills, which the bottom reveal already shows.
        revealCaretIfNeeded()
        // The promotion sweep starts here, not on the render turn — by the
        // layout pass the input's post-promotion geometry (growth, wrapping) is
        // settled, so the sweep's one-shot band build sees every line the param
        // occupies. Also re-pins the overlay's rects after any reflow. Cheap
        // when no promotion is live (`newParamID == nil` short-circuits to the
        // hide path).
        updateParamShimmer(canStartSweep: true)
        layoutStartingHint()
        // Re-pin the completed-param chips after any reflow. Like the shimmer,
        // the pill geometry can be stale on the same runloop turn as a text
        // storage swap (a just-promoted param may not be laid out yet); redrawing
        // here — once layout is settled — guarantees a fresh chip appears even if
        // its render-turn `lineRects` came back empty. Idempotent and cheap.
        updateCompletedPills()
    }

    /// One-shot: when the pill set changed (a new pill appeared) or a chip was
    /// just added, and the input is scrollable, scroll fully to the content's
    /// bottom — bringing the freshly added pill / chip line completely into
    /// view. Scrolling to the true bottom (including the bottom content inset)
    /// matters: the system's caret reveal only guarantees the caret's line
    /// rect, which leaves the line's descent, the container's bottom inset, and
    /// a chip capsule's vertical overhang clipped at the input's edge.
    ///
    /// Crucially this is NOT a continuous pin: the request (`needsPillReveal`) is
    /// consumed once, so afterward the user can scroll the field freely and the
    /// system's normal caret reveal drives typing. A no-op (request dropped) when
    /// the content already fits; held across a layout where the capped geometry
    /// hasn't settled yet (content not taller than the frame).
    private func revealBottomPillIfNeeded() {
        guard needsPillReveal else { return }
        guard isScrollEnabled else {
            needsPillReveal = false   // everything fits — nothing to reveal
            return
        }
        // The frame may not have shrunk to the cap yet on the pass that enables
        // scrolling; wait for one where the content genuinely overflows so the
        // bottom offset is meaningful.
        guard contentSize.height > bounds.height + 0.5 else { return }
        needsPillReveal = false
        let bottom = contentSize.height + adjustedContentInset.bottom - bounds.height
        let target = max(bottom, -adjustedContentInset.top)
        if abs(contentOffset.y - target) > 0.5 {
            setContentOffset(CGPoint(x: contentOffset.x, y: target), animated: false)
        }
    }

    /// The input-height cap in points for `appearance.maxInputLines`, or `nil` when
    /// the input may grow without bound. One "line" is the input font's line height;
    /// the `lineSpacing` between the `maxLines` lines and the text-container insets
    /// are added so the cap counts whole visible lines as they actually lay out.
    private var maxContentHeight: CGFloat? {
        guard let maxLines = appearance.maxInputLines, maxLines > 0 else { return nil }
        let line = ceil(appearance.font.lineHeight)
        let spacing = appearance.lineSpacing * CGFloat(maxLines - 1)
        return (line * CGFloat(maxLines) + spacing + textContainerInset.top + textContainerInset.bottom).rounded()
    }

    /// The height the content needs at the current width, measured the same way
    /// whether or not the view is currently scrolling, so the cap comparison is
    /// stable across the `isScrollEnabled` toggle and can't oscillate.
    private func fittingContentHeight() -> CGFloat {
        guard bounds.width > 0 else { return 0 }
        return ceil(sizeThatFits(CGSize(width: bounds.width, height: .greatestFiniteMagnitude)).height)
    }

    /// Enables scrolling only once the content exceeds the `maxInputLines` cap — so
    /// the input grows up to the cap and then scrolls past it, and never scrolls
    /// when uncapped or under the cap. Re-publishes the intrinsic height on a real
    /// change so the container re-measures the now-capped input.
    private func syncScrollState() {
        let shouldScroll: Bool
        if let cap = maxContentHeight {
            shouldScroll = fittingContentHeight() > cap + 0.5
        } else {
            shouldScroll = false
        }
        guard isScrollEnabled != shouldScroll else { return }
        isScrollEnabled = shouldScroll
        invalidateIntrinsicContentSize()
    }

    // MARK: - Building the displayed text

    /// The last-built paragraph style, keyed on its line spacing. The builder
    /// runs twice per render pass (`typingAttributes` + the rendered string) on
    /// every keystroke, while `lineSpacing` only changes with the appearance —
    /// so reuse the previous instance instead of allocating a fresh style each
    /// call. Safe to share: never mutated after creation, and `@MainActor` via
    /// the enclosing type so there's no cross-thread access.
    private static var cachedParagraphStyle: (lineSpacing: CGFloat, style: NSParagraphStyle)?

    /// Paragraph style carrying `appearance.lineSpacing` (the extra spacing
    /// between wrapped lines, giving inline pills on stacked lines breathing
    /// room). Applied to the whole rendered string and to `typingAttributes` so
    /// every line — typed text, completed params, and pill rows alike — gets the
    /// same inter-line gap.
    static func paragraphStyle(lineSpacing: CGFloat) -> NSParagraphStyle {
        if let cached = cachedParagraphStyle, cached.lineSpacing == lineSpacing {
            return cached.style
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        cachedParagraphStyle = (lineSpacing, style)
        return style
    }

    /// Non-placeholder suggestions, which render as inline pills.
    static func unfilledSuggestions(_ suggestions: [Suggestion]) -> [Suggestion] {
        // Empty-text suggestions are dropped too: a not-ready server response
        // can carry a half-formed suggestion with no text yet, and rendering it
        // would produce a bare dashed oval with nothing inside. Shared with the
        // dropdown pill bar, so neither surface shows one.
        suggestions.filter {
            $0.parameter != "placeholder" &&
                !$0.text.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    /// Builds the rendered attributed string: segment text (completed params
    /// stamped with the param id so `updateCompletedPills` can chip them)
    /// followed by one pill attachment per unfilled suggestion. `activeIndex`
    /// (>= 0) highlights that pill.
    ///
    /// `chipIcons` is the render pass's shared icon map (see the property of the
    /// same name); passing `nil` derives one for `segments` with icons enabled,
    /// which is what direct callers outside a render pass want.
    static func makeAttributedText(
        segments: [Segment],
        unfilledSuggestions: [Suggestion],
        activeIndex: Int,
        loadingIndex: Int = -1,
        appearance: AIAutocompleteAppearance,
        placeholder: String? = nil,
        placeholderAlpha: CGFloat = 1,
        chipIcons: [UUID: UIImage]? = nil
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()
        // Free text (and the placeholder) carry `writtenTextFontWeight`; the
        // param runs and layout separators keep `font`.
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: appearance.resolvedWrittenTextFont,
            .foregroundColor: appearance.textColor
        ]

        // Empty input: lead with the server-suggested placeholder as ghost text
        // (e.g. "Create a" ahead of the `[type]` pill), matching React's empty
        // `data-placeholder`. It's a display-only run stripped by
        // `extractPlainText`, so it never reaches `controller.text`. The pill
        // loop below adds a separator after it (since `result.length > 0`),
        // giving the same gap React's pill-list `margin-left` provides.
        if segments.isEmpty, let placeholder, !placeholder.isEmpty {
            result.append(NSAttributedString(string: placeholder, attributes: [
                .font: appearance.resolvedWrittenTextFont,
                .foregroundColor: appearance.placeholderColor.fading(to: placeholderAlpha),
                .placeholderGhost: true
            ]))
        }

        // The chips' reserved spacing exists solely for the `.highlight`
        // emphasis's fills, so it's withheld when that flag is off.
        let chipsEnabled = appearance.completedParamEmphasis.contains(.highlight)
        // Room for the chip icons is reserved from the same map
        // `updateCompletedPills` draws from — see PillTextView+CompletedIcons.
        let icons = chipIcons ?? completedIcons(in: segments, appearance: appearance, enabled: true)

        appendSegments(
            segments, to: result, attributes: baseAttributes,
            appearance: appearance, icons: icons)

        // Layout-only whitespace separator: a break opportunity that also spaces
        // the pills apart. `.pillSeparator` makes `extractPlainText` drop it, so
        // it never reaches `controller.text`.
        let separator = NSAttributedString(string: " ", attributes: [
            .font: appearance.font,
            .pillSeparator: true
        ])
        // When a completed param ends the text, reserve the chip's trailing pad
        // before the first pill so the last capsule doesn't run under it.
        let lastSegmentCompleted = chipsEnabled && (segments.last.map(isChipSegment) ?? false)

        for (index, suggestion) in unfilledSuggestions.enumerated() {
            // A separator before each pill: between the typed text and the first
            // pill (so a wrap falls there, keeping the caret on the text's line)
            // and between adjacent pills (so two side-by-side pills get a bit of
            // spacing and can wrap independently). The leading one is skipped when
            // there's no typed text, where it would just be a stray leading space.
            if index > 0 || result.length > 0 {
                if index == 0, lastSegmentCompleted {
                    let padded = NSMutableAttributedString(attributedString: separator)
                    padded.addAttribute(
                        .kern, value: appearance.completedParamHorizontalPadding,
                        range: NSRange(location: 0, length: 1))
                    result.append(padded)
                } else {
                    result.append(separator)
                }
            }
            let attachment = PillAttachment(
                pillText: suggestion.text,
                suggestionParameter: suggestion.parameter,
                actionableIndex: index,
                appearance: appearance,
                isActive: index == activeIndex,
                isLoading: index == loadingIndex
            )
            result.append(NSAttributedString(attachment: attachment))
        }

        appendTrailingSeparatorIfNeeded(
            to: result,
            segments: segments,
            hasPills: !unfilledSuggestions.isEmpty,
            appearance: appearance)

        // Apply the line-spacing paragraph style uniformly — to typed text,
        // completed params, the pill separators, and the attachment characters —
        // so every wrapped line shares the same inter-line gap.
        if result.length > 0 {
            result.addAttribute(
                .paragraphStyle,
                value: paragraphStyle(lineSpacing: appearance.lineSpacing),
                range: NSRange(location: 0, length: result.length))
        }

        return result
    }

    /// Appends the model's runs — typed text, completed params, identified
    /// params — in order, reserving as `.kern` whatever room each boundary owes
    /// the chip drawn over it: the capsule's symmetric padding, and the lead a
    /// following chip's icon needs.
    private static func appendSegments(
        _ segments: [Segment],
        to result: NSMutableAttributedString,
        attributes: [NSAttributedString.Key: Any],
        appearance: AIAutocompleteAppearance,
        icons: [UUID: UIImage]
    ) {
        // The chips' reserved spacing exists solely for the `.highlight`
        // emphasis's fills, so it's withheld when that flag is off.
        let chipsEnabled = appearance.completedParamEmphasis.contains(.highlight)
        for (index, segment) in segments.enumerated() {
            let next = index + 1 < segments.count ? segments[index + 1] : nil
            let iconLead = completedIconLead(before: next, icons: icons)
            switch segment {
            case .text(let value):
                // Reserve `completedPillPadding` of `.kern` whitespace on any edge
                // of this separator that borders a completed param, so the chip's
                // symmetric padding (drawn ± the same amount by `updateCompletedPills`)
                // lands on empty space rather than over this text — and two params
                // split by a single space keep both paddings without the capsules
                // colliding. The web reserves this via inline-block box padding; the
                // condensed native text has to reserve it explicitly.
                let prevCompleted = index > 0 && isChipSegment(segments[index - 1])
                let nextCompleted = next.map(isChipSegment) ?? false
                result.append(reservedSeparatorText(
                    value, attributes: attributes,
                    padLeading: chipsEnabled && prevCompleted,
                    padTrailing: chipsEnabled && nextCompleted,
                    pad: appearance.completedParamHorizontalPadding,
                    extraTrailing: iconLead))
            case .completed(let value, let param):
                appendParamRun(
                    value, stamp: ParamStamp(id: param.id, key: .pillParamID), to: result,
                    followedBy: next,
                    appearance: appearance,
                    nextIconLead: iconLead)
            case .identified(let value, let param):
                // Identified params render exactly like completed ones (React
                // gives them the same `--completed` class) — only the stamp
                // differs, which is what keeps them out of re-edit.
                appendParamRun(
                    value, stamp: ParamStamp(id: param.id, key: .identifiedParamID), to: result,
                    followedBy: next,
                    appearance: appearance,
                    nextIconLead: iconLead)
            @unknown default:
                break
            }
        }
    }

    /// With no pills left, nothing follows the typed text — and a `.kern` on a
    /// line-final character is NOT rendered (there is no following glyph to
    /// space against). A chip-adjacent trailing space carries the chip's
    /// reserved pad as kern, so at end-of-text that pad silently vanished and
    /// the caret parked *inside* the capsule (the pad exceeds a space's width).
    /// Append the same layout-only separator the pills branch uses, so the
    /// last typed character always has a follower: its kern renders, and the
    /// caret sits exactly where typing the next character would put it.
    /// `extractPlainText` strips it, so `controller.text` is untouched. Scoped
    /// to chip-bearing text — plain text has no dangling kern to rescue, so it
    /// keeps its exact storage.
    private static func appendTrailingSeparatorIfNeeded(
        to result: NSMutableAttributedString,
        segments: [Segment],
        hasPills: Bool,
        appearance: AIAutocompleteAppearance
    ) {
        let chipsEnabled = appearance.completedParamEmphasis.contains(.highlight)
        guard !hasPills, chipsEnabled, segments.contains(where: isChipSegment) else { return }
        // Same layout-only separator the pills branch appends.
        let separator = NSMutableAttributedString(string: " ", attributes: [
            .font: appearance.font,
            .pillSeparator: true
        ])
        if segments.last.map(isChipSegment) ?? false {
            // Text ends directly at a chip (no trailing space): reserve the
            // capsule's trailing pad on the separator, like the pills branch.
            separator.addAttribute(
                .kern, value: appearance.completedParamHorizontalPadding,
                range: NSRange(location: 0, length: 1))
        }
        result.append(separator)
    }

    /// Identity a param run is tagged with: which param it is, and which
    /// attribute key carries that identity. The key is the only thing telling
    /// completed and identified runs apart downstream, so the two always travel
    /// together — never as loose sibling arguments.
    private struct ParamStamp {
        /// The param this run belongs to.
        let id: UUID
        /// `.pillParamID` (re-editable) or `.identifiedParamID` (not).
        let key: NSAttributedString.Key
    }

    /// Appends a completed-param run to `result`.
    ///
    /// Figma "RichTextPill": the param's primary-color text sits on a faint chip
    /// fill that `updateCompletedPills` paints behind this run, keyed off the
    /// `.pillParamID` stamp. The text stays real editable text (the caret counts
    /// its characters), so it shares the surrounding baseline — the alignment
    /// React's #152 chased is automatic here. The `.bold` emphasis weights the
    /// run (combinable with the fill); an empty emphasis set leaves it styled
    /// like free text (still stamped, so re-edit keeps working).
    ///
    /// Typing at the param's trailing boundary appends *free text*
    /// (`Segments.derive` splits it out — React's typed-chars-land-outside-the-
    /// param contract). Visually that char would sit inside the chip's painted
    /// trailing pad (`.highlight`) or read as one word with the weighted glyphs
    /// (`.bold`), so when `next` abuts with no whitespace (or is another param),
    /// room is reserved after the run — chip pad + clearance for the chip, a
    /// slimmer gap for bold, nothing when unemphasized (those params are
    /// deliberately indistinguishable from plain text). Applied as `.kern` on
    /// the run's last character; `updateCompletedPills` reads it back to keep
    /// the capsule anchored to the glyphs.
    ///
    /// Shared by completed and identified params — they render identically;
    /// `stamp` is the attribute key that tells them apart downstream
    /// (`.pillParamID` is re-editable, `.identifiedParamID` is not).
    private static func appendParamRun(
        _ value: String,
        stamp: ParamStamp,
        to result: NSMutableAttributedString,
        followedBy next: Segment?,
        appearance: AIAutocompleteAppearance,
        nextIconLead: CGFloat = 0
    ) {
        // Same base attributes `makeAttributedText` uses for free text.
        var attributes: [NSAttributedString.Key: Any] = [
            .font: appearance.completedParamEmphasis.contains(.bold)
                ? semiboldFont(from: appearance.font)
                : appearance.font,
            .foregroundColor: appearance.resolvedCompletedParamTextColor
        ]
        attributes[stamp.key] = stamp.id.uuidString
        result.append(NSAttributedString(string: value, attributes: attributes))

        let nextAbuts: Bool
        let nextIsParam: Bool
        switch next {
        case .completed, .identified:
            nextAbuts = true
            nextIsParam = true
        case .text(let value):
            nextAbuts = value.first.map { !$0.isWhitespace } ?? false
            nextIsParam = false
        case nil:
            nextAbuts = false
            nextIsParam = false
        @unknown default:
            nextAbuts = false
            nextIsParam = false
        }
        let emphasis = appearance.completedParamEmphasis
        let chipPad = appearance.completedParamHorizontalPadding
        let trailingReserve: CGFloat? = if emphasis.contains(.highlight) {
            // A directly-abutting param (Backspace ate the separator space)
            // needs room for BOTH capsules' pads plus the standard inter-chip
            // visual gap (≈ one pad), so the pair renders exactly like a
            // space-separated pair; an abutting typed char only needs to clear
            // this chip's pad.
            // A following chip's icon needs its room here too — there is no
            // separator between two directly-abutting params to carry it.
            nextIsParam ? chipPad * 3 + nextIconLead : chipPad + 2
        } else if emphasis.contains(.bold) {
            3
        } else {
            nil
        }
        if let trailingReserve, nextAbuts, !value.isEmpty {
            result.addAttribute(
                .kern,
                value: trailingReserve,
                range: NSRange(location: result.length - 1, length: 1))
        }
    }

    /// Semibold variant of `font` for the `.bold` completed-param emphasis —
    /// weight 600, matching the React SDK's `strong` rule (not the heavier
    /// 700 symbolic bold trait).
    private static func semiboldFont(from font: UIFont) -> UIFont {
        let descriptor = font.fontDescriptor.addingAttributes([
            .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]
        ])
        return UIFont(descriptor: descriptor, size: font.pointSize)
    }

    /// Whether a segment renders as a chip-backed run — completed *or*
    /// identified. Both reserve the same separator padding around them.
    static func isChipSegment(_ segment: Segment) -> Bool {
        switch segment {
        case .completed, .identified: return true
        case .text: return false
        @unknown default: return false
        }
    }

    /// A `.text` separator with `pad` points of `.kern` whitespace added
    /// on each edge that borders a completed param — reserving the room the chip's
    /// symmetric padding is drawn into (`updateCompletedPills`), so padded capsules
    /// never overlap a neighbouring param or the surrounding text. Kerning the
    /// leading character widens the whitespace right after the preceding param;
    /// kerning the trailing character widens it right before the following param.
    /// On a single-character separator (the common single space between two
    /// params) both land on the same character, so their reserves sum. When the
    /// separator sits between two params (both edges), an extra `completedPillGap`
    /// is added so the two capsules read as clearly spaced, not nearly touching.
    static func reservedSeparatorText(
        _ value: String,
        attributes: [NSAttributedString.Key: Any],
        padLeading: Bool,
        padTrailing: Bool,
        pad: CGFloat,
        extraTrailing: CGFloat = 0
    ) -> NSAttributedString {
        let run = NSMutableAttributedString(string: value, attributes: attributes)
        let length = (value as NSString).length
        // The leading reserve widens the gap between this run's first and second
        // characters, so it must only apply when the first character is
        // whitespace — kerning a letter-initial run would visibly split typed
        // text (e.g. chars appended at a param's tail render "z z"). That case
        // is covered instead by the trailing kern the *param run* reserves when
        // its follower abuts (see the `.completed` branch above).
        let leading = padLeading && value.first?.isWhitespace == true
        guard length > 0, leading || padTrailing else { return run }
        let gap = (leading && padTrailing) ? completedPillGap : 0
        // A run ending in a non-whitespace character sits flush against the
        // following chip (e.g. Backspace removed the separating space) — add a
        // sliver beyond the capsule pad so the chip's edge clears the glyphs.
        let trailingClearance: CGFloat = value.last?.isWhitespace == false ? 2 : 0
        // Room for the following chip's icon, which sits between this run and
        // that chip's glyphs (`extraTrailing`, 0 when it draws none).
        let trailing = padTrailing ? pad + trailingClearance + extraTrailing : 0
        if length == 1 {
            let total = (leading ? pad : 0) + trailing + gap
            run.addAttribute(.kern, value: total, range: NSRange(location: 0, length: 1))
        } else {
            if leading {
                run.addAttribute(.kern, value: pad, range: NSRange(location: 0, length: 1))
            }
            if padTrailing {
                run.addAttribute(
                    .kern, value: trailing + gap,
                    range: NSRange(location: length - 1, length: 1))
            }
        }
        return run
    }

    // MARK: - Promotion shimmer (the glint on a just-filled word)

    /// Shimmers the newly-promoted param, gated on `newParamID` so it fires for
    /// every promotion path — tap *and* typed exact-match. Arms one sweep per
    /// promotion and a 650ms timer that clears `newParamID`; the next render
    /// then tears the shimmer down.
    ///
    /// `canStartSweep` is true only from `layoutSubviews`: the sweep is one-shot
    /// (its band count is fixed at `start()`), so it must not consume its arm on
    /// the render turn — geometry queried in the same turn as the storage swap
    /// can be partial (the promoted text's wrapped line hasn't been laid out
    /// yet), which played the sweep single-line on a wrapping promotion. Render
    /// turns only position the overlay and request a layout pass; the pass then
    /// plays the sweep against settled, full-range geometry.
    private func updateParamShimmer(canStartSweep: Bool = false) {
        // The glint blends with the text only when its band matches the surface
        // behind the glyphs — the chip capsule when the highlight emphasis
        // draws one, the input surface otherwise; `completedParamShimmerColor`
        // overrides the automatic pick.
        // Resolve here (re-runs on the trait-change render) since the band's
        // CGColors don't self-resolve on an interface-style flip.
        let bandBase = appearance.completedParamShimmerColor
            ?? (appearance.completedParamEmphasis.contains(.highlight)
                ? appearance.completedParamBackgroundColor
                : appearance.inputBackgroundColor)
        paramShimmer.bandTint = bandBase.resolvedColor(with: traitCollection)

        let newID = controller.newParamID

        // First sighting of a promotion: arm the sweep and start the clear timer.
        // The timer runs regardless of whether the shimmer is drawable, so
        // `newParamID` always gets cleared. The sweep itself is *armed*, not played
        // here — it's kicked off below once the param's per-line geometry is known,
        // so the per-line bands are built against real rects (the param may not be
        // laid out on the same tick a typed exact-match promotes it).
        if let newID, newID != shimmeredParamID {
            shimmeredParamID = newID
            scheduleNewParamClear()
            // One light haptic per promotion — covers both paths that set
            // `newParamID`: a typed exact-match and a dropdown option tap.
            // Gated on `haptics`, not `animations` (which gates the visual
            // shimmer, not the cue).
            if appearance.haptics {
                HapticEngine.light()
            }
            pendingShimmerStart = appearance.animationsEnabled
            // The sweep plays from the next layout pass (see below) — make sure
            // one is coming even if this render didn't change the input's size.
            if pendingShimmerStart {
                setNeedsLayout()
            }
        }
        if newID == nil {
            shimmeredParamID = nil
            pendingShimmerStart = false
        }

        // Keep the shimmer positioned over the current promoted param. Frame it to
        // the union of every line the param occupies (not just line one —
        // `firstRect(for:)` is first-line-only, the trap the re-edit highlight
        // hit), and hand each line's glyph rect to the shimmer so the sweep travels
        // line by line in reading order, glinting only the param's own words.
        let rects: [CGRect]
        if appearance.animationsEnabled, let newID, newID == shimmeredParamID {
            rects = lineRects(forParamID: newID)
        } else {
            rects = []
        }
        let union = rects.reduce(CGRect.null) { $0.union($1) }
        if !rects.isEmpty, !union.isNull, union.width > 0, union.height > 0 {
            paramShimmer.frame = union
            paramShimmer.lineRects = rects.map { $0.offsetBy(dx: -union.minX, dy: -union.minY) }
            bringSubviewToFront(paramShimmer)
            paramShimmer.isHidden = false
            // Play the sweep on the first *layout pass* where the geometry is
            // ready — never on the render turn itself (see `canStartSweep` in the
            // doc comment). A wrapped param runs the sweep line-by-line, so it
            // lasts longer than the default window — hold the param's "new" state
            // until it finishes (never shorter than the React-parity window) so a
            // multi-line sweep isn't cut off mid-play.
            if pendingShimmerStart {
                if canStartSweep {
                    pendingShimmerStart = false
                    let runLength = paramShimmer.start()
                    scheduleNewParamClear(after: max(Self.newParamWindow, runLength + 0.05))
                } else {
                    setNeedsLayout()
                }
            } else if paramShimmer.isSweeping, let remaining = paramShimmer.remainingRunLength {
                // A mid-sweep geometry correction (the line count can settle a
                // pass after the start) re-joined the sweep's timeline inside
                // the shimmer view via the `lineRects` update above; re-arm the
                // teardown from the corrected run so a sweep that grew a line
                // isn't torn down before its tail plays.
                scheduleNewParamClear(after: remaining + 0.05)
            }
        } else {
            paramShimmer.isHidden = true
            paramShimmer.stop()
        }
    }

    /// The React-parity new-param window: how long a freshly promoted param stays
    /// "new" (and shimmering) by default. A multi-line sweep extends it to its own
    /// run length so it isn't cut off; a single-line sweep fits inside it.
    private static let newParamWindow: TimeInterval = 0.65

    /// Clears `newParamID` after `seconds`, superseding any pending clear. Armed at
    /// `newParamWindow` on promotion, then re-armed to the actual sweep length once
    /// the line count is known. `[weak self]` so the task never keeps the view alive
    /// past its window.
    private func scheduleNewParamClear(after seconds: TimeInterval = newParamWindow) {
        newParamClearTask?.cancel()
        newParamClearTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.controller.clearNewParamID()
        }
    }

    // MARK: - Completed-param pills (Figma "RichTextPill")

    /// Paints the chip fill behind completed params — the resting
    /// `completedParamBackgroundColor` (when the `.highlight` emphasis is on;
    /// otherwise no resting chips), and the stronger
    /// `completedParamActiveBackgroundColor` behind the one currently being
    /// re-edited (drawn regardless of emphasis — it's the re-edit interaction
    /// cue, not decoration). Identified params take the same resting chip but
    /// are never the active one. Draws one capsule per line fragment, so
    /// a param whose text wraps is chipped on every line (not just the first). A
    /// param that leaves `completedParams` (e.g. the user typed into a re-edit)
    /// is no longer stamped, so its `lineRects` are empty and its chip
    /// disappears — the same lifetime the re-edit cue had.
    private func updateCompletedPills() {
        // Build one capsule rect per chipped param per line, with symmetric
        // `completedPillPadding` around the text. Adjacent chips don't collide
        // because `makeAttributedText` reserves that padding (plus a gap) as
        // `.kern` whitespace around each param — the condensed text doesn't reserve
        // it in layout the way the web's inline-block chips do.
        let restingChips = appearance.completedParamEmphasis.contains(.highlight)
        // Without the chips' reserved room, the capsule pad must stay inside
        // the natural separator width or it touches the neighbouring text.
        let pad = restingChips ? appearance.completedParamHorizontalPadding : Self.reEditTightPadding
        // The very map `makeAttributedText` reserved room from this pass, so a
        // glyph is only ever drawn where there is a gap holding it clear of the
        // text — and the post-layout re-pin below costs no symbol lookups.
        let collected = chipEntries(pad: pad, restingChips: restingChips, icons: chipIcons)
        guard !collected.isEmpty else {
            drawCompletedIcons([], in: editHighlight.layer)
            editHighlight.isHidden = true
            paintedChipIDs = []
            return
        }
        let entries = Self.trimmingSameLineCollisions(collected, pad: pad)
        noteFormedChip(in: entries)
        // Union of every rect becomes the host frame. The host lives in the text
        // view's *content* coordinate space (like `paramShimmer`), so the fills
        // scroll with the text; anchoring to `bounds` would offset them by
        // `contentOffset` once the input scrolls past `maxInputLines`. Paths are
        // then drawn relative to the union origin.
        let union = entries.reduce(CGRect.null) { $0.union($1.rect) }
        let basePath = UIBezierPath()
        let activePath = UIBezierPath()
        let freshPath = UIBezierPath()
        var iconBoxes: [(image: UIImage, rect: CGRect)] = []
        for entry in entries {
            let local = entry.rect.offsetBy(dx: -union.minX, dy: -union.minY)
            if let icon = entry.icon {
                iconBoxes.append((
                    image: icon,
                    rect: Self.completedIconRect(for: icon, in: local, pad: pad)))
            }
            // Rounded rectangle (React's 6px chip radius by default), clamped
            // to half the shorter side so an oversized token degrades to a
            // capsule instead of overlapping its arcs into a pointy lens, and
            // floored at 0 so a negative token degrades to square corners
            // rather than feeding UIBezierPath undefined geometry.
            let radius = max(0, min(appearance.completedParamCornerRadius, min(local.height, local.width) / 2))
            let chip = UIBezierPath(roundedRect: local, cornerRadius: radius)
            (entry.isActive ? activePath : entry.id == freshChipID ? freshPath : basePath).append(chip)
        }
        // Manually-added sublayers aren't covered by UIView's implicit-animation
        // suppression — disable actions so the fills snap into place on each
        // re-render instead of morphing/fading. Resolve the (possibly dynamic)
        // token colors against the live trait collection: a `CAShapeLayer`
        // fillColor is a CGColor snapshot and won't self-track light/dark.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        editHighlight.frame = union
        let hostBounds = editHighlight.bounds
        completedPillsShape.frame = hostBounds
        completedPillsShape.path = basePath.cgPath
        // Outside `.highlight` mode `basePath` is empty (only active entries
        // were collected), so the resting fill color is inert there.
        completedPillsShape.fillColor = appearance.completedParamBackgroundColor
            .resolvedColor(with: traitCollection).cgColor
        freshChipShape.frame = hostBounds
        freshChipShape.path = freshPath.cgPath
        freshChipShape.fillColor = completedPillsShape.fillColor
        editHighlightShape.frame = hostBounds
        editHighlightShape.path = activePath.cgPath
        editHighlightShape.fillColor = appearance.completedParamActiveBackgroundColor
            .resolvedColor(with: traitCollection).cgColor
        drawCompletedIcons(iconBoxes, in: editHighlight.layer, removing: entries)
        CATransaction.commit()
        editHighlight.isHidden = false
    }

    // MARK: - Re-edit selection: caret hiding + Backspace (§6.5)

    /// True while a param is selected for re-edit but not yet modified — it's
    /// still the bold pill. In this state the highlight shows, the caret hides,
    /// and Backspace removes the whole param (mirroring React's selected-param
    /// re-edit). Once the user types, the param leaves `completedParams` and
    /// this turns false, so editing/Backspace behave normally again.
    private var isParamSelectedForReEdit: Bool {
        guard let editing = controller.editingParam else { return false }
        return controller.completedParams.contains { $0.id == editing.id }
    }

    /// Tints the caret with `appearance.caretColor`, except while a param is
    /// selected for re-edit, when it's painted `.clear` to hide it (zeroing
    /// `caretRect` isn't enough — iOS clamps the caret to a minimum size, leaving
    /// a sliver poking past the text). Driven from `renderFromModel`, which
    /// re-runs whenever re-edit starts or ends or the appearance changes.
    private func updateCaretVisibility() {
        tintColor = isParamSelectedForReEdit ? .clear : appearance.caretColor
    }

    override func deleteBackward() {
        // Backspace while a param is selected for re-edit removes it entirely.
        if isParamSelectedForReEdit {
            controller.removeEditingParam()
            return
        }
        // Backspace into a bold param's trailing edge selects it for re-edit
        // (next Backspace then removes it) instead of deleting a character.
        // A multi_select answer's chip never opens for re-edit, so this one
        // press removes it whole, as an identified chip's does below.
        if let offset = caretOffsetInText, offset > 0,
           controller.removeGroupedParam(atCaret: offset) {
            return
        }
        let caret = selectedRange
        if caret.length == 0, caret.location > 0,
           let paramID = paramID(atUTF16: caret.location - 1) {
            controller.startEditingParam(paramID)
            return
        }
        // Same trailing edge, but an *identified* chip: it renders identically
        // to a completed one, so it must delete identically — as a whole chip,
        // not one character at a time. There's no re-edit affordance behind it
        // to select first (no cached options), so this one press removes it.
        // The controller returns false unless a chip really ends here, so this
        // costs a lookup and otherwise falls through to the default delete.
        if let offset = caretOffsetInText, offset > 0,
           controller.removeIdentifiedParam(atCaret: offset) {
            return
        }
        super.deleteBackward()
    }

    // MARK: - Accessibility (re-edit custom actions, §2 / §11.3)

    /// One "Re-edit <type>: <text>" rotor action per completed param, so a
    /// VoiceOver user can enter the re-edit lifecycle without the sighted-user
    /// gestures (tapping the bold text / backspacing into it). Computed on
    /// read so the actions always reflect the current `completedParams`.
    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            // multi_select group chips never re-edit, so they get no action.
            let reEditActions = controller.completedParams.filter { $0.group == nil }.map { param in
                UIAccessibilityCustomAction(
                    name: "Re-edit \(param.parameter): \(param.text)"
                ) { [weak controller] _ in
                    // VoiceOver invokes custom actions on the main thread; the
                    // handler's type is nonisolated, so hop explicitly.
                    MainActor.assumeIsolated {
                        guard let controller,
                              controller.completedParams.contains(where: { $0.id == param.id })
                        else { return false }
                        controller.startEditingParam(param.id)
                        return true
                    }
                }
            }
            let own = reEditActions + chipRemoveActions, inherited = super.accessibilityCustomActions
            return own.isEmpty ? inherited : (inherited ?? []) + own
        }
        set { super.accessibilityCustomActions = newValue }
    }

    // MARK: - Taps (activate a pill / tap a word to re-edit)

    private func addPillTapRecognizer() {
        let recognizer = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        recognizer.cancelsTouchesInView = false
        // Coexist with the text view's built-in tap recognizers (the
        // UITextInteraction gestures that position the caret) so a tap in the
        // typed text still moves the cursor — see the delegate below.
        recognizer.delegate = self
        addGestureRecognizer(recognizer)
    }

    @objc
    private func handleTap(_ recognizer: UITapGestureRecognizer) {
        handleTap(at: recognizer.location(in: self))
    }

    // MARK: - Lookup & geometry helpers

    /// The param id stamped on the character at `location`, or nil — used by
    /// Backspace and taps to tell whether a position lands on a bold param.
    func paramID(atUTF16 location: Int) -> UUID? {
        guard let storage = textStorage as NSTextStorage?,
              location >= 0, location < storage.length else { return nil }
        guard let raw = storage.attribute(.pillParamID, at: location, effectiveRange: nil) as? String else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    /// The character range of the param run stamped with `id` under `stamp`, or
    /// nil when it isn't currently in the storage. Backs the geometry helpers
    /// below for both completed (`.pillParamID`) and identified
    /// (`.identifiedParamID`) runs.
    private func paramNSRange(forID id: UUID, stamp: NSAttributedString.Key = .pillParamID) -> NSRange? {
        guard let storage = textStorage as NSTextStorage? else { return nil }
        var found: NSRange?
        let whole = NSRange(location: 0, length: storage.length)
        storage.enumerateAttribute(stamp, in: whole) { value, range, stop in
            if let raw = value as? String, raw == id.uuidString {
                found = range
                stop.pointee = true
            }
        }
        return found
    }

    /// The text range of the completed-param run stamped with `id`, or nil when
    /// it isn't currently in the storage.
    private func paramTextRange(forID id: UUID, stamp: NSAttributedString.Key = .pillParamID) -> UITextRange? {
        guard let range = paramNSRange(forID: id, stamp: stamp),
              let start = position(from: beginningOfDocument, offset: range.location),
              let end = position(from: start, offset: range.length) else {
            return nil
        }
        return textRange(from: start, to: end)
    }

    /// One rect (text-view coordinates) per line the completed-param run stamped
    /// with `id` occupies, each tight to the text on its line — so the chip fill
    /// hugs the words instead of stretching to the trailing edge.
    /// `firstRect(for:)` stops at the first line, and `selectionRects(for:)`
    /// stretches every line but the last to the container edge; TextKit 2's
    /// `.standard` segments give the typographic bounds we want. Empty when the
    /// param isn't laid out.
    func lineRects(forParamID id: UUID, stamp: NSAttributedString.Key = .pillParamID) -> [CGRect] {
        guard let range = paramNSRange(forID: id, stamp: stamp) else { return [] }
        if let rects = textSegmentRects(for: range), !rects.isEmpty {
            return rects
        }
        // Fallback if the view ever drops to TextKit 1 (no `textLayoutManager`):
        // selection rects are correctly positioned, just edge-stretched.
        guard let textRange = paramTextRange(forID: id, stamp: stamp) else { return [] }
        return selectionRects(for: textRange)
            .map(\.rect)
            .filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
    }

    /// Typographic per-line rects for `range` via TextKit 2, converted from the
    /// text container's coordinate space into text-view coordinates (offset by
    /// `textContainerInset`; the view doesn't scroll, so there's no content
    /// offset to add). Nil when TextKit 2 isn't backing the view.
    ///
    /// Each rect is tightened to the fragment's glyphs: the `.standard`
    /// segment's *leading* edge absorbs any preceding reservation kern as slack
    /// (visible as grown leading padding on a fragment that starts mid-line —
    /// e.g. a wrapped param, or one following kerned separators), so the
    /// horizontal extent is re-derived from the trailing edge and the
    /// fragment's measured text width instead.
    private func textSegmentRects(for range: NSRange) -> [CGRect]? {
        guard let layoutManager = textLayoutManager,
              let contentManager = layoutManager.textContentManager,
              let start = contentManager.location(layoutManager.documentRange.location, offsetBy: range.location),
              let end = contentManager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end),
              let storage = textStorage as NSTextStorage? else {
            return nil
        }
        // Force layout of the queried range first: TextKit 2 lays out lazily by
        // viewport, so a range on lines outside the currently laid-out region
        // (e.g. scrolled out of a capped input) would otherwise enumerate
        // partially or not at all. Cheap: the range is one param's run. Note
        // this is necessary, not sufficient — geometry queried in the same
        // turn as a storage swap can still be stale, which is why the
        // promotion sweep starts from `layoutSubviews`, never the render turn.
        layoutManager.ensureLayout(for: textRange)
        let inset = textContainerInset
        let docStart = contentManager.documentRange.location
        var rects: [CGRect] = []
        layoutManager.enumerateTextSegments(in: textRange, type: .standard, options: []) { segRange, frame, _, _ in
            let raw = frame.offsetBy(dx: inset.left, dy: inset.top)
            guard !raw.isNull, raw.width > 0, raw.height > 0 else { return true }
            guard let segRange else {
                rects.append(raw)
                return true
            }
            let location = contentManager.offset(from: docStart, to: segRange.location)
            var length = contentManager.offset(from: segRange.location, to: segRange.endLocation)
            guard location >= 0, length > 0, location + length <= storage.length else {
                rects.append(raw)
                return true
            }
            // A fragment that wraps keeps the whitespace it broke at; that
            // hanging space isn't part of the visible glyphs (but IS part of
            // the segment's trailing edge), so drop it from the measurement
            // and pull the anchor back by its advance.
            let chars = storage.string as NSString
            let fullLength = length
            while length > 0,
                  let scalar = Unicode.Scalar(chars.character(at: location + length - 1)),
                  CharacterSet.whitespacesAndNewlines.contains(scalar) {
                length -= 1
            }
            guard length > 0 else { return true }
            var maxX = raw.maxX
            if length < fullLength {
                let hanging = storage.attributedSubstring(
                    from: NSRange(location: location + length, length: fullLength - length))
                maxX -= hanging.size().width
            }
            let fragment = storage.attributedSubstring(from: NSRange(location: location, length: length))
            var width = fragment.size().width
            // The abut reserve on the run's last char inflates the measured
            // width by the full kern and the segment's trailing edge by half
            // of it (pixel-measured) — back both out. Only applies when the
            // fragment ends the run (no trimmed whitespace after it).
            if length == fullLength,
               let kern = fragment.attribute(.kern, at: fragment.length - 1, effectiveRange: nil) as? CGFloat,
               kern > 0 {
                width -= kern
                maxX -= kern / 2
            }
            rects.append(CGRect(x: maxX - width, y: raw.minY, width: width, height: raw.height))
            return true
        }
        return rects
    }

    /// Caret offset in `controller.text` space (== text-view offset, since the
    /// pills always trail the typed text).
    private var caretOffsetInText: Int? {
        guard selectedRange.length == 0 else { return nil }
        let textLength = (controller.text as NSString).length
        return min(selectedRange.location, textLength)
    }
}

// MARK: - UIGestureRecognizerDelegate

extension PillTextView: UIGestureRecognizerDelegate {
    /// Let the pill-tap recognizer fire alongside the text view's built-in
    /// caret-positioning gestures, so tapping the typed text still moves the
    /// cursor while taps on pills are still handled.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}

// MARK: - UITextViewDelegate

extension PillTextView: UITextViewDelegate {
    func textView(
        _ textView: UITextView,
        shouldChangeTextIn range: NSRange,
        replacementText text: String
    ) -> Bool {
        // A hardware-keyboard Tab ends the word being typed under
        // `commitOnWordEnd` (vanilla's Tab handler). When that made a chip,
        // the Tab is consumed; otherwise it behaves as before.
        if text == "\t", markedTextRange == nil, controller.endTypedWord() || controller.pickFirstOption() {
            return false
        }

        // First re-edit keystroke: replace the whole bold param + re-filter its cached
        // options (React's `replaceEditingRange`), swallowing the event. Skips IME/newlines.
        if isParamSelectedForReEdit, markedTextRange == nil,
           !text.isEmpty, text.rangeOfCharacter(from: .newlines) == nil,
           controller.replaceEditingRange(with: text) {
            return false
        }

        // A literal newline never enters the query, mirroring the React
        // contract: vanilla's keyboardController always preventDefaults Enter
        // (it commits the highlighted dropdown option, else fires onSubmit +
        // reset), and its paste path flattens line breaks to spaces
        // (`replace(/\r?\n/g, " ")` in renderInput).
        //
        // Skipped mid-IME-composition: there, return confirms the marked-text
        // candidate, and that confirmation belongs to the keyboard (§6.5).
        //
        // The scan is scalar-level (`rangeOfCharacter`), NOT `contains("\n")`:
        // Swift's `contains` matches grapheme clusters, and CRLF is a single
        // grapheme that does not contain "\n" — `contains` would wave
        // Windows-style line endings (Outlook/Excel clipboards) straight
        // through the guard.
        guard text.rangeOfCharacter(from: .newlines) != nil,
              markedTextRange == nil else {
            // Genuine typing (not mid-IME): mark a text change in flight so the
            // paired selection callback defers to `handleCaretAfterInput`.
            if markedTextRange == nil {
                isProcessingTextChange = true
            }
            return true
        }

        if text == "\n" {
            // The return key. The software keyboard has no dropdown highlight,
            // so this goes straight to the Tier 1 submit sequence — the same
            // `submitFromTier1()` the submit button calls, empty-input guard
            // and `resetOnSubmit` included. (When hardware-keyboard navigation
            // lands, a highlighted option takes precedence here, per React.)
            // An open multi_select question takes Return as Done, as the web's
            // Enter does.
            if controller.multiSelectView != nil {
                controller.commitMultiSelect()
            } else {
                controller.submitFromTier1()
            }
        } else {
            // A multi-character insert carrying line breaks (paste, drop,
            // dictation): flatten them to spaces and re-insert — CRLF first,
            // as one space per pair, then every remaining `.newlines` scalar.
            // `insertText` replaces the current selection, so align it with
            // the edit range first (they can differ, e.g. when autocorrect
            // rewrites a word behind the caret). Going through `insertText`
            // (vs. mutating the storage) keeps the edit inside the text-input
            // system, so `textViewDidChange` still runs and syncs the model.
            selectedRange = range
            insertText(
                text.replacingOccurrences(of: "\r\n", with: " ")
                    .components(separatedBy: .newlines)
                    .joined(separator: " ")
            )
        }
        return false
    }

    func textViewDidChange(_ textView: UITextView) {
        // Clear the typing-in-flight marker (belt-and-suspenders if the selection
        // callback didn't consume it); `handleCaretAfterInput` owns the caret.
        isProcessingTextChange = false
        guard !isApplyingModelUpdate else { return }
        // Defer while a multi-stage IME composition is in flight — sending
        // half-composed characters to the server is wrong (§6.5).
        guard markedTextRange == nil else { return }

        let value = Self.extractPlainText(from: textView.attributedText)
        controller.updateText(value)
        controller.handleCaretAfterInput(offset: caretOffsetInText)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard !isApplyingModelUpdate, markedTextRange == nil else { return }
        // Typing caret advance (see `isProcessingTextChange`): defer to
        // `handleCaretAfterInput`, not `handleCaretMove` (which would exit re-edit). One-shot.
        if isProcessingTextChange {
            isProcessingTextChange = false
            return
        }
        // A ranged selection (double-tap word-select, drag, select-all) isn't a
        // caret move — leave it to the system so selection mode works. Driving
        // `handleCaretMove` here would push `caretOffset = nil` (no collapsed
        // offset), and the resulting re-render would snap the selection back to
        // a caret. Only collapsed-caret moves drive re-edit / caret tracking.
        guard textView.selectedRange.length == 0 else { return }
        // A tap/arrow past the typed text parks the caret after a trailing pill; pull
        // it back to the end of the typed region (the reset re-fires this callback).
        let textLength = (controller.text as NSString).length
        if textView.selectedRange.location > textLength {
            textView.selectedRange = NSRange(location: textLength, length: 0)
            return
        }
        controller.handleCaretMove(offset: caretOffsetInText)
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        controller.setFocused(true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        controller.setFocused(false)
        // Focus moving into the dropdown's location field is not leaving the
        // widget: a re-edit of a location answer goes on there.
        guard !controller.isLocationFieldFocused else { return }
        // Leaving ends any re-edit so its highlight doesn't linger over the
        // unfocused input. An iOS-only addition at the view layer: React keeps
        // the editing state across blur, and the controller still mirrors it.
        controller.exitEditMode()
    }
}
