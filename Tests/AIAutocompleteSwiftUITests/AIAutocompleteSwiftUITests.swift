// @testable Core for the internal `client:` init — the test seam the Core
// suite mocks fetches through (`AutocompleteClient`).
@testable import AIAutocompleteCore
import AIAutocompleteUIKit
import SwiftUI
import XCTest
@testable import AIAutocompleteSwiftUI

// Unit coverage for the SwiftUI module's testable surface — the appearance
// environment plumbing, value construction, and the headless conveniences
// (`textBinding`). Wrapper sizing, @FocusState propagation, and live rendering
// are covered by XCTest UI tests against SwiftUIDemo (tdb.md §10).
final class AIAutocompleteSwiftUITests: XCTestCase {

    // MARK: - Appearance environment

    func testAppearanceEnvironmentDefaultsToNil() {
        let env = EnvironmentValues()
        XCTAssertNil(
            env.aiAutocompleteAppearance,
            "Unset appearance must be nil so views fall back to their init value."
        )
    }

    func testAppearanceEnvironmentRoundTrips() {
        var appearance = AIAutocompleteAppearance()
        appearance.columns = 4
        appearance.dropdownCornerRadius = 17

        var env = EnvironmentValues()
        env.aiAutocompleteAppearance = appearance

        XCTAssertEqual(env.aiAutocompleteAppearance?.columns, 4)
        XCTAssertEqual(env.aiAutocompleteAppearance?.dropdownCornerRadius, 17)
    }

    // MARK: - View construction

    @MainActor
    func testTier1ViewConstructs() {
        let view = AIAutocomplete(configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key"))))
        // Exercise the builder modifiers — each returns a value with the
        // additional state applied, without touching the controller or UIKit.
        // `submitButton` returns the concrete `AIAutocomplete`, so it must come
        // before the general `aiAutocompleteAppearance` View modifier (which
        // type-erases to `some View`).
        _ = view
            .submitButton { Image(systemName: "arrow.up") }
            .aiAutocompleteAppearance(.default)
    }

    @MainActor
    func testTier1ConfigurationInitFlipsTelemetrySourceToFullSDK() {
        // A bare controller is `.headlessSDK` by default — establishing that the
        // `.fullSDK` assertions below test something the inits actually change,
        // not the pre-existing value.
        let bare = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key")))
        )
        XCTAssertEqual(
            bare.configuration.telemetrySource, .headlessSDK,
            "sanity: a plain controller stays headless"
        )

        // The actual subject: AIAutocomplete's configuration-init must flip the
        // controller it builds to .fullSDK. Reading the `private(set)` @State
        // controller (via @testable) would fail if the init dropped the flip —
        // testing the UIKit init instead wouldn't catch that regression.
        let swiftUIView = AIAutocomplete(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key")))
        )
        XCTAssertEqual(
            swiftUIView.controller.configuration.telemetrySource, .fullSDK,
            "AIAutocomplete(configuration:) must flip telemetry to .fullSDK"
        )

        // Parity: the UIKit Tier 1 view the wrapper mirrors runs the same flip.
        let uiKitView = AIAutocompleteView(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key")))
        )
        XCTAssertEqual(
            uiKitView.controller.configuration.telemetrySource, .fullSDK,
            "AIAutocompleteView(configuration:) must flip telemetry to .fullSDK"
        )
    }

    @MainActor
    func testTier2DropdownConstructs() {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key")))
        )
        _ = AIAutocompleteDropdown(controller: controller)
            .aiAutocompleteAppearance(.default)
    }

    // MARK: - textBinding (headless convenience)

    @MainActor
    func testTextBindingPropagatesEditsAndDropsEchoes() async throws {
        let client = CountingClient()
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key"))),
            client: client
        )
        let binding = controller.textBinding

        // A real edit routes through updateText: text changes and the dual-tier
        // debounce (100ms fast / 300ms slow) lands exactly one fetch.
        binding.wrappedValue = "hello"
        XCTAssertEqual(controller.text, "hello", "a changed value must reach updateText")
        try await Task.sleep(for: .milliseconds(450))
        let fetchesAfterEdit = await client.suggestCount
        XCTAssertEqual(fetchesAfterEdit, 1, "sanity: the real edit must fire a fetch")

        // The echo guard is the binding's reason to exist: SwiftUI's post-render
        // set-back of the SAME string must be dropped before reaching
        // updateText. Without the guard this set re-arms the debounce and a
        // second fetch lands — on every render cycle in a real app. (`text`
        // alone can't discriminate; the fetch count is the observable.)
        binding.wrappedValue = "hello"
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(controller.text, "hello")
        let fetchesAfterEcho = await client.suggestCount
        XCTAssertEqual(
            fetchesAfterEcho, fetchesAfterEdit,
            "an unchanged set-back must not re-arm the fetch debounce"
        )

        // The getter mirrors the controller (e.g. after a promotion mutates
        // `text`, the field re-reads it).
        XCTAssertEqual(binding.wrappedValue, controller.text)
    }
}

// MARK: - Test doubles

/// Counts `suggest` calls; the echo-guard test's observable. Returns an empty
/// suggestions payload so nothing downstream (filtering, promotion) interferes
/// with the debounce behavior under test.
private actor CountingClient: AutocompleteClient {
    private(set) var suggestCount = 0

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        suggestCount += 1
        return AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-06-11T00:00:00Z")
        )
    }

    func sendTelemetry(_ event: TelemetryEvent) async {}
}
