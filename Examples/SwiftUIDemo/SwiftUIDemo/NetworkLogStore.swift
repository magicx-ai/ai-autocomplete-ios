//
//  NetworkLogStore.swift
//  SwiftUIDemo
//
//  Newest-first buffer of captured /suggest exchanges, shared across the demo's
//  tabs via the environment. Populated by NetworkLogCapture (the controller's
//  debug observer); the AutocompleteNetworkLog type and all logging live in the
//  demo, never in the SDK.
//

import Foundation
import Observation

@MainActor
@Observable
final class NetworkLogStore {
    /// Single instance: the controller observer is installed once at launch and
    /// the Network tab reads the same store.
    static let shared = NetworkLogStore()
    nonisolated init() {}

    /// Captured exchanges, most recent first.
    private(set) var entries: [AutocompleteNetworkLog] = []

    /// Cap so a long session can't grow unbounded.
    private let limit = 200

    var isEmpty: Bool { entries.isEmpty }

    func record(_ entry: AutocompleteNetworkLog) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast() }
    }

    func clear() { entries.removeAll() }

    /// A display row: either a single exchange, or a collapsed run of
    /// consecutive cancellations (the bursts fast typing produces).
    enum Row: Identifiable {
        case exchange(AutocompleteNetworkLog)
        case cancelledRun(latest: AutocompleteNetworkLog, count: Int)

        var id: UUID {
            switch self {
            case .exchange(let entry): return entry.id
            case .cancelledRun(let latest, _): return latest.id
            }
        }
    }

    /// `entries` (newest first) with consecutive cancellations folded into one
    /// `cancelledRun` row carrying the run length.
    var rows: [Row] {
        Self.group(entries)
    }

    /// Whole-session transcript (oldest first) for a single copy action, with
    /// cancellation bursts truncated to one counted line.
    var transcript: String {
        Self.group(entries).reversed().map { row in
            switch row {
            case .exchange(let entry):
                return entry.formatted
            case .cancelledRun(let latest, let count):
                let suffix = count > 1 ? " ×\(count)" : ""
                return "[\(latest.kind.rawValue)] cancelled\(suffix) — \(latest.startedAt.formatted(.iso8601))"
            }
        }
        .joined(separator: "\n\n" + String(repeating: "─", count: 44) + "\n\n")
    }

    /// Folds consecutive `isCancelled` entries (in the given newest-first order)
    /// into a single `cancelledRun` row; everything else passes through.
    private static func group(_ entries: [AutocompleteNetworkLog]) -> [Row] {
        var rows: [Row] = []
        var index = entries.startIndex
        while index < entries.endIndex {
            let entry = entries[index]
            guard entry.isCancelled else {
                rows.append(.exchange(entry))
                index += 1
                continue
            }
            var end = index
            while end < entries.endIndex, entries[end].isCancelled { end += 1 }
            // entries are newest-first, so `entry` is the most recent in the run.
            rows.append(.cancelledRun(latest: entry, count: end - index))
            index = end
        }
        return rows
    }
}
