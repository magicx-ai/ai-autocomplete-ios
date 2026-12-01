import Foundation

// The location search field: a location parameter the server sends without
// options is answered by searching the server's location route, not by a list.
//
// Ported from the JS SDK's `AIAutocomplete.setLocationQuery` /
// `moveLocationHighlight` / `commitLocation` / `setLocationFieldFocused` and
// `derive/state.ts` (`locationView`). As with the time wheel, the core owns the
// field's text and results; a view only reports typing and picks.
// `filteredOptions` is empty for a location pill, and the answer is committed
// through ``commitLocation(at:)``.
extension AIAutocompleteController {

    // MARK: - Derived

    /// What the location search field shows. `nil` unless
    /// ``activeFormatType`` is ``FormatType/location``.
    ///
    /// Text and results are honoured only while tagged with the current pill
    /// (see `dateViewKey`); otherwise the field opens empty — or, in re-edit,
    /// on the answer being replaced.
    public var locationView: LocationView? {
        guard activeFormatType == .location else { return nil }
        if let draft = locationDraft, draft.key == dateViewKey { return draft.view }
        let editing = editingAnchor == nil ? nil : editingParam
        return LocationView(
            query: editing?.text ?? "",
            places: [],
            status: isLocationSearchEnabled ? .idle : .unavailable,
            highlighted: -1
        )
    }

    /// The widget holds focus: the input, or the location field inside the
    /// dropdown. Gates `isDropdownOpen` and `onFocus` / `onBlur`.
    var isWidgetFocused: Bool { isFocused || isLocationFieldFocused }

    /// A consumer's option override for a location parameter answers it from
    /// the consumer's own list, so the search field gives way to options.
    func honoringLocationOverride(_ format: FormatType, parameter: String?) -> FormatType {
        guard format == .location, let parameter, configuration.optionOverrides[parameter] != nil else {
            return format
        }
        return .options
    }

    // MARK: - Typing, moving and committing

    /// Sets the text of the location search field. No-op unless a location
    /// pill is active.
    ///
    /// A phrase of at least two characters asks the server's location search
    /// after a 250 ms pause; each new phrase cancels the search before it.
    /// The last results stay listed while the next search loads, with nothing
    /// highlighted, so committing can't answer with a place found for an
    /// older phrase.
    public func setLocationQuery(_ query: String) {
        guard let view = locationView else { return }
        let key = dateViewKey
        cancelLocationSearch()
        let endpoint = locationEndpoint()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let status: LocationStatus
        if endpoint == nil {
            status = .unavailable
        } else if trimmed.count < LocationSearch.minimumQueryLength {
            status = .idle
        } else {
            status = .loading
        }
        locationDraft = LocationSearchDraft(key: key, view: LocationView(
            query: query,
            places: status == .loading ? view.places : [],
            status: status,
            highlighted: -1
        ))
        guard status == .loading, let endpoint else { return }
        runLocationSearch(key: key, query: query, trimmed: trimmed, endpoint: endpoint)
    }

    /// Moves the highlight through the location results by `delta`, wrapping
    /// around (ArrowDown / ArrowUp in the JS field). No-op while a search
    /// loads or when nothing was found.
    public func moveLocationHighlight(by delta: Int) {
        guard let view = locationView, let draft = locationDraft, draft.key == dateViewKey,
              !view.places.isEmpty, view.status != .loading else { return }
        let count = view.places.count
        let from = view.highlighted < 0 ? (delta > 0 ? -1 : 0) : view.highlighted
        let next = ((from + delta) % count + count) % count
        locationDraft = LocationSearchDraft(key: draft.key, view: LocationView(
            query: view.query,
            places: view.places,
            status: view.status,
            highlighted: next
        ))
    }

    /// Answers the active location pill: with the place at `index` (a tapped
    /// row), else the highlighted place, else the typed text as written.
    /// No-op when there is neither a place nor any text.
    ///
    /// A picked place reads `Seattle, WA` and carries
    /// `metadata["aiaPlace"] = {"id": …, "name": …}`; typed text carries no metadata. The
    /// answer goes through ``selectOption(_:)`` like a tapped option, so
    /// re-edit, the lead-in, telemetry and the follow-up request reuse the
    /// ordinary answer path.
    public func commitLocation(at index: Int? = nil) {
        guard let view = locationView else { return }
        let position = index ?? view.highlighted
        let place = view.places.indices.contains(position) ? view.places[position] : nil
        let typed = view.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard place != nil || !typed.isEmpty else { return }
        cancelLocationSearch()
        locationLookup.sessionKey = nil
        locationLookup.sessionToken = nil
        let before = completedParams
        selectOption(LocationSearch.option(for: place, typed: typed, parameter: calendarParameter))
        // Answered: drop the search. Its key can recur (the server may suggest
        // the same parameter again; re-edit reuses `edit:<id>`), and a stale
        // search would reopen the field on the old phrase and places. Only on
        // an actual commit, so a refused selection keeps what the user typed.
        if completedParams != before {
            locationDraft = nil
        }
    }

    /// Reports that the location search field holds focus, or is about to
    /// take it. A view calls this *before* moving focus into the field, so
    /// the input's blur neither closes the dropdown nor fires `onBlur`.
    public func setLocationFieldFocused(_ focused: Bool) {
        guard focused != isLocationFieldFocused else { return }
        let wasFocused = isWidgetFocused
        isLocationFieldFocused = focused
        notifyFocusChange(from: wasFocused)
    }

    // MARK: - Internals

    /// Mirrors the input into the location field whenever the field is on
    /// screen with text it has not mirrored yet: each keystroke, and the
    /// question arriving after the text was typed ("going to paris", then the
    /// destination question). Keyed off state rather than the keystroke: the
    /// caret lands after the text, so a keystroke can read the panel closed
    /// until its caret arrives. Reopening the panel on unchanged text mirrors
    /// nothing, so a search typed in the field survives. JS
    /// `subscribeLocationMirror`.
    ///
    /// Keyed on the field's question (`dateViewKey`) as well as the text: a
    /// retyped location answer leaves its re-edit once the caret arrives, and
    /// the question it falls back to is a new field on the same text.
    func syncLocationMirror() {
        guard activeFormatType == .location else {
            locationLookup.mirrored = nil
            return
        }
        // The phrase is part of what was mirrored: a response can recognise
        // the typed place as another question's answer without the text or
        // the question changing, and the field has to let go of it then.
        let mirror = LocationLookup.Mirror(key: dateViewKey, text: "\(text)\n\(typedLocationPhrase)")
        guard isDropdownOpen, mirror != locationLookup.mirrored else { return }
        locationLookup.mirrored = mirror
        mirrorTypedIntoLocationSearch()
    }

    /// Re-runs ``syncLocationMirror()`` whenever what it reads changes. The
    /// keystroke and caret paths also call it directly, so the field follows
    /// the text in the same turn; this catches the rest (a response bringing
    /// the question, focus, a pill tap opening the panel). The re-check runs
    /// on the next main-actor turn, once the change has committed. Started
    /// once from `init`.
    func watchLocationMirror() {
        withObservationTracking {
            _ = activeFormatType == .location && isDropdownOpen ? "\(dateViewKey)\n\(text)" : nil
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncLocationMirror()
                self.watchLocationMirror()
            }
        }
    }

    /// Whether `value` is the text with a space added after words the top
    /// place's name is exactly (or its brackets hold), once the search for
    /// them has answered and while the field itself does not hold focus.
    /// JS `spacePicksTopPlace`.
    func spacePicksTopPlace(_ value: String) -> Bool {
        guard value == text + " ", activeFormatType == .location, !isLocationFieldFocused,
              let view = locationView, view.status == .done, let top = view.places.first
        else { return false }
        // The answered search must be for the words now in the input, not one
        // typed in the field or left from longer text since cut back.
        let typed = typedLocationQuery
        return typed == view.query && LocationSearch.placeMatches(top, typed: typed)
    }

    /// The place query the words after the last completed param make, as the
    /// field mirrors it. A span the server recognized as another parameter
    /// ("on the 27th" as the pick-up date) counts as a chip too, so the query
    /// starts after it; one recognized as the asked parameter stays in.
    /// JS `typedLocationQuery`.
    var typedLocationQuery: String {
        // A re-edit's phrase is the place name itself: nothing to cut.
        let phrase = typedLocationPhrase
        if isReEditingLocation { return phrase.trimmingCharacters(in: .whitespacesAndNewlines) }
        return LocationSearch.query(fromTyped: phrase)
    }

    private var isReEditingLocation: Bool { editingParam != nil && editingAnchor != nil }

    /// ``segments`` with the identified params a response recognised but the
    /// controller has not admitted yet: held until the word being typed ends,
    /// or waiting for the user to confirm them. They are another question's
    /// answer already, so the location field must not search for their words.
    /// They count only while the text is still what they were read from, give
    /// or take trailing spaces. JS `segmentsWithPending`.
    var segmentsWithPending: [Segment] {
        let pending = [heldIdentified, waitingIdentified].flatMap { held -> [IdentifiedParamState] in
            guard let held, text.hasPrefix(held.text),
                  text.dropFirst(held.text.count).allSatisfy(\.isWhitespace) else { return [] }
            return held.candidates
        }
        guard !pending.isEmpty else { return segments }
        let known = Set(identifiedParams.map(\.id))
        return Segments.derive(
            text: text,
            completedParams: completedParams,
            identifiedParams: identifiedParams + pending.filter { !known.contains($0.id) }
        )
    }

    /// The words typed for the place: after the last chip and any span
    /// recognized as another parameter. JS `typedLocationPhrase`.
    var typedLocationPhrase: String {
        if isReEditingLocation { return livePhrase }
        let asked = actionableSuggestions.first?.parameter
        var position = 0
        var end = Segments.completedParamsEnd(text: text, completedParams: completedParams)
        for segment in segmentsWithPending {
            switch segment {
            case .text(let value):
                position += value.utf16.count
            case .completed(let value, _):
                position += value.utf16.count
                end = max(end, position)
            case .identified(let value, let param):
                position += value.utf16.count
                if param.parameter != asked { end = max(end, position) }
            }
        }
        return Self.substringUTF16(from: text, start: end, length: text.utf16.count - end) ?? ""
    }

    /// While a location question is on screen, what the user types in the
    /// input is searched in the location field: only the place-name end of it
    /// ("going to paris" → "paris"). Typing in the field itself takes over
    /// while it holds focus. JS `mirrorTypedIntoLocationSearch`.
    ///
    /// The phrase is ``livePhrase`` (the text after the last completed param),
    /// not `optionQuery`, which reads `""` mid-word once a /suggest response
    /// lands.
    func mirrorTypedIntoLocationSearch() {
        // Only into a field on screen: a closed panel (`dropdownTrigger:
        // .manual` before a pill tap) shows no field, so nothing is searched.
        guard let view = locationView, isDropdownOpen, !isLocationFieldFocused else { return }
        let key = dateViewKey
        let query = typedLocationQuery
        guard query.count >= LocationSearch.minimumQueryLength else {
            // The words it mirrored were deleted, back to the last answer: the
            // search goes with them ("Book a Car fr" → "Book a Car "). Anything
            // shorter otherwise says nothing about the place, and a search the
            // user typed in the field stays.
            let deleted = typedLocationPhrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if deleted, !view.query.isEmpty,
               let searched = locationLookup.searched, searched.key == key, searched.text == view.query {
                locationLookup.searched = nil
                setLocationQuery("")
            }
            return
        }
        guard query != view.query else { return }
        setLocationQuery(query)
        locationLookup.searched = LocationLookup.Mirror(key: key, text: query)
    }

    /// Fires `onFocus` / `onBlur` when ``isWidgetFocused`` changed.
    func notifyFocusChange(from wasFocused: Bool) {
        let focused = isWidgetFocused
        guard focused != wasFocused else { return }
        if focused {
            configuration.onFocus?()
        } else {
            configuration.onBlur?()
        }
    }

    /// The field leaves with its pill, and a removed view reports no blur, so
    /// the core lets go of its focus itself — the JS SDK's store subscriber.
    /// Called from the observers of every input `dateViewKey` is built from.
    func dropStaleLocationFocus() {
        guard isLocationFieldFocused, locationView == nil else { return }
        setLocationFieldFocused(false)
    }

    private var isLocationSearchEnabled: Bool {
        isLocationRouteAvailable && configuration.locationSearch
    }

    private func locationEndpoint() -> URL? {
        guard isLocationSearchEnabled else { return nil }
        let api = configuration.apiConfig
        return LocationSearch.endpoint(
            suggest: api.endpoint ?? DefaultAutocompleteClient.defaultEndpoint,
            override: api.locationEndpoint
        )
    }

    private func runLocationSearch(key: String, query: String, trimmed: String, endpoint: URL) {
        if locationLookup.sessionKey != key || locationLookup.sessionToken == nil {
            locationLookup.sessionKey = key
            locationLookup.sessionToken = UUID().uuidString
        }
        let token = locationLookup.sessionToken ?? UUID().uuidString
        let client = self.client
        let language = resolvedLanguage
        locationLookup.task = Task { [weak self] in
            try? await Task.sleep(for: LocationSearch.debounce)
            guard !Task.isCancelled else { return }
            var places: [LocationPlace] = []
            var status = LocationStatus.done
            do {
                places = try await client.locationPlaces(
                    endpoint: endpoint, query: trimmed, sessionToken: token, language: language
                )
            } catch AIAutocompleteError.http(let code, _) where code == 404 {
                status = .unavailable
            } catch {
                // 401, 429, 503, a network error: this search only fails; the
                // next phrase tries again.
                status = .error
            }
            // Only a live search decides anything: a superseded or reset one
            // changes no state, not even the route's availability.
            guard !Task.isCancelled, let self else { return }
            if status == .unavailable {
                // No location search on this server: stop asking for the rest
                // of this controller and take typed text from here on.
                self.isLocationRouteAvailable = false
            }
            self.locationLookup.task = nil
            self.landLocationResult(key: key, query: query, places: places, status: status)
        }
    }

    /// Only the search for the phrase still in the field may land.
    private func landLocationResult(key: String, query: String, places: [LocationPlace], status: LocationStatus) {
        guard let draft = locationDraft, draft.key == key, draft.view.query == query else { return }
        locationDraft = LocationSearchDraft(key: key, view: LocationView(
            query: query,
            places: places,
            status: status,
            highlighted: places.isEmpty ? -1 : 0
        ))
    }

    private func cancelLocationSearch() {
        locationLookup.task?.cancel()
        locationLookup.task = nil
    }

    /// Drops all location search state: the search in flight, its session and
    /// the draft. Called by ``reset()``. `dateViewKey` can recur for the next
    /// pill, which would otherwise reopen the field on the old phrase and
    /// reuse the old session token for an unrelated search.
    func resetLocationSearch() {
        cancelLocationSearch()
        locationLookup.mirrored = nil
        locationLookup.sessionKey = nil
        locationLookup.sessionToken = nil
        locationDraft = nil
    }
}
