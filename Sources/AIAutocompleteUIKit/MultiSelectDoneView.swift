import UIKit

/// The multi_select question's Done row: one button that answers the question
/// with every pick (or skips it with none). It is as wide as the options above
/// it (``fitWidth``), at least ``Metrics/minWidth`` and at most the row.
///
/// Ported from the web SDK's `.magicx-aia-multi-done` — the time picker's
/// Done: 44pt tall, as wide as the options, 12pt corners, 15pt semibold text,
/// a `doneBackgroundColor` fill with `doneTextColor` text. The grid
/// reserves its height (see `AIAutocompleteDropdownView`).
@MainActor
final class MultiSelectDoneView: UIView {

    enum Metrics {
        static let buttonHeight: CGFloat = 44
        static let horizontalPadding: CGFloat = 12
        static let cornerRadius: CGFloat = 12
        static let fontSize: CGFloat = 15
        static let insets = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        /// The narrowest Done, so a list of short options still gets a
        /// comfortable target (web `--aia-multi-done-min-width`).
        static let minWidth: CGFloat = 120
        /// The row's full height: the button and its insets.
        static var rowHeight: CGFloat { buttonHeight + insets.top + insets.bottom }
    }

    var appearance: AIAutocompleteAppearance {
        didSet { button.setNeedsUpdateConfiguration() }
    }

    /// `controller.language`: Done's title follows it (English when `nil`).
    var language: String? {
        didSet {
            guard language != oldValue else { return }
            configureButton()
        }
    }

    /// Done was tapped.
    var onDone: (@MainActor () -> Void)?

    /// Whether Done takes a tap. Off while a selection is animating, the
    /// window in which the controller refuses an answer anyway.
    var isEnabled: Bool {
        get { button.isEnabled }
        set { button.isEnabled = newValue }
    }

    /// How wide the button is, measured from the row's leading edge to the
    /// end of the widest option (see `SuggestionGridView.widestOptionExtent`).
    /// Raised to ``Metrics/minWidth`` and capped at the row. `nil` fills the row.
    var fitWidth: CGFloat? {
        didSet {
            guard fitWidth != oldValue else { return }
            applyFitWidth()
        }
    }

    let button = UIButton(type: .system)
    private var fillTrailing: NSLayoutConstraint!
    private var capTrailing: NSLayoutConstraint!
    private var widthConstraint: NSLayoutConstraint!

    init(appearance: AIAutocompleteAppearance) {
        self.appearance = appearance
        super.init(frame: .zero)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        addSubview(button)
        fillTrailing = button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Metrics.insets.right)
        capTrailing = button.trailingAnchor.constraint(
            lessThanOrEqualTo: trailingAnchor, constant: -Metrics.insets.right)
        widthConstraint = button.widthAnchor.constraint(equalToConstant: Metrics.minWidth)
        // Below the cap, so a row narrower than the fit still holds the button.
        widthConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            fillTrailing,
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Metrics.insets.left),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.heightAnchor.constraint(equalToConstant: Metrics.buttonHeight),
            heightAnchor.constraint(equalToConstant: Metrics.rowHeight)
        ])
        configureButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func applyFitWidth() {
        if let fitWidth {
            fillTrailing.isActive = false
            widthConstraint.constant = max(Metrics.minWidth, ceil(fitWidth))
            capTrailing.isActive = true
            widthConstraint.isActive = true
        } else {
            widthConstraint.isActive = false
            capTrailing.isActive = false
            fillTrailing.isActive = true
        }
        setNeedsLayout()
    }

    @objc
    private func doneTapped() {
        onDone?()
    }

    private func configureButton() {
        var config = UIButton.Configuration.plain()
        config.title = UIStrings.done(language: language)
        config.background.cornerRadius = Metrics.cornerRadius
        config.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: Metrics.horizontalPadding, bottom: 0, trailing: Metrics.horizontalPadding)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: Metrics.fontSize, weight: .semibold)
            return outgoing
        }
        button.configuration = config
        // The web's hover is a pressed state on touch: a slightly different fill.
        button.configurationUpdateHandler = { [weak self] button in
            guard let self, var updated = button.configuration else { return }
            let fill = button.isHighlighted
                ? self.appearance.donePressedBackgroundColor
                : self.appearance.doneBackgroundColor
            let text = self.appearance.doneTextColor
            // Dimmed while a selection is animating and Done takes no tap.
            updated.baseForegroundColor = button.isEnabled ? text : text.withAlphaComponent(0.5)
            updated.background.backgroundColor = button.isEnabled ? fill : fill.withAlphaComponent(0.5)
            button.configuration = updated
        }
    }
}
