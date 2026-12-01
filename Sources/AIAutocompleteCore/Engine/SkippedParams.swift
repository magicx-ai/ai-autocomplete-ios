import Foundation

/// Folds skipped suggestions into a wire `completed_params` array, and
/// reconciles a response against skips the user made while it was in flight.
/// Pure — mirrors the React SDK's `utils/skippedParams.ts` plus the
/// raced-skip filter in `controllers/fetchController.ts`.
///
/// Internal, like every sibling engine (`QueryBuilder`, `Filtering`,
/// `Segments`, …): the controller is the only caller and owns folding the
/// result into the request and submit payloads.
enum SkippedParams {

    /// Sentinel `text` marking a `completed_params` entry the user skipped
    /// rather than filled. Sent regardless of `maskCompletedText`: it is a
    /// fixed marker, never user-entered content.
    static let skippedText = "skipped"

    /// Appends one entry per skipped suggestion so the server learns which
    /// parameters the user dismissed and can stop re-suggesting them.
    ///
    /// Skipped entries carry no placeholder: nothing was substituted into
    /// `raw_query`, so a `{{TYPE_N}}` token would point at text that doesn't
    /// exist. They are appended after the filled params for the same reason —
    /// they have no position in the query.
    ///
    /// A skip is dropped when a param of the same type ended up filled anyway
    /// (the user skipped `goal`, then typed one): sending both would tell the
    /// server the parameter is simultaneously answered and declined.
    ///
    /// - Parameters:
    ///   - completed: The wire params for what the user actually filled.
    ///   - skipped: The client-side skip log, in skip order.
    /// - Returns: `completed`, unchanged when there is nothing to fold in.
    static func folded(
        into completed: [CompletedParam],
        skipped: [SkippedParamState]
    ) -> [CompletedParam] {
        guard !skipped.isEmpty else { return completed }
        let filledTypes = Set(completed.map(\.parameter))
        let entries = skipped
            .filter { !filledTypes.contains($0.parameter) }
            .map { CompletedParam(placeholder: "", parameter: $0.parameter, text: skippedText) }
        return entries.isEmpty ? completed : completed + entries
    }

    /// Drops suggestions the user skipped *after* the request that produced
    /// them went out.
    ///
    /// A skip performed while a request is on the wire isn't in that request's
    /// `completed_params`, so the response can still suggest the type the user
    /// just dismissed. Writing it wholesale would visually resurrect the
    /// skipped pill while ``AIAutocompleteController/skippedParams`` says
    /// otherwise.
    ///
    /// Only *raced* skips are filtered — those present now and absent from the
    /// request-time snapshot, matched by ``SkippedParamState/id``. A skip the
    /// request *did* carry is deliberately left alone: if the server
    /// re-suggests that type anyway (a required param it refuses to drop), the
    /// server wins and the pill comes back.
    ///
    /// Placeholder suggestions are never filtered — they carry the input's
    /// placeholder text, not a skippable parameter.
    ///
    /// - Parameters:
    ///   - suggestions: The response's suggestions, post-overrides.
    ///   - skippedAtRequest: `skippedParams` as it stood when the request went out.
    ///   - skippedNow: `skippedParams` as it stands now.
    ///   - placeholderParameter: The `parameter` marking a placeholder suggestion.
    /// - Returns: `suggestions`, unchanged when no skip raced the request.
    static func reconciled(
        _ suggestions: [Suggestion],
        skippedAtRequest: [SkippedParamState],
        skippedNow: [SkippedParamState],
        placeholderParameter: String
    ) -> [Suggestion] {
        guard skippedNow.count > skippedAtRequest.count else { return suggestions }
        let carried = Set(skippedAtRequest.map(\.id))
        let racedTypes = Set(
            skippedNow.filter { !carried.contains($0.id) }.map(\.parameter)
        )
        guard !racedTypes.isEmpty else { return suggestions }
        return suggestions.filter {
            $0.parameter == placeholderParameter || !racedTypes.contains($0.parameter)
        }
    }
}
