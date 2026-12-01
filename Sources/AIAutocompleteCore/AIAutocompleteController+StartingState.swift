import Foundation

// Starting-state reads (`Configuration.productId`): an empty request is
// answered from the product's cacheable `…/starting-state/{productId}` URL
// instead of `/suggest`, falling back to `/suggest` in the same fetch.
// Mirrors the JS SDK's `fetchController` + `utils/startingState.ts`
// (tdb.md §5.3.2).

extension AIAutocompleteController {

    /// The product whose starting state answers `request`, or `nil` when the
    /// request goes to `/suggest`. Only an empty request qualifies — no text,
    /// no completed or skipped params (skips ride in `completedParams` on the
    /// wire), no identified params — the mount request, and any later one
    /// made once the input is cleared.
    func startingStateProductId(for request: AutocompleteRequest) -> String? {
        guard let productId = configuration.productId, !productId.isEmpty,
              request.data.rawQuery.isEmpty,
              request.data.completedParams.isEmpty,
              identifiedParams.isEmpty
        else {
            return nil
        }
        return productId
    }

    /// Resolves one fetch: the product's starting state when
    /// `startingStateProductId` is set and it can be read, else `/suggest`.
    /// The starting state is read in the request's own `meta.language`, so
    /// the per-language copy matches what `/suggest` would have been asked.
    /// A fetch superseded while the starting state was in flight stops there
    /// rather than going on to `/suggest`.
    static func response(
        to request: AutocompleteRequest,
        startingStateProductId: String?,
        client: AutocompleteClient
    ) async throws -> AutocompleteResponse {
        if let startingStateProductId {
            if let startingState = await client.startingState(
                productId: startingStateProductId,
                language: request.meta.language
            ) {
                return startingState
            }
            if Task.isCancelled {
                throw AIAutocompleteError.cancelled
            }
        }
        return try await client.suggest(request)
    }
}
