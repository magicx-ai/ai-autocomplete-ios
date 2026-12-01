import XCTest
@testable import AIAutocompleteCore

/// Default values and surface of `AIAutocompleteController.Configuration`'s
/// interaction / display fields (§4.5). Behavioral wiring (masking, non-tappable
/// filtering) lives in `AIAutocompleteControllerConfigTests`.
final class ConfigurationTests: XCTestCase {
    private func makeConfig() -> AIAutocompleteController.Configuration {
        AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
    }

    func testInteractionDefaults() {
        let config = makeConfig()
        XCTAssertEqual(config.requestTimeout, 15)
        XCTAssertFalse(config.maskCompletedText)
        XCTAssertNil(config.additionalContext)
        XCTAssertNil(config.language)
        XCTAssertNil(config.customPlaceholder)
        XCTAssertEqual(config.dropdownTrigger, .auto)
        XCTAssertTrue(config.closeDropdownOnBlur)
        // Hidden by default — a deliberate delta from React, which shows
        // non-tappable options unless opted out.
        XCTAssertFalse(config.showNonTappableOptions)
        XCTAssertEqual(config.optionsPosition, .below)
        XCTAssertTrue(config.autoFocus)
        // Shown by default, matching React — the dropdown's pill bar ends in
        // the "skip" button unless the consumer opts out.
        XCTAssertTrue(config.showSkipButton)
        // Icons on both surfaces are opt-out, matching React's `showOptionIcons`
        // / `showChipIcons` defaults.
        XCTAssertTrue(config.showOptionIcons)
        XCTAssertTrue(config.showChipIcons)
        // Tier 1 clears the input after submit unless the consumer opts out,
        // matching the JS SDK's `resetOnSubmit` default.
        XCTAssertTrue(config.resetOnSubmit)
        // Both option extras draw by default, matching React: a server that
        // starts sending `image_url` / `item_count` shows them without the
        // consumer opting in.
        XCTAssertTrue(config.showOptionImages)
        XCTAssertTrue(config.showOptionCounts)
    }

    func testOptionRenderSwitchesAreIndependent() {
        var config = makeConfig()
        config.showOptionImages = false

        XCTAssertFalse(config.showOptionImages)
        XCTAssertTrue(config.showOptionCounts, "one switch must not drag the other with it")

        config.showOptionCounts = false
        XCTAssertFalse(config.showOptionCounts)
    }

    func testOverridesArePreserved() {
        var config = makeConfig()
        config.requestTimeout = 30
        config.maskCompletedText = true
        config.additionalContext = .object(["tier": .string("gold")])
        config.language = "es"
        config.customPlaceholder = "Ask anything…"
        config.dropdownTrigger = .manual
        config.optionsPosition = .above
        config.showNonTappableOptions = true
        config.showSkipButton = false
        config.resetOnSubmit = false

        XCTAssertFalse(config.showSkipButton)
        XCTAssertFalse(config.resetOnSubmit)
        XCTAssertEqual(config.requestTimeout, 30)
        XCTAssertTrue(config.maskCompletedText)
        XCTAssertEqual(config.additionalContext, .object(["tier": .string("gold")]))
        XCTAssertEqual(config.language, "es")
        XCTAssertEqual(config.customPlaceholder, "Ask anything…")
        XCTAssertEqual(config.dropdownTrigger, .manual)
        XCTAssertEqual(config.optionsPosition, .above)
        XCTAssertTrue(config.showNonTappableOptions)
    }

    func testDropdownTriggerCases() {
        let all: [AIAutocompleteController.DropdownTrigger] = [.auto, .manual, .hidden]
        XCTAssertEqual(Set(all).count, 3)
    }

    func testOptionsPositionCases() {
        let all: [AIAutocompleteController.OptionsPosition] = [.above, .below]
        XCTAssertEqual(Set(all).count, 2)
    }
}
