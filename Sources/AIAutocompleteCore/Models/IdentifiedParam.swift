import Foundation

// Wire / client pair for a server-identified param — a span of the user's own
// text the server recognized as a parameter without the user selecting it.
// Co-located because the mapping is closed, mirroring `CompletedParam`.

// MARK: - IdentifiedParam (wire)

/// A server-identified param echoed back to the server on the next request, so
/// the same span keeps resolving to the same parameter.
///
/// The same shape is handed back to the consumer on
/// ``AutocompleteResult/identifiedParams``, so what a request echoes and what
/// a result reports can never disagree — both go through ``wireForm(of:)``.
public struct IdentifiedParam: Encodable, Sendable, Equatable {
    /// Catalog parameter this span was identified as.
    public let parameter: String

    /// The identified text, exactly as it appears in the input.
    public let text: String

    private enum CodingKeys: String, CodingKey {
        case parameter, text
    }

    public init(parameter: String, text: String) {
        self.parameter = parameter
        self.text = text
    }
}

// MARK: - IdentifiedParamState (client)

/// Client-side state for a server-identified param.
///
/// Tentative, unlike ``CompletedParamState``: the set is replaced wholesale
/// from each response (latest response wins), and an entry is dropped as soon
/// as its text no longer locates in the input outside completed-param
/// coverage — the user edited it away, or a completed param claimed the span.
/// Identified params are never placeholder-substituted into `raw_query`; only
/// completed params are.
public struct IdentifiedParamState: Identifiable, Sendable, Equatable {
    /// Stable identity for diffing and view-layer stamping. Minted client-side
    /// — the server does not identify these spans across responses.
    public let id: UUID

    /// Catalog parameter this span was identified as.
    public let parameter: String

    /// The identified text, exactly as it appears in the input.
    public let text: String

    /// The date the span states, or the start of a date range, as
    /// `YYYY-MM-DD` in the user's time zone (the response's `iso_date`). A
    /// relative phrase such as "this Saturday" carries one. `nil` when the span
    /// states no date. `resolveIdentifiedDate` reads it first and only then
    /// falls back to parsing the text, so it places the calendar.
    public let isoDate: String?

    /// The last day of a date range the span states, `YYYY-MM-DD` (the
    /// response's `iso_date_end`). `nil` while the range has no end.
    public let isoDateEnd: String?

    /// The span's value type, from its `input` item. Only a span the server
    /// types as a date opens the calendar when tapped — its name and text
    /// never decide that.
    public let type: SuggestionType?

    /// Creates identified-param state.
    public init(
        id: UUID = UUID(),
        parameter: String,
        text: String,
        isoDate: String? = nil,
        isoDateEnd: String? = nil,
        type: SuggestionType? = nil
    ) {
        self.id = id
        self.parameter = parameter
        self.text = text
        self.isoDate = isoDate
        self.isoDateEnd = isoDateEnd
        self.type = type
    }

    /// An identified span from a response's `input`, with the dates and type it carries.
    init(identified item: InputItem) {
        self.init(
            parameter: item.parameter, text: item.text,
            isoDate: item.isoDate, isoDateEnd: item.isoDateEnd, type: item.type)
    }
}

// MARK: - Wire projection

public extension IdentifiedParam {
    /// Projects client-side identified-param state onto its wire shape.
    ///
    /// The one place the `parameter` / `text` pairing is spelled out. Both the
    /// request body and the ``AutocompleteResult`` handed to `onResult` /
    /// `onSubmit` go through it, so the params a consumer receives are exactly
    /// the ones the server was told about. Exposed so a hand-rolled submit can
    /// report the same shape. (JS parity: `toWireIdentifiedParams`.)
    static func wireForm(of params: [IdentifiedParamState]) -> [IdentifiedParam] {
        params.map { IdentifiedParam(parameter: $0.parameter, text: $0.text) }
    }
}
