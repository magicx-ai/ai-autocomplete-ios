import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class AIAutocompleteViewTests: XCTestCase {
    private func config() -> AIAutocompleteController.Configuration {
        .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
    }

    func testConfigurationInitFlipsTelemetrySourceToFullSDK() {
        let view = AIAutocompleteView(configuration: config())
        XCTAssertEqual(view.controller.configuration.telemetrySource, .fullSDK)
    }

    func testControllerInitSharesControllerAndKeepsSource() {
        let controller = AIAutocompleteController(configuration: config()) // .headlessSDK default
        let view = AIAutocompleteView(controller: controller)
        XCTAssertTrue(view.controller === controller)
        XCTAssertEqual(view.controller.configuration.telemetrySource, .headlessSDK)
    }

    func testEmbedsInputAndDropdown() {
        let view = AIAutocompleteView(configuration: config())
        let descendants = allSubviews(of: view)
        XCTAssertTrue(descendants.contains { $0 is PillTextView })
        XCTAssertTrue(descendants.contains { $0 is AIAutocompleteDropdownView })
    }

    func testInputOnlyModeOmitsDropdown() {
        // showsDropdown: false is the input-only mode the SwiftUI `AIAutocomplete`
        // wrapper uses (it positions the dropdown separately). The view embeds the
        // input but no dropdown, so its size tracks the input alone.
        let view = AIAutocompleteView(configuration: config(), showsDropdown: false)
        let descendants = allSubviews(of: view)
        XCTAssertTrue(descendants.contains { $0 is PillTextView })
        XCTAssertFalse(descendants.contains { $0 is AIAutocompleteDropdownView })
    }

    func testDropdownIsAboveInputWhenConfigured() {
        var cfg = config()
        cfg.optionsPosition = .above
        let view = AIAutocompleteView(controller: AIAutocompleteController(configuration: cfg))
        guard let dropdown = allSubviews(of: view).compactMap({ $0 as? AIAutocompleteDropdownView }).first else {
            return XCTFail("expected a dropdown")
        }
        // The dropdown now floats out of flow: a direct subview, NOT a member of the
        // input stack, so the view's height never grows with it.
        let outerStack = view.subviews.compactMap { $0 as? UIStackView }.first
        XCTAssertFalse(
            outerStack?.arrangedSubviews.contains { $0 === dropdown } ?? false,
            "dropdown should float out of flow, not be in the input stack"
        )
        XCTAssertTrue(dropdown.superview === view, "dropdown should be a direct subview of the view")
        // For `.above` it's pinned by its BOTTOM edge to the input's top (sitting
        // above it); `.below` would pin its top edge instead.
        let pinnedByBottom = view.constraints.contains { constraint in
            (constraint.firstItem === dropdown && constraint.firstAttribute == .bottom)
                || (constraint.secondItem === dropdown && constraint.secondAttribute == .bottom)
        }
        XCTAssertTrue(pinnedByBottom, "the .above dropdown should be pinned by its bottom edge")
    }

    func testSubmitButtonAddedAndRemoved() {
        let view = AIAutocompleteView(configuration: config())
        let button = UIButton(type: .system)

        view.submitButtonView = button
        XCTAssertTrue(button.isDescendant(of: view))

        view.submitButtonView = nil
        XCTAssertFalse(button.isDescendant(of: view))
    }

    func testDefaultSubmitButtonStartsInTheIdleColors() {
        // Empty query: not ready, so the built-in button shows the idle tokens.
        var custom = AIAutocompleteAppearance.default
        custom.submitButtonIdleBackgroundColor = .systemPink
        custom.submitButtonIdleForegroundColor = .systemYellow
        for appearance in [AIAutocompleteAppearance.default, custom] {
            let view = AIAutocompleteView(configuration: config())
            view.appearance = appearance
            let button = try? XCTUnwrap(view.defaultSubmitButton)
            XCTAssertEqual(button?.configuration?.baseBackgroundColor, appearance.submitButtonIdleBackgroundColor)
            XCTAssertEqual(button?.configuration?.baseForegroundColor, appearance.submitButtonIdleForegroundColor)
            XCTAssertEqual(button?.transform, .identity)
        }
    }

    func testTappingSubmitButtonIsSafe() {
        // Empty input: submit() no-ops, reset() clears — no network, no crash.
        let view = AIAutocompleteView(configuration: config())
        let button = UIButton(type: .system)
        view.submitButtonView = button
        button.sendActions(for: .touchUpInside)
    }

    func testAppearanceSetterDoesNotCrash() {
        let view = AIAutocompleteView(configuration: config())
        var custom = AIAutocompleteAppearance.default
        custom.columns = 3
        view.appearance = custom
        XCTAssertEqual(view.appearance.columns, 3)
    }

    private func allSubviews(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
    }
}
