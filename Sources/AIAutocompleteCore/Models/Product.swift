import Foundation

/// One card in the dropdown's product strip.
///
/// Platform-agnostic on purpose: the server's matched items (the default
/// source) and every custom integration
/// (``AIAutocompleteController/ProductsConfiguration``) map onto these fields,
/// so the strip renders one way whatever the results came from. Only ``id``
/// and ``title`` are required; the card reflows when the rest is missing.
/// Mirrors the JS SDK's `Product`.
public struct Product: Sendable, Hashable, Identifiable {
    /// Stable identity. Used as the card's identity, so it must be unique
    /// within one result set.
    public var id: String

    /// The item's name, the only text every card shows.
    public var title: String

    /// Where the item lives: absolute (`https://…`) or storefront-relative
    /// (`/products/black-tee?variant=1`). The SDK never opens it: a tap calls
    /// ``AIAutocompleteController/Configuration/onProductSelect`` and the app
    /// decides what a selection means. `nil` for an item with no link.
    public var url: String?

    /// `nil` draws the placeholder tile — plenty of catalogs have no images.
    public var imageUrl: String?

    /// Display text. Built-in cards format it with the item's currency when the
    /// server sends one; a custom integration supplies its own text.
    public var price: String?

    /// The price before a markdown, as display text, struck through beside
    /// ``price``. Shown only when ``price`` is set too. Built-in cards set it
    /// only for an item that is actually marked down.
    public var compareAtPrice: String?

    /// The brand or seller, shown under the title.
    public var vendor: String?

    /// `false` marks the card sold out. `nil` or `true` shows no badge — leave
    /// it `nil` when availability is unknown.
    public var available: Bool?

    public init(
        id: String,
        title: String,
        url: String? = nil,
        imageUrl: String? = nil,
        price: String? = nil,
        compareAtPrice: String? = nil,
        vendor: String? = nil,
        available: Bool? = nil
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.imageUrl = imageUrl
        self.price = price
        self.compareAtPrice = compareAtPrice
        self.vendor = vendor
        self.available = available
    }

    /// The URLs the built-in strip tries for ``imageUrl``, in order: a
    /// Shopify-hosted PNG or WebP asked for at
    /// ``ShopifyImage/productImageWidth``, then the original if that fails.
    /// Empty when there is no `http(s)` URL to load.
    public var imageSources: [URL] {
        guard let url = SuggestionOption.loadableImageURL(from: imageUrl) else { return [] }
        return ShopifyImage.sources(for: url, width: ShopifyImage.productImageWidth)
    }

    /// The title's first character, uppercased, for a tile with no picture
    /// under `productImageFallback: .initial`: the title trimmed and
    /// NFC-normalized, then its first grapheme, so an accented letter or an
    /// emoji is never split. `"?"` for a blank title. Mirrors the JS SDK's
    /// `productInitial`, which uppercases locale-independently too.
    public var initial: String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .uppercased()
        return text.first.map(String.init) ?? "?"
    }

    /// The card the built-in strip draws for one item a `/suggest` response
    /// reported. Mirrors `productFromMatchedItem` in the JS SDK, so an app
    /// drawing its own strip from ``AIAutocompleteController/customFields``
    /// gets the same cards.
    ///
    /// - Parameter language: the shopper's BCP 47 language, used to format the
    ///   prices as money in the item's currency. `nil` keeps the catalog's
    ///   numbers verbatim.
    public init(matchedItem item: MatchedItem, language: String?) {
        self.init(
            id: item.sourceId,
            title: item.title,
            url: item.productLink,
            imageUrl: item.imageUrl.flatMap { $0.isEmpty ? nil : $0 },
            price: item.price.flatMap { $0.isEmpty ? nil : item.displayPrice(language: language) },
            compareAtPrice: item.displayCompareAtPrice(language: language),
            vendor: item.vendor.flatMap { $0.isEmpty ? nil : $0 },
            available: item.available
        )
    }

    /// The strip's cards for a response's catalog report. `nil` — no block on
    /// the response — is no cards, never "keep the previous ones": those
    /// answered a previous query.
    public static func cards(for report: CustomFieldsReport?, language: String?) -> [Product] {
        (report?.items.matched ?? []).map { Product(matchedItem: $0, language: language) }
    }
}
