import XCTest
@testable import AIAutocompleteCore

/// The location search's pure helpers. Mirrors the JS SDK's
/// `tests/location/locationEndpoint.test.ts` and the pure cases of
/// `locationPicker.test.ts`.
final class LocationSearchTests: XCTestCase {

    // MARK: - Format

    func testLocationWithoutOptionsIsSearched() {
        let format = FormatType.resolve(declared: .init(kind: "location"), options: [])
        XCTAssertEqual(format, .location)
        XCTAssertTrue(format.isPicker)
        XCTAssertFalse(format.isCalendar)
        XCTAssertEqual(FormatType.resolve(declared: .init(kind: "location")), .location)
    }

    func testLocationWithOptionsStaysAList() {
        let options = [SuggestionOption(text: "Seattle", isTappable: true)]
        XCTAssertEqual(
            FormatType.resolve(declared: .init(kind: "location"), options: options),
            .options
        )
    }

    // MARK: - Display text and the committed option

    func testDisplayTextAddsTheFirstPartOfWhereThePlaceIs() {
        XCTAssertEqual(LocationPlace(id: "a", name: "Portland", secondary: "OR, USA").displayText, "Portland, OR")
        XCTAssertEqual(LocationPlace(id: "b", name: "Portland", secondary: "ME, USA").displayText, "Portland, ME")
        XCTAssertEqual(LocationPlace(id: "c", name: "London").displayText, "London")
        XCTAssertEqual(LocationPlace(id: "d", name: "Nowhere", secondary: ", USA").displayText, "Nowhere")
    }

    func testPickedPlaceCarriesItsIDAndTypedTextCarriesNothing() {
        let place = LocationPlace(id: "place-seattle", name: "Seattle", secondary: "WA, USA")
        let picked = LocationSearch.option(for: place, typed: "sea", parameter: "destination")
        XCTAssertEqual(picked.text, "Seattle, WA")
        XCTAssertEqual(picked.parameter, "destination")
        XCTAssertTrue(picked.isTappable)
        XCTAssertEqual(picked.metadata?[LocationSearch.metadataKey]?["id"]?.stringValue, "place-seattle")

        let typed = LocationSearch.option(for: nil, typed: "my cabin", parameter: "destination")
        XCTAssertEqual(typed.text, "my cabin")
        XCTAssertNil(typed.metadata)
    }

    // MARK: - Endpoint

    func testEndpointIsTheSuggestEndpointsSibling() throws {
        let suggest = try XCTUnwrap(URL(string: "https://api.example.com/api/suggest"))
        XCTAssertEqual(
            LocationSearch.endpoint(suggest: suggest, override: nil)?.absoluteString,
            "https://api.example.com/api/locations/autocomplete"
        )
        let slashed = try XCTUnwrap(URL(string: "https://api.example.com/api/suggest/?a=1&b=2"))
        XCTAssertEqual(
            LocationSearch.endpoint(suggest: slashed, override: nil)?.absoluteString,
            "https://api.example.com/api/locations/autocomplete?a=1&b=2"
        )
    }

    func testEndpointOverrideWinsAndAProxyPathHasNone() throws {
        let proxy = try XCTUnwrap(URL(string: "https://shop.example.com/autocomplete-proxy"))
        XCTAssertNil(LocationSearch.endpoint(suggest: proxy, override: nil))
        let override = try XCTUnwrap(URL(string: "https://shop.example.com/places"))
        XCTAssertEqual(LocationSearch.endpoint(suggest: proxy, override: override), override)
    }

    // MARK: - Parsing

    func testPlacesDropEntriesWithoutAnIDOrAName() {
        let body = Data("""
        {"places": [
          {"id": "1", "name": " Seattle ", "secondary": " WA, USA "},
          {"id": "2", "name": "Tacoma", "secondary": "  "},
          {"id": "", "name": "No id"},
          {"id": "4", "name": "   "},
          {"name": "Missing id"},
          {"id": 5, "name": "Numeric id"}
        ]}
        """.utf8)
        XCTAssertEqual(LocationSearch.places(from: body), [
            LocationPlace(id: "1", name: "Seattle", secondary: "WA, USA"),
            LocationPlace(id: "2", name: "Tacoma")
        ])
    }

    func testAnythingElseReadsAsNoPlaces() {
        XCTAssertEqual(LocationSearch.places(from: Data("{}".utf8)), [])
        XCTAssertEqual(LocationSearch.places(from: Data("[1, 2]".utf8)), [])
        XCTAssertEqual(LocationSearch.places(from: Data("not json".utf8)), [])
    }

    // MARK: - The input's place name

    func testTheSearchGetsThePlaceNameEndOfTheTypedText() {
        let cases: [(String, String)] = [
            ("paris", "paris"),
            ("to paris", "paris"),
            ("going to paris", "paris"),
            ("to san fran", "san fran"),
            ("flying to New York", "New York"),
            ("to St. Louis", "St. Louis"),
            ("miami beach", "miami beach"),
            ("weekend in palm springs", "palm springs"),
            ("going to paris,", "paris"),
            ("to paris.", "paris"),
            ("to san ,", ""),
            ("to las vegas", "las vegas"),
            ("off to Salt Lake City", "Salt Lake City"),
            ("flying to new york city", "new york city"),
            ("to new york city,", "new york city"),
            ("to the beach", "beach"),
            ("dropping off in", ""),
            ("pick up at", ""),
            ("dropping off in Austin", "Austin"),
            ("back in the city", "city"),
            ("  to   paris  ", "paris"),
            ("", ""),
            ("   ", "")
        ]
        for (typed, expected) in cases {
            XCTAssertEqual(LocationSearch.query(fromTyped: typed), expected, "typed: \(typed)")
        }
    }

    func testAPlaceMatchesItsWholeNameOrWhatItsBracketsHold() {
        let airport = LocationPlace(
            id: "p-sfo", name: "San Francisco International Airport (SFO)", secondary: "CA, USA"
        )
        XCTAssertTrue(LocationSearch.placeMatches(airport, typed: " san francisco  international airport (sfo)"))
        XCTAssertTrue(LocationSearch.placeMatches(airport, typed: "SFO"))
        XCTAssertFalse(LocationSearch.placeMatches(airport, typed: "san francisco"))
        XCTAssertFalse(LocationSearch.placeMatches(airport, typed: "sf"))
        XCTAssertFalse(LocationSearch.placeMatches(airport, typed: "  "))
        let malaga = LocationPlace(id: "p-mal", name: "Málaga", secondary: "Spain")
        XCTAssertTrue(LocationSearch.placeMatches(malaga, typed: "malaga"))
        XCTAssertFalse(LocationSearch.placeMatches(malaga, typed: "spain"))
    }
}
