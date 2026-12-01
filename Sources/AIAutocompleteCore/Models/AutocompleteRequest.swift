import Foundation

/// POST body for `/api/suggest`. `Encodable`-only — the SDK never decodes
/// requests.
///
/// Nested types are named ``Body`` and ``Meta`` (not `Data`) so they don't
/// shadow `Foundation.Data` inside extensions.
public struct AutocompleteRequest: Encodable, Sendable {
    public struct Body: Encodable, Sendable {
        /// Raw input with `{{PLACEHOLDER}}` tokens in place of completed params.
        public let rawQuery: String

        /// Params the user has filled, in order.
        public let completedParams: [CompletedParam]

        /// Echo of the params the server identified in the last response, so it
        /// can keep resolving the same spans. `nil` — and omitted from the
        /// body — when there are none, matching React, which spreads the key
        /// in only for a non-empty set.
        public let identifiedParams: [IdentifiedParam]?

        /// Suggestions that were on screen when the user began the unresolved
        /// trailing text they're still typing. `nil` — and omitted from the
        /// body — when no pending span is open or the hint is empty.
        public let recentlySuggested: [RecentlySuggested]?

        /// Free-form JSON the calling app supplies so suggestions can be
        /// conditioned on it — a user profile, workspace or session state,
        /// the app currently open. The SDK sends it as given and never reads
        /// it. `nil` — and omitted
        /// from the body — when the consumer set none. See
        /// ``AutocompleteRequest/maxAdditionalContextBytes``.
        ///
        /// The consumer's keys travel verbatim even though the request
        /// encoder uses `.convertToSnakeCase`: `JSONEncoder` fast-paths
        /// `[String: Encodable]` dictionaries (`_JSONStringDictionaryEncodableMarker`)
        /// and writes their keys as-is, bypassing the key strategy, which
        /// only rewrites statically declared `CodingKeys`. `JSONValue.object`
        /// encodes through exactly that path. Pinned by
        /// `AutocompleteRequestTests.testAdditionalContextEncodesAsNestedJSONWithKeysVerbatim`.
        public let additionalContext: JSONValue?

        /// Tells the server this client shows a `traditional_autocomplete`
        /// suggestion (options that complete the word being typed, under the
        /// Smart Suggestion header). Always `true`, as in React.
        public let acceptsTraditionalAutocomplete = true

        /// Parameters whose options the consumer supplies through
        /// ``Configuration/optionOverrides``. The server skips a
        /// client-supplied parameter that isn't listed. Always sent — as `[]`
        /// when there are no overrides — as in the web SDK.
        public let clientOptionParameters: [String]

        /// Creates a request body.
        public init(
            rawQuery: String,
            completedParams: [CompletedParam],
            identifiedParams: [IdentifiedParam]? = nil,
            recentlySuggested: [RecentlySuggested]? = nil,
            additionalContext: JSONValue? = nil,
            clientOptionParameters: [String] = []
        ) {
            self.rawQuery = rawQuery
            self.completedParams = completedParams
            self.identifiedParams = identifiedParams
            self.recentlySuggested = recentlySuggested
            self.additionalContext = additionalContext
            self.clientOptionParameters = clientOptionParameters
        }
    }

    /// Server-side size cap on `additional_context`, in bytes of the
    /// *compacted* UTF-8 JSON (whitespace is free; non-ASCII costs 2–4 bytes a
    /// character — 3 for most CJK/Hangul, 4 for emoji; `/` costs 2 as it is
    /// sent escaped). Payloads over the cap are not rejected — the server
    /// truncates them on a character boundary and appends `…`, so the tail
    /// (e.g. the newest history entries) is silently lost and the rest may be
    /// cut-off JSON. Size a payload with
    /// ``JSONValue/compactUTF8ByteCount`` and keep a rolling window rather
    /// than appending forever.
    public static let maxAdditionalContextBytes = 2000

    public struct Meta: Encodable, Sendable {
        /// Fresh UUID per request, for server-side tracing.
        public let requestId: String

        /// Session UUID. Rotated by `reset()`.
        public let sessionId: String

        /// ISO8601 / RFC3339 timestamp.
        public let requestAt: String

        /// BCP-47 tag: the consumer's `controller.language`, else
        /// `Locale.current.identifier(.bcp47)`.
        public let language: String

        /// ISO 4217 presentment currency code from ``CurrencyOptions/code``.
        /// `nil` — and omitted, together with ``currencyRate`` and
        /// ``country`` — unless a sendable currency is configured.
        public let currency: String?

        /// Shop-to-presentment conversion rate, sent as `currency_rate`.
        /// Present exactly when ``currency`` is.
        public let currencyRate: Double?

        /// ISO 3166 alpha-2 country code. Sent only alongside ``currency``
        /// and only when the consumer set one.
        public let country: String?

        /// SDK version constant.
        public let clientVersion: String

        /// Which SDK surface produced this request — `.fullSDK` for the
        /// built-in UIKit / SwiftUI views, `.headlessSDK` for a consumer
        /// driving ``AIAutocompleteController`` itself. Seeded from
        /// ``AIAutocompleteController/Configuration/telemetrySource``, the same
        /// tag ``TelemetryEvent/source`` carries, so a prediction and the
        /// events it goes on to produce attribute to one surface instead of
        /// the request landing as an anonymous direct call. `nil` — and
        /// omitted from the body — only when a caller builds a `Meta` by hand
        /// and leaves it out.
        public let source: TelemetryEvent.Source?

        /// The device's IANA time zone (`"Asia/Seoul"`). Dates the user types
        /// are understood in this zone. `nil` — and omitted — when unset.
        public let timezone: String?

        /// Wire interface version. Every SDK request uses schema 1.0.
        public let schemaVersion = "1.0"

        // swiftlint:disable:next nesting
        private enum CodingKeys: String, CodingKey {
            case requestId, sessionId, requestAt, language
            case currency, currencyRate, country
            case clientVersion, source, schemaVersion, timezone
        }

        public init(
            requestId: String,
            sessionId: String,
            requestAt: String,
            language: String,
            currency: CurrencyOptions? = nil,
            clientVersion: String,
            source: TelemetryEvent.Source? = nil,
            timezone: String? = nil
        ) {
            self.requestId = requestId
            self.sessionId = sessionId
            self.requestAt = requestAt
            self.language = language
            // All-or-nothing, like the JS SDK: an incomplete or invalid
            // context sends none of the three keys.
            let sendable = currency.flatMap { $0.isSendable ? $0 : nil }
            self.currency = sendable?.code
            self.currencyRate = sendable?.rate
            self.country = sendable?.country
            self.clientVersion = clientVersion
            self.source = source
            self.timezone = timezone.flatMap { $0.isEmpty ? nil : $0 }
        }
    }

    public let data: Body
    public let meta: Meta

    public init(data: Body, meta: Meta) {
        self.data = data
        self.meta = meta
    }
}
