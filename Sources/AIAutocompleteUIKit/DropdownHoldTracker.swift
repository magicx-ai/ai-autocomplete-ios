import AIAutocompleteCore
import UIKit

/// Keeps the open dropdown on screen when the keyboard is put away, and closes
/// it on the next tap outside the widget. Port of the JS SDK's
/// `HoldOpenController`; owned by `AIAutocompleteDropdownView`.
///
/// - `sync(isOpen:window:)` runs from every dropdown render. While the dropdown
///   is open and the input focused, it latches `controller.isDropdownHeld`, so
///   the hold is in place *before* any blur arrives and the blur changes nothing
///   on screen. Once the dropdown has closed for any other reason, it drops the
///   hold, so a hold never re-opens a dropdown that had already closed.
/// - While the dropdown is open, a tap recognizer on the window watches every
///   touch without claiming it (`cancelsTouchesInView = false`, no delays). A
///   touch that turns into a scroll fails the tap, so scrolling the page leaves
///   the dropdown up.
/// - A press outside the widget, while the input is focused, on a control or an
///   editable text view is the user moving on, not dismissing the keyboard. The
///   hold is dropped at touch-down, before the blur that press may cause, so the
///   dropdown closes with the blur as before. If the input is still focused
///   `releaseDelay` after that tap (a button that doesn't take focus), the
///   decline is forgotten and the hold re-latches.
/// - A tap outside the widget while the dropdown is held and the input is not
///   focused releases the hold after `releaseDelay`, unless the input was
///   focused in the meantime (a tap on the input itself, which a separately
///   hosted dropdown counts as outside).
@MainActor
final class DropdownHoldTracker: NSObject, UIGestureRecognizerDelegate {
    /// How long a release (or a declined press's re-check) waits for a focus
    /// change the same tap may still cause. Matches JS `RELEASE_DELAY_MS`.
    static let releaseDelay: Duration = .milliseconds(150)

    /// Mac Catalyst is pointer-driven with no on-screen keyboard to dismiss;
    /// like JS on a hover device, it keeps the plain close-on-blur behavior.
    static var holdsAcrossBlur: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return true
        #endif
    }

    private let controller: AIAutocompleteController
    /// The views a touch counts as inside the widget for.
    private let insideViews: @MainActor () -> [UIView]
    private var recognizer: UITapGestureRecognizer?
    private weak var watchedWindow: UIWindow?
    /// The press about to blur the input was aimed at something else.
    private var declined = false
    private var pressOutside = false
    /// The current press began while the input was focused: it is the one
    /// dismissing the keyboard (or moving on), never a release.
    private var pressWhileFocused = false
    private var releaseTask: Task<Void, Never>?
    private var recheckTask: Task<Void, Never>?

    /// The widget holds focus: the input, or the location search field in
    /// the dropdown, which counts as the input for every rule here.
    private var isFocused: Bool {
        controller.isFocused || controller.isLocationFieldFocused
    }

    init(controller: AIAutocompleteController, insideViews: @escaping @MainActor () -> [UIView]) {
        self.controller = controller
        self.insideViews = insideViews
        super.init()
    }

    /// Latches or drops the hold for the dropdown's current visibility, and
    /// watches `window` for taps while the dropdown is open.
    func sync(isOpen: Bool, window: UIWindow?) {
        guard Self.holdsAcrossBlur else { return }
        if !isFocused { declined = false }
        if !isOpen {
            controller.setDropdownHeld(false)
        } else if isFocused, !declined {
            controller.setDropdownHeld(true)
        }
        watch(isOpen ? window : nil)
        if isFocused { cancelRelease() }
    }

    /// Stops watching and drops the hold. Called when the dropdown leaves its
    /// window, so no recognizer outlives the view that owns this tracker.
    func invalidate() {
        watch(nil)
        cancelRelease()
        recheckTask?.cancel()
        recheckTask = nil
        declined = false
        controller.setDropdownHeld(false)
    }

    private func watch(_ window: UIWindow?) {
        guard window !== watchedWindow else { return }
        if let recognizer { watchedWindow?.removeGestureRecognizer(recognizer) }
        watchedWindow = window
        pressOutside = false
        guard let window else { return }
        let tap = recognizer ?? makeRecognizer()
        recognizer = tap
        window.addGestureRecognizer(tap)
    }

    private func makeRecognizer() -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        return tap
    }

    // MARK: - UIGestureRecognizerDelegate

    /// Touch-down. Decides, before the blur this press may cause, whether the
    /// dropdown survives it.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let inside = isInside(touch.view)
        pressOutside = !inside
        pressWhileFocused = isFocused
        guard !inside, isFocused else { return true }
        declined = Self.isInteractive(touch)
        if declined {
            controller.setDropdownHeld(false)
        } else if controller.isDropdownOpen {
            controller.setDropdownHeld(true)
        }
        return true
    }

    /// Watch alongside every other recognizer; never compete with them.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }

    @objc
    private func handleTap(_ tap: UITapGestureRecognizer) {
        guard tap.state == .ended else { return }
        let tappedOutside = pressOutside
        let startedFocused = pressWhileFocused
        pressOutside = false
        pressWhileFocused = false
        if startedFocused {
            if declined { scheduleRecheck() }
            return
        }
        guard tappedOutside, !isFocused else { return }
        cancelRelease()
        releaseTask = Task { [weak self] in
            try? await Task.sleep(for: Self.releaseDelay)
            guard !Task.isCancelled, let self else { return }
            self.releaseTask = nil
            if self.controller.isDropdownHeld, !self.isFocused {
                self.controller.setDropdownHeld(false)
            }
        }
    }

    /// A declined press that didn't blur the input (a button that doesn't take
    /// focus) is not a decision about the dropdown: re-latch once any blur it
    /// caused would have arrived.
    private func scheduleRecheck() {
        recheckTask?.cancel()
        recheckTask = Task { [weak self] in
            try? await Task.sleep(for: Self.releaseDelay)
            guard !Task.isCancelled, let self else { return }
            self.recheckTask = nil
            guard self.declined, self.isFocused else { return }
            self.declined = false
            self.sync(isOpen: self.controller.isDropdownOpen, window: self.watchedWindow)
        }
    }

    private func cancelRelease() {
        releaseTask?.cancel()
        releaseTask = nil
    }

    private func isInside(_ view: UIView?) -> Bool {
        guard let view else { return false }
        return insideViews().contains { view.isDescendant(of: $0) }
    }

    /// Whether a press is aimed at something the user acts on: a control
    /// (button, text field, switch, …) or an editable text view, itself or as
    /// an ancestor — JS's `INTERACTIVE_SELECTOR`, in UIKit terms — or, for
    /// content with no such view, an accessibility element under the finger
    /// that reads as one (see `hostedElementIsInteractive`).
    static func isInteractive(_ touch: UITouch) -> Bool {
        if isInteractive(touch.view) { return true }
        guard let view = touch.view, let window = view.window else { return false }
        let point = window.convert(touch.location(in: window), to: window.screen.coordinateSpace)
        var current: UIView? = view
        while let candidate = current, candidate !== window {
            if hostedElementIsInteractive(in: candidate, at: point, depth: 0) { return true }
            current = candidate.superview
        }
        return false
    }

    /// The view-hierarchy half of the touch check above.
    static func isInteractive(_ view: UIView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is UIControl { return true }
            if let textView = candidate as? UITextView, textView.isEditable { return true }
            current = candidate.superview
        }
        return false
    }

    /// Traits that mark an accessibility element as something the user acts on.
    private static let interactiveTraits: UIAccessibilityTraits = [
        .button, .link, .searchField, .adjustable, .keyboardKey
    ]

    /// SwiftUI draws a `Button`, `Link`, `TextField` or `Toggle` into its
    /// hosting view with no `UIControl` behind it, so the view walk above can't
    /// see it. It does publish each one as an accessibility element with the
    /// matching trait, so look for such an element whose frame holds `point`
    /// (screen coordinates). Plain UIKit views publish no elements, so this
    /// costs nothing outside hosted content.
    private static func hostedElementIsInteractive(in container: NSObject, at point: CGPoint, depth: Int) -> Bool {
        guard depth < 16, let elements = container.accessibilityElements else { return false }
        for case let element as NSObject in elements where element.accessibilityFrame.contains(point) {
            if !element.accessibilityTraits.isDisjoint(with: interactiveTraits) { return true }
            if hostedElementIsInteractive(in: element, at: point, depth: depth + 1) { return true }
        }
        return false
    }
}
