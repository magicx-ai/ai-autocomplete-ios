import Foundation
import Observation

// Search-funnel telemetry: `search_started`, `impression` and `submit`, plus
// the visitor and request ids those events carry. Ports the JS SDK's
// vanilla core (`AIAutocomplete.ts` `fireImpression` / `recordSubmit` /
// `noteSearchStarted`).
//
// Everything here is gated by the server. Funnel events go out only while the
// latest `/suggest` response carries `meta.funnel_telemetry: true`. Until a
// response says so, `option` and `pill` events keep their pre-funnel shape,
// with no visitor id, no request id, and no `key` / `position`.
//
// This lives in its own file because `AIAutocompleteController.swift` sits
// near the `file_length` limit. The one stored property, `funnel`, has to
// stay in the main class body.

/// Per-controller funnel bookkeeping. Internal; owned by the controller.
struct FunnelTelemetryState {
    /// Caps the options listed per pill in an `impression`, keeping the event small.
    static let maxImpressionOptions = 50

    /// The server's switch from the latest applied response. `nil` until a
    /// response says, and no funnel event goes out before that.
    var enabled: Bool?

    /// The `/suggest` request whose response is on screen; events echo it.
    var lastRequestId: String?

    /// Whether this session already reported `search_started`. Cleared by
    /// `reset()`, which is also where the session id rotates.
    var searchStartedThisSession = false

    /// A `search_started` that happened before any response said whether to
    /// send it.
    var pendingSearchStarted = false

    /// What the last `impression` showed, so an identical response doesn't
    /// resend it.
    var lastImpression: JSONValue?

    /// The server's `visible_impression` from the latest applied response:
    /// send an `impression` only while the dropdown is visible.
    var visibleImpression = false

    /// Whether the dropdown-visibility watch is armed (see
    /// `watchDropdownVisibility()`), and what it last saw.
    var isWatchingVisibility = false
    var wasDropdownOpen = false
    var wasShowingContent = false

    /// The `reset()` slice. `enabled` deliberately survives: the switch is
    /// the server's, not the session's.
    mutating func resetForNewSession() {
        lastRequestId = nil
        searchStartedThisSession = false
        pendingSearchStarted = false
        lastImpression = nil
    }
}

extension AIAutocompleteController {

    /// Whether the latest response switched funnel telemetry on.
    var isFunnelTelemetryOn: Bool { funnel.enabled == true }

    /// Fill the input with text the user did not type, such as a query carried
    /// over from a previous screen or a deep link. The text is handled
    /// exactly as if it had been typed: suggestions are fetched and the text
    /// is re-identified. Unlike ``updateText(_:)``, it is never reported as
    /// the user starting a search. Mirrors the JS SDK's `prefillText`.
    public func prefillText(_ value: String) {
        applyTextChange(value, fromUser: false)
    }

    /// Reports `search_started` once per session, when the user (not the host)
    /// first puts something in an empty field, either by typing or by picking
    /// an option. Called at the entry points that know who wrote the text.
    func noteSearchStarted() {
        guard !funnel.searchStartedThisSession else { return }
        funnel.searchStartedThisSession = true
        // Typed before the first response: hold it until a response says
        // whether funnel telemetry is on.
        if funnel.enabled == nil {
            funnel.pendingSearchStarted = true
        } else {
            fireTelemetry(.searchStarted, queryData: .object([:]))
        }
    }

    /// Runs after a current `/suggest` response has been applied. Records its
    /// request id and switch, flushes a held `search_started`, and reports the
    /// `impression`.
    func noteFunnelResponse(requestId: String, meta: AutocompleteResponse.Meta) {
        funnel.lastRequestId = requestId
        funnel.enabled = meta.funnelTelemetry == true
        funnel.visibleImpression = meta.visibleImpression == true
        if funnel.pendingSearchStarted {
            funnel.pendingSearchStarted = false
            fireTelemetry(.searchStarted, queryData: .object([:]))
        }
        fireImpression()
        if funnel.visibleImpression {
            watchDropdownVisibility()
        }
    }

    /// The dropdown is open and past its loading state, so what it holds is
    /// on screen. JS `isShowingContent`.
    var isShowingContent: Bool { isDropdownOpen && !isLoading }

    /// With `visible_impression`, the dropdown opening is itself an
    /// impression of what it shows, and closing it lets the next showing
    /// count again. Ports JS `subscribeVisibleImpression`.
    ///
    /// The vanilla core subscribes to its store; here the derived
    /// `isDropdownOpen` / `isLoading` pair is tracked with
    /// `withObservationTracking`, re-armed after every change while the
    /// switch stays on. The re-check runs on the next main-actor turn — the
    /// counterpart of JS's microtask — so a response that opens the dropdown
    /// sends its own impression first, with its own request id, and the
    /// deferred one then matches it and is dropped.
    private func watchDropdownVisibility() {
        guard !funnel.isWatchingVisibility else { return }
        funnel.isWatchingVisibility = true
        funnel.wasDropdownOpen = isDropdownOpen
        funnel.wasShowingContent = isShowingContent
        trackDropdownVisibility()
    }

    private func trackDropdownVisibility() {
        withObservationTracking {
            _ = isShowingContent
        } onChange: { [weak self] in
            // `onChange` runs just before the mutation commits; read the
            // settled values on the next main-actor turn (see ObservationBridge).
            Task { @MainActor [weak self] in
                self?.dropdownVisibilityChanged()
            }
        }
    }

    private func dropdownVisibilityChanged() {
        guard funnel.visibleImpression else {
            // The server switched it off: stop watching until it says so again.
            funnel.isWatchingVisibility = false
            return
        }
        let isOpen = isDropdownOpen
        let isShowing = isShowingContent
        if funnel.wasDropdownOpen, !isOpen {
            funnel.lastImpression = nil
        }
        let opened = isShowing && !funnel.wasShowingContent
        funnel.wasDropdownOpen = isOpen
        funnel.wasShowingContent = isShowing
        if opened {
            fireImpression()
        }
        trackDropdownVisibility()
    }

    /// Records what a response put on screen: the pills and their options, in
    /// display order, and the product strip's cards. With
    /// `visible_impression`, only while the dropdown is visible.
    private func fireImpression() {
        guard isFunnelTelemetryOn else { return }
        if funnel.visibleImpression, !isShowingContent { return }
        let pills: [JSONValue] = actionableSuggestions.map { suggestion in
            let options = (suggestion.options ?? [])
                .prefix(FunnelTelemetryState.maxImpressionOptions)
                .map { JSONValue.string($0.text) }
            return .object(["key": .string(suggestion.parameter), "options": .array(Array(options))])
        }
        let productIds = products.map { JSONValue.string($0.id) }
        guard !pills.isEmpty || !productIds.isEmpty else { return }
        let shown = JSONValue.array([.array(pills), .array(productIds)])
        guard shown != funnel.lastImpression else { return }
        funnel.lastImpression = shown
        fireTelemetry(.impression, queryData: .object([
            // Under `maskCompletedText` the typed text would carry the
            // completed values `/suggest` withholds, so send the raw query,
            // where they are collapsed into tokens — as `submit` does.
            "query": .string(configuration.maskCompletedText
                ? QueryBuilder.build(text: text, completedParams: completedParams).rawQuery
                : text),
            "pills": .array(pills),
            "product_ids": .array(productIds)
        ]))
    }

    /// The `submit` funnel event for a result `submit()` just built. Only
    /// filled pills count, so skipped params (which carry no placeholder) are
    /// left out. Under `maskCompletedText` the pill values are withheld and
    /// `query` falls back to `raw_query`, where completed text is collapsed
    /// into tokens.
    func recordSubmitTelemetry(_ result: AutocompleteResult) {
        guard isFunnelTelemetryOn else { return }
        let mask = configuration.maskCompletedText
        let pills: [JSONValue] = result.completedParams
            .filter { !$0.placeholder.isEmpty }
            .map { param in
                mask
                    ? .object(["key": .string(param.parameter)])
                    : .object(["key": .string(param.parameter), "value": .string(param.text ?? "")])
            }
        fireTelemetry(.submit, queryData: .object([
            "query": .string(mask ? result.rawQuery : result.query),
            "completed_pills": .array(pills)
        ]))
    }

    /// The host's visitor id, resolved only while funnel telemetry is on.
    /// An empty id is treated as none.
    func resolvedVisitorId() -> String? {
        guard isFunnelTelemetryOn, let id = configuration.visitorId?(), !id.isEmpty else {
            return nil
        }
        return id
    }

    /// 1-based rank of `text` in a pill's server list (the order an
    /// `impression` reports), or `nil` when it is not in the list.
    static func optionPosition(of text: String, in options: [SuggestionOption]) -> Int? {
        options.firstIndex { $0.text == text }.map { $0 + 1 }
    }
}
