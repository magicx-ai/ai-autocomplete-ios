import Foundation

/// JSON returned from `/api/suggest`. `Decodable`-only — the SDK never
/// encodes responses.
public struct AutocompleteResponse: Decodable, Sendable {
    public struct Body: Decodable, Sendable {
        /// Server-normalized echo of the raw query.
        public let rawQuery: String

        /// Tokenized rendering of the input (filled vs. in-progress).
        /// The server returns `null` for an empty input; decoded to `[]`
        /// to match the React SDK's `res.data.input ?? []` behavior.
        public let input: [InputItem]

        /// One bucket per remaining param. Same null-to-empty treatment
        /// as `input`.
        public let suggestions: [Suggestion]

        /// `nil` on older server versions; treat as ready.
        public let isReady: Bool?

        /// The catalog report for this request. `nil` whenever no
        /// catalog was read — absence is "no news", not an empty catalog. See
        /// ``CustomFieldsReport``.
        public let customFields: CustomFieldsReport?

        public init(
            rawQuery: String,
            input: [InputItem],
            suggestions: [Suggestion],
            isReady: Bool? = nil,
            customFields: CustomFieldsReport? = nil
        ) {
            self.rawQuery = rawQuery
            self.input = input
            self.suggestions = suggestions
            self.isReady = isReady
            self.customFields = customFields
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.rawQuery = try container.decode(String.self, forKey: .rawQuery)
            self.input = try container.decodeIfPresent([InputItem].self, forKey: .input) ?? []
            self.suggestions = try container.decodeIfPresent([Suggestion].self, forKey: .suggestions) ?? []
            self.isReady = try container.decodeIfPresent(Bool.self, forKey: .isReady)
            self.customFields = try container.decodeIfPresent(CustomFieldsReport.self, forKey: .customFields)
        }

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {
            case rawQuery
            case input
            case suggestions
            case isReady
            case customFields
        }
    }

    public struct Meta: Decodable, Sendable {
        /// Echoed from ``AutocompleteRequest/Meta/requestId``.
        public let requestId: String

        /// ISO8601 / RFC3339 timestamp.
        public let requestAt: String

        /// Interface version echoed by the server.
        public let schemaVersion: String

        /// The server's phrase exact match switch (`meta.phrase_exact_match`).
        /// When `true`, a typed phrase that starts at the word the request
        /// ended in can match an option exactly. Absent (`nil`) means off.
        public let phraseExactMatch: Bool?

        /// The server's funnel-telemetry switch. `nil` (absent) means off:
        /// the controller sends no funnel events and keeps `option` / `pill`
        /// events in their pre-funnel shape.
        public let funnelTelemetry: Bool?

        /// The server's visible-impression switch. When `true`, an
        /// `impression` goes out only while the dropdown is visible: when it
        /// opens, and for each response that changes what it shows. `nil`
        /// (absent) means one for every response that changes what it shows.
        public let visibleImpression: Bool?

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {
            case requestId, requestAt, schemaVersion, phraseExactMatch, funnelTelemetry, visibleImpression
        }

        /// Creates response metadata. The server switches default to absent.
        public init(
            requestId: String,
            requestAt: String,
            schemaVersion: String = "1.0",
            phraseExactMatch: Bool? = nil,
            funnelTelemetry: Bool? = nil,
            visibleImpression: Bool? = nil
        ) {
            self.requestId = requestId
            self.requestAt = requestAt
            self.schemaVersion = schemaVersion
            self.phraseExactMatch = phraseExactMatch
            self.funnelTelemetry = funnelTelemetry
            self.visibleImpression = visibleImpression
        }
    }

    public let data: Body
    public let meta: Meta

    public init(data: Body, meta: Meta) {
        self.data = data
        self.meta = meta
    }
}
