import Foundation

// The structured query the SDK hands back to its consumer. Built in exactly
// one place so the submit payload, the per-response `onResult` callback and
// `currentResult` can never drift on what a result contains — the same
// guarantee the JS core gets from routing every path through
// `buildSubmitResult` (docs/tdb.md §4.2).

public extension AIAutocompleteController {

    /// The structured query as the SDK understands it right now — the same
    /// value ``Configuration/onResult`` delivers after each response and
    /// ``Configuration/onSubmit`` delivers on submit.
    ///
    /// Read it on demand from a place that has no callback handy: a custom
    /// submit affordance, a "save draft" action, an analytics snapshot. Unlike
    /// `onResult` it also reflects keystrokes that have not been sent yet —
    /// typing is debounced, so the callback lags the input by a beat while
    /// this never does.
    ///
    /// Cheap but not free (it rebuilds `raw_query`); it is a snapshot, not a
    /// stored property, so read it when you need it rather than caching it.
    var currentResult: AutocompleteResult {
        makeResult()
    }
}

extension AIAutocompleteController {

    /// Builds the result payload from current state.
    ///
    /// `identifiedParams`, `isReady` and `customFields` come from the last
    /// applied response rather than from the input, so they stay empty /
    /// `false` / `nil` until one has landed.
    ///
    /// `maskCompletedText` is deliberately **not** consulted here: masking is
    /// an outbound-payload concern (the server request and telemetry — §5.3.1,
    /// §11.5), and this payload goes to the integrator, who is already
    /// rendering that text on screen. The same stance `submit()` has always
    /// taken for `completed_params`.
    func makeResult() -> AutocompleteResult {
        let built = QueryBuilder.build(text: text, completedParams: completedParams)
        let wireParams = built.completedParams.map { state in
            // A non-empty canonical `value` is what the server is sent (§4.1).
            CompletedParam(placeholder: state.placeholder, parameter: state.parameter, text: state.value ?? state.text)
        }
        return AutocompleteResult(
            query: text.trimmingCharacters(in: .whitespacesAndNewlines),
            rawQuery: built.rawQuery,
            completedParams: SkippedParams.folded(into: wireParams, skipped: skippedParams),
            identifiedParams: IdentifiedParam.wireForm(of: identifiedParams),
            isReady: isReady,
            // The report from the latest applied response, so the result says
            // what the catalog made of the query it describes.
            customFields: customFields
        )
    }

    /// Hands the consumer the query as it now stands, once per applied
    /// response.
    ///
    /// Called after the response has been written to state — never from the
    /// request-time snapshot — because a response can promote text the user
    /// had already typed into a completed param, and it replaces
    /// `identifiedParams` wholesale. Not called for a superseded, cancelled or
    /// failed request: those never reach the apply path.
    func emitResult() {
        configuration.onResult?(makeResult())
    }
}
