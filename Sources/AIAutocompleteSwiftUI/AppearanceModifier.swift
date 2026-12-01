import AIAutocompleteUIKit
import SwiftUI

// Environment injection for `.aiAutocompleteAppearance(_:)` (tdb.md §6.3, §11.6).

private struct AIAutocompleteAppearanceKey: EnvironmentKey {
    static let defaultValue: AIAutocompleteAppearance? = nil
}

extension EnvironmentValues {
    /// The appearance set by `.aiAutocompleteAppearance(_:)` higher in the view
    /// tree, or `nil` when the modifier was never applied. Views resolve this
    /// against their own init-time appearance.
    var aiAutocompleteAppearance: AIAutocompleteAppearance? {
        get { self[AIAutocompleteAppearanceKey.self] }
        set { self[AIAutocompleteAppearanceKey.self] = newValue }
    }
}

extension View {
    /// Applies an `AIAutocompleteAppearance` to every `AIAutocomplete` and
    /// `AIAutocompleteDropdown` in this view subtree.
    ///
    /// Because UIKit-backed views can't honor native SwiftUI styling modifiers
    /// (`.font(_:)`, `.foregroundStyle(_:)`, …), this modifier is how SwiftUI
    /// consumers theme the autocomplete surfaces. It overrides any appearance
    /// passed to a view's initializer. Its `mode` pins only the SDK's UIKit views;
    /// it does not change the host window or the surrounding SwiftUI color scheme.
    ///
    /// ```swift
    /// AIAutocomplete(configuration: .init(apiConfig: .apiKey(key)))
    ///     .aiAutocompleteAppearance(.brand)
    /// ```
    public func aiAutocompleteAppearance(_ appearance: AIAutocompleteAppearance) -> some View {
        environment(\.aiAutocompleteAppearance, appearance)
    }
}
