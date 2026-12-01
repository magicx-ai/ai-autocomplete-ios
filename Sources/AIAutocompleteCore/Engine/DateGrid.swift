import Foundation

// MARK: - DateMonthView

/// A calendar month on screen.
public struct DateMonthView: Sendable, Equatable {

    /// Four-digit year.
    public let year: Int

    /// 1-based month, matching `DateComponents.month` (1 = January).
    public let month: Int

    /// Creates a month view.
    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }
}

/// A month the user paged to, tagged with the pill it was paged for.
///
/// The tag is what scopes a paged month to one pill: ``AIAutocompleteController``
/// ignores a selection whose key no longer matches, so moving to a different
/// date pill opens on its own default month without any of the flows that
/// change the active pill — selection, skip, a landing response, re-edit —
/// having to remember to clear this.
struct DateViewSelection: Sendable, Equatable {
    let view: DateMonthView
    let key: String
}

// MARK: - DateGrid

/// Lays a month out as ``SuggestionOption`` cells and converts between a date,
/// the text a date param commits, and the `YYYY-MM-DD` a cell carries.
///
/// Modelling calendar cells as options is what makes the datepicker cheap:
/// they flow through ``AIAutocompleteController/filteredOptions``, so option
/// selection, telemetry and the dropdown's existing selection plumbing work on
/// them unchanged. Padding cells are non-tappable, which is what keeps
/// keyboard navigation and taps off them.
public enum DateGrid {

    /// Month names are fixed English, **not** locale-formatted.
    ///
    /// The committed text goes into `raw_query` and `completed_params` — the
    /// server has to read one shape regardless of the user's locale, so a
    /// French user's date must still commit as "March 23", never "23 mars". The calendar's
    /// own header reuses these for the same reason: one vocabulary, no drift
    /// between the label the user reads and the value they commit.
    static let monthNames = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    /// Full weekday names, Sunday-first, fixed English like ``monthNames`` —
    /// the committed form of a date within the next week.
    static let weekdayNames = [
        "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"
    ]

    /// Sunday-first single-letter column headers.
    public static let weekdayLabels = ["S", "M", "T", "W", "T", "F", "S"]

    /// Cells per row — one week.
    public static let columnCount = 7

    /// Metadata key holding a cell's `YYYY-MM-DD`. Absent on padding cells.
    public static let isoMetadataKey = "aiaDate"

    /// Metadata key holding a cell's day-of-month, which is what the cell paints.
    public static let dayMetadataKey = "aiaDay"

    /// Gregorian with a fixed locale, in the user's own time zone.
    ///
    /// The time zone is deliberately local: the committed date is the one the
    /// user tapped on their own calendar, and converting to UTC first would
    /// shift it back a day for anyone behind Greenwich.
    ///
    /// Re-stamped with the *current* time zone on every read rather than
    /// cached whole: a session that outlives a time-zone change still marks
    /// the right day as today. Copying the prepared value is far cheaper than
    /// building a `Calendar` per cell.
    static var calendar: Calendar {
        var calendar = gregorian
        calendar.timeZone = TimeZone.current
        return calendar
    }

    private static let gregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    // MARK: - Formatting

    /// `YYYY-MM-DD` from `date`'s local components.
    public static func isoString(from date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(padded(parts.month ?? 0))-\(padded(parts.day ?? 0))"
    }

    /// The committed form of a date, written the way a person would, since it
    /// lands verbatim in the user's own sentence (JS `formatDate`):
    ///
    /// - today through six days out: the weekday alone, "Tuesday". The window
    ///   stops before day seven so every weekday name still means exactly one
    ///   date when read back.
    /// - further out, this year: "March 23".
    /// - another year: "March 23 2027".
    ///
    /// A server-declared `format` replaces all three. Never localized: the
    /// server reads one vocabulary.
    public static func displayText(for date: Date, format: String? = nil, now: Date = Date()) -> String {
        if let format, let value = DateValueFormat.text(for: date, format: format) { return value }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? -1
        if (0..<7).contains(days) {
            return weekdayNames[calendar.component(.weekday, from: date) - 1]
        }
        return absoluteText(for: date, now: now)
    }

    /// Month and day, with the year only when it isn't this one: ``displayText(for:format:now:)``
    /// without the weekday shorthand (JS `formatAbsoluteDate`). Each end of a
    /// range is written this way: "Tuesday" names a different date every week
    /// it is read, which a single answer can carry and a span cannot.
    public static func absoluteText(for date: Date, format: String? = nil, now: Date = Date()) -> String {
        if let format, let value = DateValueFormat.text(for: date, format: format) { return value }
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let text = "\(monthName(parts.month ?? 0)) \(parts.day ?? 0)"
        return parts.year == calendar.component(.year, from: now) ? text : "\(text) \(parts.year ?? 0)"
    }

    /// "March 2026" — the calendar's header.
    public static func monthLabel(for view: DateMonthView) -> String {
        "\(monthName(view.month)) \(view.year)"
    }

    /// Inverse of ``displayText(for:format:now:)``, so the calendar can re-open
    /// on the month a completed date param already holds. Reads all three
    /// committed shapes; `nil` for anything else, and the caller falls back to
    /// the current month (JS `parseDate`).
    ///
    /// Deliberately relative, like the sentence it reads: a weekday name is
    /// its one date in the next seven days counted from `now`, so once the
    /// picked Tuesday has passed, re-editing marks the Tuesday the sentence
    /// names *now* — what the user re-reading it, and the server, take it to
    /// mean. A year-less "March 23" is this year.
    public static func date(fromDisplayText text: String?, format: String? = nil, now: Date = Date()) -> Date? {
        if let format {
            return text.flatMap { DateValueFormat.date(from: $0, format: format) }
        }
        guard let text else { return nil }
        let parts = text.split(whereSeparator: \.isWhitespace)
        if parts.count == 1,
           let weekday = weekdayNames.firstIndex(where: { $0.lowercased() == parts[0].lowercased() }) {
            let today = calendar.startOfDay(for: now)
            let delta = (weekday + 1 - calendar.component(.weekday, from: today) + 7) % 7
            return calendar.date(byAdding: .day, value: delta, to: today)
        }
        guard parts.count == 2 || parts.count == 3,
              let month = monthNumber(named: parts[0]),
              let day = digits(parts[1], count: 1...2) else {
            return nil
        }
        let year: Int
        if parts.count == 3 {
            guard let written = digits(parts[2], count: 4...4) else { return nil }
            year = written
        } else {
            year = calendar.component(.year, from: now)
        }

        let components = DateComponents(year: year, month: month, day: day)
        // Rejects overflow like "February 31 2026", which `Calendar` would
        // otherwise roll forward into March rather than refusing.
        guard components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    /// The `YYYY-MM-DD` a completed date param already holds, so the calendar
    /// can mark that cell as the current answer while it is re-edited.
    public static func isoString(fromDisplayText text: String?, format: String? = nil) -> String? {
        date(fromDisplayText: text, format: format).map(isoString(from:))
    }

    // MARK: - Month math

    /// The month `date` falls in.
    public static func monthView(of date: Date) -> DateMonthView {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return DateMonthView(year: parts.year ?? 0, month: parts.month ?? 1)
    }

    /// The month containing "now".
    public static func currentMonthView() -> DateMonthView {
        monthView(of: Date())
    }

    /// Steps `view` by whole months, rolling the year over at either end.
    public static func monthView(_ view: DateMonthView, addingMonths delta: Int) -> DateMonthView {
        guard let first = firstOfMonth(view),
              let moved = calendar.date(byAdding: .month, value: delta, to: first) else {
            return view
        }
        return monthView(of: moved)
    }

    // MARK: - Cells

    /// A month laid out as options: leading blanks so the 1st sits under its
    /// weekday, one cell per day, then trailing blanks to complete the last
    /// week. Always a whole number of ``columnCount``-cell rows.
    ///
    /// Each day cell's ``SuggestionOption/text`` is the committed value
    /// ("Tuesday", "March 23", "March 23 2027"), **not** the number it paints: selection commits
    /// `text` verbatim, so the value has to live there. The renderer reads
    /// ``dayMetadataKey`` for the "23" it draws.
    public static func options(
        for view: DateMonthView, parameter: String? = nil, format: String? = nil, now: Date = Date()
    ) -> [SuggestionOption] {
        guard let first = firstOfMonth(view),
              let days = calendar.range(of: .day, in: .month, for: first) else {
            return []
        }

        // `weekday` is 1 = Sunday in the Gregorian calendar regardless of the
        // locale's first-day-of-week, which is what makes the grid Sunday-first.
        let lead = calendar.component(.weekday, from: first) - 1
        var cells = [SuggestionOption](repeating: blankCell, count: max(0, lead))

        for day in days {
            guard let date = calendar.date(from: DateComponents(year: view.year, month: view.month, day: day)) else {
                continue
            }
            cells.append(SuggestionOption(
                text: displayText(for: date, format: format, now: now),
                parameter: parameter,
                isTappable: true,
                metadata: .object([
                    isoMetadataKey: .string(isoString(from: date)),
                    dayMetadataKey: .int(day)
                ])
            ))
        }

        while !cells.count.isMultiple(of: columnCount) {
            cells.append(blankCell)
        }
        return cells
    }

    /// A cell's `YYYY-MM-DD`, or `nil` when it is padding.
    public static func iso(of option: SuggestionOption?) -> String? {
        option?.metadata?[isoMetadataKey]?.stringValue
    }

    /// A cell's day-of-month, or `nil` when it is padding.
    public static func day(of option: SuggestionOption?) -> Int? {
        option?.metadata?[dayMetadataKey]?.intValue
    }

    // MARK: - Helpers

    /// Padding for the days before the 1st and after the last. Non-tappable,
    /// so navigation and taps skip it, but structural: it is what puts the 1st
    /// under the right weekday.
    private static var blankCell: SuggestionOption {
        SuggestionOption(text: "", isTappable: false)
    }

    private static func firstOfMonth(_ view: DateMonthView) -> Date? {
        calendar.date(from: DateComponents(year: view.year, month: view.month, day: 1))
    }

    private static func monthName(_ month: Int) -> String {
        guard month >= 1, month <= monthNames.count else { return "" }
        return monthNames[month - 1]
    }

    /// Two-digit form of a month or day, so `YYYY-MM-DD` sorts as text.
    private static func padded(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// 1-based month number for an English month name, case-insensitively.
    private static func monthNumber(named name: Substring) -> Int? {
        let lowered = name.lowercased()
        return monthNames.firstIndex { $0.lowercased() == lowered }.map { $0 + 1 }
    }

    /// `text` as a number, but only when it is exactly `count` ASCII digits —
    /// so "3" and "03" parse as a day while "2026-03" or "٣" do not.
    private static func digits(_ text: Substring, count: ClosedRange<Int>) -> Int? {
        guard count.contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return Int(text)
    }
}
