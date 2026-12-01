import AIAutocompleteCore
import UIKit

/// The dropdown's time body: a system `UIDatePicker` in its wheels style, and
/// a Done button.
///
/// Rendered *instead of* ``SuggestionGridView`` when the active pill answers
/// with a time (``AIAutocompleteController/timeView`` is non-nil).
///
/// ## Why the system wheel
///
/// The JS SDK draws three scroll-snapped columns (hour, minutes in fives,
/// AM/PM) because the web has no wheel control. iOS does, and it is the one
/// users already know: the same three wheels, with the platform's own
/// momentum, haptic detents, VoiceOver adjustable actions and Dynamic Type.
/// Same trade as ``DatePickerView``: the wheel takes no fonts or colours, so it
/// does not match the web's top-row layout, the faded rows below it or the
/// soft band. The system wheel centres its selection and draws its own band.
///
/// The core owns the time: the wheel only reports turns
/// (``AIAutocompleteController/setTime(minutes:)``) and Done commits
/// (``AIAutocompleteController/commitTime()``), so a hardware keyboard routed
/// through the dropdown moves the same value.
final class TimeWheelView: UIView {

    private enum Metrics {
        /// JS `.magicx-aia-time-wheel`: `padding: 6px 6px 0`; the web footer adds its
        /// own stack gap below, which this card has not got, so 4pt stays here.
        static let contentInsets = UIEdgeInsets(top: 6, left: 6, bottom: 4, right: 6)
        /// JS: `gap: 8px` between the wheels and Done.
        static let spacing: CGFloat = 8
        /// JS `.magicx-aia-time-wheel-done`: 44px high, 12px radius, 15px/600.
        static let doneHeight: CGFloat = 44
        static let doneCornerRadius: CGFloat = 12
        static let doneFontSize: CGFloat = 15
    }

    // MARK: - Configuration

    var appearance: AIAutocompleteAppearance {
        didSet { applyAppearance() }
    }

    /// `controller.language`: Done's title and the wheel's VoiceOver label
    /// follow it (English when `nil`).
    var language: String? {
        didSet {
            guard language != oldValue else { return }
            picker.accessibilityLabel = UIStrings.timeLabel(language: language)
            configureDoneButton()
        }
    }

    /// Where the dropdown sits relative to the input. Only affects which edge
    /// the reserved footer band is applied to.
    var placement: AIAutocompleteController.OptionsPosition = .below {
        didSet {
            guard placement != oldValue else { return }
            applyContentInsets()
            reportHeightIfChanged()
        }
    }

    /// Band reserved at the card's far edge for the brand footer, which floats
    /// over the body. The wheel does not scroll as a whole, so — like the
    /// calendar — it reserves the band as padding.
    var reservedBandInset: CGFloat = 0 {
        didSet {
            guard reservedBandInset != oldValue else { return }
            applyContentInsets()
            reportHeightIfChanged()
        }
    }

    // MARK: - Callbacks

    /// The wheel was turned to `minutes` past midnight. Commits nothing.
    var onTurn: (@MainActor (Int) -> Void)?

    /// Done was tapped.
    var onDone: (@MainActor () -> Void)?

    /// ``preferredHeight`` moved — the band inset or placement changed, or a
    /// trait change resized the wheel. The dropdown re-measures, like the
    /// calendar's callback of the same name.
    var onPreferredHeightChange: (@MainActor () -> Void)?
    private var lastReportedHeight: CGFloat = 0

    // MARK: - Subviews

    let picker: UIDatePicker = {
        let picker = UIDatePicker()
        picker.datePickerMode = .time
        picker.preferredDatePickerStyle = .wheels
        picker.minuteInterval = TimeOfDay.stepMinutes
        // Hour / minute / AM-PM wheels everywhere, as in the web SDK, whose
        // wheel and committed answer ("7:30 PM") are always 12-hour English.
        picker.locale = Locale(identifier: "en_US")
        // A fixed zone makes the picker's `Date` a plain clock reading: the
        // minutes past midnight map onto the epoch day with no DST to skip.
        picker.timeZone = .gmt
        picker.translatesAutoresizingMaskIntoConstraints = false
        return picker
    }()

    let doneButton = UIButton(type: .system)
    private let contentStack = UIStackView()
    private var contentConstraints: [NSLayoutConstraint] = []

    // MARK: - Init

    init(appearance: AIAutocompleteAppearance) {
        self.appearance = appearance
        super.init(frame: .zero)
        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = Metrics.spacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(picker)
        contentStack.addArrangedSubview(doneButton)
        let doneHeight = doneButton.heightAnchor.constraint(equalToConstant: Metrics.doneHeight)
        doneHeight.priority = .defaultHigh
        doneHeight.isActive = true
        addSubview(contentStack)

        picker.accessibilityLabel = UIStrings.timeLabel(language: language)
        picker.addTarget(self, action: #selector(timeChanged), for: .valueChanged)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        configureDoneButton()
        applyContentInsets()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Sizing

    /// The wheel's own height, Done and the insets around them.
    var preferredHeight: CGFloat {
        let insets = currentInsets()
        let wheel = picker.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        return wheel + Metrics.spacing + Metrics.doneHeight + insets.top + insets.bottom
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        reportHeightIfChanged()
    }

    private func reportHeightIfChanged() {
        let height = preferredHeight
        guard abs(height - lastReportedHeight) > 0.5 else { return }
        lastReportedHeight = height
        onPreferredHeightChange?()
    }

    // MARK: - Content

    /// Shows `view`'s time. A no-op when the wheel already shows it, so a turn
    /// the user is mid-way through is never fought by its own echo.
    func update(_ view: TimeView?) {
        guard let view else { return }
        let target = Self.date(minutes: view.minutes)
        guard picker.date != target else { return }
        picker.setDate(target, animated: window != nil && !isHidden)
    }

    // MARK: - Actions

    @objc
    private func timeChanged() {
        onTurn?(Self.minutes(of: picker.date))
    }

    @objc
    private func doneTapped() {
        onDone?()
    }

    // MARK: - Appearance

    private func configureDoneButton() {
        var config = UIButton.Configuration.plain()
        config.title = UIStrings.done(language: language)
        config.background.cornerRadius = Metrics.doneCornerRadius
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.systemFont(ofSize: Metrics.doneFontSize, weight: .semibold)
            return outgoing
        }
        doneButton.configuration = config
        // The JS hover state is a pressed state on touch: a slightly different fill.
        doneButton.configurationUpdateHandler = { [weak self] button in
            guard let self, var updated = button.configuration else { return }
            updated.baseForegroundColor = self.appearance.doneTextColor
            updated.background.backgroundColor = button.isHighlighted
                ? self.appearance.donePressedBackgroundColor
                : self.appearance.doneBackgroundColor
            button.configuration = updated
        }
    }

    private func applyAppearance() {
        // The wheel's only lever; see the note at the top of this file.
        picker.tintColor = appearance.optionSelectedTextColor
        backgroundColor = .clear
        doneButton.setNeedsUpdateConfiguration()
    }

    private func currentInsets() -> UIEdgeInsets {
        var insets = Metrics.contentInsets
        // The footer floats over whichever edge is furthest from the input.
        switch placement {
        case .below: insets.bottom += reservedBandInset
        case .above: insets.top += reservedBandInset
        }
        return insets
    }

    private func applyContentInsets() {
        NSLayoutConstraint.deactivate(contentConstraints)
        let insets = currentInsets()
        contentConstraints = [
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            contentStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -insets.bottom),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right)
        ]
        NSLayoutConstraint.activate(contentConstraints)
    }

    // MARK: - Time helpers

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    /// `minutes` past midnight as a clock reading on the epoch day (GMT).
    static func date(minutes: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(minutes * 60))
    }

    /// The clock reading of `date`, as minutes past midnight (GMT).
    static func minutes(of date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}
