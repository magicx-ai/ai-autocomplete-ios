import Foundation

/// One place the server's location search returned.
public struct LocationPlace: Sendable, Equatable, Hashable {
    /// The provider's place ID.
    public let id: String

    /// What the place is called: "Seattle", "1600 Pennsylvania Ave NW".
    public let name: String

    /// Where it is: "WA, USA". `nil` when the provider gave none.
    public let secondary: String?

    /// Creates a place.
    public init(id: String, name: String, secondary: String? = nil) {
        self.id = id
        self.name = name
        self.secondary = secondary
    }

    /// How a picked place reads in the input: its name, then the first part of
    /// where it is, so two Portlands stay apart ("Portland, OR", "Portland, ME").
    public var displayText: String {
        let region = secondary?
            .split(separator: ",", omittingEmptySubsequences: false)
            .first
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let region, !region.isEmpty else { return name }
        return "\(name), \(region)"
    }
}

/// Where the location search stands for the active location pill.
public enum LocationStatus: String, Sendable, Equatable {
    /// Nothing to search yet: the phrase is shorter than
    /// ``LocationSearch/minimumQueryLength``.
    case idle
    /// A search for the field's phrase is pending or in flight.
    case loading
    /// ``LocationView/places`` answers the field's phrase (possibly with none).
    case done
    /// The search failed. No places; committing answers with the typed text.
    case error
    /// No search at all: the server's location route answered 404, or
    /// ``AIAutocompleteController/Configuration/locationSearch`` is off. The
    /// field only takes typed text.
    case unavailable
}

/// What a location pill's search field shows. Read it from
/// ``AIAutocompleteController/locationView``.
public struct LocationView: Sendable, Equatable {
    /// The text in the search field.
    public let query: String

    /// The places found for ``query``.
    public let places: [LocationPlace]

    /// Where the search stands.
    public let status: LocationStatus

    /// Index into ``places`` that committing answers with, or `-1` for the
    /// typed text.
    public let highlighted: Int

    /// Creates a view.
    public init(query: String, places: [LocationPlace], status: LocationStatus, highlighted: Int) {
        self.query = query
        self.places = places
        self.status = status
        self.highlighted = highlighted
    }
}

/// The location search's constants and pure helpers. Ported from the JS SDK's
/// `location/location.ts`.
enum LocationSearch {
    /// Metadata key carrying the provider's place ID on an answer picked from
    /// the search, as `{ "id": … }`. A typed answer carries none.
    static let metadataKey = "aiaPlace"

    /// Shortest phrase the search sends; shorter ones list nothing.
    static let minimumQueryLength = 2

    /// How long typing must pause before the search is asked.
    static let debounce: Duration = .milliseconds(250)

    /// Whether the typed words are the place itself: its whole name, or what
    /// a pair of brackets in it holds ("sfo" for "San Francisco International
    /// Airport (SFO)"), ignoring capitals, accents and extra spaces. A space
    /// after such words picks the place.
    static func placeMatches(_ place: LocationPlace, typed: String) -> Bool {
        let words = comparable(typed)
        guard !words.isEmpty else { return false }
        if comparable(place.name) == words { return true }
        var rest = place.name[...]
        while let open = rest.firstIndex(of: "("), let close = rest[open...].firstIndex(of: ")") {
            let inner = rest[rest.index(after: open)..<close]
            if !inner.contains("("), comparable(String(inner)) == words { return true }
            rest = rest[rest.index(after: open)...]
        }
        return false
    }

    /// UTF-16 units at the end of `typed` that name the place `option`
    /// answers with (its whole name, or what its brackets hold, as
    /// ``placeMatches(_:typed:)`` reads them), so picking it replaces those
    /// words even where they do not spell the start of its text ("sfo",
    /// "malaga"). A comma or period after them goes with them. `0` when no
    /// trailing words name it, or the option is not a picked place.
    /// JS `placeNameOverlap`.
    static func placeNameOverlap(typed: String, option: SuggestionOption) -> Int {
        guard let name = option.metadata?[metadataKey]?["name"]?.stringValue else { return 0 }
        let place = LocationPlace(id: "", name: name, secondary: nil)
        let total = typed.utf16.count
        var index = typed.startIndex
        var previousIsSpace = true
        while index < typed.endIndex {
            let isSpace = typed[index].isWhitespace
            if !isSpace, previousIsSpace {
                var candidate = typed[index...].trimmingCharacters(in: .whitespacesAndNewlines)
                while let last = candidate.last, last == "," || last == "." { candidate.removeLast() }
                if placeMatches(place, typed: candidate) {
                    let start = typed.utf16.distance(from: typed.utf16.startIndex, to: index)
                    return total - start
                }
            }
            previousIsSpace = isSpace
            index = typed.index(after: index)
        }
        return 0
    }

    private static func comparable(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Words that start a place name ("san" in "San Francisco"): when one
    /// comes right before the last typed word, both go to the search.
    private static let placeStartWords: Set<String> = [
        "new", "san", "los", "las", "santa", "saint", "st", "fort", "port", "north", "south",
        "east", "west", "lake", "mount", "el", "la", "rio", "de", "palm", "long", "grand",
        "cape", "salt", "hong"
    ]

    /// Words that end a place name ("beach" in "Miami Beach"): when the last
    /// typed word is one, the word before it goes to the search too.
    private static let placeEndWords: Set<String> = [
        "city", "beach", "springs", "falls", "island", "park", "heights", "valley", "bay"
    ]

    /// What the location search gets from the text typed in the input: only
    /// the last word, since the words before it are usually joining words
    /// ("going to paris" → "paris"). Two words when the one before the last
    /// starts a place name ("to san fran" → "san fran") or the last one ends a
    /// place name ("miami beach"), three when a start word and an end word
    /// frame the last two ("new york city", "salt lake city"). Trailing
    /// punctuation ends the sentence, not the place ("to paris," → "paris"),
    /// and a last word of only punctuation gives `""`. A wrong guess is fixed
    /// by typing in the search field itself.
    ///
    /// The word lists are English-first whatever the language, so other
    /// languages mostly get the last word alone (and "la" / "de" may pull in a
    /// joining word: "viajar a la playa" → "la playa"). A language written
    /// without spaces has no word to cut, so the whole phrase is searched.
    /// Joining words at the front are dropped ("dropping off in" → "",
    /// "to the beach" → "beach"). JS `locationQueryFromTyped`.
    static func query(fromTyped typed: String) -> String {
        var words = placeWords(fromTyped: typed)
        while let first = words.first, joiningWords.contains(withoutTrailingPunctuation(first.lowercased())) {
            words.removeFirst()
        }
        return words.joined(separator: " ")
    }

    /// Words that join a place to the sentence and never start a place query.
    /// JS `JOINING_WORDS`.
    private static let joiningWords: Set<String> = [
        "a", "an", "the", "in", "at", "to", "off", "on", "of", "from", "for", "by", "near", "into",
        "onto", "around", "via", "toward", "towards", "up", "out", "and", "or", "with", "within"
    ]

    /// The last one to three words of `typed` that may name a place.
    private static func placeWords(fromTyped typed: String) -> [String] {
        let words = typed.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let typedLast = words.last else { return [] }
        let last = withoutTrailingPunctuation(typedLast)
        guard !last.isEmpty else { return [] }
        let before = words.count > 1 ? words[words.count - 2] : nil
        let third = words.count > 2 ? words[words.count - 3] : nil
        func bare(_ word: String) -> String { withoutTrailingPunctuation(word.lowercased()) }
        if let before, let third, placeStartWords.contains(bare(third)), placeEndWords.contains(bare(last)) {
            return [third, before, last]
        }
        if let before, placeStartWords.contains(bare(before)) || placeEndWords.contains(bare(last)) {
            return [before, last]
        }
        return [last]
    }

    /// `word` without the periods and commas it ends with.
    private static func withoutTrailingPunctuation(_ word: String) -> String {
        var word = word
        while let end = word.last, end == "." || end == "," { word.removeLast() }
        return word
    }

    /// The option a location answer commits through `selectOption`: a picked
    /// place carries its ID in metadata; a typed answer is just its text.
    static func option(for place: LocationPlace?, typed: String, parameter: String?) -> SuggestionOption {
        guard let place else {
            return SuggestionOption(text: typed, parameter: parameter, isTappable: true)
        }
        return SuggestionOption(
            text: place.displayText,
            parameter: parameter,
            isTappable: true,
            metadata: .object([
                metadataKey: .object(["id": .string(place.id), "name": .string(place.name)])
            ])
        )
    }

    /// The location search endpoint: `locationEndpoint` when set, else the
    /// suggest endpoint's sibling `…/locations/autocomplete`, query string
    /// kept. `nil` when the suggest path does not end in `/suggest` (a proxy
    /// with its own path) and no location endpoint was given.
    static func endpoint(suggest: URL, override: URL?) -> URL? {
        if let override { return override }
        let raw = suggest.absoluteString
        let split = raw.firstIndex(of: "?") ?? raw.endIndex
        var path = String(raw[raw.startIndex..<split])
        let query = String(raw[split...])
        if path.hasSuffix("/") { path.removeLast() }
        guard path.hasSuffix("/suggest") else { return nil }
        path.removeLast("/suggest".count)
        return URL(string: path + "/locations/autocomplete" + query)
    }

    /// Reads a place list off the wire, dropping entries without an ID or a
    /// name. Anything that is not `{ "places": [...] }` reads as no places.
    static func places(from data: Data) -> [LocationPlace] {
        guard let body = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object(let fields) = body,
              case .array(let entries)? = fields["places"] else {
            return []
        }
        return entries.compactMap { entry in
            guard case .object(let place) = entry,
                  case .string(let id)? = place["id"], !id.isEmpty,
                  case .string(let rawName)? = place["name"] else {
                return nil
            }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            var secondary: String?
            if case .string(let raw)? = place["secondary"] {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                secondary = trimmed.isEmpty ? nil : trimmed
            }
            return LocationPlace(id: id, name: name, secondary: secondary)
        }
    }
}

/// The location request body: `{ query, session_token, language }`.
struct LocationSearchRequest: Encodable, Sendable {
    let query: String
    let sessionToken: String
    let language: String
}

/// The field's text and the server's answer, tagged with the pill it was set
/// for (see `dateViewKey`). A stale tag is ignored, so the next location pill
/// opens on an empty field.
struct LocationSearchDraft: Sendable, Equatable {
    let key: String
    var view: LocationView
}

/// The search in flight and the search session it belongs to: one session
/// per location pill, covering every search for it and then the pick.
struct LocationLookup {
    var task: Task<Void, Never>?
    var sessionKey: String?
    var sessionToken: String?
    /// The question and input text the field last mirrored while on screen;
    /// `nil` while no location question is. See `syncLocationMirror()`.
    var mirrored: Mirror?
    /// The search the input last put in the field, so deleting those words
    /// clears it again. JS `locationMirrored`.
    var searched: Mirror?

    /// One mirrored state: the field's `dateViewKey` and the input text.
    struct Mirror: Equatable {
        let key: String
        let text: String
    }
}
