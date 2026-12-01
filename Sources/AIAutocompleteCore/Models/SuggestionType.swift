import Foundation

/// The server-declared value type and formatting of a suggestion's parameter.
public struct SuggestionType: Codable, Sendable, Equatable {
    /// Value kind, such as `date` or `date_range`. Future kinds remain decodable.
    public let kind: String

    /// Format of date values, such as `DD/MM/YYYY`.
    public let dateFormat: String?

    /// Exact text joining the two dates of a range, spaces included.
    public let separator: String?

    /// Unit reserved for numeric value types.
    public let unit: String?

    /// The kind of a suggestion whose options complete the word being typed.
    public static let traditionalAutocompleteKind = "traditional_autocomplete"

    /// The kind of a question answered by picking several options at once.
    public static let multiSelectKind = "multi_select"

    /// Creates a value-type descriptor.
    public init(kind: String, dateFormat: String? = nil, separator: String? = nil, unit: String? = nil) {
        self.kind = kind
        self.dateFormat = dateFormat
        self.separator = separator
        self.unit = unit
    }

    private enum CodingKeys: String, CodingKey {
        case kind, dateFormat, separator, unit
    }
}
