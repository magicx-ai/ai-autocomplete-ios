import Foundation

/// A date the user wrote into the query themselves, being answered with the
/// calendar.
///
/// The server marks a span of the raw query as a date and returns the literal
/// text the user typed — no normalized value — so `iso` is what that text could
/// be read as, or `nil` when it could not be read confidently.
public struct IdentifiedDateEdit: Sendable, Equatable {
    /// The identified param this pick is answering.
    public let id: UUID
    /// Its parameter, which the committed param inherits.
    public let parameter: String
    /// UTF-16 offsets bounding the span being replaced.
    public let anchor: Int
    public let tail: Int
    /// The span's text when the pick opened. Re-checked against those offsets
    /// before anything is spliced.
    public let text: String
    /// `YYYY-MM-DD` the span was read as, or `nil` when it could not be read.
    public let iso: String?
}

// Tapping a date the user wrote in their own words opens the calendar on it.
//
// Ported from the JS SDK, where the same feature landed after the datepicker
// itself. The UI needs no part in this: the dropdown already swaps in the
// calendar whenever `dateView` is non-nil, so making that property answer for
// an identified span is what puts the picker on screen.
extension AIAutocompleteController {

    /// Open the calendar for a span the server identified as a date.
    ///
    /// Returns `false` for anything else — an identified span whose `type` the
    /// server didn't name as a date stays inert, however date-like its
    /// parameter name or text look. (A `date_range` span also stays inert:
    /// identified spans only have a single-date picker here.)
    ///
    /// The span's own text is read for a starting month, but failing to read it
    /// is not a failure: the calendar opens either way, and whatever the user
    /// picks replaces the span with the SDK's canonical form. So an unreadable
    /// "sometime next week" still ends up a clean answer — it just opens on the
    /// current month with nothing marked rather than on the month it names.
    @discardableResult
    public func startEditingIdentified(_ paramID: UUID) -> Bool {
        if editingIdentified?.id == paramID { return true }
        guard let param = identifiedParams.first(where: { $0.id == paramID }) else { return false }
        guard FormatType.resolve(declared: param.type) == .date else { return false }
        guard let anchor = identifiedAnchor(of: paramID) else { return false }
        dateRangeSelection = nil

        editingIdentified = IdentifiedDateEdit(
            id: paramID,
            parameter: param.parameter,
            anchor: anchor,
            tail: anchor + param.text.utf16.count,
            text: param.text,
            iso: Self.resolveIdentifiedDate(param))
        // Two competing answers to "what is the dropdown for" is exactly the
        // state `startEditingParam` clears in the other direction.
        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        caretOffset = anchor + param.text.utf16.count
        activeIndex = -1
        return true
    }

    /// Close the calendar opened for an identified span, leaving its words
    /// untouched.
    public func exitEditingIdentified() {
        guard editingIdentified != nil else { return }
        editingIdentified = nil
        activeIndex = -1
    }

    /// Replace an identified span with the day the user picked.
    ///
    /// The span becomes an ordinary completed param, so from here on it is
    /// indistinguishable from a date answered through a pill — same chip, same
    /// `{{TYPE_N}}` token in the raw query, same `completed_params` entry. The
    /// identified param it came from is dropped: its text no longer exists in
    /// the input.
    func commitIdentifiedDate(_ option: SuggestionOption) {
        guard let editing = editingIdentified else { return }

        // The offsets were captured when the pick opened. If anything moved the
        // text since, they bound something else now, and splicing at them would
        // rewrite a part of the query the user never touched. Every known path
        // clears this state, so reaching here means a new one appeared; abandon
        // the pick rather than corrupt the input.
        let utf16 = text.utf16
        guard editing.anchor >= 0, editing.tail <= utf16.count, editing.anchor <= editing.tail,
              let anchorIdx = utf16.index(utf16.startIndex, offsetBy: editing.anchor)
                  .samePosition(in: text),
              let tailIdx = utf16.index(utf16.startIndex, offsetBy: editing.tail)
                  .samePosition(in: text),
              String(text[anchorIdx..<tailIdx]) == editing.text else {
            editingIdentified = nil
            activeIndex = -1
            return
        }

        let before = String(text[..<anchorIdx])
        let after = String(text[tailIdx...])
        // Same capitalisation and trailing-space conventions the re-edit path
        // uses, so a date committed this way is spaced like every other answer.
        let optionText: String
        if editing.anchor == 0, let first = option.text.first {
            optionText = String(first).uppercased() + option.text.dropFirst()
        } else {
            optionText = option.text
        }
        let needsTrailingSpace = after.isEmpty || after.first != " "
        let replacement = needsTrailingSpace ? "\(optionText) " : optionText
        let newText = before + replacement + after
        // Caret goes to the END of the input — same rule as the other answer
        // paths (`selectOption` / `selectOptionInEditMode`): `fetchNow` below
        // asks for the next suggestion, and the dropdown only opens with the
        // caret at the end of the text (`isCaretAtEnd`), so a date answered
        // mid-text must not strand the caret after the replacement.
        let caret = newText.utf16.count

        let param = CompletedParamState(
            placeholder: "",
            parameter: editing.parameter,
            text: optionText,
            suggestionParameter: editing.parameter,
            suggestionPlaceholder: Self.identifiedLabel(for: editing.parameter),
            // No cached options to inherit — a calendar answers this param, and
            // re-editing it builds a fresh month rather than filtering a list.
            options: [],
            metadata: option.metadata,
            // Re-edit picks its picker from this descriptor alone, so without
            // it the chip would re-open as an empty option list. Only the kind
            // is carried: the text above is the calendar's default rendering,
            // not the span's declared `date_format`.
            type: SuggestionType(kind: "date"),
            icon: option.icon,
            iconSvg: option.iconSvg,
            imageURL: option.imageURL)

        // A calendar answer records no skeleton mirror — day cells have no
        // skeleton form — and drops any mirror a previous answer left behind,
        // so the fetch below can never resurrect stale rows.
        clearSkeletonMirror()
        // Answered by tapping a day, like a pill-driven date. A calendar's
        // "other options" are the rest of the month, which says nothing, and a
        // day has no list position. Mirrors the JS identified-date commit.
        fireOptionTelemetry(chipOrigin: .tap, optionEventData(
            selectedText: option.text,
            otherTexts: [],
            rawQuery: QueryBuilder.build(text: text, completedParams: completedParams).rawQuery,
            key: editing.parameter,
            serverOptions: []
        ))

        text = newText
        completedParams.append(param)
        identifiedParams.removeAll { $0.id == editing.id }
        newParamID = param.id
        filterBase = caret
        caretOffset = caret
        editingIdentified = nil
        activeIndex = -1
        pillTapped = false
        skipNextFetch = true
        // Answering an identified span is a third selection path alongside
        // `selectOption` and `selectOptionInEditMode`, and owes the same ~170ms
        // window: it holds the picked date visible instead of flashing the
        // loading skeleton for the fetch below (`inlineLoading`), and makes a
        // skip arriving in that window a no-op (`skipActivePill`).
        // `startSelectionAnimationTimer` only ever *clears* the flag.
        inSelectionAnimation = true
        refreshSegments()
        startSelectionAnimationTimer()
        // Answering a parameter goes back to the server on the same terms as
        // any other answer, so what it suggests next accounts for the date.
        fetchNow()
    }

    /// Keep an open date pick pointing at a live identified param.
    ///
    /// `identifiedParams` is replaced wholesale by every response, and each
    /// entry is minted with a fresh id — so a response landing mid-pick
    /// orphans `editingIdentified.id` even when the span itself is untouched.
    /// Abandoning the pick on a missing id would therefore close the calendar
    /// under the user on every debounced fetch, which is why this re-binds to
    /// the entry still covering the span and only gives up when the span is
    /// genuinely gone — claimed by a completed param, or edited away.
    ///
    /// Located by POSITION. Matching on text alone would re-bind to the first
    /// span with those words, which is the wrong one when the same date is
    /// written twice ("meet on monday … call back monday"): the id would name
    /// the first while the offsets still bound the second.
    ///
    /// Hangs off `refreshSegments` for the same reason the identified-param
    /// invariant does — it is the one path every mutation passes through, so a
    /// future writer doesn't have to remember.
    func rebindIdentifiedEdit() {
        guard let editing = editingIdentified else { return }
        if identifiedParams.contains(where: { $0.id == editing.id }) { return }

        var position = 0
        for segment in segments {
            switch segment {
            case .text(let value), .completed(let value, _):
                position += value.utf16.count
            case .identified(let value, let param):
                if position == editing.anchor, value == editing.text {
                    editingIdentified = IdentifiedDateEdit(
                        id: param.id,
                        parameter: editing.parameter,
                        anchor: editing.anchor,
                        tail: editing.tail,
                        text: editing.text,
                        iso: editing.iso)
                    return
                }
                position += value.utf16.count
            }
        }
        editingIdentified = nil
        activeIndex = -1
    }

    // MARK: - Reading the span

    /// The pill-bar label for a date answered from a span the user wrote.
    ///
    /// Every other completed param carries its source `Suggestion.text` — a
    /// phrase written to be read ("Due date"). A span the user wrote has no
    /// source suggestion to borrow one from, only the wire `parameter`, so that
    /// name is read back into words: `travel_date` and `travelDate` both become
    /// "travel date". Without this the raw name is what shows in the dropdown's
    /// pill bar the moment that param is re-edited.
    static func identifiedLabel(for parameter: String) -> String {
        let words = FormatType.tokenize(parameter)
        // `tokenize` keeps ASCII alphanumerics only, so a parameter written in
        // another script leaves nothing behind — the raw name beats a blank.
        return words.isEmpty ? parameter : words.joined(separator: " ")
    }

    /// The `YYYY-MM-DD` for an identified date param.
    ///
    /// A date carried on the param (the response's `iso_date`) wins. Otherwise
    /// the span's own text is parsed with ``LooseDate/parse(_:now:)``, which
    /// returns `nil` for text it cannot read, such as a relative phrase.
    static func resolveIdentifiedDate(_ param: IdentifiedParamState) -> String? {
        if let declared = param.isoDate, Self.monthView(fromISO: declared) != nil { return declared }
        return LooseDate.parse(param.text)
    }

    /// The month a `YYYY-MM-DD` falls in, or `nil` when it isn't one.
    ///
    /// Parsed here rather than through `DateGrid`, which reads *display* text
    /// ("Tuesday", "March 23") — this reads the machine form the span resolved to.
    static func monthView(fromISO iso: String) -> DateMonthView? {
        let parts = iso.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }
        return DateMonthView(year: year, month: month)
    }

    /// UTF-16 offset where an identified param's span begins.
    ///
    /// Located by walking the rendered segments, the same way the chip hit-test
    /// does — matching on text alone would find the first span with those
    /// words, which is the wrong one when the same date is written twice.
    private func identifiedAnchor(of paramID: UUID) -> Int? {
        var position = 0
        for segment in segments {
            switch segment {
            case .text(let value), .completed(let value, _):
                position += value.utf16.count
            case .identified(let value, let param):
                if param.id == paramID { return position }
                position += value.utf16.count
            }
        }
        return nil
    }
}
