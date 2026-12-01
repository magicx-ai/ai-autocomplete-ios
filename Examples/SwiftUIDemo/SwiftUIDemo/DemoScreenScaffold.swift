//
//  DemoScreenScaffold.swift
//  SwiftUIDemo
//
//  Shared chrome for both integration tabs: nav bar with Appearance + Settings
//  buttons, the no-key prompt, and the Settings / Appearance sheets. Hoisting
//  this here keeps the two tabs identical apart from which integration renders
//  the input.
//

import SwiftUI
import UIKit

/// The demo page background: white in light mode (the Figma Mobile frames'
/// canvas), a near-black `#1c1c1c` grey in dark — deliberately darker than the
/// dark frame's `#2b2b2b` so the SDK's black dark-mode surfaces read as cards
/// against the page without the canvas competing with them. (File-scope: the
/// generic scaffold can't hold a static stored property.)
private let demoPageBackground = UIColor { traits in
    traits.userInterfaceStyle == .dark
        ? UIColor(red: 28 / 255, green: 28 / 255, blue: 28 / 255, alpha: 1)
        : .white
}

/// Wraps a tab's content in a `NavigationStack` with the demo's standard nav-bar
/// buttons and sheets, and gates it behind the API-key prompt.
///
/// The content closure receives the **non-nil** API key — the key gate lives
/// here, so each tab's body never has to unwrap it.
struct DemoScreenScaffold<Content: View>: View {
    let title: String
    @ViewBuilder let content: (String) -> Content

    @Environment(DemoSettings.self) private var settings
    @State private var showSettings = false
    @State private var showAppearance = false

    var body: some View {
        NavigationStack {
            Group {
                if let apiKey = settings.apiKey {
                    content(apiKey)
                        // Top-align so the input sits at the top and the background
                        // tap layer below covers the full screen. The input is kept
                        // fixed by the integration itself — `AIAutocomplete`
                        // decouples input/dropdown internally (SwiftUI tab), and the
                        // UIKit tab clamps its bundled view to the available height —
                        // so no keyboard-avoidance opt-out is needed here.
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        // Tap-to-dismiss layer behind the content: taps on the
                        // autocomplete (input, options, submit button) hit it
                        // directly; taps on empty space fall through to here.
                        // resignFirstResponder works for both the SwiftUI wrapper
                        // and the raw UIKit view, and the SDK's focus observation
                        // flows the blur back through (closing the dropdown via
                        // closeDropdownOnBlur).
                        .background(
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(perform: dismissKeyboard)
                        )
                } else {
                    MissingAPIKeyView { showSettings = true }
                }
            }
            // Page canvas behind both tabs' content (and the key prompt),
            // edge to edge.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: demoPageBackground).ignoresSafeArea())
            .navigationTitle(title)
            // Pin the title inline. With a large title, the NavigationStack treats
            // the now-scrollable input (capped at `maxInputLines`) as the screen's
            // content scroll view and collapses/expands the title as you scroll
            // *inside the field* — which reads as a glitch. Inline titles have no
            // large→small collapse, so the input's internal scroll stays contained.
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showAppearance = true
                    } label: {
                        Label("Appearance", systemImage: "paintbrush")
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                currentKey: settings.apiKey,
                contextEnabled: settings.additionalContextEnabled,
                contextJSON: settings.additionalContextJSON,
                useDevEndpoint: settings.useDevEndpoint
            )
        }
        .sheet(isPresented: $showAppearance) {
            AppearanceEditorView()
        }
    }

    /// Resigns the current first responder app-wide, dismissing the keyboard
    /// regardless of which integration (SwiftUI wrapper or raw UIKit view)
    /// holds focus.
    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil
        )
    }
}
