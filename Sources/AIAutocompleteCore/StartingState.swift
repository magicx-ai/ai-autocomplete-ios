import Foundation

/// Pure helpers for reading a product's starting state — what the dropdown
/// offers before anything is typed — from a cacheable, credential-free URL
/// instead of a `/suggest` request. Mirrors the JS SDK's
/// `utils/startingState.ts`; the network call itself lives on
/// ``DefaultAutocompleteClient``.
enum StartingState {

    /// The URL a product's starting state is read from: beside the suggest
    /// endpoint (`…/suggest` → `…/starting-state/{productId}`), so it is
    /// served by the same environment — on that environment's CDN host when
    /// it has one (``cdnHosts``). The language's primary subtag follows,
    /// lowercased (`es-MX` → `…/starting-state/{productId}/es`, `fr_CA` →
    /// `…/fr`; Traditional Chinese → `…/zh-TW`), so every visitor in one
    /// language shares one cached copy; a
    /// language with no 2–3 letter primary subtag reads the bare URL (see
    /// ``languagePath(_:)``). `nil` for an endpoint whose path does not end
    /// in `/suggest` (and no ``APIConfig/startingStateEndpoint`` is set, see
    /// ``endpoint(base:productId:language:)``): the starting state is then a
    /// `/suggest` request like any other. Query and fragment are preserved, as in
    /// ``DefaultAutocompleteClient/deriveTelemetryEndpoint(from:)``.
    static func endpoint(from suggest: URL, productId: String, language: String? = nil) -> URL? {
        guard !productId.isEmpty,
              let encodedID = productId.addingPercentEncoding(withAllowedCharacters: pathComponentAllowed)
        else {
            return nil
        }
        let raw = suggest.absoluteString
        let suffixStart = raw.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? raw.endIndex
        var path = String(raw[raw.startIndex..<suffixStart])
        let suffix = String(raw[suffixStart...])

        guard path.hasSuffix("/suggest") else { return nil }
        path.removeLast("/suggest".count)
        path.append("/starting-state/\(encodedID)\(languagePath(language))")
        return URL(string: onCDNHost(path + suffix))
    }

    /// The URL a product's starting state is read from under a configured
    /// base (``APIConfig/startingStateEndpoint``): `/{productId}` and the
    /// language path appended to the base's path, before any query or
    /// fragment (`https://x/ss?b=1` → `https://x/ss/{productId}/es?b=1`). A
    /// trailing slash on the base path is dropped first, so the result never
    /// has `//`. The base is used as given — never moved to a CDN host.
    /// `nil` for an empty product id. Mirrors `appendPath` in the JS SDK's
    /// `utils/endpoints.ts`.
    static func endpoint(base: URL, productId: String, language: String? = nil) -> URL? {
        guard !productId.isEmpty,
              let encodedID = productId.addingPercentEncoding(withAllowedCharacters: pathComponentAllowed)
        else {
            return nil
        }
        let raw = base.absoluteString
        let suffixStart = raw.firstIndex(where: { $0 == "?" || $0 == "#" }) ?? raw.endIndex
        var path = String(raw[raw.startIndex..<suffixStart])
        let suffix = String(raw[suffixStart...])

        while path.hasSuffix("/") {
            path.removeLast()
        }
        path.append("/\(encodedID)\(languagePath(language))")
        return URL(string: path + suffix)
    }

    /// The language segment of the starting-state path, read without regard
    /// to case and with `_` taken as `-`. Traditional Chinese — a `Hant`
    /// script, or a `TW`, `HK` or `MO` region — reads the server's regional
    /// `/zh-TW` copy; any other Chinese tag reads `/zh`. A script subtag wins
    /// over the region, as on the server: `zh-Hant-CN` → `"/zh-TW"`,
    /// `zh-Hans-TW` → `"/zh"`. Every other tag reads its lowercased 2–3 letter
    /// (ASCII) primary subtag (`"es-MX"` → `"/es"`, `"fr_CA"` → `"/fr"`), or
    /// `""` when it has none (`nil`, `"x-private"`). Mirrors `languagePath`
    /// in the JS SDK's `utils/startingState.ts`.
    static func languagePath(_ language: String?) -> String {
        guard let language else { return "" }
        let subtags = language.replacingOccurrences(of: "_", with: "-")
            .lowercased()
            .components(separatedBy: "-")
        let primary = subtags.first ?? ""
        guard primary == "zh" else {
            return isLowercaseASCII(primary, lengths: 2...3) ? "/\(primary)" : ""
        }
        // The server reads only the second subtag for a Chinese script or region.
        let second = subtags.count > 1 ? subtags[1] : ""
        if isLowercaseASCII(second, lengths: 4...4) {
            return second == "hant" ? "/zh-TW" : "/zh"
        }
        return traditionalChineseRegions.contains(second) ? "/zh-TW" : "/zh"
    }

    /// Regions whose Chinese is Traditional, so they read the `/zh-TW` copy.
    private static let traditionalChineseRegions: Set<String> = ["tw", "hk", "mo"]

    /// Whether `subtag` is only `[a-z]` letters, with a length in `lengths`.
    private static func isLowercaseASCII(_ subtag: String, lengths: ClosedRange<Int>) -> Bool {
        lengths.contains(subtag.unicodeScalars.count)
            && subtag.unicodeScalars.allSatisfy { lowercaseASCII.contains($0) }
    }

    /// `[a-z]`, the only letters a language subtag in the URL may hold.
    private static let lowercaseASCII: ClosedRange<Unicode.Scalar> = "a"..."z"

    /// Hosts whose starting state is read through the CDN in front of them.
    /// Each CDN host serves the same paths as the API host it stands for, so
    /// only the host changes. Mirrors the JS SDK's `STARTING_STATE_CDN_HOSTS`.
    static let cdnHosts: [String: String] = [
        "api.ai-autocomplete.com": "cdn.ai-autocomplete.com",
        "dev-api.ai-autocomplete.com": "dev-cdn.ai-autocomplete.com"
    ]

    /// Swaps an `https` URL's authority for its CDN host when it is exactly
    /// one of ``cdnHosts``. Any other authority — a custom host, an explicit
    /// port, a look-alike suffix — and any non-`https` URL is left as it is.
    static func onCDNHost(_ url: String) -> String {
        let scheme = "https://"
        guard url.hasPrefix(scheme) else { return url }
        let rest = url.dropFirst(scheme.count)
        let authorityEnd = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? rest.endIndex
        guard let cdnHost = cdnHosts[String(rest[rest.startIndex..<authorityEnd])] else { return url }
        return scheme + cdnHost + String(rest[authorityEnd...])
    }

    /// Decodes a starting-state body. `nil` when it is not one — a 2xx from
    /// something other than our endpoint (a proxy page, an empty body) or a
    /// body without a `data.suggestions` array — so the caller falls back to
    /// a `/suggest` request. A missing or malformed `meta` is tolerated (a
    /// cached document has no per-request id to echo) and replaced with an
    /// empty one.
    static func decode(_ data: Data, using decoder: JSONDecoder) -> AutocompleteResponse? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = object["data"] as? [String: Any],
              body["suggestions"] is [Any],
              let envelope = try? decoder.decode(StartingStateEnvelope.self, from: data)
        else {
            return nil
        }
        let meta = envelope.meta ?? AutocompleteResponse.Meta(requestId: "", requestAt: "")
        return AutocompleteResponse(data: envelope.data, meta: meta)
    }

    /// `encodeURIComponent`'s unreserved set — everything else in a product id
    /// is percent-encoded, so an id can never add a path segment or a query.
    private static let pathComponentAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    )
}

/// ``AutocompleteResponse`` with an optional `meta`.
private struct StartingStateEnvelope: Decodable {
    let data: AutocompleteResponse.Body
    let meta: AutocompleteResponse.Meta?

    private enum CodingKeys: String, CodingKey {
        case data, meta
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.data = try container.decode(AutocompleteResponse.Body.self, forKey: .data)
        self.meta = try? container.decode(AutocompleteResponse.Meta.self, forKey: .meta)
    }
}
