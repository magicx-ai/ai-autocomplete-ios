//
//  AutocompleteNetworkLog.swift
//  SwiftUIDemo
//
//  A captured /suggest exchange for the demo's Network inspector. Built from the
//  controller's debug observer (see NetworkLogCapture) out of the request and
//  response objects the controller already holds. Demo-only — the SDK ships no
//  logging type.
//

import Foundation

struct AutocompleteNetworkLog: Identifiable, Equatable {
    enum Kind: String {
        case suggest
    }

    let id = UUID()

    /// Which endpoint produced this exchange (only `/suggest` is observed).
    let kind: Kind

    /// Pretty-printed JSON of the `AutocompleteRequest` that was sent.
    let requestBody: String

    /// Pretty-printed JSON of the decoded `AutocompleteResponse`, or `nil` when
    /// the request failed (error or cancellation).
    let responseBody: String?

    /// Error description when the request didn't complete.
    let errorDescription: String?

    /// `true` when the request was superseded by a newer fetch (fast typing)
    /// rather than failing for another reason. Lets the inspector collapse the
    /// cancellation bursts fast typing produces.
    let isCancelled: Bool

    /// Round-trip duration in milliseconds (monotonic).
    let durationMs: Int

    /// When the request resolved.
    let startedAt: Date

    var isSuccess: Bool { errorDescription == nil && !isCancelled }

    /// A one-line summary: `ok · 142 ms · suggest`.
    var summary: String {
        let status: String
        if isCancelled {
            status = "cancelled"
        } else if errorDescription != nil {
            status = "error"
        } else {
            status = "ok"
        }
        return "\(status) · \(durationMs) ms · \(kind.rawValue)"
    }

    /// A copy-ready transcript of the full exchange.
    var formatted: String {
        var lines: [String] = []
        lines.append("[\(kind.rawValue)] \(durationMs) ms · \(startedAt.formatted(.iso8601))")
        if let errorDescription { lines.append("error: \(errorDescription)") }

        lines.append("")
        lines.append("▶ REQUEST")
        lines.append(requestBody.isEmpty ? "(empty)" : requestBody)

        if let responseBody {
            lines.append("")
            lines.append("◀ RESPONSE")
            lines.append(responseBody.isEmpty ? "(empty)" : responseBody)
        }
        return lines.joined(separator: "\n")
    }
}
