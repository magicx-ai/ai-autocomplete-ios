import Foundation

/// A token in the server-rendered input timeline.
public struct InputItem: Codable, Sendable, Equatable {
    /// Parameter identified at this position, or a free-text marker.
    public let parameter: String

    /// The literal text at this position.
    public let text: String

    /// Whether this token has been filled in or is still being typed.
    public let state: State

    /// Where this token came from. `nil` on older server versions and on any
    /// token the server doesn't tag — treat as ``Source/selected``.
    public let source: Source?

    /// The date an identified date span states, or the start of a date range,
    /// as `YYYY-MM-DD` in the user's time zone. `nil` when the span states none.
    public let isoDate: String?

    /// The last day of an identified date range, `YYYY-MM-DD`. `nil` while the
    /// range has no end.
    public let isoDateEnd: String?

    /// The value type of the parameter this token was identified as. A span
    /// whose type names a date opens a calendar when tapped; `nil` when the
    /// server sends none.
    public let type: SuggestionType?

    /// Lifecycle state of an ``InputItem``.
    public enum State: String, Codable, Sendable {
        case completed
        // Spell out the wire value — `.convertFromSnakeCase` does not transform
        // enum raw values.
        case inProgress = "in_progress"
        /// A value the user may still be typing (e.g. "San" on the way to
        /// "San Francisco"). It gets no pill and is not echoed as an
        /// identified param; a submit of the same text admits it.
        case needConfirmation = "need_confirmation"
    }

    /// Provenance of an ``InputItem``.
    public enum Source: String, Codable, Sendable {
        /// Echo of a param the client sent up — the user picked it.
        case selected
        /// A span the model inferred from the user's own text.
        case identified
    }

    /// Creates an input token.
    public init(
        parameter: String,
        text: String,
        state: State,
        source: Source? = nil,
        isoDate: String? = nil,
        isoDateEnd: String? = nil,
        type: SuggestionType? = nil
    ) {
        self.parameter = parameter
        self.text = text
        self.state = state
        self.source = source
        self.isoDate = isoDate
        self.isoDateEnd = isoDateEnd
        self.type = type
    }

    /// Decodes an unrecognized `source` to `nil` rather than throwing, so a
    /// server that grows a new provenance value doesn't fail the whole
    /// response. Mirrors React, where `item.source === "identified"` simply
    /// doesn't match an unknown string.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.parameter = try container.decode(String.self, forKey: .parameter)
        self.text = try container.decode(String.self, forKey: .text)
        self.state = try container.decode(State.self, forKey: .state)
        // `try?` already flattens the `String??` that `decodeIfPresent` would
        // otherwise nest, so an absent key and a malformed one both land on nil.
        let rawSource = try? container.decodeIfPresent(String.self, forKey: .source)
        self.source = rawSource.flatMap { Source(rawValue: $0) }
        // A malformed date drops to nil rather than failing the response.
        self.isoDate = try? container.decodeIfPresent(String.self, forKey: .isoDate)
        self.isoDateEnd = try? container.decodeIfPresent(String.self, forKey: .isoDateEnd)
        // Lenient for the same reason: a malformed descriptor degrades to an
        // untyped span (inert when tapped) instead of failing the response.
        self.type = try? container.decodeIfPresent(SuggestionType.self, forKey: .type)
    }

    private enum CodingKeys: String, CodingKey {
        case parameter
        case text
        case state
        case source
        case isoDate
        case isoDateEnd
        case type
    }
}
