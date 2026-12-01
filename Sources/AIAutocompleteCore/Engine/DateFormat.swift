import Foundation

/// How the dropdown lets the user answer a suggestion.
///
/// ``options`` is every option the server has ever sent for that suggestion:
/// pick one, or type to filter them. ``date`` ignores those options entirely
/// and answers with a calendar instead. ``time`` ignores them the same way and
/// answers with the time wheel.
public enum FormatType: String, Codable, Sendable {

    /// Pick one of the suggestion's options, or type to filter them.
    case options

    /// Answer with a calendar date. The suggestion's own options are ignored.
    case date

    /// Answer with two calendar dates.
    case dateRange = "date_range"

    /// Answer with a time of day on the time wheel. The suggestion's own
    /// options are never shown; they only choose where the wheel opens.
    case time

    /// Answer with the server's location search: a search field whose
    /// results are places. Only for a location parameter sent *without*
    /// options; one that comes with options stays ``options``.
    case location

    /// Whether this format is answered by a calendar (one day or a span).
    public var isCalendar: Bool { self == .date || self == .dateRange }

    /// Whether this format is answered by a picker the SDK draws (a calendar,
    /// the time wheel or the location search) rather than by the suggestion's
    /// options.
    ///
    /// The server still sends options for such a pill, so anything that
    /// reasons about options — filtering, exact-match promotion, the request
    /// gates, telemetry — has to ask this first.
    public var isPicker: Bool { self != .options }

    /// Decide how a parameter is answered — from the value type the server
    /// declares on it, and nothing else.
    ///
    /// The server sets `type` on every date and date-range parameter, so one
    /// without it is an option list, whatever its name, options or text look
    /// like. The SDK never guesses: guessing from options once read a
    /// "Ring size" offering "4.75", "7.25" and "8.5" as three dates and
    /// replaced its sizes with a calendar. Unknown kinds use options.
    ///
    /// Takes the descriptor rather than a ``Suggestion`` so re-edit can ask
    /// the same question of a completed param's cached ``CompletedParamState/type``,
    /// and an identified span of its ``IdentifiedParamState/type``.
    ///
    /// - Parameters:
    ///   - declared: The value type the server sent, if any.
    ///   - options: The parameter's own options. Read only for
    ///     `kind: "location"`, which is searched only when it has none.
    /// - Returns: ``date`` for `kind: "date"`, ``dateRange`` for
    ///   `kind: "date_range"`, ``time`` for `kind: "time"`, ``location`` for
    ///   `kind: "location"` without options, else ``options``.
    public static func resolve(declared: SuggestionType?, options: [SuggestionOption]? = nil) -> FormatType {
        switch declared?.kind {
        case "date": return .date
        case "date_range": return .dateRange
        case "time": return .time
        case "location": return (options ?? []).isEmpty ? .location : .options
        default: return .options
        }
    }

    /// ``resolve(declared:)`` for a whole suggestion. `nil` resolves to
    /// ``options``.
    static func resolve(_ suggestion: Suggestion?) -> FormatType {
        resolve(declared: suggestion?.type, options: suggestion?.options)
    }

    /// Split a parameter name into lower-cased words, at separators
    /// (`end_date`, `due-date`, `due date`) and case changes (`endDate`).
    ///
    /// Used only to label a parameter when nothing better is available — it
    /// no longer decides which picker a parameter gets.
    static func tokenize(_ parameter: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var previous: Character?

        for character in parameter {
            guard character.isASCII, character.isLetter || character.isNumber else {
                if !current.isEmpty { tokens.append(current.lowercased()) }
                current = ""
                previous = nil
                continue
            }
            if let previous, character.isUppercase, previous.isLowercase || previous.isNumber {
                tokens.append(current.lowercased())
                current = ""
            }
            current.append(character)
            previous = character
        }

        if !current.isEmpty { tokens.append(current.lowercased()) }
        return tokens
    }
}
