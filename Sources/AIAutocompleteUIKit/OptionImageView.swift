import CoreImage
import UIKit

// The square thumbnail a dropdown option draws for its `image_url` — the
// picture of the best-matching catalog item offering that option. The tile is
// a solid placeholder square until its picture loads; then the fill steps
// aside, so a picture that does not fill the tile sits on the dropdown's own
// background rather than on a grey box. A tall picture is fitted to the tile's
// height, centred, and rounded on its own corners. A picture that fails to
// load (or that arrives after the cell was recycled onto another option) is
// dropped and the fill stays. A Shopify thumbnail that fails to load is
// retried once as the original upload before the picture is given up on. A broken URL therefore
// leaves a neutral square rather than a gap, and the rows stay aligned.

/// Fixed-size rounded tile that loads and draws an option's picture.
@MainActor
final class OptionImageView: UIView {
    /// Decoded thumbnails, keyed by URL. Thumbnails are small, repeat across
    /// re-renders of the same option set, and are re-requested every time a
    /// cell is recycled onto the same option — without this, scrolling the
    /// dropdown would re-fetch on every pass. `NSCache` evicts under memory
    /// pressure on its own, so nothing has to manage its lifetime.
    ///
    /// `nonisolated` because `load` — which fills it — runs off the main actor.
    /// `NSCache` is documented as thread-safe, so the `unsafe` here is only the
    /// compiler's inability to see that, not a real race.
    private nonisolated(unsafe) static let cache = NSCache<NSURL, UIImage>()

    private let pictureView = UIImageView()
    /// The URLs currently being drawn / loaded, in the order they are tried.
    /// Compared again after the load suspends: a cell recycled mid-flight has
    /// already moved on, and the arriving picture belongs to an option that
    /// is no longer in this row.
    private var currentSources: [URL] = []
    /// The in-flight load. Superseded on every `configure` and cleared by
    /// `prepareForReuse`, which is the cell's own reuse path — a cell is
    /// recycled, not deallocated, so those two are the cancellation points
    /// that matter.
    private var loadTask: Task<Void, Never>?
    private var sizeConstraints: [NSLayoutConstraint] = []
    /// The picture's width as a fraction of the tile's side: its aspect ratio,
    /// capped at 1. A tall picture's box is therefore the picture itself, so
    /// its own corner radius rounds it; a wide one fills the tile's width and
    /// is fitted inside it; a square one fills the tile. For a wide picture
    /// the radius rounds the full-width box, not the letterboxed image, so the
    /// image's visible corners stay square — deliberately, as in JS, where
    /// `border-radius` on an `object-fit: contain` image clips its box too.
    private var pictureWidthConstraint: NSLayoutConstraint?
    /// The placeholder fill, kept so a reset can put it back.
    private var placeholderColor: UIColor?

    /// Called with `true` when a picture is drawn and `false` when it is
    /// cleared, so a host can swap its own "no picture" affordance (the
    /// product card's placeholder glyph) for it.
    var onPictureChange: (@MainActor (Bool) -> Void)?

    /// Called when there is no picture to draw: no sources at all, or every
    /// source failed to load. Not called for a load that was cancelled. A
    /// product card shows its title's initial on it under
    /// `productImageFallback: .initial`.
    var onPictureMissing: (@MainActor () -> Void)?

    /// How much color the drawn picture keeps: `1` (the default) draws it as
    /// loaded, lower values wash it toward grey — a sold-out product card draws
    /// at `0.45`, the web's `filter: grayscale(0.55)`.
    var saturation: CGFloat = 1 {
        didSet {
            guard saturation != oldValue, let source = loadedImage else { return }
            pictureView.image = Self.adjusted(source, saturation: saturation)
        }
    }

    /// The picture as loaded, before ``saturation`` is applied.
    private var loadedImage: UIImage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        layer.masksToBounds = true
        isUserInteractionEnabled = false
        // Decorative: the option's text is the row's accessible name, and the
        // picture adds nothing a screen reader can use (React marks the tile
        // `aria-hidden`).
        isAccessibilityElement = false

        pictureView.translatesAutoresizingMaskIntoConstraints = false
        // Fit, not fill: option pictures come in any aspect ratio, and a square
        // crop cuts the top and bottom off a tall one (a pint bottle). The
        // picture fills the tile's height and takes only the width its ratio
        // needs (JS `object-fit: contain` on a `width: auto` image).
        pictureView.contentMode = .scaleAspectFit
        pictureView.clipsToBounds = true
        pictureView.isHidden = true
        addSubview(pictureView)

        let pictureWidth = pictureView.widthAnchor.constraint(equalTo: widthAnchor)
        pictureWidthConstraint = pictureWidth
        NSLayoutConstraint.activate([
            pictureView.centerXAnchor.constraint(equalTo: centerXAnchor),
            pictureWidth,
            pictureView.topAnchor.constraint(equalTo: topAnchor),
            pictureView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("OptionImageView is created programmatically and does not support NSCoding")
    }

    /// Sizes and styles the tile from `appearance` and starts loading
    /// `sources` — the first URL that loads is drawn (a Shopify thumbnail,
    /// then the original; see `SuggestionOption.imageSources`). Re-entrant: a
    /// second call supersedes any load still in flight.
    func configure(sources: [URL], appearance: AIAutocompleteAppearance) {
        configure(
            sources: sources,
            side: appearance.optionImageSize,
            cornerRadius: appearance.optionImageCornerRadius,
            pictureCornerRadius: appearance.optionPictureCornerRadius,
            placeholderColor: appearance.resolvedOptionImagePlaceholderColor
        )
    }

    /// ``configure(sources:appearance:)`` with the tile's geometry and fill
    /// given directly, for a tile that is not an option's — a product card's.
    /// `side` `nil` leaves the size to the host's constraints.
    func configure(
        sources: [URL],
        side: CGFloat?,
        cornerRadius: CGFloat,
        pictureCornerRadius: CGFloat,
        placeholderColor: UIColor
    ) {
        if let side { applySize(side) }
        layer.cornerRadius = cornerRadius
        pictureView.layer.cornerRadius = max(0, pictureCornerRadius)
        self.placeholderColor = placeholderColor
        // A tile already showing its picture stays transparent across an
        // appearance reconfigure; only an empty tile wears the fill.
        backgroundColor = pictureView.image == nil ? placeholderColor : .clear

        // Nothing to do when this tile is already showing — or already
        // fetching — this exact URL. The in-flight half matters: the grid
        // reconfigures every visible cell on each Dynamic Type or appearance
        // change, and without it a slider drag would cancel and restart the
        // same load on every callback, so a picture on a slow connection could
        // be restarted forever and never arrive.
        guard sources != currentSources || (pictureView.image == nil && loadTask == nil) else { return }
        loadTask?.cancel()
        loadTask = nil
        currentSources = sources
        clearPicture()
        guard !sources.isEmpty else {
            onPictureMissing?()
            return
        }

        if let cached = sources.lazy.compactMap({ Self.cache.object(forKey: $0 as NSURL) }).first {
            show(cached, for: sources)
            return
        }
        loadTask = Task { [weak self] in
            let image = await Self.loadFirst(of: sources)
            guard let self, !Task.isCancelled else { return }
            // Finished, so this tile is no longer loading. A superseded task
            // is cancelled and returns above, leaving its replacement's handle
            // in place. A load that came back empty clears the handle too, so
            // a later reconfigure is free to try the same URL again.
            self.loadTask = nil
            guard let image else {
                if sources == self.currentSources { self.onPictureMissing?() }
                return
            }
            self.show(image, for: sources)
        }
    }

    /// Cancels any in-flight load and clears the picture, leaving the tile's
    /// placeholder fill. Called from the cell's `prepareForReuse`.
    func prepareForReuse() {
        loadTask?.cancel()
        loadTask = nil
        currentSources = []
        clearPicture()
    }

    /// Drops the drawn picture and puts the placeholder fill back.
    private func clearPicture() {
        let hadPicture = loadedImage != nil
        loadedImage = nil
        pictureView.image = nil
        pictureView.isHidden = true
        backgroundColor = placeholderColor
        if hadPicture { onPictureChange?(false) }
    }

    private func show(_ image: UIImage, for sources: [URL]) {
        // A cell recycled while the load was in flight has already moved on.
        guard sources == currentSources else { return }
        loadedImage = image
        pictureView.image = saturation < 1 ? Self.adjusted(image, saturation: saturation) : image
        pictureView.isHidden = false
        setPictureAspect(of: image)
        // Loaded: the placeholder steps aside (JS `data-aia-image-loaded`).
        backgroundColor = .clear
        onPictureChange?(true)
    }

    /// `image` with its color saturation scaled to `saturation`, or `image`
    /// itself at full saturation or if Core Image cannot render it.
    /// A picture with no `cgImage` (one backed by a `CIImage`) is returned
    /// unfiltered; `UIImage(data:)`, the only source here, always has one.
    /// Internal for tests.
    static func adjusted(_ image: UIImage, saturation: CGFloat) -> UIImage {
        // From the raw pixels, never `CIImage(image:)`: whether that bakes in the
        // UIImage's orientation is not something to rely on, and the result is
        // re-wrapped with the orientation below, so an EXIF-rotated original
        // would turn twice if it did.
        guard saturation < 1, let pixels = image.cgImage,
              let filter = CIFilter(name: "CIColorControls") else { return image }
        let input = CIImage(cgImage: pixels)
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(saturation, forKey: kCIInputSaturationKey)
        guard let output = filter.outputImage,
              let rendered = ciContext.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
    }

    private static let ciContext = CIContext()

    /// Narrows the picture's box to a tall picture's own width. An image with
    /// no measurable size keeps the full tile and stays fitted inside it.
    private func setPictureAspect(of image: UIImage) {
        let ratio = Self.pictureWidthRatio(for: image.size)
        guard pictureWidthConstraint?.multiplier != ratio else { return }
        pictureWidthConstraint?.isActive = false
        let pictureWidth = pictureView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: ratio)
        pictureWidth.isActive = true
        pictureWidthConstraint = pictureWidth
    }

    /// The picture box's width as a fraction of the tile's side: a picture's
    /// aspect ratio capped at 1, so a tall picture's box narrows to the picture
    /// itself while a wide or square one spans the tile. An image with no
    /// measurable size gets the full tile.
    nonisolated static func pictureWidthRatio(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(1, size.width / size.height)
    }

    /// Tries `sources` in order and returns the first picture that loads, or
    /// `nil` when none does. Stops early once the load is cancelled.
    private nonisolated static func loadFirst(of sources: [URL]) async -> UIImage? {
        for url in sources {
            if Task.isCancelled { return nil }
            if let image = await load(url) { return image }
        }
        return nil
    }

    /// Fetches and decodes `url`, caching the result. `nil` for any failure —
    /// a picture that does not load is simply not drawn.
    ///
    /// `nonisolated` so the fetch *and* the bitmap decode run off the main
    /// actor: a global-actor attribute on the type covers its `static` members
    /// too, and decoding compressed bytes on the main actor is exactly the
    /// hitch an async image loader exists to avoid. Matches how
    /// `DefaultAutocompleteClient.suggest` stays off-main (CLAUDE.md,
    /// "Concurrency model"); only `show(_:for:)`, which touches the view,
    /// stays actor-isolated.
    private nonisolated static func load(_ url: URL) async -> UIImage? {
        guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
        guard let image = UIImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }

    private func applySize(_ side: CGFloat) {
        let side = max(0, side)
        if let existing = sizeConstraints.first, existing.constant == side { return }
        NSLayoutConstraint.deactivate(sizeConstraints)
        sizeConstraints = [
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side)
        ]
        NSLayoutConstraint.activate(sizeConstraints)
    }
}
