//
//  NetworkLogView.swift
//  SwiftUIDemo
//
//  The Network tab: a live, copyable inspector over the captured `/suggest`
//  exchanges. Each row expands to pretty-printed request and response bodies;
//  the toolbar copies the whole session or clears it.
//

import SwiftUI
import UIKit

struct NetworkLogView: View {
    @Environment(NetworkLogStore.self) private var store

    var body: some View {
        NavigationStack {
            Group {
                if store.isEmpty {
                    ContentUnavailableView(
                        "No network activity",
                        systemImage: "antenna.radiowaves.left.and.right.slash",
                        description: Text("Requests and responses appear here as you type in the other tabs.")
                    )
                } else {
                    List {
                        ForEach(store.rows) { row in
                            switch row {
                            case .exchange(let entry):
                                NetworkLogRow(entry: entry)
                            case .cancelledRun(let latest, let count):
                                CancelledRunRow(latest: latest, count: count)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Network")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = store.transcript
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                    .disabled(store.isEmpty)

                    Button(role: .destructive) {
                        store.clear()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(store.isEmpty)
                }
            }
        }
    }
}

/// One captured exchange — a status-dotted summary header that expands to the
/// pretty-printed request/response bodies plus a one-tap copy of the whole
/// transcript.
private struct NetworkLogRow: View {
    let entry: AutocompleteNetworkLog
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                section("REQUEST", body: entry.requestBody)
                if let responseBody = entry.responseBody {
                    section("RESPONSE", body: responseBody)
                }
                if let errorDescription = entry.errorDescription {
                    section("ERROR", body: errorDescription)
                }
                Button {
                    UIPasteboard.general.string = entry.formatted
                } label: {
                    Label("Copy exchange", systemImage: "doc.on.doc")
                        .font(.footnote)
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        } label: {
            header
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.kind.rawValue.uppercased())
                    .font(.caption.weight(.semibold))
                Text(entry.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(entry.startedAt.formatted(date: .omitted, time: .standard))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var statusColor: Color {
        if entry.errorDescription != nil { return .red }
        return entry.isSuccess ? .green : .orange
    }

    private func section(_ title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(body.isEmpty ? "(empty)" : body)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// A collapsed run of consecutive cancellations — one compact, non-expandable
/// row with a count badge, so the bursts fast typing produces don't flood the
/// list. Cancellations carry no response worth inspecting.
private struct CancelledRunRow: View {
    let latest: AutocompleteNetworkLog
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(.gray)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text("CANCELLED")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(latest.kind.rawValue)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if count > 1 {
                Text("×\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(.secondarySystemFill), in: Capsule())
            }
            Text(latest.startedAt.formatted(date: .omitted, time: .standard))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
