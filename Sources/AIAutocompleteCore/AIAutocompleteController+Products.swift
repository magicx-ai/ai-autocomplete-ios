import Foundation

// The dropdown's product strip: the server's matched items by default, or a
// custom search (`Configuration.products`). State and the search live in
// `ProductsController`; this file is the controller's public face for it.
// Mirrors the product half of the JS SDK's `AIAutocomplete`.

public extension AIAutocompleteController {

    /// The cards the dropdown's product strip shows, in order. Empty while
    /// there is nothing to show, while ``Configuration/showProducts`` is off,
    /// and before the first response. Holds the dropdown open on its own (see
    /// ``isDropdownOpen``).
    var products: [Product] {
        productsController.products
    }

    /// Reports a tap on a product card: a `product_click` funnel event (while
    /// the server has funnel telemetry on), then
    /// ``Configuration/onProductSelect``. The SDK never navigates. A custom
    /// strip calls this from its own card taps. Mirrors the JS SDK's
    /// `selectProduct`.
    func selectProduct(_ product: Product) {
        // The catalog's own id (a Shopify product GID), when the card came from
        // the server's matched items: storefront analytics know the product by
        // that id, not by `source_id`.
        let originId = customFields?.items.matched.first { $0.sourceId == product.id }?.originId
        var data: [String: JSONValue] = [
            "query": .string(text),
            "product_id": .string(product.id),
            "position": products.firstIndex { $0.id == product.id }.map { .int($0 + 1) } ?? .null
        ]
        if let originId, !originId.isEmpty { data["origin_id"] = .string(originId) }
        fireTelemetry(.productClick, queryData: .object(data))
        configuration.onProductSelect?(product)
    }

    /// Runs ``Configuration/mapProducts`` again over the items on screen,
    /// without a request — for a mapper that reads app state which has since
    /// changed (a cart, a wishlist). Does nothing without a mapper or with a
    /// custom ``Configuration/products`` source. Mirrors the JS SDK's
    /// `refreshProducts()`.
    func refreshProducts() {
        guard configuration.mapProducts != nil else { return }
        landProducts(for: customFields)
    }
}

extension AIAutocompleteController {

    /// The strip's cards for an applied `/suggest` response.
    func landProducts(for report: CustomFieldsReport?) {
        productsController.apply(report, configuration: configuration, language: resolvedLanguage)
    }

    /// One custom product search per outbound `/suggest` request, for what
    /// the user has typed.
    func runProductSearch() {
        productsController.run(query: text, configuration: configuration)
    }
}
