import AIAutocompleteCore
import UIKit

/// The dropdown's location body: a search field over the server's location
/// search, and the places it found.
///
/// Rendered *instead of* ``SuggestionGridView`` when the active pill is a
/// location parameter that came without options
/// (``AIAutocompleteController/locationView`` is non-nil). Port of the JS
/// SDK's `renderLocationField` / `renderLocationRows`.
///
/// The core owns the search: the field only reports its text
/// (``AIAutocompleteController/setLocationQuery(_:)``), arrow keys
/// (``AIAutocompleteController/moveLocationHighlight(by:)``) and answers
/// (``AIAutocompleteController/commitLocation(at:)``).
///
/// ## Focus
///
/// The field lives in the dropdown, so typing there moves first responder away
/// from the input. It tells the core *before* taking focus
/// (``AIAutocompleteController/setLocationFieldFocused(_:)``), so the input's
/// resign neither closes the dropdown nor fires `onBlur`. It takes focus
/// whenever the widget has it, so a user typing in the input types straight
/// into the field. The exception is a user who has left the field for the
/// input (Escape, Backspace in an empty field, a tap on the input) since the
/// widget gained focus. It hands focus back to ``focusReturnTarget`` on an
/// answer, Escape, or Backspace in an empty field.
final class LocationFieldView: UIView, UITextFieldDelegate {

    enum Metrics {
        /// JS `.magicx-aia-location`: `padding: 6px 6px 4px`, `gap: 4px`.
        static let contentInsets = UIEdgeInsets(top: 6, left: 6, bottom: 4, right: 6)
        static let spacing: CGFloat = 4
        /// JS `.magicx-aia-location-field`: `padding: 8px 10px`, `gap: 8px`.
        static let fieldInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        static let iconSpacing: CGFloat = 8
        /// JS `.magicx-aia-location-icon`: 15px.
        static let iconSize: CGFloat = 15
        /// JS `.magicx-aia-location-row`: `padding: 8px 10px`, radius 8, `gap: 10px`.
        static let rowInsets = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        static let rowCornerRadius: CGFloat = 8
        static let rowSpacing: CGFloat = 10
        /// JS: `--aia-location-font-size` (15px); secondary lines and notes 13px.
        static let smallFontSize: CGFloat = 13
        /// JS defaults: the field 6% of the text colour, a highlighted row 8%.
        static let fieldFillAlpha: CGFloat = 0.06
        static let rowHighlightAlpha: CGFloat = 0.08
        /// JS placeholder: the option colour at 70%.
        static let placeholderAlpha: CGFloat = 0.7
        /// JS `.magicx-aia-location-loading`: three 12px bars, radius 6, 12px apart, 10px padding.
        static let loadingBarHeight: CGFloat = 12
        static let loadingSpacing: CGFloat = 12
        static let loadingInset: CGFloat = 10
        static let loadingWidths: [CGFloat] = [0.7, 0.5, 0.6]
        /// JS `.magicx-aia-location-note`: `padding: 8px 10px`, `gap: 2px`.
        static let noteSpacing: CGFloat = 2
    }

    /// What the results area shows when no place is listed.
    enum Body: Equatable {
        case none
        case loading
        /// The typed text is the answer; `empty` adds "No places found".
        case note(empty: Bool)
    }

    // MARK: - Configuration

    var appearance: AIAutocompleteAppearance {
        didSet { applyAppearance() }
    }

    /// `controller.language`: the field's placeholder, VoiceOver label and
    /// notes follow it (English when `nil`).
    var language: String? {
        didSet {
            guard language != oldValue else { return }
            applyLanguage()
            applyAppearance()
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
    /// over the body. Reserved as padding, like the calendar and the wheel.
    var reservedBandInset: CGFloat = 0 {
        didSet {
            guard reservedBandInset != oldValue else { return }
            applyContentInsets()
            reportHeightIfChanged()
        }
    }

    /// Where focus goes when the field is done with it: the input it took it
    /// from. `nil` resigns instead, which puts the keyboard away.
    weak var focusReturnTarget: UIResponder?

    // MARK: - Callbacks

    /// The field's text changed.
    var onQuery: (@MainActor (String) -> Void)?
    /// ArrowDown (+1) / ArrowUp (-1) on a hardware keyboard.
    var onMove: (@MainActor (Int) -> Void)?
    /// Answer: a tapped row's index, or `nil` for Return (the highlighted
    /// place, else the typed text).
    var onCommit: (@MainActor (Int?) -> Void)?
    /// Whether an answer would be taken now. `false` during the selection
    /// window, when the dropdown refuses it: the field then keeps focus
    /// instead of handing it back with nothing answered.
    var acceptsCommit: (@MainActor () -> Bool)?
    /// The field took (or is about to take) or let go of focus.
    var onFocusChange: (@MainActor (Bool) -> Void)?
    /// ``preferredHeight`` moved — results landed or the band changed.
    var onPreferredHeightChange: (@MainActor () -> Void)?
    private var lastReportedHeight: CGFloat = 0

    // MARK: - State

    /// The user left the field for the input since the widget gained focus;
    /// the field doesn't pull focus back until the widget loses it.
    private(set) var declined = false
    /// Set while the field hands focus back, so its own resign isn't read as
    /// the user leaving.
    private var returning = false
    private var focusTask: Task<Void, Never>?
    private(set) var body: Body = .none
    private var view: LocationView?

    // MARK: - Subviews

    let textField = LocationTextField()
    private let fieldBackground = UIView()
    private let searchIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private let contentStack = UIStackView()
    private let resultsStack = UIStackView()
    private(set) var rows: [LocationRowView] = []
    private let loadingStack = UIStackView()
    private let noteStack = UIStackView()
    private let emptyLabel = UILabel()
    private let typedLabel = UILabel()
    private var contentConstraints: [NSLayoutConstraint] = []

    // MARK: - Init

    init(appearance: AIAutocompleteAppearance) {
        self.appearance = appearance
        super.init(frame: .zero)
        buildField()
        buildBodies()
        contentStack.axis = .vertical
        contentStack.spacing = Metrics.spacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(fieldBackground)
        contentStack.addArrangedSubview(resultsStack)
        addSubview(contentStack)
        applyContentInsets()
        applyAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func buildField() {
        fieldBackground.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.translatesAutoresizingMaskIntoConstraints = false
        searchIcon.contentMode = .scaleAspectFit
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.delegate = self
        textField.autocapitalizationType = .words
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        // Return answers the pill, so the key reads "Done".
        textField.returnKeyType = .done
        textField.addTarget(self, action: #selector(textChanged), for: .editingChanged)
        textField.onMove = { [weak self] delta in self?.onMove?(delta) }
        textField.onLeave = { [weak self] in self?.leaveForInput() }
        fieldBackground.addSubview(searchIcon)
        fieldBackground.addSubview(textField)
        // A tap anywhere on the field (its icon, its padding) focuses it, as
        // the web's `<label>` does.
        let tap = UITapGestureRecognizer(target: self, action: #selector(fieldTapped))
        // Watch only: the text field keeps its own caret handling.
        tap.cancelsTouchesInView = false
        fieldBackground.addGestureRecognizer(tap)
        let insets = Metrics.fieldInsets
        NSLayoutConstraint.activate([
            searchIcon.leadingAnchor.constraint(equalTo: fieldBackground.leadingAnchor, constant: insets.left),
            searchIcon.centerYAnchor.constraint(equalTo: fieldBackground.centerYAnchor),
            searchIcon.widthAnchor.constraint(equalToConstant: Metrics.iconSize),
            searchIcon.heightAnchor.constraint(equalToConstant: Metrics.iconSize),
            textField.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: Metrics.iconSpacing),
            textField.trailingAnchor.constraint(equalTo: fieldBackground.trailingAnchor, constant: -insets.right),
            textField.topAnchor.constraint(equalTo: fieldBackground.topAnchor, constant: insets.top),
            textField.bottomAnchor.constraint(equalTo: fieldBackground.bottomAnchor, constant: -insets.bottom)
        ])
    }

    private func buildBodies() {
        resultsStack.axis = .vertical
        loadingStack.axis = .vertical
        loadingStack.alignment = .leading
        loadingStack.spacing = Metrics.loadingSpacing
        loadingStack.isLayoutMarginsRelativeArrangement = true
        loadingStack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: Metrics.loadingInset, leading: Metrics.loadingInset,
            bottom: Metrics.loadingInset, trailing: Metrics.loadingInset
        )
        for width in Metrics.loadingWidths {
            let bar = UIView()
            bar.layer.cornerRadius = Metrics.loadingBarHeight / 2
            bar.translatesAutoresizingMaskIntoConstraints = false
            loadingStack.addArrangedSubview(bar)
            NSLayoutConstraint.activate([
                bar.heightAnchor.constraint(equalToConstant: Metrics.loadingBarHeight),
                bar.widthAnchor.constraint(
                    equalTo: loadingStack.layoutMarginsGuide.widthAnchor, multiplier: width
                )
            ])
        }
        noteStack.axis = .vertical
        noteStack.spacing = Metrics.noteSpacing
        noteStack.isLayoutMarginsRelativeArrangement = true
        noteStack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: Metrics.rowInsets.top, leading: Metrics.rowInsets.left,
            bottom: Metrics.rowInsets.bottom, trailing: Metrics.rowInsets.right
        )
        for label in [emptyLabel, typedLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
            noteStack.addArrangedSubview(label)
        }
        applyLanguage()
    }

    private func applyLanguage() {
        textField.accessibilityLabel = UIStrings.locationSearch(language: language)
        emptyLabel.text = UIStrings.locationNoResults(language: language)
        typedLabel.text = UIStrings.locationUseTyped(language: language)
    }

    // MARK: - Sizing

    /// The field, the results and the insets around them.
    var preferredHeight: CGFloat {
        let insets = currentInsets()
        let width = max(bounds.width - insets.left - insets.right, 1)
        let content = contentStack.systemLayoutSizeFitting(
            CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        ).height
        return content + insets.top + insets.bottom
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

    /// Shows `view`, or tears the field down for `nil` (handing back focus it
    /// still holds). `widgetFocused` is whether the input or the field has
    /// focus: the field takes focus whenever the widget does, unless declined.
    func update(_ view: LocationView?, widgetFocused: Bool) {
        self.view = view
        guard let view else {
            focusTask?.cancel()
            if textField.isFirstResponder { returnFocus() }
            declined = false
            textField.text = nil
            renderResults(places: [], highlighted: -1, body: .none)
            return
        }
        // Never fight the user's caret: only an outside change (a re-edit
        // opening the field on its answer) writes the text.
        if textField.text != view.query, !textField.isFirstResponder {
            textField.text = view.query
        }
        renderResults(places: view.places, highlighted: view.highlighted, body: Self.body(for: view))
        if !widgetFocused {
            declined = false
        } else if !declined, !textField.isFirstResponder {
            // After this render, so the focus callbacks it fires don't land
            // inside the observation pass that is drawing it.
            focusTask?.cancel()
            focusTask = Task { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.focusTask = nil
                guard self.view != nil, !self.declined, !self.isHidden, self.window != nil else { return }
                self.takeFocus()
            }
        }
        reportHeightIfChanged()
    }

    /// The panel closed with the field in it: hand focus back, and forget a
    /// decline so the next time the widget gains focus the field takes it.
    func idle() {
        focusTask?.cancel()
        if textField.isFirstResponder { returnFocus() }
        declined = false
    }

    /// What the results area shows with no place listed: bars while a search
    /// with nothing to show loads, else a note on what Return does with the
    /// typed text. JS `renderLocationRows`' `bodyKind`.
    static func body(for view: LocationView) -> Body {
        guard view.places.isEmpty else { return .none }
        if view.status == .loading { return .loading }
        guard !view.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .none }
        return .note(empty: view.status == .done)
    }

    private func renderResults(places: [LocationPlace], highlighted: Int, body: Body) {
        // Rows are reused in place, never rebuilt, so a render landing between
        // touch-down and touch-up never replaces the pressed row.
        while rows.count < places.count {
            let row = LocationRowView()
            row.tag = rows.count
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)
            row.apply(appearance, font: placeFont)
            rows.append(row)
            resultsStack.addArrangedSubview(row)
        }
        for (index, row) in rows.enumerated() {
            guard index < places.count else {
                row.isHidden = true
                continue
            }
            row.isHidden = false
            row.show(places[index], highlighted: index == highlighted)
        }
        if body != self.body {
            self.body = body
            loadingStack.removeFromSuperview()
            noteStack.removeFromSuperview()
            switch body {
            case .none:
                break
            case .loading:
                resultsStack.addArrangedSubview(loadingStack)
            case .note(let empty):
                emptyLabel.isHidden = !empty
                resultsStack.addArrangedSubview(noteStack)
            }
        }
    }

    // MARK: - Focus

    /// Moves focus into the field, telling the core first so the input's
    /// resign keeps the panel up.
    func takeFocus() {
        guard !textField.isFirstResponder else { return }
        onFocusChange?(true)
        // `becomeFirstResponder` can be refused (the field still hidden by the
        // panel's fade, say). Release the claim and stop trying until the
        // widget next gains focus, or the widget would count as focused forever.
        guard textField.becomeFirstResponder() else {
            declined = true
            onFocusChange?(false)
            return
        }
        // A re-edit opens the field on its answer: selected, so typing replaces it.
        if let text = textField.text, !text.isEmpty {
            textField.selectedTextRange = textField.textRange(
                from: textField.beginningOfDocument, to: textField.endOfDocument
            )
        }
    }

    /// Hands focus back to the input. Called before an answer, so the field
    /// going away never strands focus.
    private func returnFocus(answered: Bool = false) {
        // An answered field stays on screen through the selection window; it
        // must not take focus back in that time.
        if answered { declined = true }
        if textField.isFirstResponder {
            returning = true
            if focusReturnTarget?.becomeFirstResponder() != true {
                textField.resignFirstResponder()
            }
            returning = false
        }
        onFocusChange?(false)
    }

    /// Escape, or Backspace in an empty field: back to the input, the pill
    /// left as it was.
    private func leaveForInput() {
        declined = true
        returnFocus()
    }

    // MARK: - Actions

    @objc
    private func textChanged() {
        onQuery?(textField.text ?? "")
    }

    @objc
    private func fieldTapped() {
        guard !textField.isFirstResponder else { return }
        declined = false
        takeFocus()
    }

    @objc
    private func rowTapped(_ row: LocationRowView) {
        guard acceptsCommit?() ?? true else { return }
        returnFocus(answered: true)
        onCommit?(row.tag)
    }

    // MARK: - UITextFieldDelegate

    func textFieldShouldBeginEditing(_ textField: UITextField) -> Bool {
        // Claimed before the input resigns, which would otherwise close the
        // panel the field lives in.
        onFocusChange?(true)
        return true
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        guard !returning else { return }
        declined = true
        onFocusChange?(false)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard acceptsCommit?() ?? true else { return false }
        returnFocus(answered: true)
        onCommit?(nil)
        return false
    }

    // MARK: - Appearance

    /// `locationFont`, else the option font, scaled for Dynamic Type through
    /// `scaledOptionFont(for:)`: the stock option font is already a
    /// `UIFontMetrics` product, and scaling it again throws.
    private var placeFont: UIFont {
        var scaling = appearance
        if let custom = appearance.locationFont { scaling.optionFont = custom }
        return scaling.scaledOptionFont(for: traitCollection)
    }

    private func applyAppearance() {
        let text = appearance.optionSelectedTextColor
        let muted = appearance.optionTextColor
        fieldBackground.backgroundColor = appearance.locationFieldBackgroundColor
            ?? text.withAlphaComponent(Metrics.fieldFillAlpha)
        fieldBackground.layer.cornerRadius = appearance.locationFieldCornerRadius
        fieldBackground.layer.cornerCurve = .continuous
        searchIcon.tintColor = muted
        searchIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: Metrics.iconSize)
        textField.font = placeFont
        textField.adjustsFontForContentSizeCategory = true
        textField.textColor = text
        textField.tintColor = appearance.caretColor
        textField.attributedPlaceholder = NSAttributedString(
            string: UIStrings.locationSearch(language: language),
            attributes: [.foregroundColor: muted.withAlphaComponent(Metrics.placeholderAlpha)]
        )
        let small = UIFontMetrics.default.scaledFont(for: .systemFont(ofSize: Metrics.smallFontSize))
        emptyLabel.font = small
        emptyLabel.textColor = text
        typedLabel.font = small
        typedLabel.textColor = muted
        for bar in loadingStack.arrangedSubviews {
            bar.backgroundColor = appearance.shimmerColor
        }
        rows.forEach { $0.apply(appearance, font: placeFont) }
        backgroundColor = .clear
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
}

/// The location field's text field: hardware ↑ / ↓ walk the results, Escape
/// and Backspace in an empty field go back to the input.
final class LocationTextField: UITextField {
    var onMove: (@MainActor (Int) -> Void)?
    var onLeave: (@MainActor () -> Void)?

    override var keyCommands: [UIKeyCommand]? {
        let commands = [
            UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(moveDown)),
            UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(moveUp)),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(leave))
        ]
        commands.forEach { $0.wantsPriorityOverSystemBehavior = true }
        return commands
    }

    override func deleteBackward() {
        // Backspacing past the start of an empty field goes back to the input.
        guard let text, !text.isEmpty else {
            onLeave?()
            return
        }
        super.deleteBackward()
    }

    @objc
    private func moveDown() { onMove?(1) }

    @objc
    private func moveUp() { onMove?(-1) }

    @objc
    private func leave() { onLeave?() }
}

/// One place in the location results: a pin, the place's name, and where it is.
final class LocationRowView: UIControl {
    private let pin = UIImageView(image: UIImage(systemName: "mappin"))
    let nameLabel = UILabel()
    let secondaryLabel = UILabel()
    private let textStack = UIStackView()
    private var isKeyboardHighlighted = false
    private var highlightColor: UIColor = .clear

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = LocationFieldView.Metrics.rowCornerRadius
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
        pin.contentMode = .scaleAspectFit
        pin.translatesAutoresizingMaskIntoConstraints = false
        pin.isUserInteractionEnabled = false
        textStack.axis = .vertical
        textStack.isUserInteractionEnabled = false
        textStack.translatesAutoresizingMaskIntoConstraints = false
        for label in [nameLabel, secondaryLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.adjustsFontForContentSizeCategory = true
            textStack.addArrangedSubview(label)
        }
        addSubview(pin)
        addSubview(textStack)
        let insets = LocationFieldView.Metrics.rowInsets
        let size = LocationFieldView.Metrics.iconSize
        NSLayoutConstraint.activate([
            pin.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            pin.centerYAnchor.constraint(equalTo: centerYAnchor),
            pin.widthAnchor.constraint(equalToConstant: size),
            pin.heightAnchor.constraint(equalToConstant: size),
            textStack.leadingAnchor.constraint(
                equalTo: pin.trailingAnchor, constant: LocationFieldView.Metrics.rowSpacing
            ),
            textStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            textStack.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isHighlighted: Bool {
        didSet { applyFill() }
    }

    func apply(_ appearance: AIAutocompleteAppearance, font: UIFont) {
        let text = appearance.optionSelectedTextColor
        nameLabel.font = font
        nameLabel.textColor = text
        secondaryLabel.font = UIFontMetrics.default.scaledFont(
            for: .systemFont(ofSize: LocationFieldView.Metrics.smallFontSize)
        )
        secondaryLabel.textColor = appearance.optionTextColor
        pin.tintColor = appearance.optionTextColor
        pin.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
            pointSize: LocationFieldView.Metrics.iconSize
        )
        highlightColor = appearance.locationHighlightedRowBackgroundColor
            ?? text.withAlphaComponent(LocationFieldView.Metrics.rowHighlightAlpha)
        applyFill()
    }

    func show(_ place: LocationPlace, highlighted: Bool) {
        nameLabel.text = place.name
        secondaryLabel.text = place.secondary
        secondaryLabel.isHidden = place.secondary == nil
        accessibilityLabel = [place.name, place.secondary].compactMap { $0 }.joined(separator: ", ")
        isKeyboardHighlighted = highlighted
        accessibilityTraits = highlighted ? [.button, .selected] : .button
        applyFill()
    }

    private func applyFill() {
        backgroundColor = isHighlighted || isKeyboardHighlighted ? highlightColor : .clear
    }
}
