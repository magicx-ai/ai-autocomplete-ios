import Foundation

// Hardware-keyboard Tab picks the first option, the same as tapping it.
// Mirrors vanilla's `case "Tab"` in `keyboardController.ts`; there
// is no arrow-key highlight on iOS, so the first option is always the pick.

extension AIAutocompleteController {

    /// Picks the first tappable option in the open dropdown, as a tap would.
    /// Returns `true` when it picked one.
    ///
    /// A no-op returning `false` while the dropdown is closed, for a calendar
    /// (its cells are days, not a first choice), while a multi-select list is
    /// showing, and during the selection animation. The built-in views call
    /// it on a hardware-keyboard Tab, after ``endTypedWord()``.
    @discardableResult
    public func pickFirstOption() -> Bool {
        guard isDropdownOpen,
              !activeFormatType.isCalendar,
              multiSelectView == nil,
              !inSelectionAnimation,
              let first = filteredOptions.first(where: \.isTappable)
        else { return false }
        selectOption(first)
        return true
    }
}
