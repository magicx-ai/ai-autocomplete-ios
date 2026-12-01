import XCTest
@testable import AIAutocompleteCore

/// `AIAutocompleteError` is a plain enum without conformances we need to lock
/// down. These tests act as a sentinel: if a case is renamed or removed, the
/// exhaustive switch below fails to compile, and any consumer that switched on
/// the public surface will too. That's the contract we want to keep.
final class AIAutocompleteErrorTests: XCTestCase {

    func testAllCasesAreReachable() {
        let cases: [AIAutocompleteError] = [
            .network(URLError(.notConnectedToInternet)),
            .http(status: 500, message: "boom"),
            .decoding(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))),
            .encoding(EncodingError.invalidValue(Double.nan, .init(codingPath: [], debugDescription: "NaN"))),
            .unauthorized,
            .tokenProvider(SampleError()),
            .cancelled,
            .invalidConfiguration("missing apiKey"),
            .unknown(SampleError())
        ]

        for error in cases {
            assertMatchesExpectedShape(error)
        }
    }

    func testNetworkCarriesURLErrorCode() {
        let error: AIAutocompleteError = .network(URLError(.timedOut))
        guard case .network(let urlError) = error else {
            return XCTFail("expected .network")
        }
        XCTAssertEqual(urlError.code, .timedOut)
    }

    func testHTTPCarriesStatusAndMessage() {
        let error: AIAutocompleteError = .http(status: 503, message: "Service Unavailable")
        guard case .http(let status, let message) = error else {
            return XCTFail("expected .http")
        }
        XCTAssertEqual(status, 503)
        XCTAssertEqual(message, "Service Unavailable")
    }

    func testInvalidConfigurationCarriesReason() {
        let error: AIAutocompleteError = .invalidConfiguration("missing endpoint")
        guard case .invalidConfiguration(let reason) = error else {
            return XCTFail("expected .invalidConfiguration")
        }
        XCTAssertEqual(reason, "missing endpoint")
    }

    // MARK: - Helpers

    private struct SampleError: Error, Equatable {}

    /// Exhaustive switch — if any case is renamed/removed, this fails to
    /// compile rather than silently passing.
    private func assertMatchesExpectedShape(_ error: AIAutocompleteError) {
        switch error {
        case .network, .http, .decoding, .encoding, .unauthorized,
             .tokenProvider, .cancelled, .invalidConfiguration, .unknown:
            break
        }
    }
}
