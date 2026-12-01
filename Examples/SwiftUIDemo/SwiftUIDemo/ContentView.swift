//
//  ContentView.swift
//  SwiftUIDemo
//
//  Root of the demo: a tab bar over the three integration paths — the SDK's
//  SwiftUI wrapper, the raw UIKit view, and the headless controller paired with
//  the standalone Tier 2 dropdown — across the same shared scenario, so the
//  rendering can be compared side by side, plus a Network tab that captures the
//  /suggest requests and responses those paths make (via the demo-only debug
//  observer, see NetworkLogCapture). Owns the shared DemoSettings (keychain
//  API key + appearance) and injects it, alongside the NetworkLogStore.
//

import SwiftUI

struct ContentView: View {
    @State private var settings = DemoSettings()

    /// Set via the `-QAScenario <name>` launch argument (UserDefaults picks up
    /// `-key value` arguments automatically): replaces the tab bar with the
    /// deterministic screenshot harness. Never set in a normal launch.
    private let qaScenario = UserDefaults.standard.string(forKey: "QAScenario")

    /// Set via the `-UITestEndpoint <url>` launch argument by the UI test
    /// runner: replaces the tab bar with the fixture-backed test host.
    private let uiTestConfig = UITestConfig.current

    var body: some View {
        if let uiTestConfig {
            UITestHostScreen(config: uiTestConfig)
        } else if let qaScenario {
            QAHarnessScreen(scenario: qaScenario)
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView {
            DemoScreenScaffold(title: "SwiftUI") { apiKey in
                SwiftUIDemoScreen(apiKey: apiKey)
            }
            .tabItem { Label("SwiftUI", systemImage: "swift") }

            DemoScreenScaffold(title: "UIKit") { apiKey in
                UIKitDemoScreen(apiKey: apiKey)
            }
            .tabItem { Label("UIKit", systemImage: "uiwindow.split.2x1") }

            DemoScreenScaffold(title: "Headless") { apiKey in
                HeadlessDemoScreen(apiKey: apiKey)
            }
            .tabItem { Label("Headless", systemImage: "puzzlepiece.extension") }

            NetworkLogView()
                .tabItem { Label("Network", systemImage: "antenna.radiowaves.left.and.right") }
        }
        .environment(settings)
        .environment(NetworkLogStore.shared)
        // Drives the whole scene (both tabs + the editor sheet) so the appearance
        // editor's mode toggle can preview the theme in either light or dark.
        .preferredColorScheme(settings.colorSchemeOverride.colorScheme)
    }
}

#Preview {
    ContentView()
}
