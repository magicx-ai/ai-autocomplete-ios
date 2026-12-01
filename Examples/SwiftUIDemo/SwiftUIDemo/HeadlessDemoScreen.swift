//
//  HeadlessDemoScreen.swift
//  SwiftUIDemo
//
//  The headless integration path: a consumer-owned SwiftUI TextField driving
//  AIAutocompleteController, paired with the SDK's Tier 2 dropdown via the
//  `.aiAutocompleteDropdown(_:)` overlay. Joins the SwiftUI and UIKit tabs so
//  the dropdown can be stress-tested against an input the SDK doesn't control.
//

import AIAutocompleteCore
import AIAutocompleteSwiftUI
// AIAutocompleteSwiftUI links UIKit + Core transitively; these imports only
// *name* the Core config types and `AIAutocompleteAppearance` (Xcode's
// MemberImportVisibility).
import AIAutocompleteUIKit
import SwiftUI

/// Headless tab content. Reads the shared settings and rebuilds the inner view
/// (fresh controller) when the key, the dropdown position, or the pill
/// placement changes — all fixed at the controller's construction. The
/// additional context is deliberately *not* in the identity: this tab holds
/// the controller, so it takes the mutable path (`controller.additionalContext`)
/// and the next request simply carries the new value.
struct HeadlessDemoScreen: View {
    let apiKey: String

    @Environment(DemoSettings.self) private var settings

    var body: some View {
        HeadlessAutocomplete(
            apiKey: apiKey,
            optionsPosition: settings.optionsPosition.optionsPosition,
            pillPlacement: settings.pillPlacement.pillPlacement,
            additionalContext: settings.additionalContext,
            endpoint: settings.suggestEndpoint
        )
        // The endpoint is construction-time, so it joins the identity — the
        // context, applied in place, still doesn't.
        .id("\(apiKey)-\(settings.optionsPosition.rawValue)-\(settings.pillPlacement.rawValue)-dev\(settings.useDevEndpoint)")
    }
}

/// The consumer side of the headless contract — three lines of wiring:
/// `controller.textBinding` on the field, `.aiAutocompleteDropdown(_:)` to
/// float the dropdown, and a focus forward via `setFocused(_:)`. Lifecycle is
/// automatic (the dropdown starts the controller on appear) and submit is one
/// call (`submitAndReset()`).
///
/// Inline pills can't render in a plain `TextField` — switch pill placement to
/// "Dropdown" in the appearance editor to see queued params in this mode.
///
/// `@MainActor` because `init` constructs the `@MainActor`
/// `AIAutocompleteController` and the `onChange`/button closures call it —
/// `View`'s isolation only covers `body` itself, not `init` or plain closures
/// (cf. the SDK's `AIAutocomplete`).
@MainActor
private struct HeadlessAutocomplete: View {
    @Environment(DemoSettings.self) private var settings
    @FocusState private var isFocused: Bool

    /// Created once per view identity; the screen's `.id` rebuilds it when a
    /// construction-time setting changes.
    @State private var controller: AIAutocompleteController

    init(
        apiKey: String,
        optionsPosition: AIAutocompleteController.OptionsPosition,
        pillPlacement: AIAutocompleteController.PillPlacement,
        additionalContext: JSONValue?,
        endpoint: URL?
    ) {
        // telemetrySource stays at its `.headlessSDK` default — this tab IS the
        // headless integration.
        _controller = State(initialValue: AIAutocompleteController(configuration: .init(
            apiConfig: .apiKey(.init(endpoint: endpoint, apiKey: apiKey)),
            additionalContext: additionalContext,
            optionsPosition: optionsPosition,
            pillPlacement: pillPlacement,
            onError: { error in print("[HeadlessDemo] autocomplete error: \(error)") },
            onSubmit: { result in print("[HeadlessDemo] submitted query: \(result.query)") }
        )))
    }

    /// Whether the dropdown floats above the field (vs. the default, below).
    private var isAbove: Bool {
        controller.configuration.optionsPosition == .above
    }

    var body: some View {
        // `.above` anchors the field to the bottom of the screen, `.below` to the
        // top; the appearance editor's "Vertical position" slider then pushes it
        // away from that edge, squeezing the dropdown's space — the clamping
        // stress test. The GeometryReader's height excludes the keyboard via the
        // safe area, so the offset field stays reachable while typing.
        GeometryReader { proxy in
            let inset = settings.inputInset(forAvailableHeight: proxy.size.height)
            VStack(spacing: 0) {
                if isAbove {
                    Spacer(minLength: 0)
                    autocompleteField
                    Color.clear.frame(height: inset)
                } else {
                    Color.clear.frame(height: inset)
                    autocompleteField
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        // Forward the field's focus so the dropdown opens and closes with it
        // (`isDropdownOpen` gates on `controller.isFocused` via closeDropdownOnBlur).
        // The only wiring the SDK can't do itself — `@FocusState` is view-local.
        .onChange(of: isFocused) { _, focused in controller.setFocused(focused) }
        // Context edits land in place — no rebuild, no request of their own; the
        // next fetch picks the value up. The seed above only matters for the
        // very first request.
        .onChange(of: settings.additionalContext) { _, context in controller.additionalContext = context }
    }

    /// The custom field with the SDK dropdown floated on the configured edge.
    /// The overlay modifier keeps the dropdown out of the field's layout (its
    /// growth never moves the field) and starts the controller on appear.
    private var autocompleteField: some View {
        customField
            .aiAutocompleteDropdown(controller, appearance: settings.appearance)
    }

    /// A deliberately native SwiftUI `TextField` — system styling, no SDK
    /// appearance tokens — to make obvious that the input belongs to the
    /// consumer in headless mode while only the dropdown is the SDK's.
    private var customField: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(.secondary)
            TextField(controller.placeholder ?? "Ask anything…", text: controller.textBinding)
                .focused($isFocused)
                .onSubmit { controller.submitAndReset() }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !controller.text.isEmpty {
                Button {
                    controller.submitAndReset()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: .capsule)
        .overlay(Capsule().strokeBorder(.quaternary))
    }
}
