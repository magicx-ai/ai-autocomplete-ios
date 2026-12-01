import AIAutocompleteCore
import SwiftUI

// SwiftUI conveniences for driving the headless controller from consumer-owned
// views (tdb.md §6.3). Lives in this module so Core stays SwiftUI-free.

extension AIAutocompleteController {
    /// A two-way binding over `text` for wiring a custom SwiftUI input
    /// (`TextField`, `TextEditor`) straight to the controller:
    ///
    /// ```swift
    /// TextField("Ask anything…", text: controller.textBinding)
    /// ```
    ///
    /// Reads mirror the controller — option selection and exact-match promotion
    /// mutate `text`, and `@Observable` tracking re-renders the field — while
    /// writes route through `updateText(_:)`, driving segments, promotion, and
    /// the fetch debounce. Unchanged values are dropped before reaching
    /// `updateText(_:)`, so SwiftUI's post-render set-back of the same string
    /// can't re-arm the debounce.
    public var textBinding: Binding<String> {
        Binding(
            get: { self.text },
            set: { newValue in
                guard newValue != self.text else { return }
                self.updateText(newValue)
            }
        )
    }
}
