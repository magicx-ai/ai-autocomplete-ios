import Foundation
import Observation
import os

/// Holds the dropdown's product strip and runs a custom product search.
/// Mirrors the JS SDK's `controllers/productsController.ts`.
///
/// The strip has two sources. By default the `/suggest` response fills it:
/// ``apply(_:configuration:language:)`` turns the response's
/// catalog report into cards as the response lands, so the cards and the
/// suggestions always answer the same query. With
/// ``AIAutocompleteController/Configuration/products`` set, the integration's
/// search fills it instead from ``run(query:using:)``, which the controller
/// calls once per outbound `/suggest` request. It owns no timer: a second
/// scheduler would drift out of step with `/suggest`.
///
/// Failure is silent by contract. A throwing search empties the strip, logs
/// once per instance, and never touches the suggestions' `isLoading`/`error`.
@MainActor
@Observable
final class ProductsController {

    private(set) var products: [Product] = []

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var version: UInt64 = 0
    @ObservationIgnored private var hasLoggedError = false

    private static let log = Logger(subsystem: "com.magicx.aiautocomplete", category: "products")

    /// The cards for a `/suggest` response being applied, or `nil` to leave the
    /// strip as it is because a custom integration owns it.
    private func forResponse(
        _ report: CustomFieldsReport?,
        configuration: AIAutocompleteController.Configuration,
        language: String
    ) -> [Product]? {
        guard configuration.showProducts else { return [] }
        guard configuration.products == nil else { return nil }
        let cards = Product.cards(for: report, language: language)
        guard let mapper = configuration.mapProducts else { return cards }
        return mapper(cards, report?.items.matched ?? [])
    }

    /// Lands the cards for an applied response, or re-derives them from the
    /// report already on screen (`refreshProducts()`). No-op while a custom
    /// integration owns the strip.
    func apply(
        _ report: CustomFieldsReport?,
        configuration: AIAutocompleteController.Configuration,
        language: String
    ) {
        guard let next = forResponse(report, configuration: configuration, language: language) else { return }
        commit(next)
    }

    /// Runs one custom search alongside an outbound `/suggest` request. Does
    /// nothing without a custom integration, or while the strip is off.
    func run(query: String, configuration: AIAutocompleteController.Configuration) {
        guard configuration.showProducts, let search = configuration.products else { return }
        task?.cancel()
        version &+= 1
        let myVersion = version

        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            task = nil
            commit([])
            return
        }

        task = Task { [weak self] in
            do {
                let fetched = try await search.fetch(query)
                guard !Task.isCancelled, let self, self.version == myVersion else { return }
                self.commit(search.limit.map { Array(fetched.prefix(max(0, $0))) } ?? fetched)
            } catch {
                // A superseded search that reports its cancellation by throwing
                // is not a failure: the newer run owns the strip from here.
                guard !Task.isCancelled, !Self.isCancellation(error),
                      let self, self.version == myVersion else { return }
                self.logOnce(error)
                self.commit([])
            }
        }
    }

    /// Stops an in-flight search and keeps the cards, for `stop()`.
    func cancel() {
        task?.cancel()
        task = nil
        version &+= 1
    }

    /// Stops an in-flight search and empties the strip, for `reset()`.
    func clear() {
        cancel()
        commit([])
    }

    /// Lets tests wait for an in-flight custom search to land.
    func awaitInFlightSearch() async {
        await task?.value
    }

    /// Skips no-op writes so an unchanged empty strip doesn't churn observers.
    private func commit(_ next: [Product]) {
        if next == products { return }
        products = next
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let aiError = error as? AIAutocompleteError, case .cancelled = aiError { return true }
        return false
    }

    private func logOnce(_ error: Error) {
        guard !hasLoggedError else { return }
        hasLoggedError = true
        let reason = error.localizedDescription
        Self.log.warning("""
        products.fetch failed, the product strip is hidden. \
        Later failures on this instance are not logged: \(reason, privacy: .public)
        """)
    }
}
