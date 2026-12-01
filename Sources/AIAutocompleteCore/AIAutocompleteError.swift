import Foundation

/// Typed errors surfaced by the SDK. The client and controller translate
/// lower-level failures into this enum so consumers match against one type.
///
/// `.cancelled` is consumed internally and never reaches `onError`.
public enum AIAutocompleteError: Error, Sendable {
    /// Transport-level failure (DNS, TLS, offline, timeout).
    case network(URLError)

    /// Non-2xx response. `message` is the response body as UTF-8 if
    /// present, otherwise the HTTP status reason phrase.
    case http(status: Int, message: String?)

    /// JSON failed to match ``AutocompleteResponse``.
    case decoding(DecodingError)

    /// `JSONEncoder` rejected the request — typically a `JSONValue` field
    /// carrying `.nan` / `.infinity`.
    case encoding(EncodingError)

    /// 401 on both the original request and the forced-refresh retry.
    /// Access-token mode only.
    case unauthorized

    /// The consumer-supplied ``AccessTokenConfig/getAccessToken`` threw.
    case tokenProvider(Error)

    /// Fetch was superseded by a newer one. Consumed internally.
    case cancelled

    /// Configuration is internally inconsistent. The `String` payload
    /// describes the defect.
    case invalidConfiguration(String)

    /// Catch-all for errors the SDK didn't anticipate. Preserves the
    /// underlying error.
    case unknown(Error)
}
