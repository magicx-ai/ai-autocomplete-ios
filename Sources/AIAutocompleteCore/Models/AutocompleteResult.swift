import Foundation

/// The structured query as the SDK currently understands it.
///
/// Delivered to ``AIAutocompleteController/Configuration/onResult`` after
/// every successful round-trip, to
/// ``AIAutocompleteController/Configuration/onSubmit`` when the user submits,
/// and available on demand as ``AIAutocompleteController/currentResult``.
/// All three go through the same builder, so a submit is the last result the
/// consumer already saw plus whatever the user typed in between.
public struct AutocompleteResult: Sendable, Equatable {
    /// Trimmed user-visible text.
    public let query: String

    /// `{{PLACEHOLDER}}`-preserved form — suitable for replay.
    public let rawQuery: String

    /// Wire-format completed params, in user-fill order.
    public let completedParams: [CompletedParam]

    /// Params the server recognized in the user's own words — spans it matched
    /// to a parameter type without the user picking an option (e.g.
    /// `parameter: "due_date", text: "Friday"` for someone who typed "by Friday").
    ///
    /// Tentative, unlike ``completedParams``: every response replaces the set
    /// wholesale, and an entry drops out as soon as its text is edited away.
    /// Never placeholder-substituted into ``rawQuery``. Empty until a response
    /// has landed.
    public let identifiedParams: [IdentifiedParam]

    /// The server's verdict on whether the query is complete enough to act on
    /// (`is_ready` on the last applied response, mirrored by
    /// ``AIAutocompleteController/isReady``). `false` until one lands.
    public let isReady: Bool

    /// The catalog report for the latest applied response — the
    /// filters it applied and dropped, and the items they left standing.
    /// `nil` when that response carried no `custom_fields` block, or when no
    /// response has landed yet. Print a result count from it, or say which
    /// constraint could not be matched. See ``CustomFieldsReport``.
    public let customFields: CustomFieldsReport?

    public init(
        query: String,
        rawQuery: String,
        completedParams: [CompletedParam],
        identifiedParams: [IdentifiedParam] = [],
        isReady: Bool = false,
        customFields: CustomFieldsReport? = nil
    ) {
        self.query = query
        self.rawQuery = rawQuery
        self.completedParams = completedParams
        self.identifiedParams = identifiedParams
        self.isReady = isReady
        self.customFields = customFields
    }
}
