import Foundation

/// Best-effort reading of a date written in a user's own words.
///
/// The server identifies a span of the query as a date and returns the literal
/// text the user wrote — not a normalized value — so "september 5th", "5 Sep"
/// and "09/05" all arrive as-is. This turns what it can into a `YYYY-MM-DD`,
/// which is what lets a calendar open on the right month with that day already
/// marked.
///
/// **Answering `nil` is a normal outcome, not a failure.** It costs only the
/// pre-selection: a calendar still opens, on the current month with nothing
/// marked, and whatever the user picks replaces the span with the SDK's own
/// canonical text either way. So the committed answer is correct whether or
/// not the original text could be read.
///
/// Deliberately conservative — it answers `nil` rather than guess, because a
/// wrong date sitting pre-selected is worse than no pre-selection. A user who
/// doesn't notice it commits the wrong answer; an empty calendar just asks
/// them to pick.
///
/// Ported from the JS SDK's `packages/vanilla/src/date/looseDate.ts`.
///
/// Internal on purpose. The JS package exports its equivalent, but a JS barrel
/// export is a convention while a Swift `public` under
/// `-enable-library-evolution` is a permanent binary contract, and nothing
/// outside this module reads dates this way — ``DateFormat`` is the only
/// caller. ``DateGrid`` next door is public because the UIKit datepicker
/// genuinely needs it across a module boundary; this has no such consumer.
enum LooseDate {

    // MARK: - Parsing

    /// The `YYYY-MM-DD` for a date the user typed however they liked, or `nil`
    /// when it can't be read with confidence.
    ///
    /// Handles, in order: ISO; a month name with a day either side of it, with
    /// or without an ordinal suffix or a year; and a numeric pair where only
    /// one reading is possible (`13/05` can only be day-first, since 13 is not
    /// a month).
    ///
    /// Deliberately **not** handled:
    /// - A numeric pair where both numbers are 12 or under. `09/05` is
    ///   September 5th to an American and May 9th to everyone else, and
    ///   nothing in the response says which — so it answers `nil` rather than
    ///   pick a side.
    /// - Relative phrases ("tomorrow", "next friday"). Readable in principle,
    ///   but they depend on a reference the user may not share with the
    ///   server, and getting them subtly wrong is the expensive kind of wrong.
    ///
    /// - Parameters:
    ///   - text: The date as the user wrote it.
    ///   - today: Reference point for resolving a date written without a year.
    ///     Defaults to now; injected by tests so the year rule is pinnable.
    /// - Returns: `YYYY-MM-DD` in the user's own time zone, or `nil`.
    static func parse(_ text: String?, today: Date = Date()) -> String? {
        guard let text else { return nil }
        // Every reader below needs a number: an ISO triple, a day beside a
        // month name, or a numeric pair. Text with no digit in it cannot
        // produce an answer, so it is refused before `normalize` allocates.
        // Purely a fast path — it changes no result, and it matters because
        // `DateFormat.resolve` runs this over a suggestion's whole option
        // list on the render path.
        guard text.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return nil }

        // Checked before `normalize`, which drops the suffix this needs:
        // "the 1st" is a day of the month, "1" alone is not.
        if let day = dayOnlyOrdinal(text) {
            return nextDayOfMonth(day, today: today).map(DateGrid.isoString(from:))
        }
        if let iso = parseISO(normalized) { return iso }
        if let named = parseMonthName(normalized, today: today) { return named }
        return parseNumericPair(normalized, today: today)
    }

    // MARK: - Day of the month alone

    /// The day in "the 1st", "on the 1st", "1st", or `nil` for anything else.
    ///
    /// The ordinal suffix is required: a bare "1" could be anything. A day
    /// past 31 ("the 233rd", usually a dictation slip) is refused rather
    /// than read as some other date.
    static func dayOnlyOrdinal(_ text: String) -> Int? {
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if let first = words.first, first == "on" || first == "from" { words.removeFirst() }
        if words.first == "the" { words.removeFirst() }
        guard words.count == 1, let word = words.first, word.count >= 3 else { return nil }
        guard ordinalSuffixes.contains(String(word.suffix(2))),
              let day = digits(String(word.dropLast(2)), count: 1...2),
              (1...31).contains(day) else {
            return nil
        }
        return day
    }

    /// The next date, today included, that falls on `day` of its month.
    ///
    /// Months too short for the day are skipped: "the 31st" in November is
    /// December 31st, "the 30th" in January is March 30th.
    private static func nextDayOfMonth(_ day: Int, today: Date) -> Date? {
        let calendar = DateGrid.calendar
        let startOfToday = calendar.startOfDay(for: today)
        let year = calendar.component(.year, from: today)
        let month = calendar.component(.month, from: today)
        // Every day from 1 to 31 falls within any 12 months in a row.
        for offset in 0..<13 {
            let total = month - 1 + offset
            guard let date = exactDate(year: year + total / 12, month: total % 12 + 1, day: day) else { continue }
            if date >= startOfToday { return date }
        }
        return nil
    }

    // MARK: - Normalization

    /// Lower-cases, trims, drops ordinal suffixes and collapses runs of
    /// whitespace, so every reader below sees one shape.
    private static func normalize(_ text: String) -> String {
        dropOrdinals(text.lowercased())
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static let ordinalSuffixes: Set<String> = ["st", "nd", "rd", "th"]

    /// Strips the ordinal suffix off "5th" / "1st" so the day reads as a
    /// number.
    ///
    /// Only when the suffix *closes* the number: "1st" loses it, "1style"
    /// keeps it. Without that boundary check a word like "21stcentury" would
    /// be silently rewritten.
    private static func dropOrdinals(_ text: String) -> String {
        var result = ""
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            result.append(character)
            index = text.index(after: index)

            guard character.isASCII, character.isNumber,
                  let suffixEnd = text.index(index, offsetBy: 2, limitedBy: text.endIndex),
                  ordinalSuffixes.contains(String(text[index..<suffixEnd])) else {
                continue
            }
            // A letter or digit straight after means this was never a suffix.
            let following = suffixEnd < text.endIndex ? text[suffixEnd] : " "
            guard !(following.isASCII && (following.isLetter || following.isNumber)) else { continue }
            index = suffixEnd
        }
        return result
    }

    // MARK: - Readers

    /// `2026-03-05`, and the unpadded `2026-3-5` the same regex accepts in JS.
    private static func parseISO(_ text: String) -> String? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              let year = digits(parts[0], count: 4...4),
              let month = digits(parts[1], count: 1...2),
              let day = digits(parts[2], count: 1...2),
              let date = exactDate(year: year, month: month, day: day) else {
            return nil
        }
        return DateGrid.isoString(from: date)
    }

    /// "september 5", "sep 5 2026", "September 5, 2026", "5 september",
    /// "5 of September 2026".
    private static func parseMonthName(_ text: String, today: Date) -> String? {
        var tokens = text.split(separator: " ").map(String.init)
        // "5 of September" — the filler word carries nothing.
        if tokens.count > 2, tokens[1] == "of" { tokens.remove(at: 1) }
        guard tokens.count == 2 || tokens.count == 3 else { return nil }

        var year: Int?
        if tokens.count == 3 {
            // A year that isn't four digits is its own ambiguity, and refusing
            // here rather than falling through is what stops "sep 5 26" being
            // read as some other shape.
            guard let parsed = digits(tokens[2], count: 4...4) else { return nil }
            year = parsed
        }

        if let month = monthNumber(tokens[0]), let day = dayNumber(tokens[1]) {
            return fromParts(month: month, day: day, year: year, today: today)
        }
        if let day = dayNumber(tokens[0]), let month = monthNumber(tokens[1]) {
            return fromParts(month: month, day: day, year: year, today: today)
        }
        return nil
    }

    private static let numericSeparators: Set<Character> = ["/", "-", "."]

    /// A numeric pair, with or without a year. Only resolvable when one of the
    /// two numbers is too large to be a month.
    private static func parseNumericPair(_ text: String, today: Date) -> String? {
        let parts = text.split(whereSeparator: { numericSeparators.contains($0) }).map(String.init)
        guard parts.count == 2 || parts.count == 3,
              let first = digits(parts[0], count: 1...2),
              let second = digits(parts[1], count: 1...2) else {
            return nil
        }

        var year: Int?
        if parts.count == 3 {
            // A two-digit year is its own ambiguity ("05" — 1905? 2005? 2105?),
            // so it is refused for the same reason an ambiguous pair is.
            guard let parsed = digits(parts[2], count: 4...4) else { return nil }
            year = parsed
        }

        if first > 12, second <= 12 {
            return fromParts(month: second, day: first, year: year, today: today)
        }
        if second > 12, first <= 12 {
            return fromParts(month: first, day: second, year: year, today: today)
        }
        // Both plausible as months — ambiguous, see the doc comment on `parse`.
        return nil
    }

    // MARK: - Assembly

    private static func fromParts(month: Int, day: Int, year: Int?, today: Date) -> String? {
        let date: Date?
        if let year {
            date = exactDate(year: year, month: month, day: day)
        } else {
            date = nextOccurrence(month: month, day: day, today: today)
        }
        return date.map(DateGrid.isoString(from:))
    }

    /// Resolves a month/day with no year to the **next** occurrence.
    ///
    /// Someone writing "september 5th" in October means next September, not
    /// one eleven months gone. Anchoring to the year in progress would open
    /// the calendar on a month the user can't have meant.
    ///
    /// Only this year and the next are tried, so "February 29" written during
    /// a run of non-leap years answers `nil` rather than skipping ahead to the
    /// next leap year. Deliberate, and the same trade as everywhere here:
    /// refusing costs the pre-selection, guessing three years forward would
    /// put a date on screen nobody asked for.
    private static func nextOccurrence(month: Int, day: Int, today: Date) -> Date? {
        let calendar = DateGrid.calendar
        let currentYear = calendar.component(.year, from: today)
        guard let thisYear = exactDate(year: currentYear, month: month, day: day) else { return nil }
        if thisYear >= calendar.startOfDay(for: today) { return thisYear }
        return exactDate(year: currentYear + 1, month: month, day: day)
    }

    /// Builds a date from explicit parts, rejecting overflow like February 31
    /// — which `Calendar` would otherwise roll forward into March.
    private static func exactDate(year: Int, month: Int, day: Int) -> Date? {
        let components = DateComponents(year: year, month: month, day: day)
        guard components.isValidDate(in: DateGrid.calendar) else { return nil }
        return DateGrid.calendar.date(from: components)
    }

    // MARK: - Token helpers

    /// 1-based month number for a month named in full or abbreviated ("sep",
    /// "sept.", "September").
    ///
    /// Three letters is the shortest unambiguous abbreviation ("mar" is March
    /// and never May; "jun"/"jul" separate cleanly). Two would make "ma" and
    /// "ju" coin-flips, so they are refused rather than guessed.
    private static func monthNumber(_ token: String) -> Int? {
        let word = stripTrailingPunctuation(token)
        guard word.count >= 3, word.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        // `DateGrid.monthNames` is capitalised for display, so both sides are
        // lowered here — comparing against the raw names matches nothing.
        let index = DateGrid.monthNames.firstIndex { $0.lowercased().hasPrefix(word) }
        return index.map { $0 + 1 }
    }

    /// Day-of-month from a token that may carry the comma of "September 5, 2026".
    private static func dayNumber(_ token: String) -> Int? {
        digits(stripTrailingPunctuation(token), count: 1...2)
    }

    private static func stripTrailingPunctuation(_ token: String) -> String {
        guard let last = token.last, last == "." || last == "," else { return token }
        return String(token.dropLast())
    }

    /// `text` as a number, but only when it is exactly `count` ASCII digits —
    /// so "3" and "03" parse as a day while "2026-03" and "٣" do not.
    private static func digits(_ text: String, count: ClosedRange<Int>) -> Int? {
        guard count.contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        return Int(text)
    }
}
