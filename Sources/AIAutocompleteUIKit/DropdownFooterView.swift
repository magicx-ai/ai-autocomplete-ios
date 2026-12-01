import AIAutocompleteCore
import UIKit

// The dropdown's brand footer: an "AI" wordmark and a capsule-bordered
// "Autocomplete" badge pinned to the card's trailing edge — the Mobile frame's
// Brand row, matching React's `DropdownFooter` in its mobile variant (which
// drops the desktop keyboard hint and divider; "tab to select" is meaningless
// on touch). The host places it at the card's far edge — away from the input —
// so it reads bottom-right when the dropdown opens below the input and
// top-right when it floats above. The brand is a tappable link to the AI Autocomplete
// site (React's `DropdownFooter <a href>`), reached by tap and VoiceOver.
//
// The row sits *over* the option grid's reserved band (React's
// `--aia-grid-scroll-bottom` / `--aia-grid-overlap-bottom`), so options scroll
// underneath it rather than being cut off above it. Three consequences, all
// mirrored from the web SDK:
//
//   - the footer paints the fade — transparent `fadeLead` outside the footer,
//     the full dropdown surface from the footer's inner edge on — so a row
//     dissolves as it passes behind and never shows through the brand row
//     (React's `[data-aia-footer]::before`, solid from the footer on);
//   - the brand cluster carries its own translucent surface fill so it stays
//     legible over whatever row is behind it (`--aia-footer-chip-bg`);
//   - everything except that cluster is transparent to touches, so the row
//     underneath still takes the tap (React's `pointer-events: none`, restored
//     to `auto` on the chip).
//
// The glass surface opts out of both the fade and the fill: there's no solid
// color to dissolve into, and an opaque patch on a frosted panel reads as a
// bug.

/// The "AI Autocomplete" brand row at the dropdown card's far edge.
final class DropdownFooterView: UIView {
    /// Brand text + badge border — the Mobile frame's `rgba(189, 189, 189, 0.51)`
    /// on light; React's dark `--aia-footer-brand-color` (neutral-500) on dark.
    private static let brandColor = UIColor.aiaDynamic(
        light: .aia(189, 189, 189, 0.51), dark: .aia(80, 80, 80))

    /// Brand text size (Mobile frame: 8px for both the wordmark and the badge).
    private static let fontSize: CGFloat = 8
    /// Badge capsule height (Mobile frame: 15pt).
    private static let badgeHeight: CGFloat = 15
    /// Badge text padding (Mobile frame: 2.5pt / 5.5pt).
    private static let badgeInsets = UIEdgeInsets(top: 2.5, left: 5.5, bottom: 2.5, right: 5.5)
    /// Badge hairline border width.
    private static let badgeBorderWidth: CGFloat = 0.5
    /// Padding between the badge and the card's outer edge (Mobile frame: 10pt
    /// card padding) — below the badge when the footer sits at the card's
    /// bottom, above it when at the top. The grid side gets `gridGap` on top of
    /// the grid's own section inset.
    private static let edgePadding: CGFloat = 10
    /// Inset from the card's trailing edge: the same as `edgePadding`, so the
    /// badge sits as far from the card's right edge as from its bottom. The web
    /// gets there by dropping the footer's right inset and letting the brand
    /// pill's padding supply it ("12px both ways"); this row has no padding box
    /// of its own, so the two insets are tied directly.
    private static let trailingInset: CGFloat = DropdownFooterView.edgePadding

    /// Horizontal padding of the brand cluster's own fill, so it doesn't hug the
    /// glyphs (React's `padding-inline: 4px`).
    private static let chipHorizontalPadding: CGFloat = 4
    /// Corner radius of that fill (React's `border-radius: 6px`).
    private static let chipCornerRadius: CGFloat = 6
    /// Opacity of the surface color the cluster is filled with — legible over a
    /// passing option row without hiding it (React's
    /// `color-mix(… surface 65%, transparent)`).
    private static let chipSurfaceAlpha: CGFloat = 0.65
    /// How far past the band's outer edge the fade starts, so a row is already
    /// dissolving by the time it reaches the brand line rather than crossing it
    /// at half strength (React's `--aia-footer-fade-lead`).
    private static let fadeLead: CGFloat = 20

    /// Extra air on the grid side, between the nearest option row and the brand
    /// line (React's `--aia-footer-gap` growing from 8px to 12px). The cluster is
    /// pinned to the outer edge, so this lands entirely on the grid side.
    private static let gridGap: CGFloat = 4

    /// The footer's fixed height — also the width of the band it overlaps on the
    /// grid (see `SuggestionGridView.reservedBandInset`).
    static let preferredHeight: CGFloat = gridGap + badgeHeight + edgePadding

    /// Base URL for the brand/attribution link (React's `DropdownFooter` href).
    private static let attributionBaseURL = "https://magicx.ai/intent-1"
    private static let attributionText = "Powered by Intent-1"

    /// Where the brand link points — the attribution base with a `utm_source`
    /// param stamped from the host app's bundle identifier (see
    /// `buildAttributionURL`).
    private static let brandURL = buildAttributionURL()

    /// Visual styling. The footer reads the dropdown surface (color and
    /// solid/glass mode) for its fade and its brand fill, so a live restyle has
    /// to reach it.
    var appearance: AIAutocompleteAppearance {
        didSet { refreshSurfaceColors() }
    }

    /// The "Autocomplete" badge, the mark the card-edge insets are measured
    /// against. Internal for tests.
    let badge = UIView()
    private let badgeLabel = UILabel()
    /// The brand cluster's own filled chip (wordmark + badge) — the footer's only
    /// interactive region and the only part that paints over a passing option
    /// row. Internal for test access.
    let brandChip = UIView()
    /// The band's gradient: clear at its inner edge, the dropdown surface at the
    /// outer one, so options dissolve as they scroll behind the footer. A bare
    /// `CALayer` never intercepts touches. Internal for test access.
    let fadeLayer = CAGradientLayer()

    /// Which card edge the footer hugs — `.below` puts it at the bottom (the band
    /// and its fade run downward), `.above` at the top (both mirrored). Fixed at
    /// construction: the controller's configuration is immutable.
    private let placement: AIAutocompleteController.OptionsPosition

    /// `placement` is the dropdown's `optionsPosition`: the footer hugs the
    /// card's far edge (away from the input), so `.below` puts the edge padding
    /// under the badge and `.above` puts it over.
    init(placement: AIAutocompleteController.OptionsPosition, appearance: AIAutocompleteAppearance = .default) {
        self.placement = placement
        self.appearance = appearance
        super.init(frame: .zero)

        badgeLabel.text = Self.attributionText
        badgeLabel.font = .systemFont(ofSize: Self.fontSize)
        badgeLabel.textColor = Self.brandColor
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        badge.layer.borderWidth = Self.badgeBorderWidth
        badge.layer.borderColor = Self.brandColor.cgColor
        badge.layer.cornerRadius = Self.badgeHeight / 2   // fixed height → a stable capsule
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(badgeLabel)

        // The fade sits below every subview but above the option rows behind the
        // footer (the host adds the footer after the grid), which is the UIKit
        // equivalent of React's `z-index: 3` footer with a `z-index: -1` fade
        // pseudo-element.
        layer.addSublayer(fadeLayer)
        fadeLayer.startPoint = CGPoint(x: 0.5, y: placement == .below ? 0 : 1)
        fadeLayer.endPoint = CGPoint(x: 0.5, y: placement == .below ? 1 : 0)

        brandChip.layer.cornerRadius = Self.chipCornerRadius
        brandChip.layer.cornerCurve = .continuous
        brandChip.translatesAutoresizingMaskIntoConstraints = false
        brandChip.addSubview(badge)
        addSubview(brandChip)

        let height = heightAnchor.constraint(equalToConstant: Self.preferredHeight)
        // Below required (like the grid/pill-bar heights): a host frame transiently
        // shorter than the chrome would hard-conflict a required height; let it yield.
        height.priority = .required - 1
        NSLayoutConstraint.activate([
            height,
            // One vertical pin: the cluster hugs the card's outer edge with the
            // 10pt card padding; the grid-side gap is implied by the row's fixed
            // height, keeping the axis exactly determined (a second pin would
            // over-constrain — consistent only while the constants agree).
            placement == .below
                ? brandChip.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.edgePadding)
                : brandChip.topAnchor.constraint(equalTo: topAnchor, constant: Self.edgePadding),
            brandChip.heightAnchor.constraint(equalToConstant: Self.badgeHeight),
            brandChip.trailingAnchor.constraint(
                equalTo: trailingAnchor,
                constant: -(Self.trailingInset - Self.chipHorizontalPadding)),
            badge.heightAnchor.constraint(equalToConstant: Self.badgeHeight),
            badge.centerYAnchor.constraint(equalTo: brandChip.centerYAnchor),
            badge.leadingAnchor.constraint(equalTo: brandChip.leadingAnchor, constant: Self.chipHorizontalPadding),
            badge.trailingAnchor.constraint(
                equalTo: brandChip.trailingAnchor,
                constant: -Self.chipHorizontalPadding),
            badgeLabel.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: Self.badgeInsets.left),
            badgeLabel.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -Self.badgeInsets.right),
            badgeLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])

        // Brand cluster is a link: tappable (hit-tested to the cluster — see
        // `point(inside:with:)`, which also lets taps on the rows behind the rest
        // of the footer through) and a `.link` element for VoiceOver (opens via
        // `accessibilityActivate`).
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBrandTap))
        addGestureRecognizer(tap)
        isAccessibilityElement = true
        accessibilityLabel = Self.attributionText
        accessibilityTraits = .link

        refreshSurfaceColors()

        // `layer.borderColor`, the fade's `colors`, and the chip's resolved fill
        // are CGColor / resolved-color snapshots — re-resolve the dynamic tokens
        // when the interface style flips (the labels' `textColor` re-resolves
        // automatically).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DropdownFooterView, _) in
            view.badge.layer.borderColor = Self.brandColor.cgColor
            view.refreshSurfaceColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("DropdownFooterView is created programmatically and does not support NSCoding")
    }

    // MARK: - Band fade and brand fill

    /// Rebuilds the surface-derived paint: the band's gradient (clear → the
    /// dropdown surface, running toward the card's outer edge) and the brand
    /// cluster's translucent fill. Both are skipped on a glass surface, which has
    /// no solid color to dissolve into.
    private func refreshSurfaceColors() {
        let isSolid = appearance.dropdownSurface == .solid
        let surface = appearance.dropdownBackgroundColor.resolvedColor(with: traitCollection)
        fadeLayer.isHidden = !isSolid
        // Fading the surface color to *its own* zero-alpha (rather than
        // `UIColor.clear`, which is zero-alpha black) keeps the band a clean tint
        // fade with no grey cast.
        fadeLayer.colors = [
            surface.withAlphaComponent(0).cgColor,
            surface.cgColor
        ]
        brandChip.backgroundColor = isSolid
            ? surface.withAlphaComponent(Self.chipSurfaceAlpha)
            : .clear
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The gradient reaches `fadeLead` past the footer's inner edge, so a row
        // starts dissolving before it meets the brand line. Actions disabled for
        // the frame write: the gradient is a standalone layer, so an unguarded
        // `frame` change implicitly animates.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let fadeHeight = bounds.height + Self.fadeLead
        fadeLayer.frame = CGRect(
            x: 0,
            y: placement == .below ? -Self.fadeLead : 0,
            width: bounds.width,
            height: fadeHeight)
        // Solid from the footer's own inner edge on (the JS SDK's
        // `var(--aia-surface) var(--aia-footer-fade-lead, 20px)` stop): only
        // the `fadeLead` run outside the footer fades, so no partly visible
        // option shows through behind the brand row. The stop is measured from
        // `startPoint`, which already flips with `placement`.
        // `fadeHeight >= fadeLead > 0`, so the stop is always within 0...1.
        fadeLayer.locations = [0, NSNumber(value: Double(Self.fadeLead / fadeHeight))]
        CATransaction.commit()
    }

    /// Narrows the VoiceOver element to the brand cluster: the rest of the row is
    /// transparent to touch and sits over the option rows, so it must not claim
    /// their accessibility frame either. Computed on demand rather than stored in
    /// `layoutSubviews`, because the dropdown is frequently *moved* without being
    /// re-laid out (the input above it grows) and a stored screen-space frame
    /// would go stale.
    override var accessibilityFrame: CGRect {
        get { UIAccessibility.convertToScreenCoordinates(brandChip.frame, in: self) }
        set { super.accessibilityFrame = newValue }
    }

    /// Only the brand cluster takes touches; everywhere else the footer is
    /// transparent so the option row scrolling behind it receives the tap
    /// (React's `pointer-events: none` on the footer, `auto` on its chips).
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        brandChip.frame.contains(point)
    }

    // MARK: - Brand link

    /// Builds the brand link URL, appending a `utm_source` query item derived
    /// from the host app's bundle identifier. This mirrors the web SDK's
    /// `buildAttributionUrl`, which stamps the embedding page's hostname so
    /// analytics can attribute the referral to the embedding host instead of
    /// surfacing the visit as `$direct` — on iOS the tapped link opens in the
    /// browser with no referrer at all, so this param is the only attribution
    /// signal. Falls back to the bare base URL when there is no bundle
    /// identifier (e.g. a command-line / test host) or the URL can't be built.
    ///
    /// - Parameters:
    ///   - base: The attribution base URL. Defaults to `attributionBaseURL`.
    ///   - host: The attribution source; defaults to the main bundle's
    ///     identifier. Injectable for testing.
    static func buildAttributionURL(
        base: String = attributionBaseURL,
        host: String? = Bundle.main.bundleIdentifier
    ) -> URL? {
        guard let host, !host.isEmpty,
              var components = URLComponents(string: base)
        else { return URL(string: base) }
        var queryItems = components.queryItems ?? []
        queryItems.append(URLQueryItem(name: "utm_source", value: host))
        components.queryItems = queryItems
        return components.url ?? URL(string: base)
    }

    @objc
    private func handleBrandTap(_ recognizer: UITapGestureRecognizer) {
        // Only the brand cluster is the link — ignore taps on the empty run-up.
        guard brandChip.frame.contains(recognizer.location(in: self)) else { return }
        openBrandURL()
    }

    @discardableResult
    private func openBrandURL() -> Bool {
        guard let url = Self.brandURL else { return false }
        // Reach `UIApplication` via the responder chain, not `UIApplication.shared`
        // (unavailable in app-extension builds). No-ops if no app is in the chain.
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(url)
                return true
            }
            responder = current.next
        }
        return false
    }

    /// VoiceOver activation opens the link.
    override func accessibilityActivate() -> Bool {
        openBrandURL()
    }
}
