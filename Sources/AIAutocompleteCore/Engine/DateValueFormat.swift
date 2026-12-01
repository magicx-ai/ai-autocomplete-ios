import Foundation

/// Fixed-width date formats accepted by the server's parameter settings.
enum DateValueFormat {
    private static let layouts: [String: String] = [
        "YYYY-MM-DD": "yyyy-MM-dd", "YYYY-MM": "yyyy-MM", "YYYY": "yyyy",
        "DD/MM/YYYY": "dd/MM/yyyy", "MM/DD/YYYY": "MM/dd/yyyy",
        "DD-MM-YYYY": "dd-MM-yyyy", "MM-DD-YYYY": "MM-dd-yyyy"
    ]

    private static let formatterCache = FormatterCache()

    // The lock protects both the bounded cache and every formatter operation,
    // including time-zone changes. Mutable formatters never escape the lock.
    private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var formatters: [String: DateFormatter] = [:]

        func withFormatter<Value>(
            format: String, timeZone: TimeZone, _ operation: (DateFormatter) -> Value?
        ) -> Value? {
            guard let layout = DateValueFormat.layouts[format] else { return nil }
            return lock.withLock {
                let formatter: DateFormatter
                if let cached = formatters[format] {
                    formatter = cached
                    if formatter.timeZone != timeZone {
                        configureCalendar(formatter, timeZone: timeZone)
                    }
                } else {
                    formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = layout
                    formatter.isLenient = false
                    configureCalendar(formatter, timeZone: timeZone)
                    formatters[format] = formatter
                }
                return operation(formatter)
            }
        }

        private func configureCalendar(_ formatter: DateFormatter, timeZone: TimeZone) {
            var calendar = DateGrid.calendar
            calendar.timeZone = timeZone
            formatter.calendar = calendar
            formatter.timeZone = timeZone
            formatter.defaultDate = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1))
        }
    }

    static func text(for date: Date, format: String, timeZone: TimeZone = .current) -> String? {
        formatterCache.withFormatter(format: format, timeZone: timeZone) { $0.string(from: date) }
    }

    static func date(from text: String, format: String, timeZone: TimeZone = .current) -> Date? {
        formatterCache.withFormatter(format: format, timeZone: timeZone) { formatter in
            guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }
            return date
        }
    }

    static func range(from text: String, type: SuggestionType?) -> (Date, Date)? {
        let separator = type?.separator ?? " - "
        guard !separator.isEmpty else { return nil }
        let parts = text.components(separatedBy: separator)
        // A dash may also be part of each date. Try every split and require
        // both sides to parse strictly using the declared format.
        guard parts.count >= 2 else { return nil }
        for split in 1..<parts.count {
            let left = parts[..<split].joined(separator: separator)
            let right = parts[split...].joined(separator: separator)
            if let start = DateGrid.date(fromDisplayText: left, format: type?.dateFormat),
               let end = DateGrid.date(fromDisplayText: right, format: type?.dateFormat), start <= end {
                return (start, end)
            }
        }
        return nil
    }
}
