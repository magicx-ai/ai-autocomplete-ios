import UIKit

/// The single, lightest haptic cue the SDK emits — fired when a word is promoted
/// (a typed exact-match *or* an option tap) and when a pill is activated by tap
/// (inline or in the dropdown pill bar). `UISelectionFeedbackGenerator` is the
/// most subtle of UIKit's generators — the same "tick" a picker gives — so the
/// cue stays unobtrusive.
@MainActor
enum HapticEngine {
    /// Shared generator so repeated cues reuse a warmed Taptic Engine instead of
    /// reallocating one per promotion.
    private static let generator = UISelectionFeedbackGenerator()

    /// Fires one light selection tick.
    static func light() {
        generator.selectionChanged()
    }
}
