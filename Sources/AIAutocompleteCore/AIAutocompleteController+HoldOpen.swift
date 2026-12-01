import Foundation

// MARK: - Hold-open (keyboard dismissal)
//
// Mirrors the JS SDK's `HoldOpenController` / `dropdownHeld` input.
// On a phone, people put the keyboard away to see the whole dropdown: a tap on
// the page, or the keyboard's own hide key. Both blur the input, and under
// `closeDropdownOnBlur` the dropdown closed with it — at the moment the user
// was trying to see it. While held, the focus gate in `isDropdownOpen` reads
// `isFocused || isDropdownHeld`, so that blur changes nothing on screen.

extension AIAutocompleteController {
    /// Holds the open dropdown on screen through a blur, or releases the hold.
    ///
    /// While held, `isDropdownOpen` treats the input as focused. A hold never
    /// opens anything by itself: there must still be options (or a loading
    /// state) to show, and the caret and trigger gates still apply.
    ///
    /// `AIAutocompleteDropdownView` drives this for you. It latches the hold
    /// while the dropdown is open and the input is focused (ahead of any blur),
    /// releases it on the next tap outside the widget, and drops it whenever the
    /// dropdown closes for any other reason. Integrations that render their own
    /// dropdown can drive it the same way; never setting it keeps the plain
    /// close-on-blur behavior. Idempotent.
    public func setDropdownHeld(_ held: Bool) {
        guard held != isDropdownHeld else { return }
        isDropdownHeld = held
    }
}
