import Foundation

// CustomFieldsReport + ExpressedFilter + MatchedItem(s) — co-located because
// none of the payload types exist outside the report: they are the parts of
// one `custom_fields` block and never carry a separate identity at the public
// boundary (same rule as Suggestion + SuggestionOption).

// MARK: - Filters

/// Comparison an ``ExpressedFilter`` applies to its value.
public enum FilterOp: String, Decodable, Sendable, Equatable {
    case eq
    case ne
    case lt
    case lte
    case gt
    case gte
}

/// One constraint the server read out of the query — a parameter, a value and
/// how the two compare (`"price"`, `"100"`, ``FilterOp/lt``).
public struct ExpressedFilter: Decodable, Sendable, Equatable {
    /// The parameter the constraint is about, as the catalog names it (the
    /// wire's `parameter`).
    public let parameter: String

    /// The value it was compared against, verbatim as the query expressed it.
    public let value: String

    /// How `parameter` and `value` compare. `nil` when the server sent a
    /// comparison this SDK version doesn't know — the filter still reads as a
    /// constraint on `parameter` rather than failing the whole response. Same
    /// graceful degradation as ``InputItem/source``.
    public let op: FilterOp?

    /// The parameter the constraint is about.
    @available(*, deprecated, renamed: "parameter")
    public var param: String { parameter }

    /// Creates a filter.
    public init(parameter: String, value: String, op: FilterOp?) {
        self.parameter = parameter
        self.value = value
        self.op = op
    }

    /// Creates a filter.
    @available(*, deprecated, renamed: "init(parameter:value:op:)")
    public init(param: String, value: String, op: FilterOp?) {
        self.init(parameter: param, value: value, op: op)
    }

    /// Reads schema 1.0's `parameter`, falling back to the pre-1.0 `param`
    /// that the server's legacy wire still sends. Decodes an unrecognized
    /// `op` to `nil` rather than throwing.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let parameter = try container.decodeIfPresent(String.self, forKey: .parameter) {
            self.parameter = parameter
        } else {
            self.parameter = try container.decode(String.self, forKey: .param)
        }
        self.value = try container.decode(String.self, forKey: .value)
        // `try?` flattens the `String??` that `decodeIfPresent` would nest, so
        // an absent key and a malformed one both land on nil.
        let rawOp = try? container.decodeIfPresent(String.self, forKey: .op)
        self.op = rawOp.flatMap { FilterOp(rawValue: $0) }
    }

    private enum CodingKeys: String, CodingKey {
        case parameter
        case param
        case value
        case op
    }
}

// MARK: - Matched items

/// One catalog item the query narrowed down to, in the shape needed to render
/// it. Only ``sourceId`` and ``title`` are always present.
public struct MatchedItem: Decodable, Sendable, Equatable {
    /// Path the JS SDK links a handle-bearing matched item to, and the prefix
    /// ``productLink`` builds on. Relative on purpose — see ``productLink``.
    public static let productPathPrefix = "/products/"

    /// Stable identity of the item within the catalog.
    public let sourceId: String

    /// The item's id in the platform it was imported from, when it has one.
    public let originId: String?

    public let title: String

    /// The item's lowest price as the catalog's number (`"131.00"`), verbatim.
    /// ``displayPrice(language:)`` formats it with ``currency`` when the item
    /// has one.
    public let price: String?

    /// The item's price before a markdown, as the catalog's number
    /// (`"160.00"`), verbatim. Present only on a discounted item, always above
    /// ``price`` and always the same variant's. A card strikes it through
    /// beside the price; ``displayCompareAtPrice(language:)`` formats it.
    public let compareAtPrice: String?

    /// ISO 4217 currency code of ``price`` (`"USD"`). `nil` when the server
    /// doesn't know it.
    public let currency: String?

    public let vendor: String?

    /// The platform's URL slug for the item, not a URL. See ``productLink``
    /// for the link the JS SDK builds from it.
    public let handle: String?

    /// Absent for plenty of catalogues — render a placeholder tile.
    public let imageUrl: String?

    /// The item's own page, as the merchant's catalog upload named it —
    /// absolute (`https://…`) or storefront-relative (`/menu/pizza`). Set on
    /// uploaded catalogs, where there is no platform slug to build a link
    /// from; a Shopify item carries ``handle`` instead.
    ///
    /// Merchant-authored, so it is not a trusted link target verbatim: when
    /// both are present ``productLink`` prefers this one, but only after
    /// checking it is a web address.
    public let itemUrl: String?

    /// The variant a filter in the query chose for this item (`"blue"`,
    /// `"size 10"`), as the platform's variant id. When set, ``price`` and
    /// ``imageUrl`` are that variant's, and ``productLink`` opens on it
    /// (`/products/{handle}?variant=…`).
    public let variantId: String?

    /// Whether the item can be bought: `false` is sold out. `nil` when the
    /// catalog doesn't say, which is not the same as sold out.
    public let available: Bool?

    /// Where a product card for this item links to: the item's own
    /// ``itemUrl`` when the catalog named a usable one, else the
    /// `/products/{handle}` path a platform item implies, with the handle
    /// percent-encoded and, when the query chose one, `?variant=` naming
    /// ``variantId``. `nil` for an item with neither, which the JS SDK
    /// renders as a card with no link at all.
    ///
    /// A handle-derived link is relative on purpose, matching
    /// `productFromMatchedItem` in the JS SDK: the server ships a bare handle
    /// because the only shop domain it holds is the internal one, so an
    /// absolute link built from it would send a shopper off the storefront the
    /// app is running on. An ``itemUrl`` may be absolute, because the merchant
    /// named that host themselves. Resolve a relative value against whatever
    /// base your app uses for the same catalog.
    public var productLink: String? {
        Self.webLink(itemUrl) ?? handlePath
    }

    /// ``price`` as a product card shows it: formatted as money in ``currency``
    /// for a shopper reading `language` (a BCP 47 tag such as `"es"` or
    /// `"en-US"`), so `"250.00"` + `"USD"` reads `$250.00` in `en-US` and
    /// `250,00 US$` in `es`. Mirrors `productFromMatchedItem` in the JS SDK.
    ///
    /// Falls back to ``price`` verbatim when there is nothing safe to format:
    /// no `language` (pass the controller's language, or
    /// `Locale.current.identifier`, to format), no ``currency``, a currency
    /// that is not a three-letter code, or a price that is not a plain number
    /// (`"from 250"`). `nil` only when the item has no price.
    public func displayPrice(language: String?) -> String? {
        price.map { Self.formatted($0, currency: currency, language: language) }
    }

    private static func formatted(_ price: String, currency: String?, language: String?) -> String {
        guard let language, !language.isEmpty,
              let currency, isCurrencyCode(currency),
              let amount = amount(price)
        else { return price }
        let style = Decimal.FormatStyle.Currency(code: currency.uppercased(), locale: Locale(identifier: language))
        return amount.formatted(style)
    }

    /// The catalog's plain-number price as a `Decimal`, or `nil` for anything
    /// else (`"from 250"`).
    private static func amount(_ value: String) -> Decimal? {
        guard isPlainNumber(value) else { return nil }
        return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// ``compareAtPrice`` formatted the way ``displayPrice(language:)`` formats
    /// ``price``. `nil` unless the item is actually marked down — both prices
    /// read as numbers and the struck one is the higher — so a card never
    /// strikes through a lower or unreadable figure. Mirrors
    /// `productFromMatchedItem` in the JS SDK.
    public func displayCompareAtPrice(language: String?) -> String? {
        guard let price, let compareAtPrice,
              let now = Self.amount(price), let was = Self.amount(compareAtPrice), was > now
        else { return nil }
        return Self.formatted(compareAtPrice, currency: currency, language: language)
    }

    /// `^[A-Za-z]{3}$` — the shape of an ISO 4217 code. Anything else (`"U$"`)
    /// is shown as the raw price rather than guessed at.
    private static func isCurrencyCode(_ value: String) -> Bool {
        value.unicodeScalars.count == 3 && value.unicodeScalars.allSatisfy { asciiLetters.contains($0) }
    }

    /// `^\d+(\.\d+)?$` over ASCII digits, as the JS SDK checks before formatting.
    private static func isPlainNumber(_ value: String) -> Bool {
        let parts = value.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { asciiDigits.contains($0) }
        }
    }

    private static let asciiLetters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let asciiDigits = CharacterSet(charactersIn: "0123456789")

    /// `/products/{handle}`, with `?variant={variantId}` when the query chose
    /// a variant, or `nil` for a handle-less item.
    private var handlePath: String? {
        guard let handle, !handle.isEmpty else { return nil }
        let path = Self.productPathPrefix + Self.componentEncoded(handle)
        guard let variantId, !variantId.isEmpty else { return path }
        return path + "?variant=" + Self.componentEncoded(variantId)
    }

    private static func componentEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: handleAllowed) ?? value
    }

    /// Accepts a merchant-named ``itemUrl`` only when it is a web address: an
    /// absolute http(s) URL, or a root-relative path that cannot name another
    /// origin. The value arrives from a catalog file the merchant uploaded and
    /// is handed on as a link target, so a `javascript:` or other scheme is
    /// dropped rather than passed through — the item then falls back to its
    /// handle path, or to no link at all.
    ///
    /// "Root-relative" is judged from the value a browser would parse, not
    /// from its leading characters: a web view reads `/\evil.example/x` as
    /// `//evil.example/x` (a backslash is a slash in an http URL) and strips
    /// tabs and newlines first, so a tab or newline after the slash is
    /// protocol-relative too. Foundation's `URL` does neither, so a value that
    /// resolves to a harmless path under `URL(string:relativeTo:)` can still
    /// navigate off-origin once the same string reaches a `WKWebView` — every
    /// such spelling is rejected here instead.
    private static func webLink(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("/") {
            return browserNormalized(value).hasPrefix("//") ? nil : value
        }
        let lowered = value.lowercased()
        return (lowered.hasPrefix("http://") || lowered.hasPrefix("https://")) ? value : nil
    }

    /// Drops the characters a browser removes before parsing an http URL and
    /// folds backslashes onto slashes. Walks `unicodeScalars` rather than
    /// replacing substrings: a CRLF is a single grapheme cluster, so
    /// `replacingOccurrences(of: "\n")` would leave it in place (lessons.md).
    private static func browserNormalized(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\t", "\n", "\r":
                continue
            case "\\":
                scalars.append("/")
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// `encodeURIComponent`'s unreserved set, spelled out rather than derived
    /// from `.alphanumerics` (which is Unicode-wide and would leave non-ASCII
    /// letters unescaped, unlike the JS the strip is ported from).
    private static let handleAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    )

    public init(
        sourceId: String,
        title: String,
        originId: String? = nil,
        price: String? = nil,
        vendor: String? = nil,
        handle: String? = nil,
        imageUrl: String? = nil,
        itemUrl: String? = nil,
        currency: String? = nil,
        compareAtPrice: String? = nil,
        variantId: String? = nil,
        available: Bool? = nil
    ) {
        self.sourceId = sourceId
        self.title = title
        self.originId = originId
        self.price = price
        self.currency = currency
        self.vendor = vendor
        self.handle = handle
        self.imageUrl = imageUrl
        self.itemUrl = itemUrl
        self.compareAtPrice = compareAtPrice
        self.variantId = variantId
        self.available = available
    }
}

/// The items the applied filters left standing.
public struct MatchedItems: Decodable, Sendable, Equatable {
    /// How many items the query narrowed the catalog to — `matched.count` at
    /// most, and larger when the list was capped by the server. Also counts
    /// what the query's own words matched, so it drops as a typed word starts
    /// matching a title.
    public let total: Int

    /// The items themselves, capped by the server. Empty with a non-zero
    /// ``total`` when nothing narrowed the catalog: naming arbitrary items as
    /// matches would be worse than naming none.
    public let matched: [MatchedItem]

    public init(total: Int, matched: [MatchedItem]) {
        self.total = total
        self.matched = matched
    }

    /// Same null-to-empty treatment the rest of the response body gets: a
    /// missing or null list decodes to `[]`, a missing count to `0`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.total = try container.decodeIfPresent(Int.self, forKey: .total) ?? 0
        self.matched = try container.decodeIfPresent([MatchedItem].self, forKey: .matched) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case total
        case matched
    }
}

// MARK: - Report

/// What the catalog lookup did for a request, as opposed to the suggestions
/// the response carries — the `custom_fields` block on a `/suggest` response.
///
/// Absent from a response whenever no catalog was read: a product with no
/// catalog, a starting-state response, or a request whose suggestions offer no
/// option-bearing parameter. That is why ``AIAutocompleteController/customFields``
/// is optional — `nil` is "no news", not an empty catalog.
///
/// ``appliedFilters`` and ``droppedFilters`` are what make ``items``
/// interpretable: the items answer the applied set, so without the dropped one
/// "87 black t-shirts" and "no black item, so here are t-shirts" look
/// identical. Both lists are always present, so a consumer reads `[]` rather
/// than guarding a nil.
public struct CustomFieldsReport: Decodable, Sendable, Equatable {
    /// Constraints the catalog read actually ran under.
    public let appliedFilters: [ExpressedFilter]

    /// Constraints the query expressed that the catalog could not answer — a
    /// parameter it does not have, a bound that is not a number, or a value no
    /// item carries. ``items`` were narrowed without them.
    public let droppedFilters: [ExpressedFilter]

    /// The items the applied filters left standing.
    public let items: MatchedItems

    public init(
        appliedFilters: [ExpressedFilter],
        droppedFilters: [ExpressedFilter],
        items: MatchedItems
    ) {
        self.appliedFilters = appliedFilters
        self.droppedFilters = droppedFilters
        self.items = items
    }

    /// Lenient in the same way the response body is: a block that omits a list
    /// decodes to an empty one rather than throwing, so a server that ships a
    /// partial report still delivers its suggestions.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.appliedFilters = try container.decodeIfPresent([ExpressedFilter].self, forKey: .appliedFilters) ?? []
        self.droppedFilters = try container.decodeIfPresent([ExpressedFilter].self, forKey: .droppedFilters) ?? []
        self.items = try container.decodeIfPresent(MatchedItems.self, forKey: .items)
            ?? MatchedItems(total: 0, matched: [])
    }

    private enum CodingKeys: String, CodingKey {
        case appliedFilters
        case droppedFilters
        case items
    }
}
