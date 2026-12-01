//
//  DemoSettings.swift
//  SwiftUIDemo
//
//  Shared, app-wide state for the demo: the keychain-backed API key and the
//  appearance both integration tabs render with. Created once at the root and
//  injected into the environment.
//

import AIAutocompleteCore
import AIAutocompleteUIKit
import Observation
import SwiftUI

/// Observable model shared across the SwiftUI and UIKit tabs.
///
/// Holds the API key (mirrored to the keychain via ``KeychainStore``) and the
/// `AIAutocompleteAppearance` that themes both tabs — so flipping between them
/// is a true apples-to-apples parity check. The Appearance editor mutates
/// `appearance`; both the key and the theme are persisted (keychain /
/// ``AppearanceStore``) and restored on next launch.
@MainActor
@Observable
final class DemoSettings {
    /// The current API key, or `nil` when none is stored. Read by the screens
    /// to gate the input behind a setup prompt. Mutate via ``updateAPIKey(_:)``
    /// rather than assigning directly, so the keychain stays in sync.
    private(set) var apiKey: String?

    /// Theme applied to both tabs. Read by the screens via
    /// `.aiAutocompleteAppearance(_:)`; written by the Appearance editor. Seeded
    /// from the last saved value (``AppearanceStore``), falling back to `.brand`
    /// on first launch, and persisted on edit so tweaks survive relaunch.
    ///
    /// The write is debounced: a slider fires ~60 events/sec while dragged, and
    /// `AppearanceStore.save` archives 15+ colors/fonts and JSON-encodes on the
    /// main actor — running that per frame janks the drag. Instead we coalesce
    /// to a single trailing write 300ms after the last mutation.
    var appearance: AIAutocompleteAppearance = AppearanceStore.load() ?? .brand {
        didSet {
            saveTask?.cancel()
            // `self` is @MainActor, so this Task inherits MainActor isolation —
            // the save runs on the main actor without an explicit hop.
            saveTask = Task { [appearance] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                AppearanceStore.save(appearance)
            }
        }
    }

    /// Trailing-edge debounce handle for persisting `appearance`. Superseded on
    /// each mutation so only the final value in a drag is written.
    private var saveTask: Task<Void, Never>?

    /// Forces the demo's color scheme, overriding the system setting. Applied at
    /// the root via `.preferredColorScheme`, so flipping it restyles both tabs
    /// and the editor preview — letting you check how the dynamic (light/dark)
    /// appearance tokens resolve in each mode. Persisted under its own key and
    /// restored on launch.
    var colorSchemeOverride: DemoColorScheme = DemoColorScheme.load() {
        didSet { colorSchemeOverride.save() }
    }

    /// Where the suggestion dropdown renders relative to the input. `.above`
    /// demonstrates the SDK's keyboard-aware, bottom-up growth: the demo pins the
    /// input to the bottom of the screen so the dropdown floats above it, clamped
    /// to the top of the screen. Persisted and restored on launch; both tabs read
    /// it and rebuild their controller when it flips (placement is fixed at the
    /// controller's construction).
    var optionsPosition: DropdownPosition = DropdownPosition.load() {
        didSet { optionsPosition.save() }
    }

    /// Where unfilled-parameter pills render: inline in the input, in a bar inside
    /// the dropdown, or hidden. Persisted and restored on launch; both tabs read it
    /// and rebuild their controller when it changes (placement is fixed at the
    /// controller's construction).
    var pillPlacement: DemoPillPlacement = DemoPillPlacement.load() {
        didSet { pillPlacement.save() }
    }

    /// Vertical position of the input on screen, as a fraction (0...1) of the
    /// free height measured from its anchored edge — the top when the dropdown
    /// renders below, the bottom when it renders above. A layout stress-test
    /// knob: dragging it squeezes the space the dropdown has on its side of the
    /// input, exercising the screen/keyboard clamping at every position.
    /// Persisted and restored on launch. (No debounce — unlike `appearance`,
    /// the write is a single cheap `UserDefaults` double.)
    var inputVerticalOffset: CGFloat = DemoSettings.loadInputVerticalOffset() {
        didSet {
            UserDefaults.standard.set(Double(inputVerticalOffset), forKey: Self.inputVerticalOffsetKey)
        }
    }

    /// Whether the tabs send ``additionalContextJSON`` as `additional_context`
    /// on every `/suggest` request. Off by default so the demo opens on the
    /// plain contract; flip it on in Settings to watch suggestions bend toward
    /// the profile. Persisted and restored on launch.
    var additionalContextEnabled: Bool = UserDefaults.standard.bool(forKey: DemoSettings.additionalContextEnabledKey) {
        didSet { UserDefaults.standard.set(additionalContextEnabled, forKey: Self.additionalContextEnabledKey) }
    }

    /// The JSON document the Settings editor holds for `additional_context`,
    /// as typed (pretty-printing is free — the server measures the compacted
    /// form). Seeded with ``sampleAdditionalContextJSON`` on first launch;
    /// persisted and restored thereafter.
    var additionalContextJSON: String = UserDefaults.standard.string(forKey: DemoSettings.additionalContextJSONKey)
        ?? DemoSettings.sampleAdditionalContextJSON {
        didSet { UserDefaults.standard.set(additionalContextJSON, forKey: Self.additionalContextJSONKey) }
    }

    /// When `true` the tabs point the SDK at the shared dev environment
    /// (`dev-api.ai-autocomplete.com`) instead of production. The API key must
    /// be one minted on that environment. Fixed at controller construction,
    /// so the tabs rebuild when it flips. Persisted.
    var useDevEndpoint: Bool = UserDefaults.standard.bool(forKey: DemoSettings.useDevEndpointKey) {
        didSet { UserDefaults.standard.set(useDevEndpoint, forKey: Self.useDevEndpointKey) }
    }

    /// Suggest-endpoint override for `APIConfig`: the dev host when
    /// ``useDevEndpoint`` is on, `nil` (the SDK's production default) otherwise.
    var suggestEndpoint: URL? {
        useDevEndpoint ? URL(string: "https://dev-api.ai-autocomplete.com/api/suggest") : nil
    }

    /// The parsed value the tabs hand the SDK — `nil` when the toggle is off or
    /// the document doesn't parse (the Settings footer flags that case), so a
    /// half-typed edit never ships a broken payload.
    var additionalContext: JSONValue? {
        guard additionalContextEnabled else { return nil }
        return Self.parseAdditionalContext(additionalContextJSON)
    }

    /// Identity key for the screens' `.id(...)`: the SwiftUI and UIKit tabs seed
    /// the context through `Configuration` (fixed at construction), so they
    /// rebuild their controller when the effective value changes. Stable across
    /// edits that don't parse — those resolve to `nil` — and across toggling
    /// while the document is unchanged.
    var additionalContextKey: String {
        let context = additionalContext.map { "ctx-\($0.hashValue)" } ?? "ctx-none"
        // The endpoint is construction-time too, so it shares the rebuild key.
        return "\(context)-dev\(useDevEndpoint)"
    }

    /// `JSONValue` for a JSON document, or `nil` when it doesn't parse.
    nonisolated static func parseAdditionalContext(_ json: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    /// The profile the editor opens on — a sample coffee-app user, a few
    /// hundred bytes against the 2000 B cap.
    static let sampleAdditionalContextJSON = """
    {
      "user": {
        "name": "Jamie Lee",
        "tier": "gold",
        "locale": "ko-KR",
        "home_store": "Main Street",
        "allergies": ["peanut"],
        "preferences": { "milk": "oatmilk", "size": "large", "sweetness": "less" },
        "favorites": ["iced americano", "cold brew"]
      }
    }
    """

    private static let additionalContextEnabledKey = "demo.additionalContext.enabled"
    private static let additionalContextJSONKey = "demo.additionalContext.json"
    private static let useDevEndpointKey = "demo.useDevEndpoint"

    /// The point inset the demo screens apply on the input's anchored side for
    /// the current ``inputVerticalOffset``. The allowance keeps the input itself
    /// on screen even at 100%.
    func inputInset(forAvailableHeight height: CGFloat) -> CGFloat {
        inputVerticalOffset * max(0, height - 80)
    }

    private static let inputVerticalOffsetKey = "demo.inputVerticalOffset"

    /// The persisted offset, clamped to 0...1 and defaulting to 0 (anchored edge).
    private static func loadInputVerticalOffset() -> CGFloat {
        min(max(CGFloat(UserDefaults.standard.double(forKey: inputVerticalOffsetKey)), 0), 1)
    }

    init() {
        // Direct assignment (not via updateAPIKey) — the value already came from
        // the keychain, so there's nothing to write back.
        apiKey = KeychainStore.read()
    }

    /// Updates the key and persists the change: a non-empty value is written to
    /// the keychain, `nil` removes it.
    func updateAPIKey(_ key: String?) {
        apiKey = key
        if let key {
            KeychainStore.save(key)
        } else {
            KeychainStore.delete()
        }
    }
}

extension AIAutocompleteAppearance {
    /// The theme seeding ``DemoSettings/appearance`` — the SDK's stock
    /// design-system look, so the demo opens on the defaults; tweak tokens
    /// live in the appearance editor.
    static var brand: AIAutocompleteAppearance {
        AIAutocompleteAppearance()
    }
}

// MARK: - Color scheme

/// The demo's color-scheme preference: follow the system, or pin light / dark.
/// Pinning lets you verify how the dynamic appearance tokens resolve in each
/// mode without changing the device setting. Backs ``DemoSettings/colorSchemeOverride``.
enum DemoColorScheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    /// Value for `.preferredColorScheme`; `nil` follows the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// Human-facing label for the editor's picker.
    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

private extension DemoColorScheme {
    static let storageKey = "demo.colorScheme"

    /// The persisted preference, defaulting to `.system` when unset or stale.
    static func load() -> DemoColorScheme {
        UserDefaults.standard.string(forKey: storageKey).flatMap(DemoColorScheme.init) ?? .system
    }

    /// Stores the raw value so it survives relaunch.
    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.storageKey)
    }
}

// MARK: - Dropdown position

/// The demo's dropdown-placement preference, mapped to the SDK's
/// `OptionsPosition`. Backs ``DemoSettings/optionsPosition``.
enum DropdownPosition: String, CaseIterable, Identifiable {
    case below
    case above

    var id: Self { self }

    /// Human-facing label for the editor's picker.
    var label: String {
        switch self {
        case .below: "Below"
        case .above: "Above"
        }
    }

    /// The SDK configuration value this maps to.
    var optionsPosition: AIAutocompleteController.OptionsPosition {
        switch self {
        case .below: .below
        case .above: .above
        }
    }
}

private extension DropdownPosition {
    static let storageKey = "demo.optionsPosition"

    /// The persisted preference, defaulting to `.below` when unset or stale.
    static func load() -> DropdownPosition {
        UserDefaults.standard.string(forKey: storageKey).flatMap(DropdownPosition.init) ?? .below
    }

    /// Stores the raw value so it survives relaunch.
    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.storageKey)
    }
}

// MARK: - Pill placement

/// The demo's pill-placement preference, mapped to the SDK's `PillPlacement`.
/// Backs ``DemoSettings/pillPlacement``.
enum DemoPillPlacement: String, CaseIterable, Identifiable {
    case inline
    case dropdown
    case hidden

    var id: Self { self }

    /// Human-facing label for the editor's picker.
    var label: String {
        switch self {
        case .inline: "Inline"
        case .dropdown: "Dropdown"
        case .hidden: "Hidden"
        }
    }

    /// The SDK configuration value this maps to.
    var pillPlacement: AIAutocompleteController.PillPlacement {
        switch self {
        case .inline: .inline
        case .dropdown: .dropdown
        case .hidden: .hidden
        }
    }
}

private extension DemoPillPlacement {
    static let storageKey = "demo.pillPlacement"

    /// The persisted preference, defaulting to `.dropdown` (the SDK default)
    /// when unset or stale.
    static func load() -> DemoPillPlacement {
        UserDefaults.standard.string(forKey: storageKey).flatMap(DemoPillPlacement.init) ?? .dropdown
    }

    /// Stores the raw value so it survives relaunch.
    func save() {
        UserDefaults.standard.set(rawValue, forKey: Self.storageKey)
    }
}
