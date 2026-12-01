import XCTest
@testable import AIAutocompleteCore

/// ``DefaultAutocompleteClient/locationPlaces(endpoint:query:sessionToken:language:)``
/// against a stubbed `URLSession`: the request it sends and how it reads the
/// answer. Mirrors the JS SDK's `fetchLocationPlaces`.
final class DefaultAutocompleteClientLocationTests: XCTestCase {

    // swiftlint:disable:next force_unwrapping
    private static let endpoint = URL(string: "https://api.example.com/api/locations/autocomplete")!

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

    private func makeClient() -> DefaultAutocompleteClient {
        let config = APIKeyConfig(apiKey: "mk_test", appIdentifier: "shop")
        return DefaultAutocompleteClient(apiConfig: .apiKey(config), session: session)
    }

    func testPostsTheQuerySessionAndLanguageWithTheSuggestAuth() async throws {
        URLProtocolStub.responder = { _ in
            .success(.json(#"{"places":[{"id":"p1","name":"Seattle","secondary":"WA, USA"}]}"#))
        }

        let places = try await makeClient().locationPlaces(
            endpoint: Self.endpoint, query: "sea", sessionToken: "tok-1", language: "en-US"
        )

        XCTAssertEqual(places, [LocationPlace(id: "p1", name: "Seattle", secondary: "WA, USA")])
        let request = try XCTUnwrap(URLProtocolStub.observedRequests.first)
        XCTAssertEqual(request.url, Self.endpoint)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer mk_test")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-App-Identifier"), "shop")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(json, ["query": "sea", "session_token": "tok-1", "language": "en-US"])
    }

    func testAnHTTPErrorThrowsItsStatus() async {
        URLProtocolStub.responder = { _ in .success(.status(404)) }

        do {
            _ = try await makeClient().locationPlaces(
                endpoint: Self.endpoint, query: "sea", sessionToken: "tok-1", language: "en"
            )
            XCTFail("expected a throw")
        } catch AIAutocompleteError.http(let status, _) {
            XCTAssertEqual(status, 404)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }
}
