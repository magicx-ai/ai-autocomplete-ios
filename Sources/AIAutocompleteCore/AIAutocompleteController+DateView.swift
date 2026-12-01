import Foundation

// The datepicker's state: which pill answers with a calendar, which month that
// calendar is showing, and how the user pages it.
//
// Ported from the JS SDK's `derive/state.ts` + `AIAutocomplete.showNextMonth`.
// Nothing here is a separate mode: a date pill's calendar cells ARE its
// `filteredOptions` (see `DateGrid.options(for:)`), so selection, telemetry
// and the dropdown's existing plumbing work on them unchanged.
extension AIAutocompleteController {

    // MARK: - Derived

    /// How the active pill is answered: pick an option, or pick a date.
    ///
    /// Anything reasoning about options has to consult this — the server still
    /// *sends* options for a date suggestion, so code that only looks at
    /// ``filteredOptions`` would act on options the user cannot see.
    ///
    /// Re-edit asks the same question of the param being edited, via the
    /// value-type descriptor cached from its source suggestion, so tapping a
    /// completed date re-opens the calendar instead of the cached options it
    /// would otherwise filter. The descriptor also preserves the server's
    /// formatting through re-edit.
    ///
    /// Only the server's declared `type` decides — never the parameter's name
    /// or its options (see ``FormatType/resolve(declared:)``).
    ///
    /// Note this is about the pill the *user is answering*. Code that filters
    /// or promotes a specific suggestion's options must resolve the format
    /// from that suggestion instead — in re-edit the two are different pills.
    public var activeFormatType: FormatType {
        // An identified-date pick outranks whatever pill is active: the user
        // tapped a specific span of their own text, so that span is what the
        // calendar answers. `startEditingIdentified` only opens one for a
        // span the server typed as a date.
        if editingIdentified != nil { return .date }
        if let editing = editingParam, editingAnchor != nil {
            let format = FormatType.resolve(declared: editing.type, options: editing.options)
            return honoringLocationOverride(format, parameter: editing.suggestionParameter)
        }
        return honoringLocationOverride(resolvedActiveSuggestionFormat(), parameter: activeSuggestion?.parameter)
    }

    /// ``FormatType/resolve(_:)`` for the active suggestion, computed at most
    /// once per suggestion set rather than on every read.
    ///
    /// Read often: `dateView` and `selectedDateISO` both go through
    /// ``activeFormatType``, on the observation render path, so the same
    /// answer gets re-derived several times per keystroke while filtering
    /// changes.
    ///
    /// The memo needs no key. Every way the answer could change is an
    /// assignment to `suggestions`, and that property's `didSet` drops the
    /// memo. Keying on suggestion identity instead would be the unsafe
    /// version: a response or an option override can replace a suggestion
    /// under an unchanged identity, and a stale answer there renders the wrong
    /// picker. Pinned in both directions by `AIAutocompleteControllerDateTests`.
    func resolvedActiveSuggestionFormat() -> FormatType {
        if let memo = activeSuggestionFormat { return memo }
        let resolved = FormatType.resolve(activeSuggestion)
        activeSuggestionFormat = resolved
        return resolved
    }

    /// The month the datepicker is showing. `nil` unless ``activeFormatType``
    /// is ``FormatType/date``.
    ///
    /// A month the user paged to is honoured only while it is still tagged
    /// with the current pill (see ``dateViewKey``); otherwise the calendar
    /// opens on the month of the date the param being re-edited already holds,
    /// falling back to the current month.
    public var dateView: DateMonthView? {
        guard activeFormatType.isCalendar else { return nil }
        if let paged = dateViewMonth, paged.key == dateViewKey {
            return paged.view
        }
        if let identified = editingIdentified {
            // The month the span's own words name. `nil` means they could not
            // be read — the calendar opens on the current month with nothing
            // marked, which costs a page-turn, not correctness.
            return identified.iso
                .flatMap { AIAutocompleteController.monthView(fromISO: $0) }
                ?? DateGrid.currentMonthView()
        }
        if let start = editedRange?.0 { return DateGrid.monthView(of: start) }
        if let existing = DateGrid.date(fromDisplayText: editingParam?.text, format: calendarType?.dateFormat) {
            return DateGrid.monthView(of: existing)
        }
        // Asked fresh, the calendar opens on the earliest day the request
        // already states that is not past, so its reference mark is in view.
        // A date being changed keeps opening on its own month.
        if editingAnchor == nil {
            let today = DateGrid.isoString(from: Date())
            if let reference = dateReferences.first(where: { $0 >= today }),
               let view = AIAutocompleteController.monthView(fromISO: reference) {
                return view
            }
        }
        return DateGrid.currentMonthView()
    }

    /// Every day the request already states, as sorted, distinct
    /// `YYYY-MM-DD`: each end of the date and date-range answers and the date
    /// spans the server recognized, except the one being changed. Empty unless
    /// a calendar is showing. The calendar marks them so a pickup day stays in
    /// view while the return day is picked.
    public var dateReferences: [String] {
        guard activeFormatType.isCalendar else { return [] }
        var days = Set<String>()
        for param in completedParams where param.id != editingParam?.id {
            switch param.type?.kind {
            case "date":
                // The exact day the calendar committed: the text can be a
                // weekday name that would read differently next week.
                if let iso = param.metadata?[DateGrid.isoMetadataKey]?.stringValue
                    ?? DateGrid.isoString(fromDisplayText: param.text, format: param.type?.dateFormat) {
                    days.insert(iso)
                }
            case "date_range":
                if let range = DateValueFormat.range(from: param.text, type: param.type) {
                    days.insert(DateGrid.isoString(from: range.0))
                    days.insert(DateGrid.isoString(from: range.1))
                }
            default:
                continue
            }
        }
        for param in identifiedParams where param.id != editingIdentified?.id {
            guard let kind = param.type?.kind, kind == "date" || kind == "date_range" else { continue }
            if let start = param.isoDate { days.insert(start) }
            if let end = param.isoDateEnd { days.insert(end) }
        }
        return days.sorted()
    }

    /// The `YYYY-MM-DD` the param being re-edited already holds, so the
    /// calendar can mark that day as the current answer. `nil` when no date
    /// pill is active, or when the param holds text that isn't one of our
    /// dates.
    public var selectedDateISO: String? {
        guard activeFormatType.isCalendar else { return nil }
        if let identified = editingIdentified { return identified.iso }
        if let start = dateRangeStartISO { return start }
        if let start = editedRange?.0 { return DateGrid.isoString(from: start) }
        return DateGrid.isoString(fromDisplayText: editingParam?.text, format: calendarType?.dateFormat)
    }

    /// Identity of the pill the calendar is open for.
    ///
    /// ``dateViewMonth`` is honoured only while its tag still matches this, so
    /// a month the user paged to is scoped to the pill they paged it for.
    /// Every flow that swaps the active pill — a selection, a skip, a landing
    /// response, entering or leaving re-edit — changes this string as a side
    /// effect, which is why none of them has to reset the view explicitly.
    var dateViewKey: String {
        if let identified = editingIdentified {
            // Keyed on where the span sits, not on its id: the id is re-issued
            // by every response, so keying on it would discard a month the user
            // had paged to each time one landed.
            return "identified:\(identified.parameter)@\(identified.anchor)"
        }
        if let editing = editingParam, editingAnchor != nil {
            return "edit:\(editing.id.uuidString)"
        }
        return "pill:\(actionableSuggestions.first?.parameter ?? ""):\(activeSuggestion?.text ?? "")"
    }

    // MARK: - Paging

    /// Pages the datepicker back one month. No-op unless a date pill is active.
    public func showPreviousMonth() {
        pageDateView(by: -1)
    }

    /// Pages the datepicker forward one month. No-op unless a date pill is
    /// active.
    public func showNextMonth() {
        pageDateView(by: 1)
    }

    /// Moves the visible month, tagging it with the current pill so `dateView`
    /// keeps honouring it. Once the active pill changes the tag stops matching
    /// and the stored month is ignored, so a new date pill opens on its own
    /// default month with nothing having to clear this.
    private func pageDateView(by delta: Int) {
        guard let view = dateView else { return }
        dateViewMonth = DateViewSelection(
            view: DateGrid.monthView(view, addingMonths: delta),
            key: dateViewKey
        )
        // The highlight is an index into the month that is going away; carrying
        // it over would land on an unrelated day, or on a padding cell.
        activeIndex = -1
    }
}

/// A first range endpoint, scoped to the calendar that received it.
struct DateRangeSelection {
    let key: String
    let start: Date
}

extension AIAutocompleteController {
    /// Parameter assigned to options constructed by the calendar.
    public var calendarParameter: String? {
        editingIdentified?.parameter ?? editingParam?.parameter ?? activeSuggestion?.parameter
    }

    /// Declared formatting for the calendar currently being answered.
    public var calendarType: SuggestionType? {
        if editingIdentified != nil { return nil }
        if let editing = editingParam { return editing.type }
        return activeSuggestion?.type
    }

    private var rangeSelectionKey: String {
        let type = calendarType
        return "\(dateViewKey):\(type?.kind ?? ""):\(type?.dateFormat ?? ""):\(type?.separator ?? "")"
    }

    /// ISO date of a range's first pick. The second pick commits the answer.
    public var dateRangeStartISO: String? {
        guard activeFormatType == .dateRange,
              let selection = dateRangeSelection, selection.key == rangeSelectionKey else { return nil }
        return DateGrid.isoString(from: selection.start)
    }

    /// ISO end date of the completed range currently being re-edited.
    public var selectedDateRangeEndISO: String? {
        editedRange.map { DateGrid.isoString(from: $0.1) }
    }

    private var editedRange: (Date, Date)? {
        guard activeFormatType == .dateRange, let editing = editingParam else { return nil }
        return DateValueFormat.range(from: editing.text, type: editing.type)
    }

    /// Turns calendar picks into an answer using the server's declared format.
    /// A first range pick changes selection state without sending a request.
    func prepareCalendarSelection(_ option: SuggestionOption) -> SuggestionOption? {
        guard activeFormatType.isCalendar,
              let iso = DateGrid.iso(of: option),
              let date = DateGrid.date(fromDisplayText: iso, format: "YYYY-MM-DD") else { return option }
        let format = calendarType?.dateFormat
        var text = DateGrid.displayText(for: date, format: format)
        var metadata = option.metadata
        if activeFormatType == .dateRange {
            guard let selection = dateRangeSelection, selection.key == rangeSelectionKey else {
                dateRangeSelection = DateRangeSelection(key: rangeSelectionKey, start: date)
                activeIndex = -1
                return nil
            }
            let start = min(selection.start, date)
            let end = max(selection.start, date)
            // Each end absolute: a weekday names a different date every week.
            text = DateGrid.absoluteText(for: start, format: format)
                + (calendarType?.separator ?? " - ") + DateGrid.absoluteText(for: end, format: format)
            metadata = .object([
                DateGrid.isoMetadataKey: .string(DateGrid.isoString(from: start)),
                "aiaDateEnd": .string(DateGrid.isoString(from: end))
            ])
            dateRangeSelection = nil
        }
        return SuggestionOption(
            text: text, parameter: option.parameter ?? calendarParameter,
            isTappable: option.isTappable, metadata: metadata
        )
    }
}
