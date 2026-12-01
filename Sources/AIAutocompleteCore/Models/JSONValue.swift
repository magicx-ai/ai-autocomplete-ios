import Foundation

/// Type-erased JSON value used for free-form metadata fields (e.g.
/// ``SuggestionOption/metadata``). Encodes/decodes losslessly against any
/// JSON produced by `JSONSerialization`. Object values support subscript
/// and dynamic-member access:
///
/// ```swift
/// let value: JSONValue = .object(["id": .int(42)])
/// value["id"]?.intValue   // subscript
/// value.id?.intValue      // dynamic member — equivalent
/// ```
@dynamicMemberLookup
public enum JSONValue: Codable, Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
            return
        }

        if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
            return
        }

        if let int = try? container.decode(Int.self) {
            self = .int(int)
            return
        }

        if let double = try? container.decode(Double.self) {
            self = .double(double)
            return
        }

        if let string = try? container.decode(String.self) {
            self = .string(string)
            return
        }

        if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
            return
        }

        if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
            return
        }

        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "JSONValue could not decode value as any supported JSON type."
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}

// MARK: - Convenience accessors

extension JSONValue {
    /// Byte count of this value exactly as the SDK puts it on the wire —
    /// compact UTF-8 JSON from the same encoder `DefaultAutocompleteClient`
    /// uses for the request body, so no whitespace, non-ASCII kept literal
    /// rather than `\uXXXX`-escaped (2–4 bytes a character: 3 for most
    /// CJK/Hangul, 4 for emoji), and `/` escaped as `\/` (2 bytes). That is the measure the server's `additional_context`
    /// cap applies; compare against
    /// ``AutocompleteRequest/maxAdditionalContextBytes``.
    ///
    /// Returns `Int.max` for a value that cannot be encoded at all — a
    /// `.double` holding NaN or ±infinity, which JSON has no representation
    /// for and which would make the whole request fail with
    /// ``AIAutocompleteError/encoding(_:)`` — so such a value always reads as
    /// over the cap rather than as "fits".
    public var compactUTF8ByteCount: Int {
        (try? DefaultAutocompleteClient.makeEncoder().encode(self).count) ?? Int.max
    }

    /// String payload, or `nil` if this is not a `.string`.
    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// Integer payload, or `nil` if this is not an `.int`.
    public var intValue: Int? {
        if case .int(let value) = self { return value }
        return nil
    }

    /// Returns the value for both `.double` and `.int` — JSON has no
    /// integer/float distinction at the wire.
    public var doubleValue: Double? {
        switch self {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return nil
        }
    }

    /// Boolean payload, or `nil` if this is not a `.bool`.
    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    /// Array payload, or `nil` if this is not an `.array`.
    public var arrayValue: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    /// Object payload, or `nil` if this is not an `.object`.
    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    /// `true` when this value is `.null`.
    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    /// `.object` lookup; `nil` for non-objects or missing keys.
    public subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    /// `.array` lookup; `nil` for non-arrays or out-of-bounds indices.
    public subscript(index: Int) -> JSONValue? {
        guard case .array(let array) = self, array.indices.contains(index) else {
            return nil
        }
        return array[index]
    }

    /// Equivalent to subscript-by-key — `value.foo` is `value["foo"]`.
    public subscript(dynamicMember key: String) -> JSONValue? {
        self[key]
    }
}
