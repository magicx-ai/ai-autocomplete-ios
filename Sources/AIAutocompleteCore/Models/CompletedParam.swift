import Foundation

// Wire / client pair for a filled-in param. `CompletedParamState`
// collapses to `CompletedParam` at encoding time. Co-located because the
// mapping is closed.

// MARK: - CompletedParam (wire)

/// Filled-in suggestion parameter sent to the server.
public struct CompletedParam: Codable, Sendable, Equatable {
    /// Placeholder token (e.g. `"{{TASK_1}}"`) this param fills.
    public let placeholder: String

    /// Suggestion `parameter` this param came from.
    public let parameter: String

    /// User-visible text. `nil` when `maskCompletedText` is on — server
    /// receives placeholder and type but text is withheld.
    public let text: String?

    private enum CodingKeys: String, CodingKey {
        case placeholder, parameter, text
    }

    public init(placeholder: String, parameter: String, text: String?) {
        self.placeholder = placeholder
        self.parameter = parameter
        self.text = text
    }
}

// MARK: - CompletedParamState (client)

/// Client-side state for a completed param. Superset of ``CompletedParam``:
/// adds stable identity, source-suggestion metadata for re-edit, the cached
/// option list, and what the picked option looked like (its picture). `text` is
/// non-optional here; masking happens at wire-encoding time.
public struct CompletedParamState: Identifiable, Sendable, Equatable {
    /// Stable identity for diffing and `editingParam` targeting.
    public let id: UUID

    /// Placeholder token (e.g. `"{{TASK_1}}"`) this param fills.
    public let placeholder: String

    /// Suggestion `parameter` this param came from.
    public let parameter: String

    /// User-visible text.
    public let text: String

    /// Catalog value of the selected option, when different from its label.
    public let value: String?

    /// Source suggestion's `parameter` — used by re-edit.
    public let suggestionParameter: String

    /// Source suggestion's `text` — used by re-edit.
    public let suggestionPlaceholder: String

    /// Cached options from the source suggestion. Re-edit shows these
    /// without re-fetching.
    public let options: [SuggestionOption]

    /// Free-form metadata carried over from the selected option.
    public let metadata: JSONValue?

    /// Source suggestion's declared value type, preserved for re-edit.
    public let type: SuggestionType?

    /// Client-only identity shared by the values of one multi_select answer.
    /// Each value is its own wire entry; the input shows them as one chip,
    /// which is removed whole and never opens for re-edit. `nil` otherwise.
    public let group: UUID?

    /// The picked option's ``SuggestionOption/icon``, carried over so the
    /// completed chip in the input can draw the same glyph its option row did.
    /// `nil` when the option had none (calendar days never do) or when a
    /// consumer restores params itself.
    public let icon: String?

    /// The picked option's ``SuggestionOption/iconSvg``, carried over for the
    /// same reason as ``icon``. Not drawn by the bundled views — see
    /// ``SuggestionOption/iconSvg`` for why.
    public let iconSvg: String?

    /// The picked option's ``SuggestionOption/imageURL``, carried over so
    /// whatever draws this param can show the same picture its option row did.
    /// `nil` when the option carried none, when the answer came from a
    /// calendar, or when the param was minted from typed text rather than a
    /// pick.
    ///
    /// Resolve it for display the way the option rows do — through
    /// ``SuggestionOption/imageSource(from:)``, which accepts only an
    /// `http(s)` URL with a host.
    public let imageURL: String?

    public init(
        id: UUID = UUID(),
        placeholder: String,
        parameter: String,
        text: String,
        suggestionParameter: String,
        suggestionPlaceholder: String,
        options: [SuggestionOption],
        metadata: JSONValue? = nil,
        type: SuggestionType? = nil,
        value: String? = nil,
        group: UUID? = nil,
        icon: String? = nil,
        iconSvg: String? = nil,
        imageURL: String? = nil
    ) {
        self.id = id
        self.placeholder = placeholder
        self.parameter = parameter
        self.text = text
        self.suggestionParameter = suggestionParameter
        self.suggestionPlaceholder = suggestionPlaceholder
        self.options = options
        self.metadata = metadata
        self.type = type
        self.value = value.flatMap { $0.isEmpty ? nil : $0 }
        self.group = group
        self.icon = icon
        self.iconSvg = iconSvg
        self.imageURL = imageURL
    }

    /// This param with `options` cached in place of its own, every other field
    /// (identity included) kept. A re-edit's consumer answer lands here.
    func replacingOptions(_ options: [SuggestionOption]) -> CompletedParamState {
        CompletedParamState(
            id: id, placeholder: placeholder, parameter: parameter, text: text,
            suggestionParameter: suggestionParameter, suggestionPlaceholder: suggestionPlaceholder,
            options: options, metadata: metadata, type: type, value: value, group: group,
            icon: icon, iconSvg: iconSvg, imageURL: imageURL
        )
    }
}
