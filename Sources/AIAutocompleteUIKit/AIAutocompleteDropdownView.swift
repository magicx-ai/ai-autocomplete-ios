import AIAutocompleteCore
import UIKit

/// Tier 2 drop-in: the suggestion dropdown, driven entirely by an
/// `AIAutocompleteController`. Pair it with your own input view (read
/// `controller` state, call `controller.updateText`/`setFocused`) when you want
/// the library's dropdown but a custom text field. The Tier 1 `AIAutocompleteView`
/// embeds one of these over its own `PillTextView`.
///
/// Visibility follows `controller.isDropdownOpen`; selection calls
/// `controller.selectOption(_:)`. Style via `appearance`.
///
/// On window attach the view calls `controller.start()` (idempotent) so the
/// initial suggestions load with no lifecycle wiring. It never calls `stop()`
/// — removing the dropdown can't cancel a fetch your input kicked off; call
/// `controller.stop()` yourself to tear down in-flight work.
public final class AIAutocompleteDropdownView: UIView {
    /// The controller this dropdown renders. Shared with the input view.
    public let controller: AIAutocompleteController

    /// Visual styling. Setting it restyles the grid and re-applies state.
    public var appearance: AIAutocompleteAppearance {
        didSet {
            overrideUserInterfaceStyle = appearance.mode.userInterfaceStyle
            grid.appearance = appearance
            datePicker.appearance = appearance
            timeWheel.appearance = appearance
            locationField.appearance = appearance
            multiSelectDone.appearance = appearance
            pillBar?.appearance = appearance
            productStrip?.appearance = appearance
            // The footer paints the band's fade and its own brand fill from the
            // surface tokens, so a restyle has to reach it too.
            footer.appearance = appearance
            styleSurface()
            applyState()
        }
    }

    private let grid: SuggestionGridView
    /// The calendar body, shown *instead of* the option grid while the active
    /// pill answers with a date (`controller.dateView != nil`) and no request
    /// is in flight (`!controller.inlineLoading` — see `applyState`). Exactly
    /// one of the two is ever on screen: the other is hidden and handed an
    /// empty list, which is what tears its content down — mirroring how the JS
    /// renderers each remove their own element when passed nothing.
    private let datePicker: DatePickerView
    /// Whether the calendar is the current body. Cached because
    /// `intrinsicContentSize` has to answer from it during layout.
    private var showsDatePicker = false
    /// The time body, shown instead of the option grid while the active pill
    /// answers with a time (`controller.timeView != nil`). Same exclusivity as
    /// the calendar: at most one of the three bodies is visible.
    private let timeWheel: TimeWheelView
    /// Whether the time wheel is the current body. Cached for the same reason
    /// as `showsDatePicker`.
    private var showsTimeWheel = false
    /// The location body, shown instead of the option grid while the active
    /// pill is a location parameter without options
    /// (`controller.locationView != nil`). Same exclusivity as the calendar.
    private let locationField: LocationFieldView
    /// Whether the location field is the current body. Cached for the same
    /// reason as `showsDatePicker`.
    private var showsLocationField = false
    /// Where the location search field hands focus back when it is done with
    /// it (an answer, Escape, Backspace in an empty field): the input it took
    /// focus from. ``AIAutocompleteView`` sets it to its own input. A Tier 2
    /// host sets it to its text view or field. When it is `nil`, the field
    /// resigns instead, which puts the keyboard away.
    public weak var locationFocusReturnTarget: UIResponder? {
        didSet { locationField.focusReturnTarget = locationFocusReturnTarget }
    }
    /// The multi_select question's Done row, shown under the options (at the
    /// far edge) while such a question is open. The grid reserves its height;
    /// the footer is hidden while it shows, so it is the card's last row.
    private let multiSelectDone: MultiSelectDoneView
    private var showsMultiSelectDone = false
    private var multiSelectDoneEdge: NSLayoutConstraint?
    /// Gives the calendar its own height while it is the body. The calendar
    /// only shares the grid's span, and with no options the grid's height
    /// constraint is just the footer band — so a host that sizes the card from
    /// its constraints (the UIKit Tier 1 view) rather than from
    /// `intrinsicContentSize` (a SwiftUI host) would otherwise lay the calendar
    /// out at that band's height and draw nothing. One step above the grid's
    /// `.required - 2` so it wins that tie silently, and still below `required`
    /// so a transient host frame is absorbed rather than broken (see the
    /// priority ladder in lessons.md).
    private lazy var datePickerHeight: NSLayoutConstraint = {
        let constraint = datePicker.heightAnchor.constraint(equalToConstant: 0)
        constraint.priority = .required - 1
        return constraint
    }()
    /// The time wheel's height while it is the body, for the same reason as
    /// ``datePickerHeight``: the wheel also only shares the grid's span.
    private lazy var timeWheelHeight: NSLayoutConstraint = {
        let constraint = timeWheel.heightAnchor.constraint(equalToConstant: 0)
        constraint.priority = .required - 1
        return constraint
    }()
    /// The location field's height while it is the body, for the same reason.
    private lazy var locationFieldHeight: NSLayoutConstraint = {
        let constraint = locationField.heightAnchor.constraint(equalToConstant: 0)
        constraint.priority = .required - 1
        return constraint
    }()
    /// The dropdown's pill bar, present only when `pillPlacement == .dropdown`.
    /// Placement is fixed at construction (the controller's configuration is
    /// immutable), so the bar is created — or not — once, here.
    private let pillBar: DropdownPillBarView?
    /// Hosts the surface and content, clipped to the card's rounded corners.
    /// The clipping lives here — not on the view's own layer — so the view's
    /// layer can cast `dropdownShadow` outside the card (a layer that
    /// `masksToBounds` clips its own shadow away). Internal for test access.
    let contentContainer = UIView()
    /// The "AI Autocomplete" brand row pinned to the card's far edge — the
    /// bottom when the dropdown opens below the input, the top when it floats
    /// above. It sits *over* the grid's reserved band (see
    /// `SuggestionGridView.reservedBandInset`), so the option list scrolls
    /// underneath it and dissolves into the footer's fade. Internal for test
    /// access.
    let footer: DropdownFooterView
    /// The product strip, between the option body and the footer. Present
    /// unless `showProducts` is off; like the pill bar, created once, since the
    /// configuration is immutable. Internal for tests.
    let productStrip: ProductStripView?
    /// Renders the Liquid Glass / blur surface behind the grid in `.glass` mode.
    /// Hidden (and effect-less) in `.solid` mode, where the view's own
    /// `backgroundColor` paints the surface instead.
    private let surfaceEffectView = UIVisualEffectView()
    private let observation = ObservationBridge()

    /// Re-clamps the height against the dropdown's on-screen position every frame
    /// while it's visible. UIKit Tier 1 gets this re-clamp for free — its container's
    /// `layoutSubviews` forwards it synchronously after repositioning the dropdown.
    /// SwiftUI doesn't: it floats the dropdown as a separate `UIViewRepresentable`
    /// and positions it by moving its *host*, so the hosted view gets no geometry
    /// callback when the input above it grows or the keyboard animates — it only
    /// *moves*. A display link sees every such move regardless of cause, so the
    /// dropdown tracks its position frame-by-frame instead of depending on a
    /// `GeometryReader` → `@State` → `updateUIView` round-trip that coalesces and
    /// lags under rapid typing. The per-frame cost is one coordinate conversion: the
    /// underlying height write is guarded on a real change, so a stable frame is a
    /// no-op. Runs only while the dropdown is in a window and unhidden.
    private var positionTracker: CADisplayLink?

    /// The in-flight close fade (the 280ms genui exit), or
    /// `nil` when not closing. A re-open mid-fade stops and discards it so the
    /// fade-in resumes from the current alpha.
    private var closeAnimator: UIViewPropertyAnimator?
    /// The running open fade, kept so a close or a detach can stop it and a
    /// re-render mid-fade doesn't start a second one.
    private var openAnimator: UIViewPropertyAnimator?

    /// The input this dropdown belongs to, when the library hosts both (Tier 1
    /// sets it to its container). Taps on it count as inside the widget for the
    /// keyboard-dismissal hold. A Tier 2 input isn't needed here: a tap on it
    /// focuses it, which cancels the release.
    weak var inputHostView: UIView?

    /// Holds the dropdown open when the keyboard is put away, until the next tap
    /// outside the widget. See `DropdownHoldTracker`.
    private lazy var holdTracker = DropdownHoldTracker(controller: controller) { [weak self] in
        guard let self else { return [] }
        let views: [UIView?] = [self, self.inputHostView]
        return views.compactMap { $0 }
    }

    /// Creates a dropdown backed by an existing controller (the common case —
    /// the same controller drives your input view).
    public init(controller: AIAutocompleteController, appearance: AIAutocompleteAppearance = .default) {
        self.controller = controller
        self.appearance = appearance
        self.grid = SuggestionGridView(appearance: appearance)
        self.datePicker = DatePickerView(appearance: appearance)
        self.timeWheel = TimeWheelView(appearance: appearance)
        self.locationField = LocationFieldView(appearance: appearance)
        self.multiSelectDone = MultiSelectDoneView(appearance: appearance)
        self.pillBar = controller.configuration.pillPlacement == .dropdown
            ? DropdownPillBarView(appearance: appearance, placement: controller.configuration.optionsPosition)
            : nil
        self.footer = DropdownFooterView(
            placement: controller.configuration.optionsPosition,
            appearance: appearance)
        self.productStrip = controller.configuration.showProducts
            ? ProductStripView(
                appearance: appearance,
                placement: controller.configuration.optionsPosition,
                layout: controller.configuration.productsLayout,
                imageFallback: controller.configuration.productImageFallback
            )
            : nil
        super.init(frame: .zero)
        overrideUserInterfaceStyle = appearance.mode.userInterfaceStyle
        setUp()
    }

    /// Creates a dropdown with a fresh controller from `configuration`.
    public convenience init(
        configuration: AIAutocompleteController.Configuration,
        appearance: AIAutocompleteAppearance = .default
    ) {
        self.init(controller: AIAutocompleteController(configuration: configuration), appearance: appearance)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AIAutocompleteDropdownView is created programmatically and does not support NSCoding")
    }

    /// The dropdown sizes to the grid's clamped height plus the pill bar's. The
    /// brand footer adds nothing of its own: it overlaps the band the grid
    /// reserves for it, so that height is already inside
    /// `grid.preferredContentHeight` (including when there are no options, where
    /// the band alone is the grid's height). Exposing this as the intrinsic size
    /// (re-published via `onPreferredHeightChange`) lets a SwiftUI host measure
    /// the card correctly — without it, an `.overlay` host would shrink the
    /// dropdown to the proposed (input) height.
    public override var intrinsicContentSize: CGSize {
        let body: CGFloat
        if showsDatePicker {
            body = datePicker.preferredHeight
        } else if showsTimeWheel {
            body = timeWheel.preferredHeight
        } else if showsLocationField {
            body = locationField.preferredHeight
        } else {
            body = grid.preferredContentHeight
        }
        return CGSize(width: UIView.noIntrinsicMetric,
                      height: body + (pillBar?.preferredHeight ?? 0) + (productStrip?.preferredHeight ?? 0))
    }

    private func setUp() {
        // Corner radius, border, and shadow are applied in `styleSurface`
        // (called below and on every appearance change) so an appearance edit
        // restyles the live card. The container clips the content to the
        // rounded corners; the view's own layer stays unmasked so it can cast
        // `dropdownShadow`.
        contentContainer.layer.masksToBounds = true
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentContainer)

        // The glass/blur surface sits behind the grid; the container's
        // `masksToBounds` clips it to the dropdown's rounded corners. It never
        // intercepts touches — the grid (added on top) owns interaction.
        surfaceEffectView.isUserInteractionEnabled = false
        surfaceEffectView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(surfaceEffectView)

        grid.translatesAutoresizingMaskIntoConstraints = false
        // Drives the axis the grid's keyboard-aware clamp measures along. Fixed at
        // construction (the controller's configuration is immutable), so it's set
        // once here rather than re-synced.
        grid.placement = controller.configuration.optionsPosition
        // Which of an option's extras the rows draw. Set once here for the same
        // reason as `placement` — the controller's configuration is immutable.
        grid.showsOptionImages = controller.configuration.showOptionImages
        grid.showsOptionCounts = controller.configuration.showOptionCounts
        // Same story: fixed at construction, and read by the row-height plan the
        // first time options land.
        grid.showsOptionIcons = controller.configuration.showOptionIcons
        // The grid's reserved footer band is applied in `styleSurface()` (called
        // at the end of setup and on every appearance change), since the footer's
        // visibility is a token (`showBrandFooter`).
        grid.onSelectOption = { [weak self] option in
            self?.answer(with: option)
        }
        grid.onCommitOption = { [weak self] in self?.answerMultiSelect(with: $0) }
        // The grid drives this view's height; surface it as `intrinsicContentSize`
        // and re-publish when it changes, so a SwiftUI host (e.g. the `AIAutocomplete`
        // overlay) sizes the dropdown to its content instead of to the proposed
        // (input-sized) height.
        grid.onPreferredHeightChange = { [weak self] in
            self?.invalidateIntrinsicContentSize()
        }
        grid.onOptionExtentChange = { [weak self] in self?.fitMultiSelectDone() }
        contentContainer.addSubview(grid)

        // The calendar shares the grid's span exactly (see
        // `makeLayoutConstraints`), so switching bodies never moves the pill
        // bar or the footer.
        datePicker.translatesAutoresizingMaskIntoConstraints = false
        datePicker.placement = controller.configuration.optionsPosition
        datePicker.isHidden = true
        datePicker.onSelectOption = { [weak self] option in
            self?.answer(with: option)
        }
        datePicker.onPreferredHeightChange = { [weak self] in
            self?.syncDatePickerHeight()
            self?.invalidateIntrinsicContentSize()
        }
        contentContainer.addSubview(datePicker)

        setUpTimeWheel()
        setUpLocationField()

        multiSelectDone.translatesAutoresizingMaskIntoConstraints = false
        multiSelectDone.isHidden = true
        multiSelectDone.onDone = { [weak controller] in
            controller?.commitMultiSelect()
        }
        contentContainer.addSubview(multiSelectDone)

        // The brand footer hugs the card's far edge — away from the input — so
        // it never sits between the input and the options: the bottom edge when
        // the dropdown opens below, the top edge when it floats above.
        footer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(footer)

        if let pillBar {
            pillBar.translatesAutoresizingMaskIntoConstraints = false
            pillBar.onSelectPill = { [weak controller] index in
                controller?.setActivePill(index)
            }
            pillBar.onSkip = { [weak controller] in
                controller?.skipActivePill()
            }
            pillBar.onPreferredHeightChange = { [weak self] in
                self?.invalidateIntrinsicContentSize()
            }
            contentContainer.addSubview(pillBar)
        }
        if let productStrip {
            productStrip.translatesAutoresizingMaskIntoConstraints = false
            productStrip.onSelectProduct = { [weak controller] product in
                controller?.selectProduct(product)
            }
            grid.onUsableHeightChange = { [weak productStrip] usable in productStrip?.usableHeight = usable }
            productStrip.onPreferredHeightChange = { [weak self] in
                self?.applyBandInsets()
                self?.invalidateIntrinsicContentSize()
            }
            // Below the footer in z-order, so the footer's fade still lies over
            // the strip's far band.
            contentContainer.insertSubview(productStrip, belowSubview: footer)
        }
        NSLayoutConstraint.activate(makeLayoutConstraints())

        styleSurface()
        observation.start { [weak self] in
            self?.applyState()
        }
        applyState()

        // `layer.borderColor` / `layer.shadowColor` are CGColor snapshots —
        // UIKit doesn't re-resolve them on an interface-style flip the way it
        // does `backgroundColor`. Re-apply them on a light/dark change so
        // dynamic `dropdownBorderColor` / shadow colors track the trait. The
        // dropdown pill bar's dashed chip strokes are CGColor snapshots too and
        // its chips aren't rebuilt on a bare trait flip, so refresh them here.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: AIAutocompleteDropdownView, _) in
            view.contentContainer.layer.borderColor = view.appearance.dropdownBorderColor
                .resolvedColor(with: view.traitCollection).cgColor
            if let shadow = view.appearance.dropdownShadow {
                view.layer.shadowColor = shadow.color.resolvedColor(with: view.traitCollection).cgColor
            }
            view.pillBar?.refreshTraitDependentColors()
        }
    }

    // The ObservationBridge is owned here and captures self weakly — it tears
    // down with the view; a nonisolated deinit can't touch the main-actor bridge.

    /// The card's full constraint set. The vertical ordering keys off
    /// `optionsPosition`: the pill bar hugs the input-adjacent edge (top when
    /// the dropdown opens below the input, bottom when it floats above —
    /// mirrors React's column-reverse ordering) while the brand footer hugs the
    /// opposite (far) edge. The grid runs the *whole* remaining span — under the
    /// footer, not up to it — and reserves the footer's height as scroll content
    /// on that edge, which is how the option list dissolves behind the footer's
    /// fade instead of being cut off above it (React's negative
    /// `--aia-grid-overlap-bottom` margin pulling the footer over the band).
    private func makeLayoutConstraints() -> [NSLayoutConstraint] {
        let dropdownBelow = controller.configuration.optionsPosition == .below
        var constraints = [
            contentContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentContainer.topAnchor.constraint(equalTo: topAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            surfaceEffectView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            surfaceEffectView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            surfaceEffectView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            surfaceEffectView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            footer.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            dropdownBelow
                ? footer.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
                : footer.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            grid.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            // Pinned to the grid rather than to the container, so the calendar
            // inherits whichever vertical span the pill-bar / placement branch
            // below gives the grid, without restating it.
            datePicker.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            datePicker.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            datePicker.topAnchor.constraint(equalTo: grid.topAnchor),
            datePicker.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
            timeWheel.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            timeWheel.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            timeWheel.topAnchor.constraint(equalTo: grid.topAnchor),
            timeWheel.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
            locationField.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            locationField.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            locationField.topAnchor.constraint(equalTo: grid.topAnchor),
            locationField.bottomAnchor.constraint(equalTo: grid.bottomAnchor),
            multiSelectDone.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            multiSelectDone.trailingAnchor.constraint(equalTo: grid.trailingAnchor)
        ]
        // Done sits at the grid's far edge, just inside the footer's band;
        // `applyBandInsets()` keeps the constant equal to that band.
        let doneEdge = dropdownBelow
            ? multiSelectDone.bottomAnchor.constraint(equalTo: grid.bottomAnchor)
            : multiSelectDone.topAnchor.constraint(equalTo: grid.topAnchor)
        multiSelectDoneEdge = doneEdge
        constraints.append(doneEdge)
        // The vertical chain, input edge first: the pill bar hugs the input,
        // the product strip the footer's (far) edge, and the grid runs between
        // them. `optionsPosition` reverses the whole order — the native reading
        // of the web's `column-reverse`. With neither present the grid spans
        // the card.
        var column: [UIView] = [grid]
        if let pillBar { column.insert(pillBar, at: 0) }
        if let productStrip { column.append(productStrip) }
        if !dropdownBelow { column.reverse() }
        for view in column where view !== grid {
            constraints += [
                view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
            ]
        }
        if let first = column.first, let last = column.last {
            constraints += [
                first.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                last.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
            ]
        }
        for (upper, lower) in zip(column, column.dropFirst()) {
            constraints.append(lower.topAnchor.constraint(equalTo: upper.bottomAnchor))
        }
        return constraints
    }

    /// Applies the dropdown surface for the current `dropdownSurface` mode:
    /// system Liquid Glass (iOS 26+) or a blur-material fallback in `.glass`, the
    /// solid `dropdownBackgroundColor` otherwise. Called on setup and whenever
    /// `appearance` changes — not per observation tick, so a fresh effect object
    /// isn't built on every keystroke.
    private func styleSurface() {
        // Brand footer visibility is a token. The footer floats over the grid's
        // far edge (away from the input) rather than taking a row beside it: the
        // grid reserves the footer's height as scroll content on that edge, so
        // options pass behind the footer while scrolling and the last one can
        // still be scrolled clear of it. Hiding the footer releases that band.
        applyBandInsets()
        // The container's radius clips everything (its masksToBounds is on), so
        // it must track appearance in BOTH modes — setting it only at init froze
        // solid mode at the initial radius and, in glass mode, left the stale
        // rounded clip faintly visible around the material's corners.
        contentContainer.layer.cornerRadius = appearance.dropdownCornerRadius
        switch appearance.dropdownSurface {
        case .glass:
            // No border or shadow — the glass draws its own rim and depth.
            // Round the effect view so that rim follows the corners.
            contentContainer.backgroundColor = .clear
            contentContainer.layer.borderWidth = 0
            layer.shadowOpacity = 0
            surfaceEffectView.isHidden = false
            surfaceEffectView.effect = Self.glassSurfaceEffect()
            surfaceEffectView.layer.cornerRadius = appearance.dropdownCornerRadius
            surfaceEffectView.layer.cornerCurve = .continuous
            surfaceEffectView.layer.masksToBounds = true
        case .solid:
            surfaceEffectView.isHidden = true
            surfaceEffectView.effect = nil
            contentContainer.backgroundColor = appearance.dropdownBackgroundColor
            contentContainer.layer.borderWidth = appearance.dropdownBorderWidth
            contentContainer.layer.borderColor = appearance.dropdownBorderColor
                .resolvedColor(with: traitCollection).cgColor
            // The shadow rides the view's own (unmasked) layer, beneath the
            // clipped container. Opacity is baked into the token's color, so
            // the layer renders at full strength; the path is maintained in
            // `layoutSubviews` (where the final bounds are known).
            if let shadow = appearance.dropdownShadow {
                layer.shadowColor = shadow.color.resolvedColor(with: traitCollection).cgColor
                layer.shadowOpacity = 1
                layer.shadowOffset = shadow.offset
                layer.shadowRadius = shadow.radius
            } else {
                layer.shadowOpacity = 0
            }
        }
        updateShadowPath()
    }

    /// Re-derives the shadow's path from the current bounds and corner radius.
    /// An explicit path keeps the shadow render cheap (no per-frame mask
    /// rasterization) and exact under the close fade's alpha animation. Cleared
    /// when no shadow is active so a stale path can't ghost-render later.
    private func updateShadowPath() {
        guard appearance.dropdownSurface == .solid, appearance.dropdownShadow != nil, !bounds.isEmpty else {
            layer.shadowPath = nil
            return
        }
        layer.shadowPath = UIBezierPath(
            roundedRect: bounds,
            cornerRadius: appearance.dropdownCornerRadius
        ).cgPath
    }

    /// Sizes Done to the options it closes. Runs from the dropdown's layout
    /// and from the grid whenever its options or width change, since a new
    /// list or a rotation does not always lay the dropdown out again.
    func fitMultiSelectDone() {
        guard showsMultiSelectDone else { return }
        multiSelectDone.fitWidth = grid.widestOptionExtent.map {
            $0 - MultiSelectDoneView.Metrics.insets.left
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        // The card resizes as options come and go; keep the shadow's explicit
        // path in lockstep with the final bounds.
        updateShadowPath()
        // Done is as wide as the options it closes; measured once the grid
        // has its width, so a rotation or a new list re-fits it.
        fitMultiSelectDone()
    }

    /// The `.glass` surface effect: system Liquid Glass on iOS 26+, falling back
    /// to a blur material. `UIGlassEffect` exists only in the iOS 26 SDK (shipped
    /// with Xcode 26 / Swift 6.2), and `#available` gates *runtime*, not the
    /// compile-time symbol — so the reference is walled off behind `#if compiler`
    /// too, letting the SDK still build with earlier Xcodes (where it compiles to
    /// the blur fallback).
    private static func glassSurfaceEffect() -> UIVisualEffect {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return UIGlassEffect()
        }
        #endif
        return UIBlurEffect(style: .systemThinMaterial)
    }

    /// Routes a pick — an option row or a calendar day — to the controller,
    /// unless the answer just given is still animating.
    ///
    /// For Core's ~170 ms `inSelectionAnimation` window the card deliberately
    /// keeps the just-answered pill's body frozen on screen (see `applyState`),
    /// which is exactly the window in which a fast second tap lands. Nothing
    /// downstream stops it: `selectOption(_:)` resolves its target at tap time,
    /// so the tap answers *again* — the same pill while it is still on screen,
    /// or the next one with a value from the list the user is still looking at.
    /// The card is not inert for the window (a scroll or a pill tap still
    /// works); only committing another answer is refused.
    private func answer(with option: SuggestionOption) {
        guard !controller.inSelectionAnimation else { return }
        controller.selectOption(option)
    }

    /// A multi_select row tapped outside its checkbox: answer with it now,
    /// under the same gate as ``answer(with:)``.
    private func answerMultiSelect(with option: SuggestionOption) {
        guard !controller.inSelectionAnimation else { return }
        controller.answerMultiSelect(with: option)
    }

    /// The time wheel's commit — Done or hardware Enter — under the same gate
    /// as ``answer(with:)``: `commitTime()` answers through `selectOption(_:)`.
    private func commitTime() {
        guard !controller.inSelectionAnimation else { return }
        controller.commitTime()
    }

    /// The location field's answer — a tapped place or Return — under the
    /// same gate: `commitLocation(at:)` answers through `selectOption(_:)`.
    private func commitLocation(at index: Int?) {
        guard !controller.inSelectionAnimation else { return }
        controller.commitLocation(at: index)
    }

    /// The time wheel shares the grid's span. It reports turns and Done to the
    /// controller, which owns the time.
    private func setUpTimeWheel() {
        timeWheel.translatesAutoresizingMaskIntoConstraints = false
        timeWheel.placement = controller.configuration.optionsPosition
        timeWheel.isHidden = true
        timeWheel.onTurn = { [weak controller] minutes in
            controller?.setTime(minutes: minutes)
        }
        timeWheel.onDone = { [weak self] in
            self?.commitTime()
        }
        timeWheel.onPreferredHeightChange = { [weak self] in
            self?.syncTimeWheelHeight()
            self?.invalidateIntrinsicContentSize()
        }
        contentContainer.addSubview(timeWheel)
    }

    /// The location field reports typing, arrows, answers and focus to the
    /// controller, which owns the search.
    private func setUpLocationField() {
        locationField.translatesAutoresizingMaskIntoConstraints = false
        locationField.placement = controller.configuration.optionsPosition
        locationField.isHidden = true
        locationField.onQuery = { [weak controller] query in
            controller?.setLocationQuery(query)
        }
        locationField.onMove = { [weak controller] delta in
            controller?.moveLocationHighlight(by: delta)
        }
        locationField.onCommit = { [weak self] index in
            self?.commitLocation(at: index)
        }
        locationField.acceptsCommit = { [weak controller] in
            controller?.inSelectionAnimation == false
        }
        locationField.onFocusChange = { [weak controller] focused in
            controller?.setLocationFieldFocused(focused)
        }
        locationField.onPreferredHeightChange = { [weak self] in
            self?.syncLocationFieldHeight()
            self?.invalidateIntrinsicContentSize()
        }
        contentContainer.addSubview(locationField)
    }

    /// The SDK's own words follow `controller.language`. Called from
    /// `applyState()`'s observed render, so a language change re-renders them.
    private func applyLanguage() {
        let language = controller.language
        timeWheel.language = language
        multiSelectDone.language = language
        locationField.language = language
        pillBar?.language = language
        productStrip?.language = language
    }

    /// Renders the card's content: which body shows (option grid, calendar,
    /// time wheel or location field), its rows, and the pill bar. Called by
    /// `applyState()` while open and outside the selection window.
    private func applyContent() {
        // Exactly one body renders. The other is handed an empty list,
        // which is what clears it — so no window exists where both are
        // showing options for the same pill.
        //
        // The calendar is withheld while a request is in flight. An
        // ordinary pill's options are held as skeleton bars for that
        // window, but a month of day cells has no skeleton form worth
        // drawing — and a live calendar over a loading pill bar invites
        // a date answered against suggestions the response is about to
        // replace (the server suggests a plain param followed by a date:
        // answering the first fires the request and hands the date pill
        // the active slot before the response lands). The grid's
        // fallback bars stand in until it does. Mirrors the JS SDK's
        // `showsDateGrid = isDate && !isLoading` in every renderer.
        // The day cells themselves are never handed to the grid, so
        // they can't fall through as skeleton rows either.
        let calendar = controller.dateView
        let time = controller.timeView
        let location = controller.locationView
        // A picker body (calendar or time wheel) is withheld while a
        // request is in flight, as on the web: the response is about to
        // replace the question it would answer.
        let loading = controller.inlineLoading
        setShowsDatePicker(calendar != nil && !loading)
        setShowsTimeWheel(time != nil && !loading)
        setShowsLocationField(location != nil && !loading)
        // A multi_select question gives its rows checkboxes and a Done
        // row; neither shows over loading skeletons, as on the web.
        let multiSelect = loading ? nil : controller.multiSelectView
        setShowsMultiSelectDone(multiSelect != nil)
        // `dropdownOptions` / `dropdownSuggestion` rather than
        // `filteredOptions` / the active pill: while the answer's
        // request is in flight these hold the rows the user just
        // answered, so the skeleton's bar count and widths mirror them
        // instead of whichever pill became active underneath. Outside
        // that window both are exactly the un-mirrored values.
        grid.update(
            options: calendar == nil && time == nil && location == nil ? controller.dropdownOptions : [],
            isLoading: controller.inlineLoading,
            groupKey: Self.optionGroupKey(for: controller.dropdownSuggestion),
            matchQuery: controller.optionFilterQuery,
            picked: multiSelect?.picked)
        datePicker.update(
            month: calendar, selectedISO: controller.selectedDateISO,
            parameter: controller.calendarParameter, type: controller.calendarType,
            rangeStartISO: controller.dateRangeStartISO, selectedEndISO: controller.selectedDateRangeEndISO,
            references: controller.dateReferences
        )
        timeWheel.update(time)
        locationField.update(
            loading ? nil : location,
            widgetFocused: controller.isFocused || controller.isLocationFieldFocused
        )
        applyLanguage()
        pillBar?.update(
            suggestions: controller.dropdownPillSuggestions,
            inlineLoading: controller.inlineLoading,
            showSkipButton: Self.showsSkipButton(for: controller))
        productStrip?.update(products: controller.products)
    }

    private func applyState() {
        let shouldShow = controller.isDropdownOpen
        // Latch the keyboard-dismissal hold while open and focused, drop it once
        // closed. Neither write changes `shouldShow`, so this render stays valid.
        holdTracker.sync(isOpen: shouldShow, window: window)
        let animations = appearance.animationsEnabled
        // iOS 26 `UIGlassEffect` gets stuck hidden if its view's opacity reaches
        // *exactly* 0 and then returns to 1 (a documented UIKit bug, 26.1+). Fading
        // to a near-0 floor instead of 0 (visually indistinguishable) keeps the
        // whole-card fade while never crossing the value that breaks the effect.
        // Solid/blur have no such bug and fade fully to 0.
        let minAlpha: CGFloat = appearance.dropdownSurface == .glass ? 0.02 : 0
        if shouldShow {
            // Content updates apply only while open AND outside the selection
            // window. Selecting an option mutates the text / active pill, so
            // the derived `filteredOptions` would otherwise switch the list
            // mid-pulse — instead the card keeps the just-tapped list frozen
            // for Core's ~170 ms window while the pressed row shows its shade
            // (see SuggestionCell.pressEffectDuration), and the next
            // pill's options (or the fresh response) land on the tick that
            // flips `inSelectionAnimation` off. Same freeze-while-animating
            // idea as the close fade below, which is the analogue of React
            // rendering a snapshot through its 400ms close transition: late
            // state changes can't reflow or collapse the card mid-fade.
            // The skip button's disabled gate is applied OUTSIDE the freeze
            // below, because the freeze covers exactly the window in which the
            // gate is on: routed through the frozen `update(...)` it could only
            // ever arrive as `false`, leaving the button opaque and
            // tap-responsive while `skipActivePill()` silently no-ops.
            pillBar?.setSkipDisabled(controller.inSelectionAnimation)
            multiSelectDone.isEnabled = !controller.inSelectionAnimation
            if !controller.inSelectionAnimation { applyContent() }

            // Re-opening mid-fade: discard the fade and resume from the current
            // alpha, so a quick blur→refocus doesn't blink.
            closeAnimator?.stopAnimation(true)
            closeAnimator = nil

            let wasHidden = isHidden
            isHidden = false
            if wasHidden { alpha = animations ? minAlpha : 1 }
            if animations, alpha < 1 {
                // Already fading in: let that fade finish rather than restart it.
                if openAnimator == nil {
                    // The card stays tappable through its own fade — see
                    // `makeOpenFade()`. The options are arriving in this exact
                    // window (the row cascade starts as the card appears), so it
                    // is also the window a quick user is most likely to tap in.
                    let fade = Self.makeOpenFade()
                    fade.addAnimations { [weak self] in self?.alpha = 1 }
                    fade.addCompletion { [weak self] _ in self?.openAnimator = nil }
                    openAnimator = fade
                    fade.startAnimation(afterDelay: Self.openFadeDelay)
                }
            } else {
                openAnimator?.stopAnimation(true)
                openAnimator = nil
                alpha = 1
            }
        } else if !isHidden, closeAnimator == nil {
            // A close during the open fade leaves from wherever the fade got to.
            openAnimator?.stopAnimation(true)
            openAnimator = nil
            grid.clearHighlight()
            // Focus must not stay in a field nobody can see.
            locationField.idle()
            // Fade only a dropdown that's actually on screen — a cold view
            // (initial applyState during init, before any window) starts out
            // un-hidden and must collapse instantly, not linger fading.
            guard animations, window != nil else {
                alpha = 1
                isHidden = true
                updatePositionTracking()
                return
            }
            // The options box leaves as one fade (genui, 280 ms), with no
            // slide or scale. The content stays pinned for the duration — the
            // updates above are gated on `shouldShow` — so blur-driven state
            // changes can't reflow the card mid-fade. (Geometry can still
            // re-clamp, e.g. when a departing keyboard frees up space; the fade
            // covers it.)
            let animator = UIViewPropertyAnimator(duration: Self.closeFadeDuration, timingParameters: Self.fadeTiming)
            animator.addAnimations { [weak self] in self?.alpha = minAlpha }
            animator.addCompletion { [weak self] position in
                guard let self, position == .end else { return }
                self.closeAnimator = nil
                self.isHidden = true
                self.alpha = 1
                self.updatePositionTracking()
            }
            closeAnimator = animator
            animator.startAnimation()
        }
        updatePositionTracking()
    }

    /// Swaps the dropdown's body between the option grid and the calendar. The
    /// hidden one keeps its constraints (both share the grid's span), so the
    /// swap is a visibility flip plus a re-measure — never a relayout of the
    /// card's other sections.
    private func setShowsDatePicker(_ shows: Bool) {
        guard shows != showsDatePicker else { return }
        showsDatePicker = shows
        datePicker.isHidden = !shows
        grid.isHidden = shows || showsTimeWheel || showsLocationField
        syncDatePickerHeight()
        // A body swap changes which view answers for the card's height.
        invalidateIntrinsicContentSize()
    }

    /// Reserves the far-edge band on every body: the footer's height, or the
    /// Done row's while a multi_select question is open (grid only — the
    /// calendar and the wheel never show with it). Also shows or hides the
    /// footer, which never sits under a picker's own Done button.
    private func applyBandInsets() {
        // A picker with its own Done button (multi_select, the time wheel) ends
        // on that button: the footer is not shown under it (the web hides
        // `[data-aia-footer]` the same way).
        let showsFooter = appearance.showBrandFooter && !showsMultiSelectDone && !showsTimeWheel
        footer.isHidden = !showsFooter
        let footerBand: CGFloat
        let visibleFooterBand = showsFooter ? DropdownFooterView.preferredHeight : 0
        // The band belongs to whatever sits against the footer: the strip while
        // it has cards, otherwise the body.
        productStrip?.footerBandInset = visibleFooterBand
        grid.trailingChromeHeight = productStrip?.preferredHeight ?? 0
        if let productStrip, productStrip.preferredHeight > 0 {
            footerBand = 0
        } else {
            footerBand = visibleFooterBand
        }
        let doneBand = showsMultiSelectDone ? MultiSelectDoneView.Metrics.rowHeight : 0
        grid.reservedBandInset = footerBand + doneBand
        // The calendar can't scroll, so it reserves the same band as padding
        // rather than as scroll content — otherwise the last week would sit
        // under the footer.
        datePicker.reservedBandInset = footerBand
        timeWheel.reservedBandInset = footerBand
        locationField.reservedBandInset = footerBand
        multiSelectDoneEdge?.constant = controller.configuration.optionsPosition == .below
            ? -footerBand
            : footerBand
    }

    /// Shows or hides the multi_select Done row and re-reserves its band.
    private func setShowsMultiSelectDone(_ shows: Bool) {
        guard shows != showsMultiSelectDone else { return }
        showsMultiSelectDone = shows
        multiSelectDone.isHidden = !shows
        applyBandInsets()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// Swaps the dropdown's body between the option grid and the time wheel,
    /// the same way as `setShowsDatePicker`.
    private func setShowsTimeWheel(_ shows: Bool) {
        guard shows != showsTimeWheel else { return }
        showsTimeWheel = shows
        timeWheel.isHidden = !shows
        grid.isHidden = shows || showsDatePicker || showsLocationField
        applyBandInsets()
        syncTimeWheelHeight()
        invalidateIntrinsicContentSize()
    }

    /// Swaps the dropdown's body between the option grid and the location
    /// field, the same way as `setShowsDatePicker`.
    private func setShowsLocationField(_ shows: Bool) {
        guard shows != showsLocationField else { return }
        showsLocationField = shows
        locationField.isHidden = !shows
        grid.isHidden = shows || showsDatePicker || showsTimeWheel
        syncLocationFieldHeight()
        invalidateIntrinsicContentSize()
    }

    /// Keeps ``locationFieldHeight`` on the field's preferred height while it
    /// is the body (it grows as places land), and out of the layout otherwise.
    private func syncLocationFieldHeight() {
        guard showsLocationField else {
            locationFieldHeight.isActive = false
            return
        }
        let height = locationField.preferredHeight
        if abs(locationFieldHeight.constant - height) > 0.5 {
            locationFieldHeight.constant = height
            setNeedsLayout()
            superview?.setNeedsLayout()
        }
        locationFieldHeight.isActive = true
    }

    /// Keeps ``timeWheelHeight`` on the wheel's current preferred height while
    /// it is the body, and out of the layout otherwise.
    private func syncTimeWheelHeight() {
        guard showsTimeWheel else {
            timeWheelHeight.isActive = false
            return
        }
        let height = timeWheel.preferredHeight
        if abs(timeWheelHeight.constant - height) > 0.5 {
            timeWheelHeight.constant = height
            // The change can land inside a layout pass (an appearance
            // restyle re-applies the band insets), which does not request
            // another; ask for one so a constraint-sized host resizes.
            setNeedsLayout()
            superview?.setNeedsLayout()
        }
        timeWheelHeight.isActive = true
    }

    /// Keeps ``datePickerHeight`` on the calendar's current preferred height
    /// while it is the body, and out of the layout otherwise so the grid's own
    /// height constraint decides again.
    private func syncDatePickerHeight() {
        guard showsDatePicker else {
            datePickerHeight.isActive = false
            return
        }
        let height = datePicker.preferredHeight
        if abs(datePickerHeight.constant - height) > 0.5 {
            datePickerHeight.constant = height
            setNeedsLayout()
            superview?.setNeedsLayout()
        }
        datePickerHeight.isActive = true
    }

    /// Identity of the suggestion whose options the grid is rendering — the JS
    /// SDK's `"<type> <text>"` group key (`renderDropdown`), which the grid uses
    /// to decide when to send the scroll position back to the top: a selection
    /// that moves the user to the next parameter opens its list at the first
    /// option, while filtering the *same* list keeps the position they scrolled
    /// to. Empty when there is no suggestion (the grid renders nothing).
    ///
    /// Derived from `dropdownPillSuggestions` rather than the raw first unfilled
    /// suggestion: in re-edit mode that collection is the synthetic pill for the
    /// param being re-edited — i.e. the suggestion whose cached options
    /// `filteredOptions` is actually showing — so switching which completed param
    /// is under re-edit counts as a new group here. The JS key, read off the
    /// server's first unfilled suggestion, doesn't move in that case; matching it
    /// literally would strand the new list at the previous one's scroll offset.
    /// Internal for test access.
    static func optionGroupKey(for suggestion: Suggestion?) -> String {
        guard let suggestion else { return "" }
        return "\(suggestion.parameter) \(suggestion.text)"
    }

    /// Whether the bar should end in the trailing skip button, given the
    /// controller's current state. The bar itself decides the rest (it only
    /// shows the button next to a real, skippable pill — never on the fallback
    /// loading skeleton), so this is the *host's* half of the gate.
    ///
    /// Mirrors the JS SDK's single `showsSkip` expression: the consumer opted
    /// in; re-edit isn't running (an already answered param isn't skippable,
    /// so the button hides for the duration); no calendar is answering a date
    /// the user wrote (the bar names that span, not a skippable question —
    /// Core's `skipActivePill` refuses there too); and the input
    /// carries something. That last one keeps the pristine, never-typed state
    /// free of the affordance — the user has nothing to skip *past* yet, and on
    /// web the footer hint likewise withholds "→ to skip" until they type.
    /// ``AIAutocompleteController/skipActivePill()`` stays callable throughout,
    /// so a headless or Tier 2 consumer keeps the action either way.
    ///
    /// Whitespace-only text counts as empty, matching JS's `text.trim()`.
    /// Internal for test access.
    static func showsSkipButton(for controller: AIAutocompleteController) -> Bool {
        guard controller.configuration.showSkipButton, controller.editingParam == nil,
              controller.editingIdentified == nil else { return false }
        return !controller.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        // Leaving the hierarchy mid-fade: kill the in-flight close animation
        // rather than letting it run to completion inside a detached view, and
        // land on the fade's end state so a later re-attach doesn't resurrect
        // a half-transparent dropdown.
        // Leaving the window: stop watching it for taps (the recognizer must not
        // outlive this view) and drop any hold, so a detached dropdown can't keep
        // `isDropdownOpen` up behind a blurred input.
        if newWindow == nil {
            holdTracker.invalidate()
            if let fade = openAnimator {
                fade.stopAnimation(true)
                openAnimator = nil
                alpha = 1
            }
        }
        if newWindow == nil, let animator = closeAnimator {
            animator.stopAnimation(true)
            closeAnimator = nil
            isHidden = true
            alpha = 1
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        // Kick off the initial-suggestions fetch so Tier 2 is drop-in: pairing a
        // custom input with this dropdown needs no lifecycle wiring. `start()`
        // no-ops when a fetch already ran or is underway (e.g. the consumer — or
        // the Tier 1 container embedding this view — started it first), and the
        // dropdown never calls `stop()`, so detaching it can't cancel a fetch
        // the consumer's input kicked off.
        if window != nil {
            controller.start()
            // Re-attach the tap watch for a dropdown that is already open.
            holdTracker.sync(isOpen: controller.isDropdownOpen, window: window)
        }
        // Window attach/detach flips whether the dropdown is on screen; (re)start or
        // tear down the per-frame re-clamp accordingly. Detach (`window == nil`)
        // invalidates the link, which also breaks `CADisplayLink`'s strong hold on
        // its target.
        updatePositionTracking()
    }

    /// Starts the position-tracking display link when the dropdown is on screen
    /// (in a window and unhidden) and stops it otherwise. Idempotent — safe to call
    /// from every visibility (`applyState`) and window (`didMoveToWindow`) change.
    private func updatePositionTracking() {
        let shouldTrack = window != nil && !isHidden
        if shouldTrack {
            guard positionTracker == nil else { return }
            // Route through a weak proxy: `CADisplayLink` retains its target, so
            // targeting `self` directly would keep the dropdown alive until the link
            // is invalidated. The proxy makes the no-leak guarantee independent of
            // teardown ordering.
            let link = CADisplayLink(
                target: DisplayLinkProxy(target: self),
                selector: #selector(DisplayLinkProxy.tick))
            link.add(to: .main, forMode: .common)
            positionTracker = link
        } else {
            positionTracker?.invalidate()
            positionTracker = nil
        }
    }

    /// Re-clamps the dropdown's height against its current on-screen position, so
    /// it stays above the keyboard after something *moves* it without resizing it —
    /// a wrapping pill growing the input above it, which slides this view down. A
    /// pure move triggers no `layoutSubviews`, so the re-clamp must be driven by
    /// whoever observes the move: the Tier 1 `AIAutocompleteView` forwards it from
    /// its `layoutSubviews` (same pass, no lag), and under SwiftUI — where the
    /// hosted view gets no geometry callback at all on a move — `positionTracker`
    /// drives it every frame while visible. Idempotent — the underlying height write
    /// is guarded on a real change.
    public func recomputeHeightForCurrentPosition() {
        grid.recomputeHeightForCurrentPosition()
    }

    // MARK: - Keyboard navigation (forwarded by the host input view)

    /// Moves the dropdown highlight by `delta` tappable options (wraps).
    ///
    /// No-op while the calendar is showing: the date body is a system
    /// `UIDatePicker`, which owns its own selection, focus and accessibility
    /// interaction. Forwarding arrows into it would fight the control rather
    /// than drive it.
    ///
    /// While the time wheel is showing, the wheel is not a list: a positive
    /// `delta` (down) moves the time a step later and a negative one a step
    /// earlier, as the JS SDK's ArrowDown / ArrowUp do.
    public func moveHighlight(by delta: Int) {
        guard !showsDatePicker else { return }
        if showsLocationField {
            controller.moveLocationHighlight(by: delta)
            return
        }
        if showsTimeWheel {
            guard delta != 0 else { return }
            controller.stepTime(by: delta > 0 ? TimeOfDay.stepMinutes : -TimeOfDay.stepMinutes)
            return
        }
        grid.moveHighlight(by: delta)
    }

    /// Commits the highlighted option. Returns whether a selection fired.
    ///
    /// Always false while the calendar is showing — there is no highlight to
    /// commit, because the system picker reports its own selection as the user
    /// changes it.
    ///
    /// While the time wheel is showing, commits its time once the user has
    /// moved it. Before that it is only a suggestion, so this returns false
    /// and the host's Enter keeps meaning "submit", as in the JS SDK.
    ///
    /// While a multi_select question is open, this is the web's Enter: with
    /// nothing picked yet the highlighted row is picked first, then every pick
    /// is committed (none skips the question). Always returns true there.
    @discardableResult
    public func selectHighlighted() -> Bool {
        if showsDatePicker { return false }
        if showsLocationField {
            // Answers with the highlighted place, else what the field holds;
            // with neither, Enter keeps meaning "submit".
            guard let view = controller.locationView,
                  view.highlighted >= 0 || !view.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            commitLocation(at: nil)
            return true
        }
        if let multiSelect = controller.multiSelectView {
            if multiSelect.picked.isEmpty { grid.selectHighlighted() }
            controller.commitMultiSelect()
            return true
        }
        if showsTimeWheel {
            guard controller.timeView?.isTouched == true else { return false }
            // Consumed even when refused, so Enter never falls through to submit.
            commitTime()
            return true
        }
        return grid.selectHighlighted()
    }

    /// Clears the keyboard highlight. (For the time wheel's Escape, call
    /// ``AIAutocompleteController/resetTime()``.)
    public func clearHighlight() {
        grid.clearHighlight()
    }
}

/// Weak forwarding target for the dropdown's position `CADisplayLink`. The link
/// retains its target, so targeting the view directly would keep it alive after it
/// leaves the hierarchy; routing through this proxy keeps the dropdown's lifetime
/// independent of when the link is invalidated.
private final class DisplayLinkProxy {
    weak var target: AIAutocompleteDropdownView?

    init(target: AIAutocompleteDropdownView) {
        self.target = target
    }

    @objc
    func tick() {
        // A `CADisplayLink` added to the main run loop fires on the main thread, so
        // the hop into the main-actor view is safe — mirrors the grid's keyboard
        // observer.
        MainActor.assumeIsolated {
            target?.recomputeHeightForCurrentPosition()
        }
    }
}
