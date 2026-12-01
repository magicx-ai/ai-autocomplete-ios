import SwiftUI
import UIKit
import XCTest
@testable import AIAutocompleteCore
import AIAutocompleteUIKit
import AIAutocompleteSwiftUI

@MainActor
final class AIAutocompleteModeTests: XCTestCase {
    func testAppearanceModifierUpdatesBothWrappersWithoutPinningTheHost() async throws {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key"))),
            client: ModeTestClient()
        )
        let host = UIHostingController(rootView: content(controller, mode: .dark))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            controller.stop()
        }
        try await waitForMode(.dark, in: host.view)
        let originalInput = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? AIAutocompleteView }.first)
        let originalDropdown = try XCTUnwrap(
            descendants(of: host.view).compactMap { $0 as? AIAutocompleteDropdownView }.first
        )
        XCTAssertEqual(host.view.traitCollection.userInterfaceStyle, .light)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .light)

        for mode in [AIAutocompleteAppearance.Mode.light, .auto, .dark] {
            host.rootView = content(controller, mode: mode)
            let expected: UIUserInterfaceStyle
            switch mode {
            case .auto: expected = .unspecified
            case .light: expected = .light
            case .dark: expected = .dark
            }
            try await waitForMode(expected, in: host.view)
            let input = try XCTUnwrap(descendants(of: host.view).compactMap { $0 as? AIAutocompleteView }.first)
            let dropdown = try XCTUnwrap(
                descendants(of: host.view).compactMap { $0 as? AIAutocompleteDropdownView }.first
            )
            XCTAssertTrue(input === originalInput)
            XCTAssertTrue(dropdown === originalDropdown)
            XCTAssertEqual(host.view.traitCollection.userInterfaceStyle, .light)
            XCTAssertEqual(input.traitCollection.userInterfaceStyle, mode == .dark ? .dark : .light)
        }
    }

    private func content(
        _ controller: AIAutocompleteController,
        mode: AIAutocompleteAppearance.Mode
    ) -> some View {
        VStack {
            AIAutocomplete(controller: controller, appearance: .init(mode: .light))
                .dropdownHidden()
            AIAutocompleteDropdown(controller: controller, appearance: .init(mode: .light))
        }
        .aiAutocompleteAppearance(.init(mode: mode))
    }

    private func waitForMode(_ style: UIUserInterfaceStyle, in view: UIView) async throws {
        for _ in 0..<80 {
            view.layoutIfNeeded()
            let input = descendants(of: view).compactMap { $0 as? AIAutocompleteView }.first
            let dropdown = descendants(of: view).compactMap { $0 as? AIAutocompleteDropdownView }.first
            if input?.overrideUserInterfaceStyle == style && dropdown?.overrideUserInterfaceStyle == style {
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("The mounted UIKit wrappers did not receive the appearance mode")
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }
}

private actor ModeTestClient: AutocompleteClient {
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(rawQuery: request.data.rawQuery, input: [], suggestions: [], isReady: true),
            meta: AutocompleteResponse.Meta(requestId: "mode-test", requestAt: "2026-11-05T00:00:00Z")
        )
    }

    func sendTelemetry(_ event: TelemetryEvent) async {}
}
