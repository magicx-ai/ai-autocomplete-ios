import Foundation

/// `URLProtocol` shim that intercepts every request a configured
/// `URLSession` issues and answers from a scripted responder. Lets the test
/// target exercise ``DefaultAutocompleteClient`` end-to-end without touching
/// the network.
///
/// Usage:
///
/// ```swift
/// let session = URLProtocolStub.makeEphemeralSession()
/// URLProtocolStub.reset()
/// URLProtocolStub.responder = { _ in
///     .success(.json("""{"data":{...},"meta":{...}}"""))
/// }
/// let client = DefaultAutocompleteClient(apiConfig: ..., session: session)
/// _ = try await client.suggest(...)
/// let request = URLProtocolStub.observedRequests.first
/// ```
///
/// Tests must call `reset()` in `setUp` — global state.
final class URLProtocolStub: URLProtocol {

    struct Response: Sendable {
        let statusCode: Int
        let body: Data
        let headers: [String: String]

        static func json(_ string: String, status: Int = 200) -> Response {
            Response(
                statusCode: status,
                body: Data(string.utf8),
                headers: ["Content-Type": "application/json"]
            )
        }

        static func status(_ code: Int) -> Response {
            Response(statusCode: code, body: Data(), headers: [:])
        }
    }

    /// Resolves each intercepted request into a stubbed response (or error).
    /// `nonisolated(unsafe)` documents the global-mutable nature — tests must
    /// not run in parallel, which XCTest's default test scheduler honours.
    nonisolated(unsafe) static var responder: (@Sendable (URLRequest) -> Result<Response, Error>)?

    /// Every URLRequest that reached the stub, in call order. Bodies are
    /// re-attached from `httpBodyStream` so tests can inspect the wire payload.
    nonisolated(unsafe) static var observedRequests: [URLRequest] = []

    /// Clears the responder and the observed-request log. Call from `setUp`
    /// to isolate tests from each other.
    static func reset() {
        responder = nil
        observedRequests = []
    }

    /// Builds a `URLSession` that routes through this stub. Each test gets a
    /// fresh ephemeral session so per-host connection caches don't persist
    /// between tests.
    static func makeEphemeralSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self] + (config.protocolClasses ?? [])
        return URLSession(configuration: config)
    }

    // MARK: - URLProtocol overrides

    override static func canInit(with request: URLRequest) -> Bool {
        responder != nil
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        var captured = request
        if let stream = request.httpBodyStream {
            captured.httpBody = Self.drainBody(from: stream)
        }
        URLProtocolStub.observedRequests.append(captured)

        guard let responder = URLProtocolStub.responder else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }

        switch responder(captured) {
        case .success(let response):
            // Force-unwrap acceptable: `request.url` is non-nil by URLSession
            // contract whenever startLoading is invoked, and
            // `HTTPURLResponse.init` is only nil on programmer error
            // (negative status, etc.) — all covered by exhaustive tests.
            // swiftlint:disable force_unwrapping
            let httpResponse = HTTPURLResponse(
                url: captured.url!,
                statusCode: response.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: response.headers
            )!
            // swiftlint:enable force_unwrapping
            client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: response.body)
            client?.urlProtocolDidFinishLoading(self)

        case .failure(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    // MARK: - Body capture

    /// URLSession strips `httpBody` and forwards the body through
    /// `httpBodyStream` instead; reconstruct it so tests can decode the JSON
    /// envelope they sent.
    private static func drainBody(from stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
