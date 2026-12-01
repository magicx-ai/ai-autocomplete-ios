import Foundation

/// The scripted backend behind ``FixtureServer``: a fixed list of parameters
/// the "server" asks for in order, and the rule for answering a request.
///
/// It models the one thing the real server does that the client depends on:
/// a parameter the request already answered (or skipped) is not suggested
/// again, so each answer narrows what comes back.
struct FixtureScenario {
    struct Pill {
        let parameter: String
        /// The pill label, e.g. `[type]`.
        let text: String
        let options: [String]
        /// `type.kind` on the wire (`date`, `date_range`); `nil` for a list.
        var kind: String?
        var dateFormat: String?
        var separator: String?
        /// `lead_in` on the wire: the joining word a picker types before its answer.
        var leadIn: String?
        /// `completes_word` on the wire: how a picked option joins the typed text.
        var completesWord: Bool?
    }

    /// Ghost text shown in the empty input.
    var placeholder: String
    var pills: [Pill]
    /// When the last typed word starts with one of these fragments, the response
    /// is a lone traditional-autocomplete suggestion offering the mapped completions.
    var traditional: [String: [String]] = [:]
    /// `meta.funnel_telemetry` on every response; `nil` leaves it out (off).
    var funnelTelemetry: Bool?
    /// `meta.visible_impression` on every response; `nil` leaves it out.
    var visibleImpression: Bool?
    /// Catalog items every response reports as matching the query
    /// (`custom_fields.items.matched`), which the dropdown draws as its product
    /// strip. Empty (the default) sends no `custom_fields` block.
    var matchedItems: [[String: Any]] = []

    /// The standard flow every scenario runs against unless it swaps in its own.
    static let standard = FixtureScenario(
        placeholder: "create a",
        pills: [
            Pill(parameter: "task", text: "[type]", options: ["email", "automation", "insight", "report"]),
            Pill(parameter: "tone", text: "[tone]", options: ["formal", "casual", "friendly"]),
            Pill(parameter: "audience", text: "[audience]", options: ["sales", "execs", "leads"])
        ]
    )

    func response(to request: FixtureServer.SuggestRequest) -> [String: Any] {
        let answered = Set(request.completedParams.compactMap { $0["parameter"] as? String })
        let requestID = request.meta["request_id"] as? String ?? "fixture"
        var suggestions: [[String: Any]] = []

        if let completions = traditionalCompletions(for: request.rawQuery) {
            suggestions.append([
                "parameter": "", "text": "", "required": false,
                "type": ["kind": "traditional_autocomplete"],
                "options": completions.map { ["text": $0, "parameter": "product", "is_tappable": true] }
            ])
        } else {
            if request.rawQuery.isEmpty && answered.isEmpty {
                suggestions.append([
                    "parameter": "placeholder", "text": placeholder, "required": true, "options": []
                ])
            }
            for pill in pills where !answered.contains(pill.parameter) {
                suggestions.append(wire(pill))
            }
        }

        var meta: [String: Any] = [
            "request_id": requestID,
            "request_at": "2026-01-01T00:00:00Z",
            "schema_version": "1.0"
        ]
        if let funnelTelemetry { meta["funnel_telemetry"] = funnelTelemetry }
        if let visibleImpression { meta["visible_impression"] = visibleImpression }
        var data: [String: Any] = [
            "raw_query": request.rawQuery,
            "input": [],
            "suggestions": suggestions,
            "is_ready": true
        ]
        if !matchedItems.isEmpty {
            data["custom_fields"] = [
                "applied_filters": [],
                "dropped_filters": [],
                "items": ["total": matchedItems.count, "matched": matchedItems]
            ]
        }
        return ["data": data, "meta": meta]
    }

    private func traditionalCompletions(for rawQuery: String) -> [String]? {
        guard let lastWord = rawQuery.lowercased().split(whereSeparator: \.isWhitespace).last else { return nil }
        return traditional.first { lastWord.hasPrefix($0.key.lowercased()) }?.value
    }

    private func wire(_ pill: Pill) -> [String: Any] {
        var suggestion: [String: Any] = [
            "parameter": pill.parameter,
            "text": pill.text,
            "required": true,
            "options": pill.options.map {
                ["text": $0, "parameter": pill.parameter, "is_tappable": true] as [String: Any]
            }
        ]
        if let kind = pill.kind {
            var type: [String: Any] = ["kind": kind]
            if let dateFormat = pill.dateFormat { type["date_format"] = dateFormat }
            if let separator = pill.separator { type["separator"] = separator }
            suggestion["type"] = type
        }
        if let leadIn = pill.leadIn { suggestion["lead_in"] = leadIn }
        if let completesWord = pill.completesWord { suggestion["completes_word"] = completesWord }
        return suggestion
    }
}
