import XCTest
@testable import AIAutocompleteCore

/// Coverage for the starting-state helpers (`StartingState`) and
/// `DefaultAutocompleteClient.startingState(productId:language:)`: the URL is derived
/// beside the suggest endpoint, the read is a credential-free `GET`, and any
/// failure resolves to `nil` so the controller falls back to `/suggest`.
final class StartingStateTests: XCTestCase {

    private var session: URLSession!

    override func setUp() {
        super.setUp()
        URLProtocolStub.reset()
        session = URLProtocolStub.makeEphemeralSession()
    }

    override func tearDown() {
        URLProtocolStub.reset()
        session = nil
        super.tearDown()
    }

    // MARK: - endpoint(from:productId:)

    func testEndpointSitsBesideTheSuggestEndpoint() throws {
        let suggest = try XCTUnwrap(URL(string: "https://api.example.com/api/suggest"))
        XCTAssertEqual(
            StartingState.endpoint(from: suggest, productId: "prod_1"),
            URL(string: "https://api.example.com/api/starting-state/prod_1")
        )
    }

    func testEndpointPreservesQueryAndFragment() throws {
        let suggest = try XCTUnwrap(URL(string: "https://x.com/ac/api/suggest?v=1#top"))
        XCTAssertEqual(
            StartingState.endpoint(from: suggest, productId: "p"),
            URL(string: "https://x.com/ac/api/starting-state/p?v=1#top")
        )
    }

    func testEndpointPercentEncodesTheProductId() throws {
        let suggest = try XCTUnwrap(URL(string: "https://x.com/api/suggest"))
        XCTAssertEqual(
            StartingState.endpoint(from: suggest, productId: "a/b c?d"),
            URL(string: "https://x.com/api/starting-state/a%2Fb%20c%3Fd")
        )
    }

    func testEndpointIsNilForAnEndpointNotEndingInSuggest() throws {
        let other = try XCTUnwrap(URL(string: "https://x.com/api/v2/completions"))
        XCTAssertNil(StartingState.endpoint(from: other, productId: "p"))
    }

    func testEndpointIsNilForAnEmptyProductId() throws {
        let suggest = try XCTUnwrap(URL(string: "https://x.com/api/suggest"))
        XCTAssertNil(StartingState.endpoint(from: suggest, productId: ""))
    }

    func testEndpointReadsEachEnvironmentThroughItsCDNHost() throws {
        let cases: [(suggest: String, expected: String)] = [
            ("https://api.ai-autocomplete.com/api/suggest", "https://cdn.ai-autocomplete.com/api/starting-state/p"),
            (
                "https://dev-api.ai-autocomplete.com/api/suggest",
                "https://dev-cdn.ai-autocomplete.com/api/starting-state/p"
            ),
            (
                "https://api.ai-autocomplete.com/api/suggest?v=1",
                "https://cdn.ai-autocomplete.com/api/starting-state/p?v=1"
            )
        ]
        for (suggest, expected) in cases {
            let url = try XCTUnwrap(URL(string: suggest))
            XCTAssertEqual(StartingState.endpoint(from: url, productId: "p"), URL(string: expected), suggest)
        }
    }

    func testEndpointMovesOnlyTheExactAPIHost() throws {
        let unchanged = [
            "https://dev-api.ai-autocomplete.com:443/api/suggest",
            "https://dev-api.ai-autocomplete.com.example.com/api/suggest",
            "http://api.ai-autocomplete.com/api/suggest"
        ]
        for suggest in unchanged {
            let url = try XCTUnwrap(URL(string: suggest))
            let expected = suggest.replacingOccurrences(of: "/suggest", with: "/starting-state/p")
            XCTAssertEqual(StartingState.endpoint(from: url, productId: "p"), URL(string: expected), suggest)
        }
    }

    func testEndpointAppendsTheLanguagePrimarySubtag() throws {
        let suggest = try XCTUnwrap(URL(string: "https://x.com/api/suggest?v=1"))
        let cases: [(language: String, expected: String)] = [
            ("es-MX", "https://x.com/api/starting-state/p/es?v=1"),
            ("en-US", "https://x.com/api/starting-state/p/en?v=1"),
            ("fr_CA", "https://x.com/api/starting-state/p/fr?v=1"),
            ("ES", "https://x.com/api/starting-state/p/es?v=1"),
            ("zh-Hant-TW", "https://x.com/api/starting-state/p/zh-TW?v=1"),
            ("fil", "https://x.com/api/starting-state/p/fil?v=1")
        ]
        for (language, expected) in cases {
            XCTAssertEqual(
                StartingState.endpoint(from: suggest, productId: "p", language: language),
                URL(string: expected),
                language
            )
        }
    }

    /// JS `startingState.test.ts` (#376, #382): Traditional Chinese reads the
    /// server's regional `zh-TW` copy; the script subtag wins over the region.
    func testLanguagePathSendsTraditionalChineseToZhTW() {
        let traditional = [
            "zh-TW", "ZH-TW", "zh_TW", "zh_tw",
            "zh-Hant", "zh_Hant", "zh-hant", "ZH-HANT",
            "zh-Hant-TW", "zh_Hant_TW", "zh-hant-tw", "zh-Hant-HK", "zh-Hant-MO", "zh-Hant-CN",
            "zh-HK", "zh-hk", "zh_HK", "zh-MO", "zh-mo", "zh_MO"
        ]
        for language in traditional {
            XCTAssertEqual(StartingState.languagePath(language), "/zh-TW", language)
        }
        let simplified = [
            "zh", "ZH", "zh-CN", "zh_CN", "zh-Hans", "zh-hans", "zh-Hans-CN",
            "zh-SG", "zh_SG", "zh-Hans-SG", "zh-Hans-HK", "zh-Hans-TW", "zh-Hans-MO"
        ]
        for language in simplified {
            XCTAssertEqual(StartingState.languagePath(language), "/zh", language)
        }
    }

    func testEndpointReadsTheBareURLWithoutA2To3LetterSubtag() throws {
        let suggest = try XCTUnwrap(URL(string: "https://x.com/api/suggest"))
        let bare = URL(string: "https://x.com/api/starting-state/p")
        for language in ["", "x", "-es", "abcd", "e1", "\u{00E9}s"] {
            XCTAssertEqual(
                StartingState.endpoint(from: suggest, productId: "p", language: language),
                bare,
                language
            )
        }
        XCTAssertEqual(StartingState.endpoint(from: suggest, productId: "p", language: nil), bare)
    }

    // MARK: - endpoint(base:productId:language:)

    func testBaseEndpointAppendsTheProductAndLanguageBeforeTheQuery() throws {
        let cases: [(base: String, expected: String)] = [
            ("https://ss.example.com/states", "https://ss.example.com/states/p/es"),
            ("https://ss.example.com/states/", "https://ss.example.com/states/p/es"),
            ("https://ss.example.com/states?b=1#top", "https://ss.example.com/states/p/es?b=1#top"),
            // Used as given: a hosted API host is not moved to its CDN.
            (
                "https://api.ai-autocomplete.com/api/starting-state",
                "https://api.ai-autocomplete.com/api/starting-state/p/es"
            )
        ]
        for (base, expected) in cases {
            let url = try XCTUnwrap(URL(string: base))
            XCTAssertEqual(
                StartingState.endpoint(base: url, productId: "p", language: "es-MX"),
                URL(string: expected),
                base
            )
        }
    }

    func testBaseEndpointIsNilForAnEmptyProductId() throws {
        let base = try XCTUnwrap(URL(string: "https://ss.example.com/states"))
        XCTAssertNil(StartingState.endpoint(base: base, productId: ""))
    }

    func testClientReadsFromTheConfiguredStartingStateEndpoint() async throws {
        URLProtocolStub.responder = { _ in .success(.json(Self.startingStateJSON)) }
        let config = APIKeyConfig(
            endpoint: URL(string: "https://proxy.example.com/complete"),
            startingStateEndpoint: URL(string: "https://ss.example.com/states"),
            apiKey: "mk_test"
        )
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)

        let response = await client.startingState(productId: "prod_1", language: "fr_CA")

        XCTAssertEqual(response?.data.suggestions.map(\.parameter), ["task"])
        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, URL(string: "https://ss.example.com/states/prod_1/fr"))
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testDefaultEndpointReadsTheStartingStateThroughTheCDN() async throws {
        URLProtocolStub.responder = { _ in .success(.json(Self.startingStateJSON)) }
        let client = DefaultAutocompleteClient(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            session: session
        )
        _ = await client.startingState(productId: "prod_1", language: "es-MX")
        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, URL(string: "https://cdn.ai-autocomplete.com/api/starting-state/prod_1/es"))
    }

    // MARK: - decode(_:using:)

    func testDecodeReadsAStartingStateWithoutMeta() throws {
        let body = #"{"data":{"raw_query":"","input":null,"suggestions":[{"parameter":"task","text":"[type]","#
            + #""required":true,"options":[{"parameter":"task","text":"email","is_tappable":true}]}]}}"#
        let response = try XCTUnwrap(StartingState.decode(Data(body.utf8), using: Self.decoder()))
        XCTAssertEqual(response.data.suggestions.map(\.parameter), ["task"])
        XCTAssertEqual(response.meta.requestId, "")
    }

    func testDecodeRejectsABodyWithoutASuggestionsArray() {
        let decoder = Self.decoder()
        XCTAssertNil(StartingState.decode(Data(#"{"data":{"raw_query":""}}"#.utf8), using: decoder))
        XCTAssertNil(StartingState.decode(Data("<html>proxy</html>".utf8), using: decoder))
        XCTAssertNil(StartingState.decode(Data(), using: decoder))
    }

    // MARK: - DefaultAutocompleteClient.startingState(productId:language:)

    func testClientReadsWithAPlainGETAndNoCredential() async throws {
        URLProtocolStub.responder = { _ in .success(.json(Self.startingStateJSON)) }
        let config = APIKeyConfig(
            endpoint: URL(string: "https://api.example.com/api/suggest"),
            apiKey: "mk_secret",
            appIdentifier: "ios-host",
            extraHeaders: ["X-Tenant": "t1"]
        )
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)

        let response = await client.startingState(productId: "prod_1", language: nil)

        XCTAssertEqual(response?.data.suggestions.map(\.parameter), ["task"])
        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, URL(string: "https://api.example.com/api/starting-state/prod_1"))
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-App-Identifier"))
        XCTAssertNil(request.value(forHTTPHeaderField: "X-Tenant"))
    }

    func testClientResolvesNilOnAnHTTPFailure() async {
        URLProtocolStub.responder = { _ in .success(.status(404)) }
        let client = DefaultAutocompleteClient(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            session: session
        )
        let response = await client.startingState(productId: "p", language: nil)
        XCTAssertNil(response)
    }

    func testClientResolvesNilOnATransportFailure() async {
        URLProtocolStub.responder = { _ in .failure(URLError(.notConnectedToInternet)) }
        let client = DefaultAutocompleteClient(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
            session: session
        )
        let response = await client.startingState(productId: "p", language: nil)
        XCTAssertNil(response)
    }

    func testClientMakesNoRequestForAnEndpointNotEndingInSuggest() async {
        URLProtocolStub.responder = { _ in .success(.json(Self.startingStateJSON)) }
        let config = APIKeyConfig(endpoint: URL(string: "https://x.com/api/v2/completions"), apiKey: "mk_test")
        let client = DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
        let response = await client.startingState(productId: "p", language: nil)
        XCTAssertNil(response)
        XCTAssertTrue(URLProtocolStub.observedRequests.isEmpty)
    }

    // MARK: - Helpers

    private static let startingStateJSON = #"""
    {
        "data": {
            "raw_query": "",
            "input": [],
            "suggestions": [
                {"parameter": "task", "text": "[type]", "required": true, "options": [
                    {"parameter": "task", "text": "email", "is_tappable": true}
                ]}
            ],
            "is_ready": true
        }
    }
    """#

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
