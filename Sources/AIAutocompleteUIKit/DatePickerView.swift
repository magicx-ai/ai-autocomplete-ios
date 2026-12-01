import AIAutocompleteCore
import UIKit

/// The dropdown's calendar body: a system `UICalendarView`.
///
/// Rendered *instead of* ``SuggestionGridView`` when the active pill answers
/// with a date (``AIAutocompleteController/dateView`` is non-nil).
///
/// ## Why the system control rather than a grid of cells
///
/// The JS SDK draws its own calendar, and for good reason there: its cells ARE
/// the suggestion options, which is what lets the calendar inherit the option
/// grid's arrow-key navigation, its `id` scheme and its commit path for free.
/// None of that carries over. iOS has no arrow-key grid to inherit, and it does
/// have a first-class date control — so re-drawing one by hand would mean
/// re-implementing month arithmetic, VoiceOver, Dynamic Type, right-to-left
/// layout and every locale's month names, to arrive at something the platform
/// already ships.
///
/// `UICalendarView` rather than an inline `UIDatePicker` because it can mark
/// days: a day another answer already holds (the pickup, while the return is
/// picked) gets a small soft mark under its number, from
/// ``AIAutocompleteController/dateReferences``. It also has a real "nothing
/// picked yet" state, so a calendar asked fresh no longer pre-selects day 1.
///
/// The deliberate trade is styling. The calendar takes a tint and a light or
/// dark style and nothing else — it will not take the SDK's `optionFont` or its
/// option colours — so this body does **not** match the web design the way the
/// suggestion grid does. That divergence is the price of the platform's own
/// accessibility and localisation, and it was chosen knowingly.
///
/// The calendar shows months in the user's locale while the day it commits is
/// formatted using the server's declared date format. Range endpoints are
/// confirmed separately before the controller commits one answer.
final class DatePickerView: UIView {

    private enum Metrics {
        /// Matches the option grid's own inset so the two bodies sit alike.
        static let contentInsets = UIEdgeInsets(top: 4, left: 2, bottom: 8, right: 2)
        static let confirmButtonHeight: CGFloat = 44
    }

    // MARK: - Configuration

    var appearance: AIAutocompleteAppearance {
        didSet { applyAppearance() }
    }

    /// Where the dropdown sits relative to the input. Only affects which edge
    /// the reserved footer band is applied to.
    var placement: AIAutocompleteController.OptionsPosition = .below {
        didSet {
            guard placement != oldValue else { return }
            applyContentInsets()
        }
    }

    /// Band reserved at the card's far edge for the brand footer, which floats
    /// over the body. The option grid reserves it as scroll content; a calendar
    /// does not scroll, so it reserves it as padding — otherwise the last week
    /// would sit under the footer.
    var reservedBandInset: CGFloat = 0 {
        didSet {
            guard reservedBandInset != oldValue else { return }
            applyContentInsets()
        }
    }

    // MARK: - Callbacks

    /// The day the user picked, as the option the SDK commits for it.
    ///
    /// Built here rather than taken from a cell pool: the system calendar
    /// reports a day, and this turns it back into the same shape a tapped option
    /// would have had, so the commit path downstream is the ordinary one.
    var onSelectOption: (@MainActor (SuggestionOption) -> Void)?

    /// Fires when ``preferredHeight`` changes so the dropdown can re-measure.
    var onPreferredHeightChange: (@MainActor () -> Void)?

    // MARK: - Subviews

    let calendarView: UICalendarView = {
        let view = UICalendarView()
        // Month names and weekday order in the user's locale; the days it
        // reports are turned into ISO dates by the fixed calendar below.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        view.calendar = calendar
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }()

    private lazy var selection = UICalendarSelectionSingleDate(delegate: self)

    private let rangePrompt = UILabel()
    let confirmButton = UIButton(type: .system)
    private let contentStack = UIStackView()
    private var parameter: String?
    private var valueType: SuggestionType?
    private var isSelectingRangeEnd = false
    /// Days other answers hold, marked under their number.
    private(set) var referenceISOs: [String] = []
    /// The month and day last asked for by ``update``, so a re-render with the
    /// same answer leaves a month the user swiped to alone.
    private var appliedMonth: DateMonthView?
    private var appliedISO: String?

    private var contentConstraints: [NSLayoutConstraint] = []
    private var lastReportedHeight: CGFloat = 0

    // MARK: - Init

    init(appearance: AIAutocompleteAppearance) {
        self.appearance = appearance
        super.init(frame: .zero)
        contentStack.axis = .vertical
        contentStack.alignment = .center
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        rangePrompt.font = .preferredFont(forTextStyle: .subheadline)
        rangePrompt.adjustsFontForContentSizeCategory = true
        rangePrompt.isHidden = true
        confirmButton.isHidden = true
        confirmButton.addTarget(self, action: #selector(confirmDate), for: .touchUpInside)
        contentStack.addArrangedSubview(rangePrompt)
        contentStack.addArrangedSubview(calendarView)
        contentStack.addArrangedSubview(confirmButton)
        let buttonHeight = confirmButton.heightAnchor.constraint(equalToConstant: Metrics.confirmButtonHeight)
        buttonHeight.priority = .defaultHigh
        buttonHeight.isActive = true
        addSubview(contentStack)
        applyContentInsets()
        applyAppearance()
        calendarView.selectionBehavior = selection
        calendarView.delegate = self
        updateConfirmButton()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Sizing

    /// The calendar's own intrinsic height plus the insets around it.
    ///
    /// Read rather than computed: the calendar sizes itself, and a month with
    /// six weeks is taller than one with five, so the number moves.
    var preferredHeight: CGFloat {
        let insets = currentInsets()
        let picked = calendarView.systemLayoutSizeFitting(
            UIView.layoutFittingCompressedSize
        ).height
        let rangeControlsHeight = confirmButton.isHidden
            ? 0 : Metrics.confirmButtonHeight + rangePrompt.intrinsicContentSize.height
        return picked + insets.top + insets.bottom + rangeControlsHeight
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A month change can swap a five-week grid for a six-week one, which
        // the dropdown has to re-clamp against the keyboard.
        let height = preferredHeight
        guard abs(height - lastReportedHeight) > 0.5 else { return }
        lastReportedHeight = height
        onPreferredHeightChange?()
    }

    // MARK: - Content

    /// Show `selectedISO`'s day, or open on `month` with nothing selected,
    /// marking each of `references` other than the selected day.
    func update(
        month: DateMonthView?, selectedISO: String?, parameter: String? = nil,
        type: SuggestionType? = nil, rangeStartISO: String? = nil, selectedEndISO: String? = nil,
        references: [String] = []
    ) {
        self.parameter = parameter
        self.valueType = type
        let isRange = type?.kind == "date_range"
        rangePrompt.isHidden = !isRange
        confirmButton.isHidden = !isRange
        isSelectingRangeEnd = rangeStartISO != nil
        updateRangeLabels()
        guard let month else { return }
        setReferences(references)
        let shownISO = isRange && rangeStartISO != nil ? (selectedEndISO ?? selectedISO) : selectedISO
        let shownDay = shownISO.flatMap(Self.dayComponents(fromISO:))
        let shownMonth = shownDay.map { DateMonthView(year: $0.year ?? month.year, month: $0.month ?? month.month) }
            ?? month
        guard shownISO != appliedISO || shownMonth != appliedMonth else { return }
        appliedISO = shownISO
        appliedMonth = shownMonth
        selection.setSelected(shownDay, animated: false)
        calendarView.setVisibleDateComponents(
            DateComponents(calendar: calendarView.calendar, year: shownMonth.year, month: shownMonth.month),
            animated: false)
        updateConfirmButton()
    }

    /// The selected day, if any, as a date at the start of that day.
    var selectedDate: Date? {
        selection.selectedDate.flatMap { Self.date(from: $0) }
    }

    /// The month the calendar is showing.
    var visibleMonth: DateMonthView? {
        let components = calendarView.visibleDateComponents
        guard let year = components.year, let month = components.month else { return nil }
        return DateMonthView(year: year, month: month)
    }

    private func setReferences(_ references: [String]) {
        guard references != referenceISOs else { return }
        let changed = Set(references).symmetricDifference(referenceISOs)
        referenceISOs = references
        let days = changed.compactMap(Self.dayComponents(fromISO:))
        guard !days.isEmpty else { return }
        calendarView.reloadDecorations(forDateComponents: days, animated: false)
    }

    // MARK: - Actions

    /// A day the user tapped. A single date commits at once; a range end waits
    /// for the confirm button.
    func dateChanged() {
        updateConfirmButton()
        guard valueType?.kind != "date_range" else { return }
        commitDate()
    }

    @objc
    func confirmDate() {
        commitDate()
    }

    private func commitDate() {
        guard let date = selectedDate else { return }
        appliedISO = DateGrid.isoString(from: date)
        onSelectOption?(Self.option(for: date, parameter: parameter, type: valueType))
    }

    private func updateConfirmButton() {
        confirmButton.isEnabled = selection.selectedDate != nil
    }

    /// A day as the option the SDK commits for it.
    ///
    /// The same shape `DateGrid` gives a day cell — canonical display text plus
    /// the ISO in metadata — so what the dropdown forwards is indistinguishable
    /// from a tapped option and the commit path downstream is the ordinary one.
    /// This mapping is the whole seam between the system control and the SDK.
    static func option(for date: Date, parameter: String? = nil, type: SuggestionType? = nil) -> SuggestionOption {
        SuggestionOption(
            text: DateGrid.displayText(for: date, format: type?.dateFormat),
            parameter: parameter,
            isTappable: true,
            metadata: .object([DateGrid.isoMetadataKey: .string(DateGrid.isoString(from: date))])
        )
    }

    // MARK: - Appearance

    private func applyAppearance() {
        // The only two levers the system control exposes. Everything else —
        // fonts, cell colours, geometry — belongs to UIKit; see the note at the
        // top of this file.
        // `tintColor` is what colours the selected day and the month controls.
        calendarView.tintColor = appearance.optionSelectedTextColor
        backgroundColor = .clear
        updateRangeLabels()
    }

    private func updateRangeLabels() {
        rangePrompt.text = isSelectingRangeEnd ? appearance.dateRangeEndPrompt : appearance.dateRangeStartPrompt
        let title = isSelectingRangeEnd ? appearance.dateRangeEndButtonTitle : appearance.dateRangeStartButtonTitle
        confirmButton.setTitle(title, for: .normal)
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
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: insets.left),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -insets.right),
            contentStack.centerXAnchor.constraint(equalTo: centerXAnchor)
        ]
        NSLayoutConstraint.activate(contentConstraints)
    }

    // MARK: - Date helpers

    /// Gregorian in the device's own time zone — the same basis `DateGrid` uses
    /// to turn a day into its `YYYY-MM-DD`, so a date built here and one read
    /// back there always agree about which calendar day it is.
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone.current
        return calendar
    }()

    private static func dayComponents(fromISO iso: String) -> DateComponents? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return DateComponents(year: parts[0], month: parts[1], day: parts[2])
    }

    private static func date(from components: DateComponents) -> Date? {
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        return calendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func isoString(from components: DateComponents) -> String? {
        date(from: components).map(DateGrid.isoString(from:))
    }
}

extension DatePickerView: UICalendarSelectionSingleDateDelegate {
    func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
        dateChanged()
    }
}

extension DatePickerView: UICalendarViewDelegate {
    /// A soft mark under a day another answer already holds. The selected day
    /// shows its own selection instead, so it carries no mark.
    func calendarView(
        _ calendarView: UICalendarView,
        decorationFor dateComponents: DateComponents
    ) -> UICalendarView.Decoration? {
        guard let iso = Self.isoString(from: dateComponents), referenceISOs.contains(iso),
              iso != selection.selectedDate.flatMap(Self.isoString(from:)) else { return nil }
        let tint = appearance.optionSelectedTextColor
        return .customView {
            let mark = UIView(frame: CGRect(x: 0, y: 0, width: 20, height: 6))
            mark.backgroundColor = tint.withAlphaComponent(0.35)
            mark.layer.cornerRadius = 3
            NSLayoutConstraint.activate([
                mark.widthAnchor.constraint(equalToConstant: 20),
                mark.heightAnchor.constraint(equalToConstant: 6)
            ])
            return mark
        }
    }
}
