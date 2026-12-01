import Foundation

/// The consumer ``OptionOverride`` request behind the options on screen.
///
/// Published as ``AIAutocompleteController/optionSearch``. `isLoading` is what
/// the dropdown shows its skeleton for; `query` is the phrase the answer was
/// produced for, which is why an answer for the phrase currently typed is
/// listed exactly as the consumer returned it rather than filtered again.
/// Mirrors the JS SDK's `optionSearch`.
public struct OptionSearch: Sendable, Equatable {
    /// The suggestion `parameter` the override was asked for.
    public let parameter: String

    /// Phrase the override was asked with — the trimmed
    /// ``AIAutocompleteController/optionQuery`` at the time of the ask.
    public let query: String

    /// True between the ask and its answer, once the answer has taken longer
    /// than a couple of frames. A fixed or in-memory list answers inside that
    /// grace period and never raises this, so the dropdown doesn't flash its
    /// skeleton on every keystroke.
    public let isLoading: Bool

    /// Creates a search record.
    public init(parameter: String, query: String, isLoading: Bool) {
        self.parameter = parameter
        self.query = query
        self.isLoading = isLoading
    }
}
