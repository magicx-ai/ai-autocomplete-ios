import XCTest
@testable import AIAutocompleteCore

/// Surface-level coverage for the auth config types. Behavioural assertions
/// for token refresh / 401 retry live with `TokenManager` and
/// `DefaultAutocompleteClient` in their own test files.
final class APIConfigTests: XCTestCase {

    // MARK: - APIKeyConfig

    func testAPIKeyConfigAppliesDefaults() {
        let config = APIKeyConfig(apiKey: "mk_test_abc")

        XCTAssertNil(config.endpoint)
        XCTAssertEqual(config.apiKey, "mk_test_abc")
        XCTAssertEqual(config.authScheme, .bearer)
        XCTAssertNil(config.appIdentifier)
        XCTAssertTrue(config.extraHeaders.isEmpty)
    }

    func testAPIKeyConfigCarriesAllFields() {
        let endpoint = URL(string: "https://example.com/api/suggest")
        let config = APIKeyConfig(
            endpoint: endpoint,
            apiKey: "mk_live_xyz",
            authScheme: .basic,
            appIdentifier: "tenant-a",
            extraHeaders: ["X-Tenant-Region": "us-east"]
        )

        XCTAssertEqual(config.endpoint, endpoint)
        XCTAssertEqual(config.authScheme, .basic)
        XCTAssertEqual(config.appIdentifier, "tenant-a")
        XCTAssertEqual(config.extraHeaders["X-Tenant-Region"], "us-east")
    }

    // MARK: - AccessTokenConfig

    func testAccessTokenConfigCarriesAllFields() async throws {
        let endpoint = URL(string: "https://example.com/api/suggest")
        let token = AccessToken(accessToken: "tok_fresh", expiresAt: 1_000_000)

        let config = AccessTokenConfig(
            endpoint: endpoint,
            appIdentifier: "tenant-b",
            extraHeaders: ["X-Trace": "abc"],
            accessToken: "tok_preseeded",
            getAccessToken: { token }
        )

        XCTAssertEqual(config.endpoint, endpoint)
        XCTAssertEqual(config.appIdentifier, "tenant-b")
        XCTAssertEqual(config.extraHeaders["X-Trace"], "abc")
        XCTAssertEqual(config.accessToken, "tok_preseeded")

        let produced = try await config.getAccessToken()
        XCTAssertEqual(produced, token)
    }

    func testAccessTokenDefaultsExpiresAtToNil() {
        let token = AccessToken(accessToken: "tok_xyz")
        XCTAssertNil(token.expiresAt)
    }

    // MARK: - APIConfig discriminated accessors

    func testAPIConfigSurfacesSharedFieldsForAPIKeyCase() {
        let endpoint = URL(string: "https://example.com/api/suggest")
        let config = APIConfig.apiKey(APIKeyConfig(
            endpoint: endpoint,
            apiKey: "mk_test_abc",
            appIdentifier: "tenant-a",
            extraHeaders: ["X-A": "1"]
        ))

        XCTAssertEqual(config.endpoint, endpoint)
        XCTAssertEqual(config.appIdentifier, "tenant-a")
        XCTAssertEqual(config.extraHeaders, ["X-A": "1"])
    }

    func testAPIConfigSurfacesSharedFieldsForAccessTokenCase() {
        let endpoint = URL(string: "https://example.com/api/suggest")
        let config = APIConfig.accessToken(AccessTokenConfig(
            endpoint: endpoint,
            appIdentifier: "tenant-b",
            extraHeaders: ["X-B": "2"],
            getAccessToken: { AccessToken(accessToken: "tok") }
        ))

        XCTAssertEqual(config.endpoint, endpoint)
        XCTAssertEqual(config.appIdentifier, "tenant-b")
        XCTAssertEqual(config.extraHeaders, ["X-B": "2"])
    }
}
