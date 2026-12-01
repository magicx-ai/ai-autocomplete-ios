//
//  MissingAPIKeyView.swift
//  SwiftUIDemo
//
//  Shown in place of the input when no API key is stored, prompting the user to
//  add one in Settings.
//

import SwiftUI

/// Empty-state prompt displayed by ``DemoScreenScaffold`` when
/// ``DemoSettings/apiKey`` is `nil`. The button hands control back to the
/// scaffold, which presents the Settings sheet.
struct MissingAPIKeyView: View {
    /// Where to generate a public key — the website's account → API keys page.
    private static let keysURL = URL(string: "https://ai-autocomplete.com/account/keys")

    /// Invoked when the user taps "Add API Key" — opens the Settings sheet.
    let openSettings: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No API Key", systemImage: "key.slash")
        } description: {
            Text("""
            Add your Intent-1 public key to try the demo. \
            No key yet? Generate one under Account → API Keys. \
            It's stored securely in the keychain and reused on next launch.
            """)
        } actions: {
            Button("Add API Key", action: openSettings)
                .buttonStyle(.borderedProminent)
            if let url = Self.keysURL {
                Link("Generate a Key", destination: url)
            }
        }
    }
}

#Preview {
    MissingAPIKeyView(openSettings: {})
}
