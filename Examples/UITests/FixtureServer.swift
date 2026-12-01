import Foundation
import Network

/// A loopback HTTP server that plays the `/suggest` backend for the UI tests.
/// It runs inside the test runner process; the simulator shares the host's
/// loopback, so the app under test reaches it at `127.0.0.1:<port>`.
///
/// Every `/suggest` request is recorded (for request-count and wire-payload
/// assertions) and answered by the current ``FixtureScenario``. Any other path
/// (telemetry) gets a 204 and is recorded separately.
final class FixtureServer: @unchecked Sendable {
    /// One recorded `/suggest` request body, decoded.
    struct SuggestRequest {
        let json: [String: Any]

        var data: [String: Any] { json["data"] as? [String: Any] ?? [:] }
        var meta: [String: Any] { json["meta"] as? [String: Any] ?? [:] }
        var rawQuery: String { data["raw_query"] as? String ?? "" }
        var completedParams: [[String: Any]] { data["completed_params"] as? [[String: Any]] ?? [] }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "aia.fixture-server")
    private let lock = NSLock()

    private var _scenario: FixtureScenario
    private var _suggestRequests: [SuggestRequest] = []
    private var _telemetryBodies: [[String: Any]] = []
    private var _startingStatePaths: [String] = []
    private var _serveStartingState = true
    private var _responseDelay: TimeInterval = 0.05
    private var _failNextSuggests = 0

    init(scenario: FixtureScenario) throws {
        _scenario = scenario
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters)
    }

    /// Starts listening and returns once the port is bound.
    func start() throws {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, listener.port != nil else {
            throw NSError(domain: "FixtureServer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "fixture server did not bind a port"
            ])
        }
    }

    func stop() {
        listener.cancel()
    }

    /// The `/suggest` URL to hand the app under test.
    var suggestURL: String {
        "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/api/suggest"
    }

    // MARK: - Test controls

    var scenario: FixtureScenario {
        get { locked { _scenario } }
        set { locked { _scenario = newValue } }
    }

    /// Latency added to every `/suggest` response, so loading states are real
    /// but short. Raise it to hold a request in flight.
    var responseDelay: TimeInterval {
        get { locked { _responseDelay } }
        set { locked { _responseDelay = newValue } }
    }

    /// Answers the next `count` `/suggest` requests with a 500.
    func failNextSuggests(_ count: Int) {
        locked { _failNextSuggests = count }
    }

    var suggestRequests: [SuggestRequest] { locked { _suggestRequests } }
    var telemetryBodies: [[String: Any]] { locked { _telemetryBodies } }
    /// Paths of the credential-free starting-state `GET`s the app made.
    var startingStatePaths: [String] { locked { _startingStatePaths } }

    /// When `false`, a starting-state read answers 404, so the SDK must fall
    /// back to `/suggest`.
    var serveStartingState: Bool {
        get { locked { _serveStartingState } }
        set { locked { _serveStartingState = newValue } }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    // MARK: - HTTP

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let chunk { buffer.append(chunk) }
            if let request = HTTPRequest(buffer) {
                self.respond(to: request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        let json = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
        if request.path.contains("/starting-state/") {
            let (scenario, serve): (FixtureScenario, Bool) = locked {
                _startingStatePaths.append(request.path)
                return (_scenario, _serveStartingState)
            }
            guard serve else {
                send(status: "404 Not Found", body: Data(), on: connection, after: 0)
                return
            }
            // The starting state is the answer to an empty request.
            let response = scenario.response(to: SuggestRequest(json: ["data": [:], "meta": ["request_id": "starting-state"]]))
            let body = (try? JSONSerialization.data(withJSONObject: response)) ?? Data("{}".utf8)
            send(status: "200 OK", body: body, on: connection, after: 0)
            return
        }
        guard request.path.hasSuffix("/suggest") else {
            locked { _telemetryBodies.append(json) }
            send(status: "204 No Content", body: Data(), on: connection, after: 0)
            return
        }
        let recorded = SuggestRequest(json: json)
        let (scenario, delay, fail): (FixtureScenario, TimeInterval, Bool) = locked {
            _suggestRequests.append(recorded)
            let fail = _failNextSuggests > 0
            if fail { _failNextSuggests -= 1 }
            return (_scenario, _responseDelay, fail)
        }
        if fail {
            let body = Data(#"{"error":"fixture failure"}"#.utf8)
            send(status: "500 Internal Server Error", body: body, on: connection, after: delay)
            return
        }
        let response = scenario.response(to: recorded)
        let body = (try? JSONSerialization.data(withJSONObject: response)) ?? Data("{}".utf8)
        send(status: "200 OK", body: body, on: connection, after: delay)
    }

    private func send(status: String, body: Data, on connection: NWConnection, after delay: TimeInterval) {
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        let payload = Data(head.utf8) + body
        queue.asyncAfter(deadline: .now() + delay) {
            connection.send(content: payload, completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

/// A complete HTTP/1.1 request parsed out of a receive buffer; `nil` until the
/// headers and the full `Content-Length` body have arrived.
private struct HTTPRequest {
    let path: String
    let body: Data

    init?(_ buffer: Data) {
        let separator = Data("\r\n\r\n".utf8)
        guard let headerEnd = buffer.range(of: separator),
              let head = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8)
        else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.first?.split(separator: " ") ?? []
        guard requestLine.count >= 2 else { return nil }
        var contentLength = 0
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == "content-length" {
                contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            }
        }
        let bodyStart = headerEnd.upperBound
        guard buffer.count - bodyStart >= contentLength else { return nil }
        path = String(requestLine[1])
        body = buffer.subdata(in: bodyStart..<(bodyStart + contentLength))
    }
}
