//
//  NetworkLogCapture.swift
//  SwiftUIDemo
//
//  Bridges the SDK's debug-only `networkObserver` seam into the demo's
//  NetworkLogStore. The `@_spi(Debug)` import reaches the seam without it being
//  part of the SDK's public API; the logging itself lives entirely here, so the
//  shipped framework carries no capture code.
//

@_spi(Debug) import AIAutocompleteCore
import Foundation

enum NetworkLogCapture {
    /// Routes every `/suggest` round-trip the SDK makes into `store`. Call once
    /// at app launch. Present in all demo builds (Debug and TestFlight) — the
    /// seam is nil in any consumer of the released SDK.
    @MainActor static func install(into store: NetworkLogStore) {
        AIAutocompleteController.networkObserver = { request, response, error, duration in
            // Stamp the completion time here, in the order exchanges resolve;
            // the record hop below runs as a separate (unordered) main-actor job.
            let resolvedAt = Date()
            // The observer fires on the main actor, but its type is a plain
            // `@Sendable` closure, so hop explicitly to record.
            Task { @MainActor in
                store.record(makeLog(
                    request: request, response: response, error: error,
                    duration: duration, resolvedAt: resolvedAt
                ))
            }
        }
    }

    private static func makeLog(
        request: AutocompleteRequest,
        response: AutocompleteResponse?,
        error: AIAutocompleteError?,
        duration: Duration,
        resolvedAt: Date
    ) -> AutocompleteNetworkLog {
        var responseBody: String?
        if let response { responseBody = encode(ResponseMirror(response)) }

        var errorDescription: String?
        var isCancelled = false
        if let error {
            errorDescription = String(describing: error)
            if case .cancelled = error { isCancelled = true }
        }

        return AutocompleteNetworkLog(
            kind: .suggest,
            requestBody: encode(request),
            responseBody: responseBody,
            errorDescription: errorDescription,
            isCancelled: isCancelled,
            durationMs: milliseconds(duration),
            startedAt: resolvedAt
        )
    }

    /// `AutocompleteResponse` is `Decodable`-only in the SDK, so this demo-local
    /// `Encodable` mirror lets the inspector pretty-print the decoded response
    /// (its nested `InputItem` / `Suggestion` are already `Codable`) without
    /// adding any conformance to the SDK.
    private struct ResponseMirror: Encodable {
        struct Data: Encodable {
            let rawQuery: String
            let isReady: Bool?
            let input: [InputItem]
            let suggestions: [Suggestion]
        }
        let data: Data

        init(_ response: AutocompleteResponse) {
            data = Data(
                rawQuery: response.data.rawQuery,
                isReady: response.data.isReady,
                input: response.data.input,
                suggestions: response.data.suggestions
            )
        }
    }

    private static func encode(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value),
              let string = String(data: data, encoding: .utf8) else {
            return ""
        }
        return string
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let (seconds, attoseconds) = duration.components
        return Int(seconds * 1000 + attoseconds / 1_000_000_000_000_000)
    }
}
