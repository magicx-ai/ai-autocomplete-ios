import Foundation

// Telemetry payload builders — the pure "what does this event carry" slice of
// `/telemetry/events`.
//
// Lives in its own file rather than in `AIAutocompleteController.swift` because
// that file sits at the `file_length` limit. Both members are pure functions of
// their arguments plus `configuration` and the funnel switch, so nothing here
// reaches file-private state; the dispatch half (`fireTelemetry`, which owns the client and the
// session id) deliberately stays behind in the main file.

extension AIAutocompleteController {

    /// Fires one tapped `option` event per value in `picked` — a single tap,
    /// or every value of a multi_select answer. Reads the pre-mutation values
    /// the selection captured. For a picker pass `[]` for both lists: "the
    /// options the user passed over" is a signal for a list someone read, not
    /// the other ~30 days of a month or options a time wheel never showed.
    func fireSelectionTelemetry(
        picked: [SuggestionOption],
        shown: [SuggestionOption],
        rawQuery: String,
        key: String,
        serverOptions: [SuggestionOption]
    ) {
        for option in picked {
            fireOptionTelemetry(chipOrigin: .tap, optionEventData(
                selectedText: option.text,
                otherTexts: shown.filter { $0.text != option.text }.map(\.text),
                rawQuery: rawQuery,
                key: key,
                serverOptions: serverOptions
            ))
        }
    }

    /// How a chip was made — wire field `chip_origin` on the `option` event.
    enum ChipOrigin: String {
        /// The user picked the option from the dropdown (or the calendar).
        case tap
        /// Typed text matched the option exactly and was promoted.
        case typed
    }

    /// Sends an `option` event built by `optionEventData`, tagged with how the
    /// chip was made. Like `key` and `position`, `chip_origin` is a funnel
    /// field: while funnel telemetry is off the event keeps the payload it
    /// always had. Mirrors the JS SDK's `ChipOrigin`.
    func fireOptionTelemetry(chipOrigin: ChipOrigin, _ queryData: JSONValue) {
        guard isFunnelTelemetryOn, case .object(var fields) = queryData else {
            fireTelemetry(.option, queryData: queryData)
            return
        }
        fields["chip_origin"] = .string(chipOrigin.rawValue)
        fireTelemetry(.option, queryData: .object(fields))
    }

    /// - Parameters:
    ///   - key: the answered pill's `parameter`, the `key` that pill has in an
    ///     `impression`.
    ///   - serverOptions: that pill's options in server order, used to rank the
    ///     selection. Pass `[]` for a calendar, where a day has no list position.
    func optionEventData(
        selectedText: String,
        otherTexts: [String],
        rawQuery: String,
        key: String,
        serverOptions: [SuggestionOption]
    ) -> JSONValue {
        var fields: [String: JSONValue] = ["raw_query": .string(rawQuery)]
        // `maskCompletedText` withholds option texts here exactly as the
        // wire payload withholds completed-param text (tdb.md §5.3.1, §11.5 —
        // a deliberate divergence from React, which doesn't mask telemetry):
        // the selected option becomes the param's `text`, so sending it via
        // telemetry would leak what `/suggest` masks. `raw_query` stays —
        // completed text is already collapsed to `{{PLACEHOLDER}}` tokens.
        if !configuration.maskCompletedText {
            fields["selected_option"] = .string(selectedText)
            fields["other_options"] = .array(otherTexts.map(JSONValue.string))
        }
        // Which pill an option answered, and where it sat, are funnel fields:
        // while funnel telemetry is off, an option event keeps the payload it
        // always had. `position` names the selection as precisely as its
        // text does, so masking withholds it too. `key` is the server's own
        // suggestion parameter and stays.
        if isFunnelTelemetryOn {
            fields["key"] = .string(key)
            let position = configuration.maskCompletedText
                ? nil
                : Self.optionPosition(of: selectedText, in: serverOptions)
            fields["position"] = position.map(JSONValue.int) ?? .null
        }
        return .object(fields)
    }

    func pillEventData(
        selectedPillText: String,
        otherPillTexts: [String],
        rawQuery: String
    ) -> JSONValue {
        // Pill texts are the server's own suggestion labels ("[type]"), never
        // user-completed values, so they stay even under `maskCompletedText` —
        // the wire payload likewise always sends `placeholder` + `parameter`.
        .object([
            "raw_query": .string(rawQuery),
            "selected_pill": .string(selectedPillText),
            "other_pills": .array(otherPillTexts.map(JSONValue.string))
        ])
    }
}
