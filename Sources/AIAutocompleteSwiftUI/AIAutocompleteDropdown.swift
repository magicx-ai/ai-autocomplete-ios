import AIAutocompleteCore
import AIAutocompleteUIKit
import SwiftUI

// Tier 2 SwiftUI entry point: a `UIViewRepresentable` over `AIAutocompleteDropdownView` (tdb.md §6.3).

/// The suggestion dropdown as a standalone SwiftUI view. Pair it with your own
/// input — wire the text via `controller.textBinding` (or `updateText(_:)`) and
/// forward focus with `setFocused(_:)` — when you want the library's dropdown
/// but a custom input. For the all-in-one input + dropdown, use `AIAutocomplete`.
/// To float the dropdown over your input instead of placing it yourself, apply
/// `.aiAutocompleteDropdown(_:)` to the input view.
///
/// The controller is **shared**: hold it yourself (e.g. `@State`). On appear the
/// dropdown calls `controller.start()` (idempotent) so the initial suggestions
/// load with no lifecycle wiring; it never calls `stop()`, so unmounting it
/// can't cancel a fetch your input kicked off.
///
/// ```swift
/// @State private var controller = AIAutocompleteController(
///     configuration: .init(apiConfig: .apiKey(key))
/// )
/// @FocusState private var isFocused: Bool
///
/// var body: some View {
///     MyCustomTextField(text: controller.textBinding)
///         .focused($isFocused)
///         .onChange(of: isFocused) { _, focused in controller.setFocused(focused) }
///         .aiAutocompleteDropdown(controller)
/// }
/// ```
///
/// Style it with `.aiAutocompleteAppearance(_:)`.
///
/// The view sizes itself vertically — the SDK computes the dropdown's height
/// from its content and clamps it to the space available above the keyboard —
/// so position it where its edge should sit (a stack or an overlay) rather
/// than proposing it a height.
///
/// `@MainActor` because `body`'s `onAppear` closure calls the `@MainActor`
/// controller — `View`'s isolation only covers `body` itself, not plain
/// closures (cf. `AIAutocomplete`).
@MainActor
public struct AIAutocompleteDropdown: View {
    /// Shared with the consumer's input view. Held by reference, so its
    /// `@Observable` updates drive the dropdown.
    private let controller: AIAutocompleteController

    /// Appearance set by `.aiAutocompleteAppearance(_:)` higher in the tree.
    /// When present it overrides the init-time appearance.
    @Environment(\.aiAutocompleteAppearance) private var environmentAppearance

    /// Appearance passed to the initializer; the fallback when the
    /// `.aiAutocompleteAppearance(_:)` modifier isn't applied.
    private let initialAppearance: AIAutocompleteAppearance

    /// Creates a dropdown over an existing controller — the same one your input
    /// view reads and mutates.
    public init(
        controller: AIAutocompleteController,
        appearance: AIAutocompleteAppearance = .default
    ) {
        self.controller = controller
        self.initialAppearance = appearance
    }

    /// The environment appearance wins when set; otherwise the init value.
    private var resolvedAppearance: AIAutocompleteAppearance {
        environmentAppearance ?? initialAppearance
    }

    public var body: some View {
        // The dropdown keeps itself clamped above the keyboard from inside UIKit: a
        // display link in `AIAutocompleteDropdownView` re-clamps its height against
        // its on-screen position every frame while visible. SwiftUI positions the
        // hosted view by moving its *host*, so the view gets no geometry callback
        // when the input grows or the keyboard animates (or when an above-placed
        // dropdown slides as the input grows) — driving the re-clamp from the UIKit
        // side (rather than a `GeometryReader` → `@State` → `updateUIView` round-trip,
        // which coalesces and lags under rapid typing) is what makes it reliable for
        // both placements, matching the always-works UIKit Tier 1 path.
        //
        // `fixedSize` makes the view self-size vertically: the UIKit view owns its
        // height (row-count math, clamped to the available space), so a parent's
        // height proposal is never meaningful — an `.overlay` proposes the *base
        // view's* height (which would clip the dropdown to the input), and a stack
        // can stretch or squeeze it. Baked in here so every consumer gets the
        // correct sizing without knowing this representable subtlety; width stays
        // proposal-driven so the dropdown fills whatever width it's given.
        AIAutocompleteDropdownRepresentable(controller: controller, appearance: resolvedAppearance)
            .fixedSize(horizontal: false, vertical: true)
            // Drop-in lifecycle: load the initial suggestions with no wiring.
            // `start()` no-ops when a fetch already ran or is underway (the
            // consumer's input, or the Tier 1 wrapper, may have started it
            // first). Never `stop()` — unmounting the dropdown must not cancel
            // a fetch the input kicked off.
            .onAppear { controller.start() }
    }
}

extension View {
    /// Floats the suggestion dropdown over this view — your custom input — on
    /// the controller-configured edge (`optionsPosition`), with the appearance's
    /// `dropdownGap` between them. The dropdown stays out of the input's layout,
    /// so its growth can never move the input, and the SDK clamps its height to
    /// the space available above the keyboard. While the dropdown is open (and
    /// through its close fade), the modified view is raised to `zIndex(1)` so
    /// the dropdown draws over sibling content in the enclosing stack; closed,
    /// it keeps default stacking. Apply your own `.zIndex(_:)` after this
    /// modifier to re-order it among other elevated siblings.
    ///
    /// This is the same placement the Tier 1 `AIAutocomplete` uses internally;
    /// applying it to a custom input is the whole Tier 2 layout story:
    ///
    /// ```swift
    /// MyCustomTextField(text: controller.textBinding)
    ///     .aiAutocompleteDropdown(controller)
    /// ```
    ///
    /// Use the standalone `AIAutocompleteDropdown` view instead when you want
    /// to place the dropdown yourself (e.g. in a stack).
    ///
    /// `@MainActor` because it constructs the modifier holding the `@MainActor`
    /// controller; SwiftUI always builds view bodies on the main thread.
    @MainActor
    public func aiAutocompleteDropdown(
        _ controller: AIAutocompleteController,
        appearance: AIAutocompleteAppearance = .default
    ) -> some View {
        modifier(DropdownOverlayModifier(controller: controller, appearance: appearance))
    }
}

/// Overlays `AIAutocompleteDropdown` on the modified content (the consumer's
/// input view) per the controller's `optionsPosition`. Kept `private` to the
/// module — consumers only ever see `.aiAutocompleteDropdown(_:appearance:)`.
///
/// `@MainActor` for the same reason as `AIAutocomplete`: it retains the
/// `@MainActor` controller and `body(content:)`'s helper properties read it.
@MainActor
private struct DropdownOverlayModifier: ViewModifier {
    let controller: AIAutocompleteController
    let appearance: AIAutocompleteAppearance

    /// Appearance set by `.aiAutocompleteAppearance(_:)` higher in the tree.
    /// When present it overrides the parameter (mirrors the dropdown view).
    @Environment(\.aiAutocompleteAppearance) private var environmentAppearance

    /// The dropdown's measured height, used to lift it above the input in
    /// `.above` mode. Tracked in `@State` so it updates as the dropdown's
    /// content grows/shrinks — an alignment guide reading the height can't,
    /// because SwiftUI resolves it once against the representable's initial
    /// (zero) intrinsic height and never re-resolves it.
    @State private var dropdownHeight: CGFloat = 0

    /// Trails `controller.isDropdownOpen` through the close: the UIKit dropdown
    /// fades out over 400ms after the controller closes (the React close
    /// transition — see `AIAutocompleteDropdownView.applyState`), and dropping
    /// the elevation on the logical flip would pop the still-visible dropdown
    /// behind siblings for the whole fade. The `.task(id:)` below clears this
    /// only after the fade has played out; re-opening mid-fade cancels the
    /// pending drop, mirroring the UIKit side's resume-from-current-alpha.
    @State private var holdsElevationThroughCloseFade = false

    /// The environment appearance wins when set; otherwise the parameter.
    private var resolvedAppearance: AIAutocompleteAppearance {
        environmentAppearance ?? appearance
    }

    /// Whether the dropdown floats above the input (vs. the default, below).
    /// Read from the controller's immutable configuration.
    private var isAbove: Bool {
        controller.configuration.optionsPosition == .above
    }

    // The input↔dropdown gap comes from `resolvedAppearance.dropdownGap`,
    // captured as a local `Sendable` CGFloat before entering the (`@Sendable`)
    // `alignmentGuide` closures so they never touch main-actor state.

    /// The `.overlay` is chosen by placement *outside* its content closure (vs.
    /// one overlay whose content is an `if isAbove { … }`): the overlay positions
    /// its content by reading the content's alignment guide, and a guide set
    /// inside a `@ViewBuilder` conditional (`_ConditionalContent`) does NOT surface
    /// to the enclosing overlay — it falls back to the default (content edge on the
    /// input edge), dropping the dropdown straight on top of the textfield. Each
    /// branch below applies its guide directly to the overlay's content.
    @ViewBuilder
    func body(content: Content) -> some View {
        // `.overlay` proposes the input's height to its content, but the dropdown
        // self-sizes vertically (it bakes in `fixedSize`), taking its own
        // intrinsic (SDK-capped) height instead and overflowing past the input.
        let dropdown = AIAutocompleteDropdown(controller: controller, appearance: resolvedAppearance)
            .frame(maxWidth: .infinity, alignment: .top)
        let gap = resolvedAppearance.dropdownGap
        Group {
            if isAbove {
                // The overlay is `.top`-aligned (dropdown top at the input's top); lift it
                // by its own height plus the gap so its BOTTOM sits just above the input's
                // TOP and it grows upward. The lift comes from the @State height (captured
                // as a local `Sendable` value), NOT `$0[.bottom]`: `$0[.bottom]` is
                // resolved once against the representable's initial (zero) intrinsic height
                // and never re-resolved when the dropdown gains content, leaving it
                // overlapping the input; driving the guide off `@State` (fed by the
                // `GeometryReader`) forces a re-layout — and re-resolve — on every height
                // change. An alignment guide (not `.offset`) is used so the hosted UIView's
                // `convert(to: window)` reflects the move and the SDK's keyboard clamp
                // stays correct.
                let lift = dropdownHeight + gap
                content.overlay(alignment: .top) {
                    dropdown
                        .background(
                            GeometryReader { proxy in
                                Color.clear
                                    .onChange(of: proxy.size.height, initial: true) { _, height in
                                        dropdownHeight = height
                                    }
                            }
                        )
                        .alignmentGuide(.top) { _ in lift }
                }
            } else {
                // Pin the dropdown's TOP to the input's BOTTOM (plus a gap) so it floats
                // below the input, without participating in its layout. The guide value is
                // constant (`$0[.top]` is always 0), so it needs no height tracking.
                content.overlay(alignment: .bottom) {
                    dropdown.alignmentGuide(.bottom) { $0[.top] - gap }
                }
            }
        }
        // The open dropdown overflows the input's frame, and stack siblings all
        // sit at the default `zIndex` of 0, where declaration order wins — so
        // content declared after the input would draw over the dropdown. While
        // the dropdown is open (or fading closed), raise the modified view
        // (input + overlay composite together) so the dropdown draws above
        // underlying content with no consumer wiring, matching the React SDK's
        // `z-index: 10` on the dropdown. Gated on visibility so a closed input
        // keeps default stacking — it never steals draw order or taps from
        // siblings (toasts, scrims) the consumer laid out to overlap it, and
        // with two inputs in one stack the open one outranks the closed one
        // regardless of declaration order. A consumer's own outer `.zIndex(_:)`
        // overrides this (the trait nearest the enclosing stack wins); like all
        // `zIndex`, it orders siblings within the same stack container only.
        .zIndex(controller.isDropdownOpen || holdsElevationThroughCloseFade ? 1 : 0)
        .task(id: controller.isDropdownOpen) {
            if controller.isDropdownOpen {
                holdsElevationThroughCloseFade = true
            } else {
                // Match the UIKit close fade (0.4s) with a small buffer; the
                // `id:` flip cancels this sleep when the dropdown re-opens
                // mid-fade, keeping the elevation held with no gap. Skipped
                // straight to the drop when animations are off (the hide is
                // instant — holding would let the invisible composite shadow
                // siblings' hit-testing for half a second).
                if resolvedAppearance.animationsEnabled {
                    try? await Task.sleep(for: .seconds(0.45))
                }
                // Checked outside the animation branch: today the no-sleep path
                // can't observe a cancellation (no suspension point), but the
                // guard placement shouldn't depend on that staying true.
                guard !Task.isCancelled else { return }
                holdsElevationThroughCloseFade = false
            }
        }
    }
}

/// Hosts the UIKit `AIAutocompleteDropdownView`. Kept `private` to the module —
/// SwiftUI consumers only ever see `AIAutocompleteDropdown`.
private struct AIAutocompleteDropdownRepresentable: UIViewRepresentable {
    let controller: AIAutocompleteController
    let appearance: AIAutocompleteAppearance

    func makeUIView(context: Context) -> AIAutocompleteDropdownView {
        AIAutocompleteDropdownView(controller: controller, appearance: appearance)
    }

    func updateUIView(_ uiView: AIAutocompleteDropdownView, context: Context) {
        // SwiftUI calls this on every parent re-render, not just on an appearance
        // change. The `appearance` `didSet` rebuilds the grid layout and reapplies
        // state, so guard on `Equatable` (a cheap value compare, no rendering) and
        // restyle only on a real change. Mirrors the Tier 1 `AIAutocompleteRepresentable`.
        if uiView.appearance != appearance {
            uiView.appearance = appearance
        }
        // Re-clamp immediately on a SwiftUI-driven update (appearance/state change).
        // Continuous position tracking is the dropdown's own display link's job; this
        // just lands a fresh clamp without waiting for the next frame. Cheap and
        // idempotent — the underlying height write is guarded on a real change.
        uiView.recomputeHeightForCurrentPosition()
    }
}
