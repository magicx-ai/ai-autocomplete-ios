import AIAutocompleteCore
import UIKit

/// Tier 1 drop-in: a complete autocomplete input — `PillTextView` plus the
/// suggestion dropdown — backed by an `AIAutocompleteController`. Add it to a
/// view hierarchy and it fetches on appear, fills pills, and (with a submit
/// button) submits + resets. Style via `appearance`.
///
/// ```swift
/// let view = AIAutocompleteView(configuration: .init(apiConfig: .apiKey(key)))
/// view.appearance = .brand
/// stack.addArrangedSubview(view)
/// ```
public final class AIAutocompleteView: UIView {
    private let textView: PillTextView
    /// The suggestion dropdown, or `nil` when `showsDropdown` is `false` (the
    /// input-only mode the SwiftUI `AIAutocomplete` wrapper uses, pairing this
    /// with a separately-positioned dropdown so the input's size is independent).
    private let dropdown: AIAutocompleteDropdownView?
    private let inputRow = UIStackView()
    /// Draws the input surface (background + border) behind `inputRow`; a
    /// `UIStackView` can't render a background itself.
    private let inputContainer = UIView()
    private let outerStack = UIStackView()
    private var didStartFetching = false
    /// Last `outerStack` height published via `invalidateIntrinsicContentSize`,
    /// so `layoutSubviews` only republishes when the content height changes.
    private var reportedHeight: CGFloat = -1
    /// The input↔dropdown gap constraint (`appearance.dropdownGap`), retained so an
    /// appearance change updates its constant in place. `nil` in input-only mode.
    private var dropdownGapConstraint: NSLayoutConstraint?
    /// The tap recognizer installed on a plain-`UIView` submit button (a
    /// `UIControl` uses target/action instead), tracked so it can be removed
    /// when the button is replaced.
    private var submitTapRecognizer: UITapGestureRecognizer?
    /// The submit button currently in `inputRow` — the custom `submitButtonView`,
    /// the built-in `defaultSubmitButton`, or `nil`. Tracked so `refreshSubmitButton`
    /// can tear the previous one's wiring down when the resolved button changes.
    private var installedSubmitButton: UIView?
    /// The built-in circular up-arrow submit button, shown when no custom
    /// `submitButtonView` is set and `showsSubmitButton` is `true`. Matches
    /// React's default `SubmitButton`. Built on first use (so a view with a
    /// custom button never allocates it) and restyled when `appearance` changes.
    private(set) var defaultSubmitButton: UIButton?
    /// Re-labels the default submit button when `controller.language` changes.
    private let languageObservation = ObservationBridge()
    /// The default submit button's width/height constraints, retained so an
    /// `appearance.submitButtonSize` change can update their constants in place.
    private var submitButtonSizeConstraints: [NSLayoutConstraint] = []
    /// Re-styles the default submit button when `controller.isReady` flips.
    /// Owned here and captures self weakly, like the other views' bridges.
    private let readiness = ObservationBridge()
    /// The readiness the default submit button was last styled for.
    private var submitShowsReady = false

    /// The controller driving this view. Read its state or call its mutators
    /// for external control (clear, deeplink pre-fill, etc.).
    public var controller: AIAutocompleteController { textView.controller }

    /// Visual styling, propagated to the input and dropdown.
    public var appearance: AIAutocompleteAppearance {
        didSet {
            overrideUserInterfaceStyle = appearance.mode.userInterfaceStyle
            textView.appearance = appearance
            dropdown?.appearance = appearance
            if let dropdownGapConstraint {
                let above = controller.configuration.optionsPosition == .above
                dropdownGapConstraint.constant = above ? -appearance.dropdownGap : appearance.dropdownGap
            }
            inputRow.spacing = appearance.submitButtonSpacing
            styleInputContainer()
            if let button = defaultSubmitButton {
                styleDefaultSubmitButton(button)
            }
        }
    }

    /// A consumer-supplied submit button. Tapping it submits and resets (Tier 1
    /// auto-reset) — supply visuals only; the SDK wires the tap. When
    /// `nil` (the default), the built-in default arrow button is shown instead,
    /// unless `showsSubmitButton` is `false`.
    public var submitButtonView: UIView? {
        didSet { refreshSubmitButton() }
    }

    /// Whether Tier 1 shows a submit button at all. `true` (the default) shows
    /// the custom `submitButtonView` when set, otherwise the built-in default
    /// arrow button; `false` shows none. Mirrors React's `submitButton={null}`
    /// opt-out (where the default — `undefined` — shows the built-in button).
    public var showsSubmitButton: Bool = true {
        didSet { refreshSubmitButton() }
    }

    /// Creates a Tier 1 view with a fresh controller from `configuration`.
    /// Flips `telemetrySource` to `.fullSDK`.
    ///
    /// `showsDropdown` defaults to `true` (the all-in-one input + dropdown). Pass
    /// `false` for an input-only view that you pair with a separately-positioned
    /// `AIAutocompleteDropdownView` over the same controller — so the dropdown's
    /// size can't affect the input's layout.
    public convenience init(
        configuration: AIAutocompleteController.Configuration,
        appearance: AIAutocompleteAppearance = .default,
        showsDropdown: Bool = true
    ) {
        var configuration = configuration
        configuration.telemetrySource = .fullSDK
        self.init(
            controller: AIAutocompleteController(configuration: configuration),
            appearance: appearance,
            showsDropdown: showsDropdown
        )
    }

    /// Creates a Tier 1 view over an existing controller (e.g. a test fixture
    /// or an externally-held controller). See `showsDropdown` above.
    public init(
        controller: AIAutocompleteController,
        appearance: AIAutocompleteAppearance = .default,
        showsDropdown: Bool = true
    ) {
        self.appearance = appearance
        self.textView = PillTextView(controller: controller, appearance: appearance)
        self.dropdown = showsDropdown
            ? AIAutocompleteDropdownView(controller: controller, appearance: appearance)
            : nil
        super.init(frame: .zero)
        overrideUserInterfaceStyle = appearance.mode.userInterfaceStyle
        setUp()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AIAutocompleteView is created programmatically and does not support NSCoding")
    }

    private func setUp() {
        // Hug content vertically so the view settles at its `intrinsicContentSize`
        // height instead of stretching to fill — both under a height-free Auto
        // Layout parent and under SwiftUI's `UIViewRepresentable` (which would
        // otherwise expand it to the proposed height).
        setContentHuggingPriority(.required, for: .vertical)

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.setContentHuggingPriority(.defaultLow, for: .horizontal)

        inputRow.axis = .horizontal
        inputRow.alignment = .center
        inputRow.spacing = appearance.submitButtonSpacing
        inputRow.translatesAutoresizingMaskIntoConstraints = false
        inputRow.addArrangedSubview(textView)

        // The input row is inset inside its surface (so text/pills don't touch
        // the border) via `appearance.inputInsets`, applied in
        // `styleInputContainer` — the default is the Mobile frame's 10pt edge
        // padding.
        inputContainer.addSubview(inputRow)
        NSLayoutConstraint.activate([
            inputRow.leadingAnchor.constraint(equalTo: inputContainer.layoutMarginsGuide.leadingAnchor),
            inputRow.trailingAnchor.constraint(equalTo: inputContainer.layoutMarginsGuide.trailingAnchor),
            inputRow.topAnchor.constraint(equalTo: inputContainer.layoutMarginsGuide.topAnchor),
            inputRow.bottomAnchor.constraint(equalTo: inputContainer.layoutMarginsGuide.bottomAnchor)
        ])
        styleInputContainer()

        outerStack.axis = .vertical
        outerStack.translatesAutoresizingMaskIntoConstraints = false
        // The view's intrinsic height tracks the input alone — the dropdown is NOT in
        // this stack. It floats out of flow (added below), so opening it never
        // resizes the view or pushes sibling content (React's `position: absolute`).
        outerStack.addArrangedSubview(inputContainer)
        addSubview(outerStack)
        // Pinned on three sides only: the stack sizes to its own content height, and
        // `intrinsicContentSize` reports it (a strict bottom pin would make the height
        // self-referential). This mirrors how the UIKit demo pins the view itself.
        NSLayoutConstraint.activate([
            outerStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            outerStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            outerStack.topAnchor.constraint(equalTo: topAnchor)
        ])

        // The dropdown floats out of the view's layout: pinned to the input's edge
        // (top for `.below`, bottom for `.above`) but contributing nothing to the
        // intrinsic height, so it overlays surrounding content instead of pushing it
        // — matching the SwiftUI wrapper and the React `position: absolute` contract.
        // `clipsToBounds = false` lets it draw past the input-sized bounds; the
        // `point(inside:)` override extends hit-testing to cover it. Keeping the view
        // a fixed size also means a self-sizing host (SwiftUI) can never feed the
        // `.above` clamp into a layout loop — the dropdown's height is its own
        // concern, decoupled from the view's frame.
        if let dropdown {
            clipsToBounds = false
            dropdown.translatesAutoresizingMaskIntoConstraints = false
            // Taps on the input (or submit button) are inside the widget: they
            // never release a dropdown held open after a keyboard dismissal.
            dropdown.inputHostView = self
            // The location search field hands focus back to this input.
            dropdown.locationFocusReturnTarget = textView
            addSubview(dropdown)
            let dropdownAbove = controller.configuration.optionsPosition == .above
            let gap = dropdownAbove
                ? dropdown.bottomAnchor.constraint(equalTo: outerStack.topAnchor, constant: -appearance.dropdownGap)
                : dropdown.topAnchor.constraint(equalTo: outerStack.bottomAnchor, constant: appearance.dropdownGap)
            dropdownGapConstraint = gap
            NSLayoutConstraint.activate([
                dropdown.leadingAnchor.constraint(equalTo: leadingAnchor),
                dropdown.trailingAnchor.constraint(equalTo: trailingAnchor),
                gap
            ])
        }

        // `layer.borderColor` is a CGColor snapshot — unlike `backgroundColor`,
        // UIKit doesn't re-resolve it when the interface style flips. Re-apply
        // the surface styling on a light/dark change so a dynamic `inputBorderColor`
        // (e.g. `.label`) tracks the trait.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: AIAutocompleteView, _) in
            view.styleInputContainer()
        }

        // Install the trailing submit button (built-in default, since no custom
        // one is set yet) after `textView` so it sits to its right in the row.
        refreshSubmitButton()
        readiness.start { [weak self] in self?.applyReadiness() }
    }

    /// Applies the surface tokens (background, border, corner radius, content
    /// insets) to the input container so it reads as a card matching the dropdown.
    private func styleInputContainer() {
        inputContainer.backgroundColor = appearance.inputBackgroundColor
        inputContainer.layer.cornerRadius = appearance.inputCornerRadius
        inputContainer.layer.borderWidth = appearance.inputBorderWidth
        inputContainer.layer.borderColor = appearance.inputBorderColor.resolvedColor(with: traitCollection).cgColor
        // The leading margin floors at the tightest inset the dropdown's card
        // can still follow (`SuggestionGridView.minimumInputLeadingInset`): the
        // card's own padding cannot go negative, so a tighter field would pull
        // the typed text left of the option text below it. Flooring the applied
        // margin — not the stored token — keeps the two on one line.
        var insets = appearance.inputInsets
        insets.left = max(SuggestionGridView.minimumInputLeadingInset, insets.left)
        inputContainer.layoutMargins = insets
    }

    // MARK: - Sizing

    /// The view sizes to its content height. Under Auto Layout (the UIKit demo
    /// pins three sides) this lets the input + dropdown drive the height; under
    /// SwiftUI's `UIViewRepresentable` it's the only height signal the wrapper
    /// needs — no measuring container required.
    public override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: outerStack.frame.height)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        // The stack sizes itself to its content (it isn't pinned to the bottom),
        // so when that height changes — the input grows a line, the dropdown
        // opens or closes — republish the intrinsic height.
        if abs(reportedHeight - outerStack.frame.height) > 0.5 {
            reportedHeight = outerStack.frame.height
            invalidateIntrinsicContentSize()
        }
        // `super.layoutSubviews()` has positioned the stack, so the dropdown now
        // sits at its final on-screen position. Re-clamp its height against that
        // position: when a wrapping pill grows the input, the dropdown only *moves*
        // down (its bounds don't change), so UIKit wouldn't call the grid's own
        // `layoutSubviews` — without this nudge a too-tall dropdown computed for the
        // shorter input would extend behind the keyboard. Idempotent and guarded.
        dropdown?.recomputeHeightForCurrentPosition()
    }

    /// Extends hit-testing past the input-sized `bounds` to the floating dropdown, so
    /// taps on options register even though it draws outside the view
    /// (`clipsToBounds = false`). Gated on the dropdown being open (its model alpha is
    /// 1) and unhidden: a closed or closing dropdown reads alpha 0 and is treated as
    /// gone, so the view never claims touches in the space it would occupy.
    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) { return true }
        guard let dropdown, !dropdown.isHidden, dropdown.alpha > 0.01 else { return false }
        return dropdown.frame.contains(point)
    }

    /// Fall-through safety net for out-of-bounds taps. `point(inside:)` extends our
    /// hit-test rect to cover the floating dropdown; if a tap there is claimed by the
    /// dropdown (or any subview) that view handles it. But if nothing claims it and
    /// `super.hitTest` resolves back to `self` while the point is outside our real
    /// bounds, return nil so it falls through to sibling content rather than being
    /// swallowed by this handler-less container. Taps inside the input's own bounds
    /// are untouched.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if hit === self, !super.point(inside: point, with: event) { return nil }
        return hit
    }

    // MARK: - Public controls

    /// Makes the input first responder.
    @discardableResult
    public func focus() -> Bool {
        textView.becomeFirstResponder()
    }

    /// Resigns first responder. Like any keyboard dismissal, this leaves an
    /// open dropdown on screen until the next tap outside the widget; call
    /// `controller.setDropdownHeld(false)` too to close it at once.
    @discardableResult
    public func blur() -> Bool {
        textView.resignFirstResponder()
    }

    /// Clears all input + state and rotates the session.
    public func reset() {
        controller.reset()
    }

    // MARK: - Lifecycle

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        languageObservation.start { [weak self] in
            guard let self else { return }
            // Read before the optional chain so the language stays tracked even
            // while no default button exists.
            let label = UIStrings.submit(language: self.controller.language)
            self.defaultSubmitButton?.accessibilityLabel = label
        }
        // First attach of this window session only. Gating autoFocus with the
        // same flag (not just start()) prevents a same-window reparent from
        // re-focusing a field the user deliberately blurred.
        guard !didStartFetching else { return }
        didStartFetching = true
        controller.start()
        // Skip autoFocus when the view attaches beneath a modal: first responder
        // is global, so focusing a field the user can't see or touch slides the
        // keyboard in OVER the presented sheet (e.g. an app rebuilding this view
        // while its settings sheet is up). The view is not re-focused when the
        // modal dismisses — the user taps the field, like any blurred input.
        if controller.configuration.autoFocus, !isCoveredByPresentedController {
            focus()
        }
    }

    /// Whether a modal presentation is covering the screen this view lives in.
    /// Finds the nearest view controller in the responder chain, then walks its
    /// containment (`parent`) chain — a presentation owned by ANY ancestor sits
    /// over this view. The walk is explicit because UIKit stores a presentation
    /// on the VC that served as its presentation context: relying on
    /// `presentedViewController`'s documented ancestor resolution from just the
    /// nearest VC can miss the modal when this view lives in an intermediate
    /// child (e.g. a container VC whose *parent* presented the sheet).
    ///
    /// A view *inside* the presented controller reports `false` — nothing in its
    /// own containment chain holds a presentation — so autocomplete hosted in a
    /// sheet still auto-focuses; and if that sheet presents a further sheet, the
    /// walk correctly reports covered.
    private var isCoveredByPresentedController: Bool {
        var responder: UIResponder? = next
        while let current = responder {
            if let host = current as? UIViewController {
                var ancestor: UIViewController? = host
                while let viewController = ancestor {
                    if viewController.presentedViewController != nil { return true }
                    ancestor = viewController.parent
                }
                return false
            }
            responder = current.next
        }
        return false
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            languageObservation.cancel()
            controller.stop()
            didStartFetching = false
        }
    }

    // MARK: - Submit button

    /// The submit button that should currently be installed: the custom
    /// override if set, otherwise the built-in default — or `nil` when
    /// `showsSubmitButton` is off.
    private var resolvedSubmitButton: UIView? {
        guard showsSubmitButton else { return nil }
        if let submitButtonView { return submitButtonView }
        if let defaultSubmitButton { return defaultSubmitButton }
        let button = makeDefaultSubmitButton()
        defaultSubmitButton = button
        return button
    }

    /// Reconciles the installed submit button with `resolvedSubmitButton`,
    /// tearing down the previous button's tap/target wiring and installing the
    /// new one as the trailing arranged subview of `inputRow`.
    private func refreshSubmitButton() {
        let new = resolvedSubmitButton
        guard new !== installedSubmitButton else { return }

        if let old = installedSubmitButton {
            if old.superview === inputRow {
                inputRow.removeArrangedSubview(old)
                old.removeFromSuperview()
            }
            if let control = old as? UIControl {
                control.removeTarget(self, action: #selector(handleSubmit), for: .touchUpInside)
            } else if let submitTapRecognizer {
                // Remove the tap recognizer installed on a plain-UIView old
                // button, so a retained reference can't fire a ghost submit and
                // its target no longer retains self.
                old.removeGestureRecognizer(submitTapRecognizer)
                self.submitTapRecognizer = nil
            }
        }

        installedSubmitButton = new
        guard let new else { return }
        new.setContentHuggingPriority(.required, for: .horizontal)
        inputRow.addArrangedSubview(new)
        if let control = new as? UIControl {
            control.addTarget(self, action: #selector(handleSubmit), for: .touchUpInside)
        } else {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleSubmit))
            new.addGestureRecognizer(tap)
            submitTapRecognizer = tap
        }
    }

    /// Builds the built-in default submit button: a `submitButtonSize` circle
    /// (default 28×28) with an up-arrow glyph — black circle / white glyph on
    /// light, inverting to white / black on dark — the Mobile frame's
    /// `arrow.up.circle.fill` rendered as a `UIButton` so
    /// `submitButtonBackgroundColor` / `submitButtonForegroundColor` (React's
    /// `--aia-submit-bg` / `--aia-submit-color`) still apply. A `UIControl`, so
    /// `refreshSubmitButton` wires it via target/action rather than a tap
    /// recognizer.
    private func makeDefaultSubmitButton() -> UIButton {
        var config = UIButton.Configuration.filled()
        config.cornerStyle = .capsule
        // The explicit size constraints own the button's footprint; the
        // configuration's default content insets would only fight them.
        config.contentInsets = .zero
        let button = UIButton(configuration: config)
        button.accessibilityLabel = UIStrings.submit(language: controller.language)
        button.translatesAutoresizingMaskIntoConstraints = false
        let constraints = [
            button.widthAnchor.constraint(equalToConstant: appearance.submitButtonSize),
            button.heightAnchor.constraint(equalToConstant: appearance.submitButtonSize)
        ]
        submitButtonSizeConstraints = constraints
        NSLayoutConstraint.activate(constraints)
        // Re-writes the just-set constraint constants (a no-op) — accepted so
        // every appearance-driven property stays single-sourced in
        // styleDefaultSubmitButton rather than duplicating the color/image
        // application here.
        styleDefaultSubmitButton(button)
        return button
    }

    /// Applies the appearance-driven tokens to the default submit button —
    /// colors, diameter, and the glyph (scaled with the diameter so the arrow
    /// keeps its proportions when `submitButtonSize` changes). Called on
    /// creation and whenever `appearance` changes.
    private func styleDefaultSubmitButton(_ button: UIButton) {
        // Quiet until the query is ready, then the accent fill (motion spec
        // step 6; `applyReadiness` animates the flip).
        button.configuration?.baseBackgroundColor = submitShowsReady
            ? appearance.submitButtonBackgroundColor : appearance.submitButtonIdleBackgroundColor
        button.configuration?.baseForegroundColor = submitShowsReady
            ? appearance.submitButtonForegroundColor : appearance.submitButtonIdleForegroundColor
        button.transform = submitShowsReady ? CGAffineTransform(scaleX: 1.08, y: 1.08) : .identity
        // Size the glyph via the configuration's preferred symbol configuration,
        // NOT one baked into the UIImage: UIButton.Configuration applies its own
        // (body-sized) symbol configuration over an image-embedded one, which
        // rendered the arrow oversized. The preferred configuration always wins,
        // keeping the glyph at the same 12/26 ratio the SwiftUI demo's custom
        // button uses — so the two render identically.
        button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(
            pointSize: (appearance.submitButtonSize * 12 / 26).rounded(), weight: .semibold)
        button.configuration?.image = UIImage(systemName: "arrow.up")
        for constraint in submitButtonSizeConstraints {
            constraint.constant = appearance.submitButtonSize
        }
    }

    /// Tracks `controller.isReady`: the default submit button eases to the
    /// accent fill and scales to 1.08 over 250 ms when the query is ready, and
    /// back when it isn't (snaps under Reduce Motion).
    private func applyReadiness() {
        let ready = controller.isReady
        guard ready != submitShowsReady else { return }
        submitShowsReady = ready
        guard let button = defaultSubmitButton else { return }
        guard appearance.animationsEnabled, window != nil else { return styleDefaultSubmitButton(button) }
        // The fill lives in the button's configuration, which doesn't animate
        // on its own, so a cross-dissolve blends it. A cross-dissolve would snap
        // the transform, so the scale runs in its own animator alongside it.
        let fromTransform = button.transform
        UIView.transition(
            with: button, duration: 0.25,
            options: [.transitionCrossDissolve, .curveEaseInOut, .allowUserInteraction]
        ) {
            self.styleDefaultSubmitButton(button)
            button.transform = fromTransform
        }
        let toTransform = ready ? CGAffineTransform(scaleX: 1.08, y: 1.08) : .identity
        let scale = UIViewPropertyAnimator(
            duration: 0.25,
            timingParameters: UICubicTimingParameters(
                controlPoint1: CGPoint(x: 0.2, y: 0.8), controlPoint2: CGPoint(x: 0.2, y: 1)))
        scale.isUserInteractionEnabled = true
        scale.addAnimations { button.transform = toTransform }
        scale.startAnimation()
    }

    @objc
    private func handleSubmit() {
        // The whole Tier 1 sequence — empty-input guard, submit, then (unless
        // `resetOnSubmit` is off) reset and re-fetch of initial suggestions —
        // lives on the controller so headless consumers share it (tdb.md §2).
        controller.submitFromTier1()
    }
}
