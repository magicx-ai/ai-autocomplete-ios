import Foundation

/// One record sent to `/telemetry/events`. Encoded with
/// `.convertToSnakeCase` / `.iso8601`, matching the `/suggest` envelope.
public struct TelemetryEvent: Sendable, Encodable, Equatable {
    /// Tier 1 vs. Tier 2 SDK shape, identifying the integration surface.
    /// Carried by every telemetry event and, since the surface
    /// has to be known before the first event exists, by
    /// ``AutocompleteRequest/Meta/source`` on every `/api/suggest` request too.
    public enum Source: String, Sendable, Codable {
        case fullSDK = "full-sdk"
        case headlessSDK = "headless-sdk"
    }

    /// `option` covers dropdown taps and exact-match auto-promotion; `pill`
    /// covers completed-pill taps. The remaining cases are the search funnel,
    /// sent only while the server's `/suggest` response carries
    /// `meta.funnel_telemetry: true`.
    public enum Kind: String, Sendable, Codable {
        case option
        case pill
        /// The user first put text in an empty field this session.
        case searchStarted = "search_started"
        /// A query was submitted.
        case submit
        /// A product card was activated.
        case productClick = "product_click"
        /// What a `/suggest` response put on screen.
        case impression

        /// Whether this event exists only while funnel telemetry is on.
        var isFunnelEvent: Bool {
            switch self {
            case .option, .pill: return false
            case .searchStarted, .submit, .productClick, .impression: return true
            }
        }
    }

    public let source: Source

    public let sessionId: String

    /// Host-supplied id that outlives the session (wire key `visitor_id`).
    /// Sent only while funnel telemetry is on; `nil` omits the key.
    public let visitorId: String?

    /// The `/suggest` `meta.request_id` whose response was on screen (wire key
    /// `request_id`). Sent only while funnel telemetry is on; `nil` omits it.
    public let requestId: String?

    /// Wire key `type`. Named `Kind` to avoid shadowing Swift's metatype.
    public let type: Kind

    /// BCP 47 tag, the same one `/suggest` sends as `meta.language`. Omitted
    /// from the payload when `nil`.
    public let language: String?

    /// Wall-clock at construction; tests can pin by passing an explicit value.
    public let at: Date

    /// Event-specific context. `nil` encodes as `null`; pass
    /// `.object([:])` for an empty object.
    public let queryData: JSONValue?

    public init(
        source: Source,
        sessionId: String,
        visitorId: String? = nil,
        requestId: String? = nil,
        type: Kind,
        language: String? = nil,
        at: Date = Date(),
        queryData: JSONValue? = nil
    ) {
        self.source = source
        self.sessionId = sessionId
        self.visitorId = visitorId
        self.requestId = requestId
        self.type = type
        self.language = language
        self.at = at
        self.queryData = queryData
    }
}
