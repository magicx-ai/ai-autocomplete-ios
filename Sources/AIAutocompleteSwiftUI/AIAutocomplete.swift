import AIAutocompleteCore
import AIAutocompleteUIKit
import SwiftUI
import UIKit

// Tier 1 SwiftUI entry point: a `UIViewRepresentable` over `AIAutocompleteView` (tdb.md §6.3).

/// A complete autocomplete input for SwiftUI: a pill-aware text field with its
/// suggestion dropdown, backed by an `AIAutocompleteController`. Drop it into a
/// view and it fetches on appear, fills pills, and (with a `submitButton`)
/// submits and resets.
///
/// ```swift
/// AIAutocomplete(configuration: .init(
///     apiConfig: .apiKey(.init(apiKey: key)),
///     onSubmit: { result in print(result.query) }
/// ))
/// .aiAutocompleteAppearance(.brand)
/// .padding()
/// ```
///
/// Style it with `.aiAutocompleteAppearance(_:)` rather than native SwiftUI
/// styling modifiers — the wrapped UIKit view can't honor `.font(_:)`,
/// `.foregroundStyle(_:)`, etc.
///
/// `@MainActor` because both initializers construct/retain the `@MainActor`
/// `AIAutocompleteController` and `body` drives its `start()` / `stop()` from
/// the `onAppear` / `onDisappear` closures (which aren't themselves
/// main-actor-isolated). SwiftUI always calls `View.init` and `body` on the
/// main thread, so this is the honest annotation — and it keeps the type clean
/// under `-strict-concurrency=complete`. Mirrors the UIKit
/// `AIAutocompleteView`, which inherits `@MainActor` from `UIView`.
@MainActor
public struct AIAutocomplete: View {
    /// SwiftUI owns the controller's lifetime. Created once from the initial
    /// value; a BYO controller is held by reference, so external mutation and
    /// `@Observable` updates flow through unchanged. `private(set)` (not
    /// `private`) so `@testable` tests can read the init-built controller to
    /// verify the Tier 1 telemetry-source flip; SwiftUI mutates the `@State`
    /// through its own storage, not this setter, so keeping the setter closed
    /// off costs nothing.
    @State private(set) var controller: AIAutocompleteController

    /// Appearance set by `.aiAutocompleteAppearance(_:)` higher in the tree.
    /// When present it overrides the init-time appearance.
    @Environment(\.aiAutocompleteAppearance) private var environmentAppearance

    /// Appearance passed to the initializer; the fallback when the
    /// `.aiAutocompleteAppearance(_:)` modifier isn't applied.
    private let initialAppearance: AIAutocompleteAppearance

    /// SwiftUI content hosted as the trailing submit button, set via
    /// `submitButton(_:)`. `nil` shows the built-in default arrow button.
    private var submitContent: AnyView?

    /// Whether the submit button is suppressed entirely, set via
    /// `submitButtonHidden(_:)`.
    private var hidesSubmitButton = false

    /// Whether the built-in dropdown attachment is suppressed, set via
    /// `dropdownHidden(_:)` — the consumer then anchors the dropdown to a view
    /// of their choice with `.aiAutocompleteDropdown(_:)`.
    private var hidesDropdown = false

    /// Two-way focus binding set via `focused(_:)`. `nil` leaves focus
    /// uncontrolled (the view still manages its own first-responder state).
    private var focusBinding: FocusState<Bool>.Binding?

    /// Creates a Tier 1 view with a fresh controller from `configuration`.
    /// Flips `telemetrySource` to `.fullSDK`, matching the UIKit Tier 1 view.
    public init(
        configuration: AIAutocompleteController.Configuration,
        appearance: AIAutocompleteAppearance = .default
    ) {
        var configuration = configuration
        configuration.telemetrySource = .fullSDK
        _controller = State(initialValue: AIAutocompleteController(configuration: configuration))
        self.initialAppearance = appearance
    }

    /// Creates a Tier 1 view over an existing controller — e.g. one you also
    /// read for Tier 2, or a test fixture. The caller keeps the controller's
    /// telemetry source as configured.
    public init(
        controller: AIAutocompleteController,
        appearance: AIAutocompleteAppearance = .default
    ) {
        _controller = State(initialValue: controller)
        self.initialAppearance = appearance
    }

    /// The environment appearance wins when set; otherwise the init value.
    private var resolvedAppearance: AIAutocompleteAppearance {
        environmentAppearance ?? initialAppearance
    }

    public var body: some View {
        // The input and dropdown are laid out as two separate views: the input is a
        // representable with its own (fixed) frame, and the dropdown floats over it
        // via the shared `.aiAutocompleteDropdown(_:)` overlay — the same modifier
        // Tier 2 consumers apply to a custom input. Keeping the dropdown out of the
        // input's layout means its height can never move the input — the textfield
        // stays put while the dropdown grows, shrinks, or scrolls. The dropdown is
        // its own SwiftUI view, so it keeps its own hit-testing frame and stays
        // tappable.
        //
        // The UIKit view starts/stops fetching on window attach/detach, but
        // `.onAppear` / `.onDisappear` are the SwiftUI-semantic signals (a view can
        // stay window-attached while logically off-screen in a TabView or
        // NavigationStack). On first appear up to three signals fire — the UIKit
        // view's `didMoveToWindow`, the dropdown's own `onAppear` (baked into the
        // `.aiAutocompleteDropdown` modifier), and this `onAppear` — so `start()`
        // is called up to three times. It guards on `currentTask`, so only the
        // first call is live; the rest are true no-ops. `stop()` is likewise
        // idempotent and preserves state.
        // `dropdownHidden(_:)` detaches the dropdown from the input: the input
        // renders alone and the consumer anchors `.aiAutocompleteDropdown(_:)`
        // to a view of their choice (e.g. a card wrapping the input alongside
        // other controls), sharing the same controller.
        Group {
            if hidesDropdown {
                input
            } else {
                input.aiAutocompleteDropdown(controller, appearance: resolvedAppearance)
            }
        }
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
    }

    /// The wrapped UIKit input (no dropdown). The dropdown is overlaid in `body`.
    ///
    /// A consumer's `@FocusState` is also attached with SwiftUI's own
    /// `.focused(_:)`. SwiftUI only lets a `@FocusState` hold `true` while a
    /// view bound through that modifier has focus; written from our
    /// observation loop alone it snapped straight back to `false`, so the
    /// binding never tracked a field the user tapped into — and clearing it to
    /// blur was then a no-op, because nothing had changed. With the native
    /// modifier in place SwiftUI follows the hosted text view's first-responder
    /// state itself, and the representable's `syncFocus` still turns a
    /// consumer-initiated change into `focus()` / `blur()`.
    @ViewBuilder
    private var input: some View {
        let representable = AIAutocompleteRepresentable(
            controller: controller,
            appearance: resolvedAppearance,
            submitContent: submitContent,
            hidesSubmitButton: hidesSubmitButton,
            focusBinding: focusBinding
        )
        if let focusBinding {
            representable.focused(focusBinding)
        } else {
            representable
        }
    }
}

extension AIAutocomplete {
    /// Supplies the trailing submit button's appearance. Tapping it submits the
    /// current query and resets the input (Tier 1 auto-reset).
    ///
    /// Provide visuals only — the tap is wired to submit by the SDK, so a bare
    /// `Image` or styled `Text` is the intent, not a `Button` with its own
    /// action:
    ///
    /// ```swift
    /// AIAutocomplete(configuration: config)
    ///     .submitButton {
    ///         Image(systemName: "arrow.up")
    ///             .font(.system(size: 15, weight: .semibold))
    ///             .foregroundStyle(.white)
    ///             .frame(width: 32, height: 32)
    ///             .background(.black, in: .circle)
    ///     }
    /// ```
    public func submitButton<Content: View>(@ViewBuilder _ content: () -> Content) -> AIAutocomplete {
        var copy = self
        copy.submitContent = AnyView(content())
        return copy
    }

    /// Hides the trailing submit button entirely — no built-in arrow and no
    /// `submitButton(_:)` content. The SwiftUI counterpart of the UIKit view's
    /// `showsSubmitButton = false` (React's `submitButton={null}` opt-out).
    /// Submission still works through the keyboard return key.
    ///
    /// ```swift
    /// AIAutocomplete(configuration: config)
    ///     .submitButtonHidden()
    /// ```
    public func submitButtonHidden(_ hidden: Bool = true) -> AIAutocomplete {
        var copy = self
        copy.hidesSubmitButton = hidden
        return copy
    }

    /// Detaches the dropdown from the input: the Tier 1 view renders the input
    /// alone, and you anchor the dropdown yourself by applying
    /// `.aiAutocompleteDropdown(_:appearance:)` to any view, sharing the same
    /// controller. Use this when the input sits inside a larger container (a
    /// card with other controls) that the dropdown should align to instead of
    /// the bare input.
    ///
    /// ```swift
    /// VStack {
    ///     AIAutocomplete(controller: controller)
    ///         .dropdownHidden()
    ///     buttonRow
    /// }
    /// .aiAutocompleteDropdown(controller)   // dropdown aligns to the card
    /// ```
    ///
    /// Without this opt-out, applying `.aiAutocompleteDropdown` elsewhere would
    /// render a second dropdown.
    public func dropdownHidden(_ hidden: Bool = true) -> AIAutocomplete {
        var copy = self
        copy.hidesDropdown = hidden
        return copy
    }

    /// Binds the input's focus to a `@FocusState` Boolean, forwarding to the
    /// underlying `UITextView`'s first-responder state in both directions:
    /// setting the binding focuses/blurs the field, and the user focusing or
    /// dismissing the field updates the binding.
    ///
    /// ```swift
    /// @FocusState private var isFocused: Bool
    ///
    /// AIAutocomplete(configuration: config)
    ///     .focused($isFocused)
    /// ```
    ///
    /// This is the wrapper's analog of SwiftUI's native `.focused(_:)`: it
    /// attaches that modifier to the wrapped input and bridges a change of the
    /// binding to the `UITextView`'s first responder.
    public func focused(_ binding: FocusState<Bool>.Binding) -> AIAutocomplete {
        var copy = self
        copy.focusBinding = binding
        return copy
    }
}

/// Hosts the UIKit `AIAutocompleteView`. Kept `private` to the module — SwiftUI
/// consumers only ever see `AIAutocomplete`.
private struct AIAutocompleteRepresentable: UIViewRepresentable {
    let controller: AIAutocompleteController
    let appearance: AIAutocompleteAppearance
    let submitContent: AnyView?
    let hidesSubmitButton: Bool
    let focusBinding: FocusState<Bool>.Binding?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> AIAutocompleteView {
        // Input-only: the dropdown is rendered separately by `AIAutocomplete.body`
        // as a floating overlay, so this view's frame tracks just the input and
        // never grows with the dropdown.
        AIAutocompleteView(controller: controller, appearance: appearance, showsDropdown: false)
    }

    func updateUIView(_ uiView: AIAutocompleteView, context: Context) {
        // SwiftUI calls this on every parent re-render, not just when the
        // appearance changes. Assigning unconditionally would fire the view's
        // `didSet` — which restyles `PillTextView`, the dropdown, and gradient
        // layers — at animation frame rate. Guard on `Equatable` (cheap value
        // comparison, no rendering) so we only restyle on a real change.
        if uiView.appearance != appearance {
            uiView.appearance = appearance
        }
        // Guarded like `appearance` above: the setter's didSet reconciles the
        // installed button, so only drive it on a real change.
        let showsSubmitButton = !hidesSubmitButton
        if uiView.showsSubmitButton != showsSubmitButton {
            uiView.showsSubmitButton = showsSubmitButton
        }
        syncSubmitButton(on: uiView, coordinator: context.coordinator)
        syncFocus(on: uiView, coordinator: context.coordinator)
    }

    /// Forwards the `@FocusState` binding to the view's first responder. The
    /// reverse direction (user focus → binding) is driven by the Coordinator's
    /// observation of `controller.isFocused`.
    private func syncFocus(on uiView: AIAutocompleteView, coordinator: Coordinator) {
        guard let focusBinding else { return }
        coordinator.focusBinding = focusBinding
        coordinator.startFocusObservation(controller)

        let wantsFocus = focusBinding.wrappedValue
        // First sync just records a baseline — never drives focus — so the
        // binding's initial value can't fight `autoFocus`.
        let bindingChanged = coordinator.lastBindingValue != nil
            && wantsFocus != coordinator.lastBindingValue
        coordinator.lastBindingValue = wantsFocus

        // Drive the first responder only when the *binding* changed (a
        // consumer-initiated focus request) and disagrees with the view. When
        // the binding only differs because the user focused/blurred the field —
        // or because the field auto-focused on appear — the change is flowing
        // view → binding (via the observation loop); re-applying it here would
        // fight that (e.g. blur a field the user just tapped, or that autoFocus
        // just focused, because the binding still reads its initial `false`).
        guard bindingChanged, wantsFocus != controller.isFocused else { return }
        if wantsFocus {
            uiView.focus()
        } else {
            uiView.blur()
        }
    }

    /// Bridges the SwiftUI submit content into the UIKit view's
    /// `submitButtonView` slot. The host's view is a plain `UIView` (not a
    /// `UIControl`), so `AIAutocompleteView` drives it with a tap recognizer →
    /// submit + reset; the hosted content supplies visuals only.
    private func syncSubmitButton(on uiView: AIAutocompleteView, coordinator: Coordinator) {
        guard let submitContent else {
            if let host = coordinator.submitHost {
                // Reverse the containment in the order Apple's docs require:
                // willMove(toParent: nil) → remove the view → removeFromParent().
                host.willMove(toParent: nil)
                uiView.submitButtonView = nil
                host.removeFromParent()
                coordinator.submitHost = nil
            }
            return
        }

        let host: UIHostingController<AnyView>
        if let existing = coordinator.submitHost {
            existing.rootView = submitContent   // reflect @State-driven content changes
            host = existing
        } else {
            host = UIHostingController(rootView: submitContent)
            host.sizingOptions = .intrinsicContentSize
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            coordinator.submitHost = host
            uiView.submitButtonView = host.view
        }

        // Establish the parent–child view-controller relationship Apple's docs
        // require for an embedded `UIHostingController`. Without it, SwiftUI
        // lifecycle in the hosted content — `.onAppear`, `.task`, entrance
        // animations — never fires, because `viewWillAppear`/`viewDidAppear`
        // aren't delivered to an unparented controller. Trait propagation
        // (color scheme, Dynamic Type) flows through the view hierarchy and so
        // works regardless, which is why this is an easy gap to miss.
        //
        // Done here rather than at creation, and guarded on `host.parent`,
        // because the nearest parent VC may not be resolvable on the first
        // `updateUIView`; this re-checks each pass until it parents exactly once.
        if host.parent == nil, let parentVC = uiView.parentViewController {
            parentVC.addChild(host)
            host.didMove(toParent: parentVC)
        }
    }

    /// Holds per-view state across `updateUIView` calls: the submit button's
    /// `UIHostingController` (kept alive so its SwiftUI content keeps rendering
    /// and receiving the host view's tap) and the focus observation loop that
    /// pushes `controller.isFocused` back into the `@FocusState` binding.
    @MainActor
    final class Coordinator {
        var submitHost: UIHostingController<AnyView>?
        var focusBinding: FocusState<Bool>.Binding?

        /// Last binding value applied to the view, to distinguish a
        /// consumer-initiated focus request from a view-initiated focus change.
        var lastBindingValue: Bool?

        private var observingFocus = false
        private weak var observedController: AIAutocompleteController?

        /// Starts a one-shot-per-coordinator observation of `isFocused`. Idempotent.
        func startFocusObservation(_ controller: AIAutocompleteController) {
            guard !observingFocus else { return }
            observingFocus = true
            observedController = controller
            observeFocus()
        }

        /// `withObservationTracking` fires `onChange` once, so re-arm after each
        /// change. The binding write is deferred to the next main-actor turn so
        /// we never mutate SwiftUI state synchronously inside a view update.
        private func observeFocus() {
            guard let controller = observedController else { return }
            let focused = withObservationTracking {
                controller.isFocused
            } onChange: { [weak self] in
                Task { @MainActor in self?.observeFocus() }
            }
            if let binding = focusBinding, binding.wrappedValue != focused {
                Task { @MainActor [weak self] in
                    guard let self, let binding = self.focusBinding else { return }
                    if binding.wrappedValue != focused { binding.wrappedValue = focused }
                }
            }
        }
    }
}

private extension UIView {
    /// The nearest ancestor view controller in the responder chain, or `nil` if
    /// the view isn't yet hosted by one. Used to parent an embedded
    /// `UIHostingController` to its containing controller.
    var parentViewController: UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let viewController = current as? UIViewController { return viewController }
            responder = current.next
        }
        return nil
    }
}
