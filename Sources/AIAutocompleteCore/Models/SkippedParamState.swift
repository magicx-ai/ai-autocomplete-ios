import Foundation

/// A suggestion the user dismissed with
/// ``AIAutocompleteController/skipActivePill()`` instead of filling.
///
/// Client-only bookkeeping — there is no wire type. A skipped suggestion has
/// no text in the input, so it can't live in ``CompletedParamState``: that
/// array is reconciled against the input on every keystroke and anything
/// missing from the text is dropped. Skipped entries are folded into the wire
/// `completed_params` array (with `text: "skipped"` and no placeholder) only
/// when a request or a submit result is built.
///
/// The array is append-only until `reset()`: a skip is filtered out at build
/// time when a param of its type ended up filled, not pruned here. That's
/// deliberate — the filter self-heals if the user later deletes that param's
/// text (the skip reappears in the payload), where pruning would have
/// discarded the signal permanently. So a skip listed in
/// ``AIAutocompleteController/skippedParams`` is not a promise that the next
/// payload carries it — read the payload for that.
public struct SkippedParamState: Identifiable, Sendable, Equatable {
    /// Stable identity, minted client-side — the server never sees these.
    /// Also the marker that distinguishes a skip a given request *carried*
    /// from one recorded while that request was in flight.
    public let id: UUID

    /// The skipped suggestion's `parameter` (e.g. `"goal"`).
    public let parameter: String

    /// The suggestion's display text at skip time. Introspection only —
    /// never sent to the server.
    public let suggestionPlaceholder: String

    public init(id: UUID = UUID(), parameter: String, suggestionPlaceholder: String) {
        self.id = id
        self.parameter = parameter
        self.suggestionPlaceholder = suggestionPlaceholder
    }
}
