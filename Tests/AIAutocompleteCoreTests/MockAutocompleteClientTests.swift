import XCTest
@testable import AIAutocompleteCore

final class MockAutocompleteClientTests: XCTestCase {

    func testReturnsFallbackWhenQueueIsEmpty() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))

        let response = try await mock.suggest(Self.makeRequest(rawQuery: "ping"))

        XCTAssertEqual(response.meta.requestId, AutocompleteResponse.empty.meta.requestId)
        let count = await mock.invocationCount
        XCTAssertEqual(count, 1)
    }

    func testDrainsQueueInFIFOOrderThenFallsBack() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))

        let first = Self.makeResponse(requestId: "first")
        let second = Self.makeResponse(requestId: "second")
        await mock.enqueue([.success(first), .success(second)])

        let r1 = try await mock.suggest(Self.makeRequest(rawQuery: "a"))
        let r2 = try await mock.suggest(Self.makeRequest(rawQuery: "b"))
        let r3 = try await mock.suggest(Self.makeRequest(rawQuery: "c"))

        XCTAssertEqual(r1.meta.requestId, "first")
        XCTAssertEqual(r2.meta.requestId, "second")
        XCTAssertEqual(r3.meta.requestId, AutocompleteResponse.empty.meta.requestId)
    }

    func testPropagatesScriptedFailures() async {
        let mock = MockAutocompleteClient(default: .success(.empty))
        await mock.enqueue(.failure(.http(status: 500, message: "boom")))

        do {
            _ = try await mock.suggest(Self.makeRequest(rawQuery: "x"))
            XCTFail("expected throw")
        } catch let error as AIAutocompleteError {
            guard case .http(let status, _) = error else {
                return XCTFail("wrong case: \(error)")
            }
            XCTAssertEqual(status, 500)
        } catch {
            XCTFail("wrong error type: \(error)")
        }
    }

    func testCapturesEachInboundRequest() async throws {
        let mock = MockAutocompleteClient(default: .success(.empty))

        _ = try await mock.suggest(Self.makeRequest(rawQuery: "alpha"))
        _ = try await mock.suggest(Self.makeRequest(rawQuery: "beta"))

        let received = await mock.receivedRequests
        XCTAssertEqual(received.map(\.data.rawQuery), ["alpha", "beta"])
    }

    // MARK: - Helpers

    private static func makeRequest(rawQuery: String) -> AutocompleteRequest {
        AutocompleteRequest(
            data: AutocompleteRequest.Body(rawQuery: rawQuery, completedParams: []),
            meta: AutocompleteRequest.Meta(
                requestId: UUID().uuidString,
                sessionId: "session-1",
                requestAt: "2026-05-28T00:00:00Z",
                language: "en-US",
                clientVersion: "0.0.1"
            )
        )
    }

    private static func makeResponse(requestId: String) -> AutocompleteResponse {
        AutocompleteResponse(
            data: AutocompleteResponse.Body(
                rawQuery: "",
                input: [],
                suggestions: [],
                isReady: true
            ),
            meta: AutocompleteResponse.Meta(
                requestId: requestId,
                requestAt: "2026-05-28T00:00:00Z"
            )
        )
    }
}
