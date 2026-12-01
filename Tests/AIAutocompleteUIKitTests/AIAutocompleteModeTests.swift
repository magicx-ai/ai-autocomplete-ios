import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class AIAutocompleteModeTests: XCTestCase {
    func testModeChangesStayLocalAndPreserveInput() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.overrideUserInterfaceStyle = .light
        let host = UIViewController()
        window.rootViewController = host
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(.init(apiKey: "test-key"))),
            client: ModeTestClient()
        )
        controller.updateText("Keep this query")
        let view = AIAutocompleteView(controller: controller, appearance: .init(mode: .dark))
        let sibling = UIView()
        host.view.addSubview(view)
        host.view.addSubview(sibling)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            controller.stop()
        }
        window.layoutIfNeeded()

        let textView = try XCTUnwrap(descendants(of: view).compactMap { $0 as? PillTextView }.first)
        let dropdown = try XCTUnwrap(descendants(of: view).compactMap { $0 as? AIAutocompleteDropdownView }.first)
        XCTAssertEqual(view.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(textView.traitCollection.userInterfaceStyle, .dark)
        XCTAssertEqual(dropdown.overrideUserInterfaceStyle, .dark)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(sibling.traitCollection.userInterfaceStyle, .light)

        for mode in [AIAutocompleteAppearance.Mode.light, .dark, .auto] {
            view.appearance.mode = mode
            window.layoutIfNeeded()
            await Task.yield()
            let expected: UIUserInterfaceStyle = mode == .dark ? .dark : .light
            XCTAssertEqual(view.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(textView.traitCollection.userInterfaceStyle, expected)
            XCTAssertEqual(dropdown.overrideUserInterfaceStyle, mode.userInterfaceStyle)
            XCTAssertEqual(controller.text, "Keep this query")
            let rendered = try XCTUnwrap(textView.attributedText)
            XCTAssertTrue(rendered.string.contains("Keep this query"))
            let queryRange = try XCTUnwrap(rendered.string.range(of: "Keep this query"))
            let color = try XCTUnwrap(
                rendered.attribute(.foregroundColor,
                                   at: NSRange(queryRange, in: rendered.string).location,
                                   effectiveRange: nil) as? UIColor
            )
            XCTAssertEqual(color.resolvedColor(with: textView.traitCollection),
                           view.appearance.textColor.resolvedColor(with: textView.traitCollection))
        }
        XCTAssertEqual(view.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(sibling.overrideUserInterfaceStyle, .unspecified)
    }

    func testAutoTraitFlipRefreshesSurfaceSnapshotsAndPinnedDropdownStaysDark() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        window.overrideUserInterfaceStyle = .light
        let host = UIViewController()
        window.rootViewController = host
        let color = UIColor { $0.userInterfaceStyle == .dark ? .cyan : .magenta }
        var appearance = AIAutocompleteAppearance.default
        appearance.inputBorderColor = color
        appearance.inputBorderWidth = 3
        appearance.dropdownBorderColor = color
        appearance.dropdownBorderWidth = 4
        appearance.dropdownShadow = .init(color: color, offset: .zero, radius: 3)
        let config = AIAutocompleteController.Configuration(apiConfig: .apiKey(.init(apiKey: "test-key")))
        let controller = AIAutocompleteController(configuration: config, client: ModeTestClient())
        let view = AIAutocompleteView(controller: controller, appearance: appearance)
        let pinned = AIAutocompleteDropdownView(controller: controller, appearance: .init(mode: .dark))
        host.view.addSubview(view)
        host.view.addSubview(pinned)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            controller.stop()
        }
        window.layoutIfNeeded()
        let input = try XCTUnwrap(descendants(of: view).first { $0.layer.borderWidth == 3 })
        let surface = try XCTUnwrap(descendants(of: view).first { $0.layer.borderWidth == 4 })
        let dropdown = try XCTUnwrap(descendants(of: view).compactMap { $0 as? AIAutocompleteDropdownView }.first)

        for style in [UIUserInterfaceStyle.light, .dark, .light] {
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
            await Task.yield()
            let expected = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).cgColor
            XCTAssertEqual(view.traitCollection.userInterfaceStyle, style)
            XCTAssertEqual(input.layer.borderColor, expected)
            XCTAssertEqual(surface.layer.borderColor, expected)
            XCTAssertEqual(dropdown.layer.shadowColor, expected)
            XCTAssertEqual(pinned.traitCollection.userInterfaceStyle, .dark)
        }
        pinned.appearance.mode = .auto
        window.layoutIfNeeded()
        XCTAssertEqual(pinned.overrideUserInterfaceStyle, .unspecified)
        XCTAssertEqual(pinned.traitCollection.userInterfaceStyle, .light)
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
