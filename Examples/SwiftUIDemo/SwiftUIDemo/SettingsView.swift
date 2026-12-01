//
//  SettingsView.swift
//  SwiftUIDemo
//
//  API-key entry and the additional-context toggle. Presented as a sheet from
//  the nav-bar gear button; persists through DemoSettings (keychain for the
//  key, UserDefaults for the context).
//

import AIAutocompleteCore
import SwiftUI

/// Settings sheet for entering / clearing the demo's API key and for turning
/// on the `additional_context` the tabs send with every request.
///
/// Seeds its fields from the stored values, trims and ignores a blank key on
/// Save, and offers Remove when a key exists. Everything commits on Save —
/// the context included, so typing in the JSON editor doesn't rebuild the
/// controllers underneath the sheet keystroke by keystroke. Writes flow
/// through ``DemoSettings`` so the keychain / defaults stay in sync.
struct SettingsView: View {
    @Environment(DemoSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    /// Local edit buffer, seeded from the stored key in `init`.
    @State private var draftKey: String

    /// Local edit buffers for the additional-context toggle and document,
    /// seeded from the stored values in `init`.
    @State private var draftContextEnabled: Bool
    @State private var draftContextJSON: String
    @State private var draftUseDevEndpoint: Bool

    init(
        currentKey: String?,
        contextEnabled: Bool = false,
        contextJSON: String = DemoSettings.sampleAdditionalContextJSON,
        useDevEndpoint: Bool = false
    ) {
        _draftKey = State(initialValue: currentKey ?? "")
        _draftContextEnabled = State(initialValue: contextEnabled)
        _draftContextJSON = State(initialValue: contextJSON)
        _draftUseDevEndpoint = State(initialValue: useDevEndpoint)
    }

    private var trimmedKey: String {
        draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The draft document parsed, or `nil` while it isn't valid JSON.
    private var draftContext: JSONValue? {
        DemoSettings.parseAdditionalContext(draftContextJSON)
    }

    /// Save stays enabled for an invalid document only while the toggle is
    /// off — with it on, a broken payload would silently ship nothing.
    private var canSave: Bool {
        !trimmedKey.isEmpty && (!draftContextEnabled || draftContext != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("API Key", text: $draftKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } header: {
                    Text("API Key")
                } footer: {
                    Text("No key yet? Generate a public key at [ai-autocomplete.com/account/keys](https://ai-autocomplete.com/account/keys). Stored in the keychain and reused on next launch. It never leaves the device except as the Authorization header on autocomplete requests.")
                }

                Section {
                    Toggle("Send additional context", isOn: $draftContextEnabled)
                    if draftContextEnabled {
                        TextEditor(text: $draftContextJSON)
                            .font(.footnote.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(minHeight: 180)
                        Button("Reset to sample") {
                            draftContextJSON = DemoSettings.sampleAdditionalContextJSON
                        }
                    }
                } header: {
                    Text("Additional context")
                } footer: {
                    contextFooter
                }

                Section {
                    Toggle("Use dev endpoint", isOn: $draftUseDevEndpoint)
                } header: {
                    Text("Environment")
                } footer: {
                    Text("Points every request at the shared dev environment (`dev-api.ai-autocomplete.com`) instead of production. The API key must be one minted there — a production key gets 401s. The tabs rebuild when this changes.")
                }

                if settings.apiKey != nil {
                    Section {
                        Button("Remove API Key", role: .destructive) {
                            settings.updateAPIKey(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        settings.updateAPIKey(trimmedKey)
                        settings.additionalContextEnabled = draftContextEnabled
                        settings.additionalContextJSON = draftContextJSON
                        settings.useDevEndpoint = draftUseDevEndpoint
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    /// Explains the field, and while it's on, reports the parse state and the
    /// compacted byte count against the server's cap — the server truncates
    /// past it silently, so this is the only place the overrun shows.
    @ViewBuilder
    private var contextFooter: some View {
        let cap = AutocompleteRequest.maxAdditionalContextBytes
        if !draftContextEnabled {
            Text("Free-form JSON sent as `additional_context` on every /suggest request so suggestions fit the user or app state in front of you — a profile, a workspace, the template that's open. The SwiftUI and UIKit tabs seed it through the configuration; the Headless tab updates `controller.additionalContext` in place.")
        } else if let draftContext {
            let bytes = draftContext.compactUTF8ByteCount
            if bytes > cap {
                Text("\(bytes) of \(cap) bytes — over the cap. The server truncates the compacted payload past \(cap) bytes (no error is reported), so the tail is lost.")
                    .foregroundStyle(.red)
            } else {
                Text("\(bytes) of \(cap) bytes (compacted UTF-8; whitespace is free, non-ASCII costs 3 bytes a character). Keys matching your catalog's field names are honoured most reliably.")
            }
        } else {
            Text("Not valid JSON — fix it or turn the toggle off to save.")
                .foregroundStyle(.red)
        }
    }
}

#Preview {
    SettingsView(currentKey: nil)
        .environment(DemoSettings())
}
