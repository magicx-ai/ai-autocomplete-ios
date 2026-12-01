import Foundation

// Small pictures from Shopify's image CDN, for PNG and WebP uploads.
//
// A Shopify catalog's `image_url` is the original upload, drawn by the SDK in
// a 40pt option square or a 116pt product card. PNG product photos are the
// heavy ones: an 830×1080 PNG is 1–2 MB, and a single option set on a real
// store loaded 16.5 MB of them. WebP uploads are lighter but still far more
// than a tile needs (992 KB for six category tiles on one store, 48 KB at
// `width=120`). Shopify resizes on request (`?width=`) and caches every resize
// at its edge. JPEG uploads are left as they are (tens to a few hundred KB).
//
// `format=pjpg` is set for PNGs too, because some PNG uploads carry megabytes
// of Adobe XMP metadata that Shopify copies into every resize; a progressive
// JPEG drops it (1.6 MB → 28 KB on one photo). Shopify ignores `pjpg` for PNGs
// with real transparency, so cut-outs are never flattened. A WebP upload gets
// `width` alone: it has no such bloat, and Shopify's own pick (AVIF or WebP)
// is smaller than a JPEG.
//
// Only Shopify-hosted PNG and WebP files are touched — `cdn.shopify.com/s/files/…`
// and a store's own `/cdn/shop/…`. Every other URL comes back unchanged. The widths
// are fixed (three times the default drawn size, for 3× screens) rather than
// measured, so every client asks for the same URL and hits the same cached
// resize. Mirrors the JS SDK's `render/shopifyImage.ts`.

/// Thumbnail-sized requests for Shopify-hosted PNG and WebP product pictures, with the
/// original kept as a fallback. The built-in dropdown loads option pictures
/// through ``SuggestionOption/imageSources``; a consumer drawing its own
/// dropdown or product cards uses the same helpers so it requests the same,
/// edge-cached URLs.
public enum ShopifyImage {
    /// Requested width for option thumbnails (drawn at 40pt) and completed-chip
    /// pictures (20pt), in pixels.
    public static let optionImageWidth = 120

    /// Requested width for product-strip cards (drawn at 116pt), in pixels.
    public static let productImageWidth = 360

    /// `url` asked for at `width` when it is a Shopify-hosted PNG (with
    /// `format=pjpg`) or WebP (width alone, so Shopify serves AVIF or WebP);
    /// otherwise `url` unchanged. Any `width` already on the URL is replaced,
    /// and a PNG's `format` too; every other parameter (`v=`, the
    /// cache-busting version, a WebP's own `format`) is kept, in place.
    public static func source(for url: URL, width: Int) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let upload = Upload(components)
        else { return url }
        var items = components.percentEncodedQueryItems ?? []
        setQueryItem("width", to: String(width), in: &items)
        if let format = upload.format {
            setQueryItem("format", to: format, in: &items)
        }
        components.percentEncodedQueryItems = items
        return components.url ?? url
    }

    /// The URLs to try, in order, for a picture at `width`: the small Shopify
    /// version, then the original if that one fails to load. One entry when
    /// ``source(for:width:)`` leaves the URL as it is.
    public static func sources(for url: URL, width: Int) -> [URL] {
        let small = source(for: url, width: width)
        return small == url ? [url] : [small, url]
    }

    /// A Shopify-hosted upload kind that is sized down, and the `format` it is
    /// asked for (`nil` leaves the format to Shopify).
    private enum Upload {
        case png
        case webp

        var format: String? {
            switch self {
            case .png: return "pjpg"
            case .webp: return nil
            }
        }

        /// `nil` for any URL that is not a Shopify-hosted PNG or WebP.
        init?(_ components: URLComponents) {
            let path = components.percentEncodedPath
            let onCDN = components.host?.lowercased() == "cdn.shopify.com" && path.hasPrefix("/s/files/")
            guard onCDN || path.hasPrefix("/cdn/shop/") else { return nil }
            let lowered = path.lowercased()
            if lowered.hasSuffix(".png") {
                self = .png
            } else if lowered.hasSuffix(".webp") {
                self = .webp
            } else {
                return nil
            }
        }
    }

    /// `URLSearchParams.set` semantics: the first `name` takes `value` in
    /// place, any later duplicates are dropped, and an absent `name` is
    /// appended.
    private static func setQueryItem(_ name: String, to value: String, in items: inout [URLQueryItem]) {
        guard let index = items.firstIndex(where: { $0.name == name }) else {
            items.append(URLQueryItem(name: name, value: value))
            return
        }
        items[index].value = value
        items = items.enumerated()
            .filter { $0.offset <= index || $0.element.name != name }
            .map(\.element)
    }
}
