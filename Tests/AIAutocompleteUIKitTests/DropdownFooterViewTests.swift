import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class DropdownFooterViewTests: XCTestCase {
    private func makeFooter(
        _ placement: AIAutocompleteController.OptionsPosition,
        appearance: AIAutocompleteAppearance = .default
    ) -> DropdownFooterView {
        let footer = DropdownFooterView(placement: placement, appearance: appearance)
        footer.frame = CGRect(x: 0, y: 0, width: 320, height: DropdownFooterView.preferredHeight)
        footer.layoutIfNeeded()
        return footer
    }

    func testBadgeSitsAsFarFromTheTrailingEdgeAsFromTheCardEdge() {
        // Web parity: 12px from the right edge and from the bottom, both ways.
        let below = makeFooter(.below)
        let belowBadge = below.convert(below.badge.bounds, from: below.badge)
        XCTAssertEqual(below.bounds.maxX - belowBadge.maxX, below.bounds.maxY - belowBadge.maxY, accuracy: 0.01)

        // `.above` puts the card edge on top; the trailing inset is unchanged.
        let above = makeFooter(.above)
        let aboveBadge = above.convert(above.badge.bounds, from: above.badge)
        XCTAssertEqual(above.bounds.maxX - aboveBadge.maxX, aboveBadge.minY, accuracy: 0.01)
    }

    func testEdgePaddingFollowsPlacement() {
        // `.below`: footer at the card's bottom — the 10pt card padding sits
        // under the brand cluster, and the 4pt grid gap keeps the cluster off
        // the last row (React's 12px `--aia-footer-gap`).
        XCTAssertEqual(makeFooter(.below).brandChip.frame.minY, 4)

        // `.above`: footer at the card's top — the padding flips above the
        // cluster and the grid gap below it, mirroring the bottom-edge layout.
        XCTAssertEqual(
            makeFooter(.above).brandChip.frame.minY,
            DropdownFooterView.preferredHeight - 15 - 4)
    }

    func testBandFadeRunsPastTheGridEdgeAndMirrorsForAbovePlacement() {
        // The fade is the footer's own background band: it reaches above the
        // footer when the card opens below the input (so a row is already
        // dissolving before it meets the brand line) and below it when the card
        // floats above — React's `--aia-footer-fade-lead` / mirrored
        // `--aia-footer-fade-inset`.
        let below = makeFooter(.below)
        XCTAssertEqual(below.fadeLayer.frame.minY, -20)
        XCTAssertEqual(below.fadeLayer.frame.maxY, DropdownFooterView.preferredHeight)
        XCTAssertEqual(below.fadeLayer.startPoint.y, 0, "clear at the top, surface at the bottom")

        let above = makeFooter(.above)
        XCTAssertEqual(above.fadeLayer.frame.minY, 0)
        XCTAssertEqual(above.fadeLayer.frame.maxY, DropdownFooterView.preferredHeight + 20)
        XCTAssertEqual(above.fadeLayer.startPoint.y, 1, "clear at the bottom, surface at the top")
    }

    func testBrandClusterCarriesATranslucentSurfaceFillAndGlassOptsOut() {
        // The cluster sits on 65% of the dropdown surface so it stays legible over
        // a row passing behind it; the glass surface has no solid color to fill
        // with (an opaque patch on a frosted panel reads as a bug) and drops both
        // the fill and the fade.
        var solid = AIAutocompleteAppearance.default
        solid.dropdownSurface = .solid
        solid.dropdownBackgroundColor = .white
        let solidFooter = makeFooter(.below, appearance: solid)
        XCTAssertEqual(solidFooter.brandChip.backgroundColor?.cgColor.alpha ?? 0, 0.65, accuracy: 0.01)
        XCTAssertFalse(solidFooter.fadeLayer.isHidden)
        XCTAssertEqual(solidFooter.fadeLayer.colors?.count, 2)

        var glass = AIAutocompleteAppearance.default
        glass.dropdownSurface = .glass
        let glassFooter = makeFooter(.below, appearance: glass)
        XCTAssertEqual(glassFooter.brandChip.backgroundColor, .clear)
        XCTAssertTrue(glassFooter.fadeLayer.isHidden)
    }

    func testTouchesOutsideTheBrandClusterFallThroughToTheOptionsBehind() {
        // The footer overlays the option list, so everything except the brand
        // cluster must be transparent to touch (React's `pointer-events: none`,
        // restored to `auto` on the chip) — otherwise it would swallow taps on the
        // rows scrolling under it.
        let footer = makeFooter(.below)
        let chip = footer.brandChip.frame
        XCTAssertTrue(footer.point(inside: CGPoint(x: chip.midX, y: chip.midY), with: nil))
        XCTAssertFalse(footer.point(inside: CGPoint(x: 12, y: chip.midY), with: nil))
    }

    func testFooterIsBrandLinkAndFixedHeight() {
        // The brand cluster is a tappable link (React's `DropdownFooter <a
        // href>`), exposed to VoiceOver as a single `.link` element — it is not
        // decorative chrome.
        let footer = makeFooter(.below)
        let labels = (footer.brandChip.subviews + footer.badge.subviews).compactMap { $0 as? UILabel }
        XCTAssertEqual(labels.compactMap(\.text), ["Powered by Intent-1"])
        XCTAssertEqual(labels.first?.numberOfLines, 1)
        XCTAssertTrue(footer.isAccessibilityElement)
        XCTAssertTrue(footer.accessibilityTraits.contains(.link))
        XCTAssertEqual(footer.accessibilityLabel, "Powered by Intent-1")
        XCTAssertEqual(
            footer.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height,
            DropdownFooterView.preferredHeight)
    }

    func testAttributionURLStampsHostAsUTMSource() {
        // The brand link carries a `utm_source` derived from the host app's
        // identity so the referral is attributed to the embedding app, mirroring
        // the web SDK's hostname-derived `buildAttributionUrl`.
        let url = DropdownFooterView.buildAttributionURL(host: "com.example.HostApp")
        let components = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let source = components?.queryItems?.first { $0.name == "utm_source" }?.value
        XCTAssertEqual(source, "com.example.HostApp")
        XCTAssertEqual(components?.scheme, "https")
        XCTAssertEqual(components?.host, "magicx.ai")
        XCTAssertEqual(components?.path, "/intent-1")
    }

    func testAttributionURLFallsBackToBareBaseWithoutHost() {
        // No bundle identifier (e.g. a command-line / test host) → the bare base
        // URL, with no dangling `utm_source`.
        let nilHost = DropdownFooterView.buildAttributionURL(host: nil)
        XCTAssertEqual(nilHost?.absoluteString, "https://magicx.ai/intent-1")

        let emptyHost = DropdownFooterView.buildAttributionURL(host: "")
        XCTAssertEqual(emptyHost?.absoluteString, "https://magicx.ai/intent-1")
    }

    func testRestylingRepaintsTheBandFromTheNewSurface() {
        // The fade and the brand fill are surface-derived, so a live appearance
        // edit has to reach them (the dropdown view forwards its `appearance`).
        let footer = makeFooter(.below)
        var retinted = AIAutocompleteAppearance.default
        retinted.dropdownBackgroundColor = .systemRed
        footer.appearance = retinted
        XCTAssertEqual(
            footer.brandChip.backgroundColor,
            UIColor.systemRed.resolvedColor(with: footer.traitCollection).withAlphaComponent(0.65))
    }
}
