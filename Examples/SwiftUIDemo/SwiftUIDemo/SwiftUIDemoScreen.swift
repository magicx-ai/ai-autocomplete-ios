//
//  SwiftUIDemoScreen.swift
//  SwiftUIDemo
//
//  The SwiftUI integration path: the SDK's `AIAutocomplete` UIViewRepresentable
//  wrapper. Pairs with UIKitDemoScreen (the raw UIKit path) for side-by-side
//  parity in the tab bar.
//

import AIAutocompleteCore
import AIAutocompleteSwiftUI
// AIAutocompleteSwiftUI links UIKit + Core transitively; these imports only
// *name* the Core config types and `AIAutocompleteAppearance` (Xcode's
// MemberImportVisibility).
import AIAutocompleteUIKit
import SwiftUI

/// Tier 1 drop-in via `AIAutocomplete`, themed from the shared
/// ``DemoSettings/appearance`` so it matches the UIKit tab token-for-token.
struct SwiftUIDemoScreen: View {
    let apiKey: String

    @Environment(DemoSettings.self) private var settings
    @FocusState private var isFocused: Bool

    var body: some View {
        // `.above` anchors the input to the bottom of the screen so the dropdown
        // floats above it (and the keyboard pushes the input up when focused),
        // demonstrating the SDK's keyboard-aware, bottom-up growth; `.below`
        // anchors it to the top. The appearance editor's "Vertical position"
        // slider then pushes the input away from that edge — squeezing the
        // dropdown's space for clamping stress tests. The GeometryReader's height
        // excludes the keyboard via the safe area, so the offset input stays
        // reachable while typing.
        let isAbove = settings.optionsPosition == .above
        GeometryReader { proxy in
            let inset = settings.inputInset(forAvailableHeight: proxy.size.height)
            VStack(spacing: 0) {
                if isAbove {
                    Spacer(minLength: 0)
                    autocomplete
                    Color.clear.frame(height: inset)
                } else {
                    Color.clear.frame(height: inset)
                    autocomplete
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(16)
        // Rebuild the view (and its `@State` controller, created once in init) when
        // the key, the dropdown position, the pill placement, OR the additional
        // context changes — the key after a Settings edit, the rest because they
        // are seeded through the configuration, fixed at the controller's
        // construction. (A consumer holding the controller would instead assign
        // `controller.additionalContext` in place — see the Headless tab.)
        .id("\(apiKey)-\(settings.optionsPosition.rawValue)-\(settings.pillPlacement.rawValue)-\(settings.additionalContextKey)")
    }

    private var autocomplete: some View {
        // The AIAutocomplete-specific builder modifiers (.submitButton,
        // .focused) return AIAutocomplete and so must precede general View
        // modifiers like .aiAutocompleteAppearance, which returns `some View`.
        AIAutocomplete(configuration: .init(
            apiConfig: .apiKey(.init(endpoint: settings.suggestEndpoint, apiKey: apiKey)),
            additionalContext: settings.additionalContext,
            optionsPosition: settings.optionsPosition.optionsPosition,
            pillPlacement: settings.pillPlacement.pillPlacement,
            onError: { error in print("[SwiftUIDemo] autocomplete error: \(error)") },
            onSubmit: { result in print("[SwiftUIDemo] submitted query: \(result.query)") }
        ))
        // A circular up-arrow submit button matching the UIKit view's
        // built-in one token-for-token: the `submitButtonSize` circle, the
        // same proportionally-scaled semibold glyph (the built-in button's
        // 12/26 ratio), and the submit-button appearance colors — all derived
        // from tokens so the two tabs can't drift. Visuals only — the SDK
        // wires the tap to submit + auto-reset.
        .submitButton {
            let size = settings.appearance.submitButtonSize
            Image(systemName: "arrow.up")
                .font(.system(size: (size * 12 / 26).rounded(), weight: .semibold))
                .foregroundStyle(Color(uiColor: settings.appearance.submitButtonForegroundColor))
                .frame(width: size, height: size)
                .background(Color(uiColor: settings.appearance.submitButtonBackgroundColor), in: .circle)
        }
        .focused($isFocused)
        .aiAutocompleteAppearance(settings.appearance)
    }
}
