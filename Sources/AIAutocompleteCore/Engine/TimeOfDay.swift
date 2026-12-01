import Foundation

// Time-of-day helpers for the time wheel. Ported from the JS SDK's
// `time/time.ts`.
//
// A time is carried as minutes since midnight (0–1439) everywhere inside the
// SDK. It is turned into text only at the edges: the committed answer is
// written the way a person would write it ("7:30 PM"), always in English like
// the datepicker's committed dates, so the value a consumer receives has one
// vocabulary everywhere. The exact value rides along on the completed param's
// `metadata` as `HH:MM` under ``TimeOfDay/metadataKey``, so nobody has to parse
// the prose back.

/// What the time wheel shows for the active time pill.
///
/// An untouched wheel is only a suggestion, so committing from the keyboard
/// still means "submit"; a touched one is an answer in progress.
public struct TimeView: Sendable, Equatable {

    /// The time on the wheel, as minutes since midnight (0–1439), always on
    /// the wheel's ``TimeOfDay/stepMinutes`` grid.
    public let minutes: Int

    /// Whether the user has moved the wheel off its suggested starting time.
    public let isTouched: Bool

    /// Creates a time view.
    public init(minutes: Int, isTouched: Bool) {
        self.minutes = minutes
        self.isTouched = isTouched
    }
}

/// A wheel turn, tagged with the pill it was made for — the time-wheel
/// counterpart of `DateViewSelection`. A stale key is ignored, so the next time
/// pill opens on its own starting time.
struct TimeDraft: Sendable, Equatable {
    let minutes: Int
    let key: String
}

/// Pure time-of-day helpers shared by the controller and the wheel.
public enum TimeOfDay {

    /// `metadata` key holding a committed time as 24-hour `HH:MM`.
    public static let metadataKey = "aiaTime"

    /// The minute wheel's step. A time between steps snaps to the nearest one.
    public static let stepMinutes = 5

    static let minutesPerDay = 24 * 60

    /// `minutes` folded onto the clock (0–1439), wrapping both ways.
    static func wrap(_ minutes: Int) -> Int {
        ((minutes % minutesPerDay) + minutesPerDay) % minutesPerDay
    }

    /// Rounded to the wheel's step, wrapping 11:58 PM to 12:00 AM.
    static func snap(_ minutes: Int) -> Int {
        let steps = (Double(minutes) / Double(stepMinutes)).rounded()
        return wrap(Int(steps) * stepMinutes)
    }

    /// "7:30 PM", "12:05 AM".
    static func displayText(minutes: Int) -> String {
        let clock = wrap(minutes)
        let hour24 = clock / 60
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        let period = hour24 < 12 ? "AM" : "PM"
        return "\(hour12):\(twoDigits(clock % 60)) \(period)"
    }

    /// 24-hour `HH:MM` — the exact value stored under ``metadataKey``.
    static func isoText(minutes: Int) -> String {
        let clock = wrap(minutes)
        return "\(twoDigits(clock / 60)):\(twoDigits(clock % 60))"
    }

    /// Times written as a word rather than digits.
    private static let namedTimes: [String: Int] = ["noon": 12 * 60, "midday": 12 * 60, "midnight": 0]

    private static func twoDigits(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// Reads a time a person or a server wrote: "7 PM", "7:30pm",
    /// "7:30 p.m.", "19:30", "noon", "midnight". `nil` for anything else —
    /// never a guess, so "7" alone (morning or evening?) is `nil`.
    static func parse(_ text: String?) -> Int? {
        guard let text else { return nil }
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let named = namedTimes[lowered] { return named }

        var reader = TimeTextReader(lowered)
        guard let hour = reader.number(maxDigits: 2) else { return nil }
        var minute: Int?
        if reader.take(":") {
            guard let digits = reader.number(maxDigits: 2), digits.count == 2 else { return nil }
            minute = digits.value
        }

        // "19:30" — a 24-hour time needs its minutes; "7" alone is a guess.
        if reader.isAtEnd {
            guard let minute, hour.value <= 23, minute <= 59 else { return nil }
            return hour.value * 60 + minute
        }

        guard let isMorning = reader.meridiem() else { return nil }

        let minutes = minute ?? 0
        guard (1...12).contains(hour.value), minutes <= 59 else { return nil }
        return wrap((hour.value % 12 + (isMorning ? 0 : 12)) * 60 + minutes)
    }

    /// The time the wheel opens on, snapped to its step:
    ///
    /// 1. the answer being re-edited, so changing it starts from what it says;
    /// 2. else the middle of the times the server suggested — it still sends
    ///    some for a time parameter ("6 PM", "7 PM", "8 PM"), and they say
    ///    where in the day the question lives;
    /// 3. else the next whole hour.
    static func initial(editingText: String?, options: [SuggestionOption], now: Date = Date()) -> Int {
        if let editing = parse(editingText) { return snap(editing) }

        let suggested = options.filter(\.isTappable).compactMap { parse($0.text) }
        if !suggested.isEmpty { return snap(suggested[(suggested.count - 1) / 2]) }

        let hour = Calendar.current.component(.hour, from: now)
        return wrap((hour + 1) * 60)
    }

    /// The option a committed time is answered with. It goes through the same
    /// `selectOption` path as a tapped option, so re-edit, telemetry and the
    /// follow-up request behave exactly as they do for any other answer.
    static func option(minutes: Int, parameter: String?) -> SuggestionOption {
        SuggestionOption(
            text: displayText(minutes: minutes),
            parameter: parameter,
            isTappable: true,
            metadata: .object([metadataKey: .string(isoText(minutes: minutes))])
        )
    }
}

/// A forward-only cursor over a lowercased time string, used by
/// ``TimeOfDay/parse(_:)`` in place of a regular expression.
private struct TimeTextReader {
    private let characters: [Character]
    private var position = 0

    init(_ text: String) {
        characters = Array(text)
    }

    var isAtEnd: Bool { position >= characters.count }

    /// Consumes `character` if it is next.
    mutating func take(_ character: Character) -> Bool {
        guard !isAtEnd, characters[position] == character else { return false }
        position += 1
        return true
    }

    mutating func skipWhitespace() {
        while !isAtEnd, characters[position].isWhitespace {
            position += 1
        }
    }

    /// Reads the rest of the text as "am", "a.m.", "pm" or "p.m." (after
    /// optional whitespace). `true` for morning, `false` for evening, `nil`
    /// when anything else is left.
    mutating func meridiem() -> Bool? {
        skipWhitespace()
        let isMorning: Bool
        if take("a") {
            isMorning = true
        } else if take("p") {
            isMorning = false
        } else {
            return nil
        }
        _ = take(".")
        skipWhitespace()
        _ = take("m")
        _ = take(".")
        return isAtEnd ? isMorning : nil
    }

    /// Reads up to `maxDigits` ASCII digits. `nil` when none are next.
    mutating func number(maxDigits: Int) -> (value: Int, count: Int)? {
        var value = 0
        var count = 0
        while count < maxDigits, !isAtEnd, characters[position].isASCII,
              let digit = characters[position].wholeNumberValue {
            value = value * 10 + digit
            count += 1
            position += 1
        }
        return count > 0 ? (value, count) : nil
    }
}
