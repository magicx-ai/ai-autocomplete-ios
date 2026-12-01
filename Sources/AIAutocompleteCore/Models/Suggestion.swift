import Foundation

/// A suggestion block. Its parameter may be a general name for mixed options.
public struct Suggestion: Codable, Sendable, Equatable {
    /// Block identifier, also used to look up consumer option overrides.
    public let parameter: String
    /// Display label of the unfilled pill.
    public let text: String
    /// Whether the user must answer this suggestion before submitting.
    public let required: Bool
    /// Server options, each carrying the parameter that selecting it answers.
    public let options: [SuggestionOption]?
    /// Optional server-declared value type and date formatting.
    public let type: SuggestionType?
    /// The joining word or two typed before a date or date range picker's
    /// answer ("from" before "Nov 17"). Typed as plain text, so the completed
    /// param still holds only the answer. A suggestion answered from its
    /// options carries its joining words in their text instead. `nil` on
    /// servers that send none, which then answer exactly as before.
    public let leadIn: String?

    /// How a picked option joins the typed text (`completes_word`). `true`:
    /// the option completes the word being typed, so it replaces the last
    /// typed word. `false`: the option follows the typed text and is appended
    /// as is. `nil` (the server didn't say): typed text the option already
    /// starts with is dropped before it is appended.
    public let completesWord: Bool?

    /// Creates a suggestion block.
    public init(
        parameter: String,
        text: String,
        required: Bool,
        options: [SuggestionOption]?,
        type: SuggestionType? = nil,
        leadIn: String? = nil,
        completesWord: Bool? = nil
    ) {
        self.parameter = parameter
        self.text = text
        self.required = required
        self.options = options
        self.type = type
        self.leadIn = leadIn
        self.completesWord = completesWord
    }

    /// This suggestion with `options` in place of its own and every other field
    /// kept, so an option override can't silently drop a field the server sent.
    func replacingOptions(_ options: [SuggestionOption]?) -> Suggestion {
        Suggestion(
            parameter: parameter, text: text, required: required, options: options,
            type: type, leadIn: leadIn, completesWord: completesWord
        )
    }

    /// True for the suggestion whose options complete the word being typed
    /// (`type.kind == "traditional_autocomplete"`). It heads its options in the
    /// dropdown and is never a pill in the input or a question to skip.
    public var isTraditionalAutocomplete: Bool {
        type?.kind == SuggestionType.traditionalAutocompleteKind
    }

    /// True for a question answered with several options at once
    /// (`type.kind == "multi_select"`): rows toggle a checkbox and Done commits
    /// every pick together. See ``AIAutocompleteController/multiSelectView``.
    public var isMultiSelect: Bool {
        type?.kind == SuggestionType.multiSelectKind
    }

    private enum CodingKeys: String, CodingKey {
        case parameter, text, required, options, type, leadIn, completesWord
    }
}

/// An option inside a suggestion block.
public struct SuggestionOption: Codable, Sendable, Hashable {
    /// Display text inserted into the visible query.
    public let text: String
    /// Parameter answered by this option. Client-created options may omit it.
    public let parameter: String?
    /// Catalog value sent to the server when it differs from the display label.
    public let value: String?
    /// Icon identifier mapped to an asset by the renderer — the UIKit views
    /// resolve it as an SF Symbol name (`UIImage(systemName:)`), and an
    /// unrecognized name renders no icon. When ``iconSvg`` is also set this is
    /// that icon's *name* (an identifier such as `"apple"` from the server's
    /// own icon set).
    public let icon: String?
    /// Inline SVG markup for the option's icon (`icon_svg` on the wire), drawn
    /// by the web SDK before the option's text.
    ///
    /// Carried through the model — onto ``CompletedParamState/iconSvg`` when
    /// the option is picked — but **not rendered** by the bundled iOS views:
    /// UIKit has no SVG rasterizer and the SDK ships zero dependencies, so the
    /// native surfaces draw ``icon`` as an SF Symbol instead. Exposed so a
    /// consumer with its own SVG renderer can draw the server's glyph.
    public let iconSvg: String?
    /// URL of a picture for the option — the image of the best-matching
    /// catalog item offering it. Present only when the server includes
    /// pictures for the catalog being searched; absent otherwise. The built-in
    /// dropdown draws it as a square thumbnail before the text, in place of
    /// the icon — see ``imageSource`` for which URLs are loaded.
    public let imageURL: String?
    /// How many catalog items offer this option. Present only when the server
    /// includes counts, in which case the options also arrive ordered by it,
    /// most items first; absent otherwise (a starting state carries pictures
    /// but no counts). The built-in dropdown shows it at the row's trailing
    /// edge — see ``itemCountLabel``.
    public let itemCount: Int?
    /// Secondary label rendered alongside the option.
    public let tag: String?
    /// Whether this row can be selected.
    public let isTappable: Bool
    /// Consumer metadata carried through selection and re-edit.
    public let metadata: JSONValue?

    /// Creates a selectable option or an informational row.
    public init(
        text: String,
        parameter: String? = nil,
        value: String? = nil,
        icon: String? = nil,
        iconSvg: String? = nil,
        imageURL: String? = nil,
        itemCount: Int? = nil,
        tag: String? = nil,
        isTappable: Bool,
        metadata: JSONValue? = nil
    ) {
        self.text = text
        self.parameter = parameter
        self.value = value.flatMap { $0.isEmpty ? nil : $0 }
        self.icon = icon
        self.iconSvg = iconSvg
        self.imageURL = imageURL
        self.itemCount = itemCount
        self.tag = tag
        self.isTappable = isTappable
        self.metadata = metadata
    }

    private enum CodingKeys: String, CodingKey {
        case text, parameter, value, icon, iconSvg, tag, isTappable, metadata, itemCount
        // Spelled out: `.convertFromSnakeCase` turns `image_url` into
        // `imageUrl`, which does not match the Swift-idiomatic `imageURL` the
        // synthesized key would carry. The raw value is what the strategy
        // produces; `.convertToSnakeCase` maps it back to `image_url`.
        case imageURL = "imageUrl"
    }

    /// Server options must supply their own parameter, including in mixed blocks.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let parameter = try fields.decode(String.self, forKey: .parameter)
        guard !parameter.isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: .parameter, in: fields, debugDescription: "Server options require a parameter"
            )
        }
        self.init(
            text: try fields.decode(String.self, forKey: .text),
            parameter: parameter,
            value: try fields.decodeIfPresent(String.self, forKey: .value),
            icon: try fields.decodeIfPresent(String.self, forKey: .icon),
            iconSvg: try fields.decodeIfPresent(String.self, forKey: .iconSvg),
            imageURL: try fields.decodeIfPresent(String.self, forKey: .imageURL),
            itemCount: try fields.decodeIfPresent(Int.self, forKey: .itemCount),
            tag: try fields.decodeIfPresent(String.self, forKey: .tag),
            isTappable: try fields.decode(Bool.self, forKey: .isTappable),
            metadata: try fields.decodeIfPresent(JSONValue.self, forKey: .metadata)
        )
    }

    /// Gives a client-generated option its parent parameter when it omitted one.
    func withDefaultParameter(_ fallback: String) -> SuggestionOption {
        SuggestionOption(
            text: text, parameter: parameter ?? fallback, value: value, icon: icon, iconSvg: iconSvg,
            imageURL: imageURL, itemCount: itemCount, tag: tag,
            isTappable: isTappable, metadata: metadata
        )
    }
}

// MARK: - Option details

/// The picture an option may carry (``SuggestionOption/imageURL``) and the
/// number of catalog items behind it (``SuggestionOption/itemCount``). Both
/// are optional on the wire and both are drawn by the built-in dropdown: the
/// picture as a square thumbnail before the text, the count as a muted label
/// at the row's trailing edge. Exposed here — rather than kept inside the
/// UIKit layer — so a consumer drawing its own dropdown resolves them exactly
/// the way the built-in one does.
extension SuggestionOption {
    /// The URL to load this option's ``imageURL`` from, or `nil` when the URL
    /// must not be loaded. Only an `http(s)` URL with a host is accepted,
    /// which keeps a server-populated field from pointing an image load at a
    /// `data:`, `file:` or custom-scheme source.
    ///
    /// The JS SDK additionally resolves a root-relative path (`/img/a.png`)
    /// against the hosting page; a native app has no page to resolve against,
    /// so such a value is rejected here rather than guessed at.
    ///
    /// A Shopify-hosted PNG or WebP is asked for at a thumbnail width
    /// (``ShopifyImage/optionImageWidth``) rather than as the full-size
    /// original — this is the first entry of ``imageSources``.
    public var imageSource: URL? {
        Self.imageSource(from: imageURL)
    }

    /// The URLs the built-in dropdown tries for ``imageURL``, in order: what
    /// ``imageSource`` returns, then the original when that was a Shopify
    /// thumbnail, for a load that fails. Empty when the URL must not be
    /// loaded.
    public var imageSources: [URL] {
        Self.imageSources(from: imageURL)
    }

    /// Whether this option carries a picture the dropdown would draw — an
    /// ``imageURL`` that ``imageSource`` accepts.
    public var hasImage: Bool {
        imageSource != nil
    }

    /// This option's ``itemCount`` as the built-in dropdown prints it, without
    /// a unit: the number alone, grouped the way the current locale groups
    /// numbers (`"1,200"`). `nil` for an absent or negative count — a count
    /// the server did not send is not a count of zero.
    ///
    /// The word after the number is the view layer's
    /// (`AIAutocompleteAppearance.optionCountUnit`), so naming what is being
    /// counted — "sneakers", "towels" — costs a token rather than a render
    /// option. ``itemCountLabel(unit:)`` joins the two.
    public var formattedItemCount: String? {
        Self.formatItemCount(itemCount)
    }

    /// The full label for this option's ``itemCount`` — the number followed by
    /// the stock unit word (`"1 item"`, `"12 items"`, `"1,200 items"`) — for a
    /// consumer-drawn dropdown that prints the unit itself. `nil` for an
    /// absent or negative count.
    public var itemCountLabel: String? {
        itemCountLabel(unit: .default)
    }

    /// ``itemCountLabel`` with a unit of your own: one word for every count, a
    /// singular/plural pair, or ``ItemCountUnit/numberOnly`` for the number by
    /// itself. What the built-in dropdown calls with its
    /// `optionCountUnit` token.
    public func itemCountLabel(unit: ItemCountUnit) -> String? {
        Self.itemCountLabel(for: itemCount, unit: unit)
    }

    /// ``imageSource`` as a free function, for a raw wire value that is not
    /// (yet) attached to an option.
    public static func imageSource(from rawURL: String?) -> URL? {
        imageSources(from: rawURL).first
    }

    /// ``imageSources`` as a free function, for a raw wire value that is not
    /// (yet) attached to an option.
    public static func imageSources(from rawURL: String?) -> [URL] {
        guard let url = loadableImageURL(from: rawURL) else { return [] }
        return ShopifyImage.sources(for: url, width: ShopifyImage.optionImageWidth)
    }

    /// The trimmed `http(s)` URL with a host that `rawURL` names, or `nil`
    /// when it must not be loaded.
    static func loadableImageURL(from rawURL: String?) -> URL? {
        guard let rawURL else { return nil }
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              let url = components.url
        else { return nil }
        return url
    }

    /// ``formattedItemCount`` as a free function, for a raw wire value that is
    /// not (yet) attached to an option.
    public static func formatItemCount(_ count: Int?) -> String? {
        guard let count, count >= 0 else { return nil }
        return count.formatted(.number)
    }

    /// ``itemCountLabel(unit:)`` as a free function, for a raw wire value that
    /// is not (yet) attached to an option.
    public static func itemCountLabel(for count: Int?, unit: ItemCountUnit = .default) -> String? {
        guard let count, let number = formatItemCount(count) else { return nil }
        let word = unit.word(for: count)
        return word.isEmpty ? number : "\(number) \(word)"
    }
}

// MARK: - Item count unit

extension SuggestionOption {
    /// The word printed after an option's ``SuggestionOption/itemCount`` —
    /// what is being counted.
    ///
    /// The built-in dropdown prints the number itself and takes this word from
    /// its appearance, the way the React SDK takes it from
    /// `--aia-option-count-unit` (with `--aia-option-count-unit-one` for a
    /// count of 1): a catalog of shoes reads "12 sneakers" rather than "12
    /// items", and a catalog that would rather show the bare number uses
    /// ``numberOnly``. A single word given to ``init(_:)`` is used for every
    /// count, matching what the web gets when only the plural token is set.
    public struct ItemCountUnit: Sendable, Hashable {
        /// The word used when the count is exactly 1.
        public let one: String

        /// The word used for every other count, including 0.
        public let other: String

        /// A singular/plural pair.
        public init(one: String, other: String) {
            self.one = one
            self.other = other
        }

        /// One word for every count — for a unit that does not inflect, or
        /// when a single noun reads well enough in both places.
        public init(_ word: String) {
            self.init(one: word, other: word)
        }

        /// The stock unit: `"item"` / `"items"`, as the React SDK's tokens
        /// default.
        public static let `default` = ItemCountUnit(one: "item", other: "items")

        /// No unit at all — the label is the grouped number by itself. The
        /// native reading of setting the web's token to `""`.
        public static let numberOnly = ItemCountUnit("")

        /// The word this unit uses for `count`.
        public func word(for count: Int) -> String {
            count == 1 ? one : other
        }
    }
}
