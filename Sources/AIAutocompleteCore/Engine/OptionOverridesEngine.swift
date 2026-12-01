import Foundation

// Consumer-supplied options for a suggestion parameter. The consumer answers
// asynchronously, through `OptionSourceController`, once the pill is on
// screen; this file holds the public closure types plus the response-time
// strip that keeps the server's options for an overridden parameter from ever
// being shown or promoted.

/// Supplies the options for one suggestion parameter in place of the server's,
/// which are never shown for an overridden parameter.
///
/// Called
/// - the moment a pill of this parameter becomes active (a response suggests
///   it, a skip or a selection moves it to the front, a completed param of it
///   is tapped to re-edit), with whatever the user has already typed for it —
///   usually `""`, the request for the default list;
/// - again on the SDK's typing debounce with each new phrase, so a consumer
///   whose options live behind a request can run a second search or page
///   through a larger list. Return the same list early if the phrase is
///   already covered by what was last returned.
///
/// The `Suggestion` is the pill being answered, for its `text`, `type` and any
/// options the consumer wants to reuse.
///
/// The answer is listed as-is, never filtered again by the phrase it was
/// produced for, so a fuzzy or synonym match survives. Between two calls the
/// previous answer is filtered locally by what the user types, for instant
/// feedback. An answer that arrives within a couple of frames replaces the
/// list without the dropdown showing its loading state; a slower one shows the
/// loading skeleton until it settles. An option with no `parameter` takes the
/// pill's.
///
/// The server is not asked for suggestions while an override owns the active
/// pill. It is asked again when the user answers or skips the pill, and as a
/// fallback when the override returns an empty list for a non-empty phrase —
/// the typed text then goes to the server the way it does for a pill with no
/// matching options. An empty answer for `""` leaves the pill with no options,
/// and the override is not re-asked for a phrase it has already answered empty.
///
/// Honour cancellation in anything asynchronous — check `Task.isCancelled` or
/// let a `URLSession` call throw: the task running this closure is cancelled
/// when a newer phrase supersedes the call, when the pill stops being active,
/// and on ``AIAutocompleteController/reset()`` / ``AIAutocompleteController/stop()``.
/// A thrown error is contained and treated as an empty answer.
public typealias OptionOverride =
    @Sendable (_ query: String, _ suggestion: Suggestion) async throws -> [SuggestionOption]

/// Per-parameter option overrides, keyed by the suggestion's `parameter`.
public typealias OptionOverrides = [String: OptionOverride]

enum OptionOverridesEngine {
    /// Response-time: strips the server's options from every suggestion whose
    /// parameter the consumer overrides. Server options are never shown for an
    /// overridden parameter, and the consumer answers later, through
    /// `OptionSourceController`, so the suggestion lands with NO options rather
    /// than a list the consumer never approved. Storing the server's list in
    /// the meantime would put it on screen and let exact-match promotion answer
    /// the pill with it.
    ///
    /// Every other field is kept, and suggestions without an override pass
    /// through unchanged. Mirrors the JS SDK's `applyOptionOverrides`.
    static func strip(
        from suggestions: [Suggestion],
        using overrides: OptionOverrides
    ) -> [Suggestion] {
        guard !overrides.isEmpty else { return suggestions }
        return suggestions.map { suggestion in
            overrides[suggestion.parameter] == nil ? suggestion : suggestion.replacingOptions([])
        }
    }
}
