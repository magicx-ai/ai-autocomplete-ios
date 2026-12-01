//
//  UIKitAutocomplete.swift
//  SwiftUIDemo
//
//  The raw UIKit integration path: the bundled `AIAutocompleteView` in a thin
//  UIViewRepresentable, hosted in the SAME layout as the SwiftUI tab for a
//  side-by-side parity check — not the SDK's SwiftUI wrapper. Now that the dropdown
//  floats out of the view's intrinsic size, the view is fixed-height (input only),
//  so SwiftUI hosts it directly: the keyboard animates smoothly (SwiftUI
//  repositions the view) and the dropdown can't feed the view's size into a layout
//  loop the way the old self-sizing view did.
//

import AIAutocompleteCore
import AIAutocompleteUIKit
import SwiftUI
import UIKit

/// Wraps the bundled `AIAutocompleteView` for SwiftUI. A `UIViewRepresentable`: the
/// view's intrinsic size is input-only (the dropdown floats out of flow), so SwiftUI
/// sizes and repositions it natively — smooth keyboard avoidance, no self-sizing
/// feedback into the `.above` clamp. The dropdown draws past the view's bounds
/// (`clipsToBounds = false`), floating over the surrounding `Spacer`.
struct UIKitAutocomplete: UIViewRepresentable {
    let apiKey: String
    let appearance: AIAutocompleteAppearance
    let optionsPosition: AIAutocompleteController.OptionsPosition
    let pillPlacement: AIAutocompleteController.PillPlacement
    let additionalContext: JSONValue?
    let endpoint: URL?

    func makeUIView(context: Context) -> AIAutocompleteView {
        // Leading-dot inference keeps the Core types unnamed, mirroring the UIKitDemo
        // ViewController.
        AIAutocompleteView(
            configuration: .init(
                apiConfig: .apiKey(.init(endpoint: endpoint, apiKey: apiKey)),
                additionalContext: additionalContext,
                optionsPosition: optionsPosition,
                pillPlacement: pillPlacement,
                onError: { error in print("[UIKitDemo] autocomplete error: \(error)") },
                onSubmit: { result in print("[UIKitDemo] submitted query: \(result.query)") }
            ),
            appearance: appearance
        )
    }

    func updateUIView(_ uiView: AIAutocompleteView, context: Context) {
        if uiView.appearance != appearance {
            uiView.appearance = appearance
        }
    }
}

/// UIKit tab content. Mirrors `SwiftUIDemoScreen` token-for-token — same
/// GeometryReader, bottom/top-anchored `VStack`, and inset — so the only difference
/// between the tabs is the bundled UIKit view vs. the SwiftUI wrapper.
struct UIKitDemoScreen: View {
    let apiKey: String

    @Environment(DemoSettings.self) private var settings

    var body: some View {
        // `.above` anchors the input to the bottom (Spacer above) so the dropdown
        // floats up over it; `.below` anchors to the top. The inset offsets the input
        // from that edge for the clamp stress test. SwiftUI's keyboard avoidance moves
        // the whole VStack, so the input rides the keyboard smoothly.
        let isAbove = settings.optionsPosition == .above
        return GeometryReader { proxy in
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
        // Rebuild the hosted view (fresh controller) when the key, the dropdown
        // position, the pill placement, OR the additional context changes — all
        // seeded at construction here, mirroring the SwiftUI tab.
        .id("\(apiKey)-\(settings.optionsPosition.rawValue)-\(settings.pillPlacement.rawValue)-\(settings.additionalContextKey)")
    }

    private var autocomplete: some View {
        UIKitAutocomplete(
            apiKey: apiKey,
            appearance: settings.appearance,
            optionsPosition: settings.optionsPosition.optionsPosition,
            pillPlacement: settings.pillPlacement.pillPlacement,
            additionalContext: settings.additionalContext,
            endpoint: settings.suggestEndpoint
        )
    }
}
