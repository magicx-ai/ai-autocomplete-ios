import AIAutocompleteCore
import Foundation

/// UI-test launch configuration, read from `-key value` launch arguments
/// (UserDefaults picks those up automatically). Present only when the UI test
/// runner launches the app; a normal launch never sets `UITestEndpoint`.
///
/// Mirrored in SwiftUIDemo's `UITestHostScreen.swift` — the two demo apps are
/// separate targets with no shared module, and the UI tests read the same
/// state readout from both.
struct UITestConfig {
    /// The fixture `/suggest` endpoint the test runner is serving.
    let endpoint: URL
    let optionsPosition: AIAutocompleteController.OptionsPosition
    let pillPlacement: AIAutocompleteController.PillPlacement
    /// Off unless `-UITestAutoFocus YES`: a test normally raises the keyboard
    /// by tapping the input, like a user.
    let autoFocus: Bool
    /// On unless `-UITestResetOnSubmit NO`: whether Tier 1 clears the input
    /// after a submit.
    let resetOnSubmit: Bool
    /// `-UITestLanguage <tag>`: the BCP 47 tag sent as `meta.language`; unset
    /// leaves the SDK on the device language.
    let language: String?
    /// `-UITestCurrency <code>:<rate>:<country>` (e.g. `CAD:1.35:CA`): the
    /// presentment currency sent in the request meta; unset sends none.
    let currency: CurrencyOptions?
    /// `-UITestCommitOnWordEnd YES`: a typed word becomes a chip only once it ends.
    let commitOnWordEnd: Bool
    /// `-UITestProductId <id>`: read the starting state from its cacheable URL.
    let productId: String?
    /// `-UITestProductsLayout list`: the product strip's list layout.
    let productsLayout: AIAutocompleteController.ProductsLayout
    /// `-UITestProductImageFallback initial`: a tile with no picture shows the
    /// title's initial.
    let productImageFallback: AIAutocompleteController.ProductImageFallback
    /// `-UITestOptionOverride YES`: the app answers the `task` pill itself,
    /// from a fixed list matched by prefix (empty when nothing matches).
    let overridesTask: Bool

    /// `nil` unless the app was launched with `-UITestEndpoint <url>`.
    static var current: UITestConfig? {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: "UITestEndpoint"), let endpoint = URL(string: raw) else {
            return nil
        }
        return UITestConfig(
            endpoint: endpoint,
            optionsPosition: defaults.string(forKey: "UITestPosition") == "above" ? .above : .below,
            pillPlacement: defaults.string(forKey: "UITestPills") == "inline" ? .inline : .dropdown,
            autoFocus: defaults.bool(forKey: "UITestAutoFocus"),
            resetOnSubmit: defaults.object(forKey: "UITestResetOnSubmit") == nil
                || defaults.bool(forKey: "UITestResetOnSubmit"),
            language: defaults.string(forKey: "UITestLanguage"),
            currency: defaults.string(forKey: "UITestCurrency").flatMap { raw in
                let parts = raw.split(separator: ":").map(String.init)
                guard parts.count >= 2, let rate = Double(parts[1]) else { return nil }
                return CurrencyOptions(code: parts[0], rate: rate, country: parts.count > 2 ? parts[2] : nil)
            },
            commitOnWordEnd: defaults.bool(forKey: "UITestCommitOnWordEnd"),
            productId: defaults.string(forKey: "UITestProductId"),
            productsLayout: defaults.string(forKey: "UITestProductsLayout") == "list" ? .list : .row,
            productImageFallback: defaults.string(forKey: "UITestProductImageFallback") == "initial"
                ? .initial : .image,
            overridesTask: defaults.bool(forKey: "UITestOptionOverride")
        )
    }

    /// The `task` pill's options, supplied by the app: a fixed list matched by
    /// prefix, as a consumer's own search would answer.
    static let taskOverride: OptionOverride = { query, _ in
        ["memo", "brief", "bulletin"]
            .filter { query.isEmpty || $0.hasPrefix(query.lowercased()) }
            .map { SuggestionOption(text: $0, isTappable: true) }
    }

    /// The controller configuration every UI-test host uses.
    @MainActor
    func configuration(recorder: UITestRecorder) -> AIAutocompleteController.Configuration {
        .init(
            apiConfig: .apiKey(.init(endpoint: endpoint, apiKey: "ui-test")),
            optionOverrides: overridesTask ? ["task": Self.taskOverride] : [:],
            commitOnWordEnd: commitOnWordEnd,
            language: language,
            currency: currency,
            productId: productId,
            optionsPosition: optionsPosition,
            pillPlacement: pillPlacement,
            autoFocus: autoFocus,
            resetOnSubmit: resetOnSubmit,
            telemetrySource: .fullSDK,
            onError: { _ in recorder.errors += 1 },
            onSubmit: { result in
                recorder.submits += 1
                recorder.lastSubmit = result
            },
            onResult: { _ in recorder.results += 1 },
            productsLayout: productsLayout,
            productImageFallback: productImageFallback,
            onProductSelect: { recorder.productSelects.append($0.id) }
        )
    }
}

/// Counts the callbacks a test asserts on.
@MainActor
final class UITestRecorder {
    var errors = 0
    var submits = 0
    /// `onResult` deliveries: one per applied response.
    var results = 0
    /// Product ids `onProductSelect` reported, in order.
    var productSelects: [String] = []
    var lastSubmit: AutocompleteResult?
}

/// Renders controller state as one JSON string, exposed through the
/// `aia.state` accessibility element so a UI test can assert on the model
/// (completed params, dropdown open, option list) and not only on pixels.
@MainActor
enum UITestState {
    static func json(controller: AIAutocompleteController, recorder: UITestRecorder) -> String {
        var state: [String: Any] = [
            "text": controller.text,
            "params": controller.completedParams.map { ["parameter": $0.parameter, "text": $0.text] },
            "skipped": controller.skippedParams.map(\.parameter),
            "pills": controller.dropdownPillSuggestions.map(\.parameter),
            "open": controller.isDropdownOpen,
            "loading": controller.isLoading,
            "focused": controller.isFocused,
            "options": controller.filteredOptions.prefix(40).map(\.text),
            "calendar": controller.dateView != nil,
            "submits": recorder.submits,
            "errors": recorder.errors,
            "requestId": controller.requestId ?? "",
            "results": recorder.results,
            "products": controller.products.map(\.id),
            "productSelects": recorder.productSelects
        ]
        if let submit = recorder.lastSubmit {
            state["lastSubmit"] = [
                "query": submit.query,
                "params": submit.completedParams.map { ["parameter": $0.parameter, "text": $0.text ?? ""] }
            ]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8)
        else { return "{}" }
        return string
    }
}
