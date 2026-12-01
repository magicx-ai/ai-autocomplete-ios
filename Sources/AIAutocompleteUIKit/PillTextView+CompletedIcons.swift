import AIAutocompleteCore
import UIKit

// The icon of the option that answered a completed param, drawn inside that
// param's chip capsule (as in the React SDK: `.magicx-aia-segment-icon` inside the
// completed `<strong>`).
//
// The web puts the glyph in the chip's markup and opts it out of
// `contentEditable` so it contributes zero characters to the caret. The native
// equivalent has to be zero characters too — `PillTextView`'s whole offset model
// rests on "text-view offset == `controller.text` offset" (see
// `caretOffsetInText`), which an inline image attachment would break, since a
// `U+FFFC` in the middle of the text shifts every offset after it. So the icon
// is never text: `makeAttributedText` reserves room for it as `.kern`
// whitespace ahead of the param's glyphs (exactly how the chip's own capsule
// padding is already reserved), and `updateCompletedPills` draws the glyph into
// that reserved gap as a layer in the fill host behind the text. Kern moves
// glyphs, not character counts, so the caret, re-edit ranges and
// `extractPlainText` are all untouched.

extension PillTextView {

    /// Gap between a chip icon and the param's first glyph — React's 4px
    /// `margin-right` on the segment icon.
    static let completedIconSpacing: CGFloat = 4

    /// Name stamped on the icon layers so a render pass can clear the previous
    /// pass's glyphs out of the shared fill host without touching the two
    /// capsule shape layers that live there.
    static let completedIconLayerName = "aia-completed-param-icon"

    /// The chip icon each completed param draws this pass, keyed by param id.
    ///
    /// One source for both halves of the feature — the room `makeAttributedText`
    /// reserves and the glyph `updateCompletedPills` draws — so the two can
    /// never disagree about whether an icon exists or how wide it is.
    ///
    /// Three params are skipped:
    /// - one whose ``CompletedParamState/icon`` doesn't resolve to an SF Symbol
    ///   (the server's icon names come from its own set — an unknown name draws
    ///   nothing rather than a placeholder box, matching the web, where markup
    ///   that fails the sanitizer renders no icon);
    /// - every param when the appearance's completed-param emphasis has no
    ///   `.highlight` — without the capsule there is no chip to sit inside, and
    ///   the reservation that makes room for it isn't applied either;
    /// - a param that opens the text, which has no preceding character to hang
    ///   the reservation kern on. Nothing could hold the glyph clear of the
    ///   text, so it is dropped rather than drawn over the first word.
    ///
    /// Identified params never carry one: they are spans the server found in the
    /// user's own words, not an answered option.
    static func completedIcons(
        in segments: [Segment],
        appearance: AIAutocompleteAppearance,
        enabled: Bool
    ) -> [UUID: UIImage] {
        guard enabled, appearance.completedParamEmphasis.contains(.highlight) else { return [:] }
        var icons: [UUID: UIImage] = [:]
        for (index, segment) in segments.enumerated() {
            guard index > 0, case .completed(_, let param) = segment else { continue }
            guard let name = param.icon, !name.isEmpty else { continue }
            let configuration = UIImage.SymbolConfiguration(font: appearance.font)
            guard let image = UIImage(systemName: name, withConfiguration: configuration) else { continue }
            icons[param.id] = image
        }
        return icons
    }

    /// Horizontal room `image` needs ahead of the param's glyphs: the glyph box
    /// plus the gap that separates it from the text.
    static func completedIconLead(for image: UIImage) -> CGFloat {
        ceil(image.size.width) + completedIconSpacing
    }

    /// The lead the chip opening `segment` needs, or `0` when it isn't a
    /// completed param or draws no icon. Called while building the reservation
    /// kern that precedes a chip.
    static func completedIconLead(before segment: Segment?, icons: [UUID: UIImage]) -> CGFloat {
        guard case .completed(_, let param) = segment, let image = icons[param.id] else { return 0 }
        return completedIconLead(for: image)
    }

    /// Where the glyph sits inside its capsule: in the leading pad, just past
    /// the capsule's own `pad`, vertically centred on the chip.
    ///
    /// `capsule` is the rect `completedChipEntries` already grew leading-ward by
    /// ``completedIconLead(for:)``, so the glyph lands exactly in the gap the
    /// reservation kern opened — `completedIconSpacing` of clear space is left
    /// between it and the param's first character.
    static func completedIconRect(for image: UIImage, in capsule: CGRect, pad: CGFloat) -> CGRect {
        let size = CGSize(width: ceil(image.size.width), height: ceil(image.size.height))
        return CGRect(
            x: capsule.minX + pad,
            y: capsule.midY - size.height / 2,
            width: size.width,
            height: size.height)
    }

    /// Draws this pass's chip icons into the fill host, one layer per icon,
    /// positioned in the capsule's leading pad.
    ///
    /// `boxes` are the capsule rects **after** collision trimming, in the host's
    /// own coordinate space, so a capsule pulled back by a tight layout carries
    /// its glyph with it. The image is re-rendered in the param text's
    /// trait-resolved color (the web draws the icon in `currentColor`) — a
    /// layer's `contents` is a snapshot that wouldn't follow a light/dark flip
    /// on its own.
    func drawCompletedIcons(
        _ boxes: [(image: UIImage, rect: CGRect)], in host: CALayer, removing entries: [ChipEntry] = []
    ) {
        layoutChipRemoveButtons(for: entries)
        host.sublayers?
            .filter { $0.name == Self.completedIconLayerName }
            .forEach { $0.removeFromSuperlayer() }
        guard !boxes.isEmpty else { return }
        let tint = appearance.resolvedCompletedParamTextColor.resolvedColor(with: traitCollection)
        for box in boxes {
            guard box.rect.width > 0, box.rect.height > 0 else { continue }
            let renderer = UIGraphicsImageRenderer(size: box.rect.size)
            let tinted = renderer.image { _ in
                box.image
                    .withTintColor(tint, renderingMode: .alwaysOriginal)
                    .draw(in: CGRect(origin: .zero, size: box.rect.size))
            }
            guard let contents = tinted.cgImage else { continue }
            let layer = CALayer()
            layer.name = Self.completedIconLayerName
            layer.contents = contents
            layer.contentsGravity = .resizeAspect
            layer.contentsScale = tinted.scale
            layer.frame = box.rect
            host.addSublayer(layer)
        }
    }
}
