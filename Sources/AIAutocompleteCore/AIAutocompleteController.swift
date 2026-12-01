import Foundation
import Observation

// `AIAutocompleteController` is the headless equivalent of React's
// `useAIAutocomplete()`. One `@MainActor @Observable` class drives both
// UIKit and SwiftUI — see docs/tdb.md §5.4 for why there's no
// controlled/uncontrolled split.

/// The headless controller that owns autocomplete state. Read its
/// `@Observable` properties from any view to render; call its imperative
/// methods to drive user input. UIKit Tier 1 and SwiftUI Tier 1 are thin
/// wrappers over this type.
@MainActor
@Observable
public final class AIAutocompleteController {

    /// Configuration captured at init. Treated as immutable — to change
    /// it, construct a fresh controller.
    public let configuration: Configuration

    // MARK: - Reactive state

    /// The raw text in the input, with completed-param substrings inline.
    /// `internal(set)` so controller extensions can mutate it; consumers use `updateText(_:)`.
    public internal(set) var text: String = ""

    /// Filled-in params, in declaration order.
    public internal(set) var completedParams: [CompletedParamState] = []

    /// Params the server identified in the user's own text, from the latest
    /// response. Tentative: replaced wholesale per response and dropped as
    /// soon as their text no longer locates outside completed-param coverage.
    /// Never placeholder-substituted into `raw_query`. `internal(set)` so the
    /// chip-deletion extension can drop one across the file boundary.
    public internal(set) var identifiedParams: [IdentifiedParamState] = []

    /// Suggestions the user dismissed via ``skipActivePill()``, folded into the
    /// wire `completed_params` array. See ``SkippedParamState``.
    public internal(set) var skippedParams: [SkippedParamState] = []

    /// Server suggestions as last received. `internal(set)` rather than
    /// `private(set)` so the refetch extension's removal timer can drop the
    /// just-answered one across the file boundary.
    public internal(set) var suggestions: [Suggestion] = [] {
        // Clearing here is what makes `activeSuggestionFormat` safe to cache:
        // nothing mutates a suggestion's options in place, so every way the
        // answer could change — a response landing, option overrides, the pill
        // reorder, the answered-suggestion removal, `reset()` — is an
        // assignment to this array and lands in this observer.
        didSet {
            activeSuggestionFormat = nil
            dropStaleDrafts()
        }
    }

    /// Render-ready spans derived from `text` + `completedParams`.
    public private(set) var segments: [Segment] = []

    /// Active suggestion index. `-1` when no suggestion is active.
    /// `internal(set)` so controller extensions can reset it.
    public internal(set) var activeIndex: Int = -1

    /// True while a fetch is in flight.
    public private(set) var isLoading: Bool = false {
        didSet {
            // The answer's request has settled, so the skeleton mirror it
            // recorded has nothing left to stand in for. Released here rather
            // than at each exit of `scheduleFetch()` so every path — success,
            // error, and the defensive `defer` — drops it exactly once.
            if !isLoading, oldValue { clearSkeletonMirror() }
        }
    }

    /// The loading state the input pill and the dropdown both render against,
    /// so they flip together. A raw `isLoading` fires the instant a fetch
    /// starts, but a selection also arms `inSelectionAnimation` for ~170 ms to
    /// keep the just-selected option visible — during that window neither
    /// surface should show its skeleton. Gating both on this one property keeps
    /// the inline loading pill and the dropdown's skeleton in sync (matching
    /// React, where `renderInput` derives the same expression for both).
    /// A consumer ``OptionOverride`` still answering shows it in any mode: its
    /// pill has nothing else to show yet.
    public var inlineLoading: Bool {
        (isLoading && editingParam == nil && !inSelectionAnimation) || isSearchingOptions
    }

    /// The consumer ``OptionOverride`` request behind the pill on screen: the
    /// parameter it was asked for, the phrase it was asked with, and whether it
    /// has answered. `nil` when no override owns the pill. JS `optionSearch`.
    public internal(set) var optionSearch: OptionSearch?

    /// Mirrors the server's `is_ready` flag from the last response.
    public private(set) var isReady: Bool = false

    /// The catalog report the latest applied response carried, or
    /// `nil` when it carried none. Replaced wholesale per response, so it
    /// always describes the suggestions on screen: which of the query's
    /// constraints the catalog applied, which it had to drop, and how many
    /// items (and which) the applied ones left standing. `nil` is "no news",
    /// not an empty catalog — a response reads no catalog when it has no
    /// option-bearing parameter to offer. See ``CustomFieldsReport``.
    public private(set) var customFields: CustomFieldsReport?

    /// The `meta.request_id` of the latest applied `/suggest` request. Use it
    /// to join your own analytics events to the suggestions that were on
    /// screen when they happened.
    ///
    /// `nil` before the first response applies and after ``reset()``, until a
    /// new response applies. While a request is in flight it keeps the
    /// previous applied ID; superseded and failed requests never change it.
    /// Mirrors the JS SDK's `getRequestId()`.
    public private(set) var requestId: String?

    /// True once the server has delivered options at least once this session.
    /// Until then the dropdown stays closed while loading — there is no initial
    /// loading state; the dropdown first appears with real options. Only
    /// *intermittent* loads (after options have been seen) show the skeleton.
    /// Reset by `reset()`. Deliberately diverges from React, which opens the
    /// dropdown on the very first `isLoading`.
    var hasDeliveredOptions: Bool = false

    /// Last error surfaced to the consumer. `.cancelled` is never set here
    /// — it signals a superseded fetch and is consumed internally.
    public private(set) var error: AIAutocompleteError?

    /// ID of a freshly-promoted param. Drives the shimmer animation in
    /// Tier 1; cleared via `clearNewParamID()`.
    public internal(set) var newParamID: UUID?

    /// Server-suggested placeholder when no params are yet filled.
    public private(set) var placeholder: String?

    /// True for the ~170 ms selection animation after every selection. Tier 1
    /// suppresses inline loading while set so the just-selected option
    /// stays visible. `internal(set)` rather than `private(set)` so the
    /// refetch extension's window timer can clear it across the file boundary.
    public internal(set) var inSelectionAnimation: Bool = false

    /// The options that were on screen when the user answered, held while that
    /// answer's request is in flight so the dropdown's loading skeleton draws
    /// *those* rows — same count, same bar widths — instead of whichever pill
    /// happens to be active by the time the skeleton appears.
    ///
    /// Display-only: the active suggestion and ``filteredOptions`` are
    /// untouched, so nothing can ever be selected out of it. `nil` outside that
    /// window, and for a calendar answer (day cells have no skeleton form, so
    /// the cold-load placeholder bars stand in). See
    /// ``AIAutocompleteController/dropdownOptions``.
    ///
    /// Mirrors the JS SDK's `CoreInputState.skeletonOptions`.
    public internal(set) var skeletonOptions: [SuggestionOption]?

    /// The question ``skeletonOptions`` were answering — the dropdown's active
    /// pill at pick time, or the pill being re-edited. Renderers key their rows
    /// by this while the mirror is drawn, so the skeleton stays keyed to the
    /// question it came from rather than reading as a new group mid-load.
    ///
    /// Mirrors the JS SDK's `CoreInputState.skeletonSuggestion`.
    public internal(set) var skeletonSuggestion: Suggestion?

    /// Whether the input currently holds focus (first responder). Driven by
    /// the Tier 1 view via `setFocused(_:)`; gates `isDropdownOpen` when
    /// `closeDropdownOnBlur` is on.
    public private(set) var isFocused: Bool = false

    /// Whether the location pill's search field (inside the dropdown) holds
    /// focus. Counts as focus for `isDropdownOpen` and `onFocus` / `onBlur`.
    /// Set via ``setLocationFieldFocused(_:)``.
    public internal(set) var isLocationFieldFocused: Bool = false

    /// Whether the open dropdown is held on screen through a blur, so putting
    /// the keyboard away leaves it visible. Set via `setDropdownHeld(_:)`
    /// (AIAutocompleteController+HoldOpen.swift); survives `reset()`, as
    /// `isFocused` does.
    public internal(set) var isDropdownHeld: Bool = false

    /// Free-form JSON sent as `additional_context` on every `/suggest`
    /// request, seeded from ``Configuration/additionalContext``. Set it to
    /// condition suggestions on what the app knows — a user profile, or
    /// per-turn app/session state that you update as the session evolves.
    /// Assigning it does **not** fire a request; the next request that goes
    /// out (typing, selection, skip, `start()`) carries the new value, so
    /// context updates never cost a round-trip of their own. Survives
    /// `reset()` — it is consumer-owned input, not session state. `nil`
    /// omits the field. Keep the compacted payload within
    /// ``AutocompleteRequest/maxAdditionalContextBytes``; the server
    /// truncates silently past it.
    public var additionalContext: JSONValue?

    /// BCP 47 language tag sent as `meta.language` on every `/suggest`
    /// request and as `language` on every telemetry event, seeded from
    /// ``Configuration/language``. `nil` sends the device language
    /// (`Locale.current.identifier(.bcp47)`). Read when each request is
    /// built, so assigning it never fires a request by itself — the next
    /// request carries the new value. Survives `reset()`, like
    /// ``additionalContext``.
    ///
    /// It also picks the words the SDK draws itself — the skip button, the
    /// submit button's VoiceOver label, the "Smart Suggestion" header, Done,
    /// and the "and" joining multi_select picks — in the web SDK's 18
    /// languages. Those are English while it is `nil`; the device language
    /// never switches them, as in the JS SDK.
    public var language: String?

    /// The language every request and telemetry event sends: ``language``,
    /// else the device language. Mirrors the JS SDK's `resolveLanguage`.
    var resolvedLanguage: String {
        language ?? Locale.current.identifier(.bcp47)
    }

    /// Presentment-currency context sent as `meta.currency`,
    /// `meta.currency_rate` and `meta.country` on every `/suggest` request,
    /// seeded from ``Configuration/currency``. Sent only when
    /// ``CurrencyOptions/isSendable``; `nil` or an invalid context omits all
    /// three keys. Read when each request is built, so assigning it never
    /// fires a request by itself. Survives `reset()`, like
    /// ``additionalContext``.
    public var currency: CurrencyOptions?

    // MARK: - Re-edit state

    /// The param currently being re-edited, or `nil` when not in edit mode.
    public internal(set) var editingParam: CompletedParamState? {
        didSet { dropStaleDrafts() }
    }

    /// UTF-16 offset of the editing range's start.
    public internal(set) var editingAnchor: Int? {
        didSet { dropStaleDrafts() }
    }

    /// UTF-16 offset of the editing range's end.
    public internal(set) var editingTail: Int?

    /// Set while the user is picking a date for a span the server identified as
    /// one — "september 5th" in "fly to vegas on september 5th".
    ///
    /// Held apart from ``editingParam`` rather than folded into it. An
    /// identified span is not a completed param: it carries no cached options,
    /// it lives in ``identifiedParams``, and every re-edit path that reads
    /// ``editingParam`` assumes otherwise.
    public internal(set) var editingIdentified: IdentifiedDateEdit?

    /// Caret position within the editing range, in UTF-16 offsets.
    /// `internal(set)` so controller extensions can park the caret.
    public internal(set) var caretOffset: Int?

    // MARK: - Internals

    internal static let sdkVersion = "2.1.1"

    /// Wire convention for non-fillable hint rows. Generic across tenants,
    /// kept as a constant so `setActivePill` / `activeSuggestion` can
    /// filter on it consistently.
    @ObservationIgnored private static let placeholderSuggestionParameter = "placeholder"

    @ObservationIgnored let client: AutocompleteClient
    @ObservationIgnored private var currentTask: Task<Void, Never>?

    /// Monotonic per-fetch counter. Race-guards stale results when a fetch
    /// resolves after being superseded.
    @ObservationIgnored private var requestVersion: UInt64 = 0

    /// Monotonic per-*applied-response* counter. Lets deferred work pinned to
    /// the pre-response suggestion set tell "nothing landed while I slept"
    /// from "`suggestions` was replaced wholesale underneath me". Read by the
    /// suggestion-removal timer; see `AIAutocompleteController+Refetch.swift`.
    @ObservationIgnored private(set) var responseGeneration: UInt64 = 0

    /// Session UUID sent as `meta.session_id`. Rotated by `reset()`.
    @ObservationIgnored private var sessionId: UUID = UUID()

    /// Search-funnel bookkeeping; see `AIAutocompleteController+FunnelTelemetry.swift`.
    @ObservationIgnored var funnel = FunnelTelemetryState()

    /// Last `rawQuery` actually fetched against. Drives the debounce
    /// char-diff threshold. `internal` so the fetch-gate extension reads it.
    @ObservationIgnored var lastRawQuery: String = ""

    /// The latest applied response's `meta.phrase_exact_match`. Widens the
    /// exact-match decision to the phrase from the cut word (see
    /// `Filtering.findTypedExactMatch`). `internal` so the filter-query
    /// extension can read it.
    @ObservationIgnored private(set) var phraseExactMatch = false

    /// UTF-16 offset in `text` past which the filter query starts. `internal`
    /// rather than `private` so the pending-span extension can read it across
    /// the file boundary.
    @ObservationIgnored var filterBase: Int = 0

    /// Open while the user has unresolved trailing text. Drives the
    /// `recently_suggested` request hint; see
    /// `AIAutocompleteController+PendingSpan.swift`.
    @ObservationIgnored var pendingSpan: PendingSpan?

    /// The text at the last keystroke while its last word is still open, and
    /// the identified params held back until that word ends. Only consulted
    /// under `commitOnWordEnd`; see `AIAutocompleteController+WordEnd.swift`.
    @ObservationIgnored var openWordText: String?
    @ObservationIgnored var heldIdentified: HeldIdentified?

    /// Values the last response marked `need_confirmation`, tagged with the
    /// text they were read from; see `AIAutocompleteController+NeedConfirmation.swift`.
    @ObservationIgnored var waitingIdentified: HeldIdentified?

    /// The `text` the current `segments` were derived from. Lets
    /// `refreshSegments` hand the pending-span logic the splice it needs to
    /// re-base an anchor, without every mutation site threading it through.
    @ObservationIgnored private var lastDerivedText: String = ""

    /// `InputItem.state == .inProgress` from the last response. `internal`
    /// rather than `private` so the filter-query extension can read it across
    /// the file boundary.
    @ObservationIgnored var filterInProgress: Bool = false

    /// Memo for ``resolvedActiveSuggestionFormat()``, which explains it.
    /// `@ObservationIgnored` because it is written from inside a getter on the
    /// render path, and an observed write there would invalidate its readers.
    @ObservationIgnored var activeSuggestionFormat: FormatType?

    /// One-shot flag armed by the selection paths to stand the debounced
    /// scheduler down: a selection now issues its own undebounced request via
    /// `fetchNow()`, which consumes the flag. Also consumed by
    /// `scheduleDebouncedFetch` before either timer arms.
    @ObservationIgnored internal var skipNextFetch: Bool = false

    /// True after a `setActivePill` tap; cleared on the next text update.
    /// Observation-tracked (no `@ObservationIgnored`): `isDropdownOpen` reads
    /// it in the `.manual` branch, so `withObservationTracking` must see the
    /// flip in `setActivePill` to re-derive dropdown visibility — matching the
    /// React contract, where `pillTapped` is reactive store state.
    var pillTapped: Bool = false

    /// The month the datepicker was paged to, tagged with the pill it was
    /// paged for. Observation-tracked: `dateView` reads it. Always read through
    /// `dateView`, which ignores a stale tag — see
    /// `AIAutocompleteController+DateView.swift`.
    var dateViewMonth: DateViewSelection?
    var dateRangeSelection: DateRangeSelection?

    /// The time the user turned the time wheel to, tagged with the pill it was
    /// turned for. Observation-tracked: `timeView` reads it. See
    /// `AIAutocompleteController+TimeView.swift`.
    var timeDraft: TimeDraft?

    /// The location field's text and results, tagged with its pill; read via
    /// `locationView`. The route flag goes false on a 404 for the rest of this
    /// controller. See `AIAutocompleteController+Location.swift`.
    var locationDraft: LocationSearchDraft?
    var isLocationRouteAvailable = true
    @ObservationIgnored var locationLookup = LocationLookup()
    /// Where a space-picked place left the caret, until the view reports its own.
    @ObservationIgnored var spacePickCaret: Int?

    /// The options toggled on for the open multi_select question, tagged with
    /// it. Observation-tracked: `multiSelectView` reads it. The commit in
    /// flight is read by `selectOption` only. See
    /// `AIAutocompleteController+MultiSelect.swift`.
    var multiSelectDraft: MultiSelectDraft?
    @ObservationIgnored var multiSelectCommit: MultiSelectCommit?

    /// `internal` rather than `private` so the refetch extension can stand the
    /// debounced path down before firing its own request.
    @ObservationIgnored let debounce = DebounceScheduler()
    @ObservationIgnored let productsController = ProductsController()
    /// Asks the consumer's ``OptionOverride`` entries for the pill on screen —
    /// see `AIAutocompleteController+OptionSource.swift`.
    @ObservationIgnored let optionSource: OptionSourceController

    /// `internal` so the refetch extension can reuse the same 170 ms window
    /// for the suggestion-removal timer.
    @ObservationIgnored static let selectionAnimationDuration: Duration = .milliseconds(170)

    @ObservationIgnored var selectionAnimationTask: Task<Void, Never>?
    @ObservationIgnored var suggestionRemovalTask: Task<Void, Never>?

    // MARK: - Init

    /// Debug-only observation seam. When set, every `/suggest` round-trip is
    /// reported here with its request, the response or error, and how long it
    /// took — including superseded (cancelled) fetches. Internal tooling (the
    /// demo's network inspector) uses it to capture exchanges, so no logging
    /// code lives in the SDK. Gated behind `@_spi(Debug)` — not part of the
    /// supported public API and never set in production.
    @_spi(Debug) public static var networkObserver:
        (@Sendable (AutocompleteRequest, AutocompleteResponse?, AIAutocompleteError?, Duration) -> Void)?

    /// Constructs a controller backed by `DefaultAutocompleteClient`. No
    /// fetching happens until `start()` is called.
    public convenience init(configuration: Configuration) {
        self.init(
            configuration: configuration,
            client: DefaultAutocompleteClient(
                apiConfig: configuration.apiConfig,
                requestTimeout: configuration.requestTimeout
            )
        )
    }

    /// Test seam: inject a mock `AutocompleteClient`.
    internal init(configuration: Configuration, client: AutocompleteClient) {
        self.configuration = configuration
        self.client = client
        self.additionalContext = configuration.additionalContext
        self.language = configuration.language
        self.currency = configuration.currency
        self.optionSource = OptionSourceController(overrides: configuration.optionOverrides)
        startOptionSource()
        watchLocationMirror()
    }

    // MARK: - Lifecycle

    /// Fires the initial empty-query fetch when `suggestions` is empty and no
    /// fetch is already underway; otherwise no-ops. Safe to call repeatedly —
    /// the SwiftUI wrapper drives this from both UIKit's `didMoveToWindow` and
    /// `.onAppear`, which both fire on first appear. Guarding on `currentTask`
    /// (not just `suggestions`) is what makes the second call a true no-op: the
    /// fetch is async, so `suggestions` is still empty when the second signal
    /// arrives, but `currentTask` is already set.
    public func start() {
        // `stop()` abandoned any ask in flight; a view coming back on screen
        // (tab switch, push/pop) re-asks the overridden pill it still shows.
        syncOptionSource()
        guard suggestions.isEmpty, currentTask == nil else { return }
        scheduleFetch()
    }

    /// Cancels every in-flight task and clears `isLoading`. `error` and
    /// the rest of the state are preserved so a re-entered view can resume
    /// without flicker.
    public func stop() {
        dateRangeSelection = nil
        currentTask?.cancel()
        currentTask = nil
        debounce.cancel()
        selectionAnimationTask?.cancel()
        selectionAnimationTask = nil
        suggestionRemovalTask?.cancel()
        suggestionRemovalTask = nil
        productsController.cancel()
        // An ask in flight would answer a pill nobody is looking at; the miss
        // memory survives, since the session hasn't ended.
        optionSource.dispose()
        isLoading = false
        inSelectionAnimation = false
        clearSkeletonMirror()
    }

    // MARK: - Input

    /// Push a fresh text value. Recomputes segments, drops orphaned
    /// completed params, runs the synchronous exact-match promotion check,
    /// and arms the dual-tier debounce.
    ///
    /// This is the user's input path: the first text put into an empty field
    /// reports `search_started` to funnel telemetry. To fill the field from
    /// code (a carried-over query, a deep link), call ``prefillText(_:)``.
    public func updateText(_ value: String) {
        if !value.isEmpty, text.isEmpty { noteSearchStarted() }
        applyTextChange(value, fromUser: true)
    }

    /// The shared body of ``updateText(_:)`` and ``prefillText(_:)``.
    /// `fromUser` is `false` for text the host set itself: under
    /// `commitOnWordEnd` only the user's own typing opens a word.
    func applyTextChange(_ value: String, fromUser: Bool) {
        // A space after words that are the top place itself picks it, as a tap would.
        if fromUser, spacePicksTopPlace(value) {
            let before = completedParams
            commitLocation(at: 0)
            if completedParams != before {
                spacePickCaret = caretOffset ?? (text as NSString).length
            }
            return
        }
        spacePickCaret = nil
        dateRangeSelection = nil
        // Editing the span by hand abandons the pick: the text is no longer
        // what the server identified, so the calendar would be answering a
        // question that no longer exists.
        if editingIdentified != nil, value != text {
            editingIdentified = nil
            activeIndex = -1
        }
        text = value
        pillTapped = false

        let reconciled = Segments.reconcile(text: value, completedParams: completedParams)
        if !reconciled.invalid.isEmpty {
            completedParams = reconciled.valid
        }

        let held = heldIdentified
        heldIdentified = nil
        if waitingIdentified?.text != value { waitingIdentified = nil }
        openWordText = fromUser && value.last.map { !$0.isWhitespace } == true ? value : nil

        promoteSyncExactMatchIfAny()
        admitHeldIdentifiedIfWordEnded(held, newValue: value)
        refreshSegments()
        maybeOpenPendingSpan()
        // A phrase no multi_select option matches closes the question; picks
        // already made commit (and fetch) ahead of the phrase.
        if finishMultiSelectOnUnmatchedText() { return }
        // A re-edit reads its phrase up to the caret, which lands next.
        if editingParam == nil { syncLocationMirror() }
        // Re-editing defers the fetch to `handleCaretAfterInput` (React parity).
        if editingParam == nil {
            scheduleDebouncedFetch()
        }
    }

    /// Promote the option the dropdown surfaced, resolving the target itself:
    /// the editing param in re-edit mode, otherwise the active suggestion. The
    /// view layer calls this (it has the option from `filteredOptions` but not
    /// the parent suggestion). No-op when there is no active suggestion.
    public func selectOption(_ option: SuggestionOption) {
        // Picking an option into an empty field starts a search, as typing does.
        let fromEmpty = text.isEmpty
        defer { if fromEmpty, !text.isEmpty { noteSearchStarted() } }
        // Picking a date for a span the server identified: swap the user's
        // own words for the canonical form and promote it to a real answer.
        if editingIdentified != nil {
            commitIdentifiedDate(option)
            return
        }
        if editingParam != nil {
            selectOptionInEditMode(option)
            return
        }
        guard let active = activeSuggestion else { return }
        selectOption(option, in: active)
    }

    /// Promote a dropdown option into a completed pill. Routes through the
    /// re-edit path when `editingParam != nil`; otherwise builds the new
    /// input text from `text[0..<filterBase]` + option (re-attaching and
    /// capitalizing the placeholder when the user hasn't typed past it),
    /// arms `inSelectionAnimation`, and sends the answer straight back to the
    /// server via `fetchNow()`.
    public func selectOption(_ option: SuggestionOption, in suggestion: Suggestion) {
        // Picking an option into an empty field starts a search, as typing does.
        let fromEmpty = text.isEmpty
        defer { if fromEmpty, !text.isEmpty { noteSearchStarted() } }
        // Picking a date for a span the server identified: swap the user's
        // own words for the canonical form and promote it to a real answer.
        if editingIdentified != nil {
            commitIdentifiedDate(option)
            return
        }
        if editingParam != nil {
            selectOptionInEditMode(option)
            return
        }
        // A multi_select row toggles its checkbox instead of answering; only
        // `commitMultiSelect()` answers such a question.
        guard let active = activeSuggestion,
              active.parameter == suggestion.parameter,
              active.text == suggestion.text,
              !toggledMultiSelect(option, in: active) else {
            return
        }

        guard option.isTappable, let option = prepareCalendarSelection(option) else { return }

        // Telemetry payload reads pre-mutation values.
        let filteredOptionsBefore = filteredOptions
        let formatBefore = activeFormatType
        let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery

        // The traditional autocomplete suggestion names no parameter of its own; each option does.
        let completesWord = active.isTraditionalAutocomplete
        let answered = option.parameter ?? (completesWord ? "" : active.parameter)
        if completesWord, answered.isEmpty { return }

        // Hold the rows the user is looking at as the loading skeleton's
        // mirror. Must run before the mutations below, while `filteredOptions`
        // still reads the answered list.
        recordSkeletonMirror()

        let built = selectionPrefix(for: option, in: active, completesWord: completesWord)
        let prefixAfterOverlap = built.prefix
        let leadingFromEmpty = built.leadingFromEmpty
        let needsSpace = !prefixAfterOverlap.isEmpty && prefixAfterOverlap.last != " "
        // Only a picker or a multi_select answer types its lead-in (JS
        // `picksValue`): list options carry their own joining words.
        let answerFormat = honoringLocationOverride(FormatType.resolve(active), parameter: active.parameter)
        let leadIn = answerFormat.isPicker || active.isMultiSelect
            ? Self.leadInToType(active.leadIn, prefix: prefixAfterOverlap, optionText: option.text)
            : ""

        let assembled = "\(prefixAfterOverlap)\(needsSpace ? " " : "")\(leadIn)\(option.text) "
        let finalText: String
        if leadingFromEmpty, !assembled.isEmpty {
            finalText = assembled.prefix(1).uppercased() + assembled.dropFirst()
        } else {
            finalText = assembled
        }

        // Slice the actual range we placed the option at — capitalization
        // may have changed its first character, and `Segments.derive`
        // matches case-sensitively.
        let optionStartUTF16 = prefixAfterOverlap.utf16.count + (needsSpace ? 1 : 0) + leadIn.utf16.count
        let optionInFinal = Self.substringUTF16(
            from: finalText,
            start: optionStartUTF16,
            length: option.text.utf16.count
        ) ?? option.text

        // A completion's chip is named after the parameter its option answers.
        let newParam = CompletedParamState(
            placeholder: "", parameter: answered, text: optionInFinal,
            suggestionParameter: completesWord ? answered : active.parameter,
            suggestionPlaceholder: completesWord ? Self.identifiedLabel(for: answered) : active.text,
            options: active.options ?? [], metadata: option.metadata, type: active.type,
            value: option.value, icon: option.icon, iconSvg: option.iconSvg, imageURL: option.imageURL
        )
        // A multi_select commit splits the joined answer into one grouped
        // param per picked value, and re-appends a phrase that closed it.
        let newParams = multiSelectMembers(of: newParam, in: finalText)
        let committedText = finalText + (multiSelectCommit?.suffix ?? "")

        let actionableCount = suggestions.filter { $0.parameter != Self.placeholderSuggestionParameter }.count
        let remainingActionable = max(0, actionableCount - 1)

        text = committedText
        filterBase = finalText.utf16.count
        // Place the caret at the end of the just-inserted text (after the
        // option and its trailing space), so selecting an option lands the
        // cursor as if the user had typed it.
        caretOffset = committedText.utf16.count
        completedParams.append(contentsOf: newParams)
        newParamID = newParams.first?.id
        activeIndex = -1
        // Defensive only on this path — `fetchNow()` consumes it below; see its comment.
        skipNextFetch = true
        inSelectionAnimation = true
        pillTapped = false
        // The selection consumes any open span: the typed trailing text is
        // replaced by the selected option, now a completed param.
        pendingSpan = nil
        refreshSegments()

        // One `option` event per value picked: a multi_select answer reports
        // each of its values, as the web SDK does.
        // A completion names the parameter its option answers (JS `key`).
        let isPicker = formatBefore.isPicker
        fireSelectionTelemetry(
            picked: multiSelectCommit?.options ?? [option], shown: isPicker ? [] : filteredOptionsBefore,
            rawQuery: rawQueryBefore, key: completesWord ? answered : active.parameter,
            serverOptions: isPicker ? [] : active.options ?? []
        )

        startSelectionAnimationTimer()
        scheduleSuggestionRemoval(consumed: active, remaining: remainingActionable)
        // Answering a suggestion is itself the signal the server needs to pick
        // the next one. After the mutations above, so it carries the param
        // just completed.
        fetchNow()
    }

    /// Move the actionable suggestion at `index` to the front of
    /// `suggestions` (placeholders preserved at the head). No-op on
    /// out-of-range index.
    ///
    /// Tapping a pill commits to filling it: any in-progress re-edit is
    /// abandoned (the edited param keeps its current value), the caret moves to
    /// the end of the typed text — the front of the trailing pills — and the
    /// filter resets so the tapped pill's own options drive the dropdown. Done
    /// here (not the view) so it holds regardless of how the tap and the text
    /// view's selection change interleave.
    public func setActivePill(_ index: Int) {
        dateRangeSelection = nil
        let placeholders = suggestions.filter { $0.parameter == Self.placeholderSuggestionParameter }
        let actionable = suggestions.filter { $0.parameter != Self.placeholderSuggestionParameter }
        // The traditional autocomplete header is not a question, so tapping it selects nothing.
        guard index >= 0, index < actionable.count, !actionable[index].isTraditionalAutocomplete else { return }

        var reordered = actionable
        let moved = reordered.remove(at: index)
        suggestions = placeholders + [moved] + reordered

        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        let end = text.utf16.count
        caretOffset = end
        filterBase = end

        pillTapped = true
        activeIndex = -1
        fireTelemetry(.pill, queryData: pillEventData(
            selectedPillText: moved.text,
            otherPillTexts: reordered.map(\.text),
            rawQuery: QueryBuilder.build(text: text, completedParams: completedParams).rawQuery
        ))
    }

    /// Drop the most recently completed param. No-op when none are filled.
    public func removeLastParam() {
        guard !completedParams.isEmpty else { return }
        // A multi_select answer is one chip, so it goes as one.
        let removed = completedParams.removeLast()
        if let group = removed.group { completedParams.removeAll { $0.group == group } }
        activeIndex = -1
        refreshSegments()
    }

    /// Builds an `AutocompleteResult`, invokes `Configuration.onSubmit`,
    /// and logs `submitted`. No-op when text and params are both empty.
    /// Does **not** auto-reset — Tier 1 views do. A typed phrase that equals
    /// exactly one traditional autocomplete candidate is first promoted to a
    /// completed param (see `prepareSubmit()`).
    public func submit() {
        // Under `commitOnWordEnd`, submitting ends the word being typed, so an
        // exact match or held identified param lands in the result.
        endTypedWord()
        promoteSubmitMatchIfAny()
        admitWaitingIdentifiedForSubmit()
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedText.isEmpty, completedParams.isEmpty { return }

        // Same builder the `result` event and `currentResult` use, so a submit
        // is the last result the consumer already saw plus whatever was typed
        // since (see AIAutocompleteController+Result).
        let result = makeResult()
        // Every submit runs through here (keyboard return, the Tier 1 button,
        // a headless host's own button), so each is recorded exactly once.
        recordSubmitTelemetry(result)
        configuration.onSubmit?(result)
    }

    /// The full post-submit sequence as one call: `submit()`, then `reset()`,
    /// then `start()` to re-fetch initial suggestions so the input is ready
    /// for the next query. No-op when text and params are both
    /// empty — an accidental trigger never blanks the dropdown via `reset()`
    /// (the guard mirrors `submit()`'s own empty-check).
    ///
    /// The Tier 1 views call this from their built-in submit buttons; call it
    /// from a custom submit affordance (keyboard return, your own button) in
    /// headless mode. Use the individual `submit()` / `reset()` / `start()`
    /// calls instead when you want different post-submit behavior, e.g.
    /// keeping the query in the input.
    public func submitAndReset() {
        let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !completedParams.isEmpty
        guard hasContent else { return }
        submit()
        reset()
        start()
    }

    /// The Tier 1 views' submit sequence (return key and submit button):
    /// `submitAndReset()` when `Configuration.resetOnSubmit` is `true` (the
    /// default), otherwise a bare `submit()` that leaves the query, params and
    /// session in place. Both paths keep the empty-input guard. Headless
    /// consumers pick `submit()` or `submitAndReset()` directly instead.
    public func submitFromTier1() {
        if configuration.resetOnSubmit {
            submitAndReset()
        } else {
            submit()
        }
    }

    /// Clear all state and rotate the session UUID. Cancels every
    /// outstanding `Task`; does not auto-fire a follow-up fetch (call
    /// `start()` for that).
    public func reset() {
        dateRangeSelection = nil
        editingIdentified = nil
        currentTask?.cancel()
        currentTask = nil
        debounce.cancel()
        selectionAnimationTask?.cancel()
        selectionAnimationTask = nil
        suggestionRemovalTask?.cancel()
        suggestionRemovalTask = nil
        resetLocationSearch()
        productsController.clear()
        optionSource.reset()

        text = ""
        openWordText = nil
        heldIdentified = nil
        waitingIdentified = nil
        completedParams = []
        identifiedParams = []
        skippedParams = []
        suggestions = []
        segments = []
        activeIndex = -1
        isLoading = false
        isReady = false
        customFields = nil
        requestId = nil
        hasDeliveredOptions = false
        error = nil
        newParamID = nil
        placeholder = nil
        inSelectionAnimation = false
        clearSkeletonMirror()

        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        caretOffset = nil

        lastRawQuery = ""
        filterBase = 0
        pendingSpan = nil
        lastDerivedText = ""
        filterInProgress = false
        skipNextFetch = false
        pillTapped = false

        sessionId = UUID()
        funnel.resetForNewSession()
    }

    // MARK: - Re-edit lifecycle (tdb.md §7.6)

    /// Enter re-edit mode for the param with the given id. The pill stays
    /// in `completedParams` (visually un-bolded) until the user types
    /// inside the range. No-op on unknown id or when already editing this
    /// param.
    public func startEditingParam(_ paramID: UUID) {
        if editingParam?.id == paramID { return }
        // A multi_select answer's chip never opens for re-edit: removing it
        // whole is how its answer changes (`removeGroupedParam(atCaret:)`).
        guard let param = completedParams.first(where: { $0.id == paramID }), param.group == nil else { return }
        guard let anchor = anchor(of: paramID) else { return }
        let tail = anchor + param.text.utf16.count
        dateRangeSelection = nil

        editingParam = param
        editingAnchor = anchor
        editingTail = tail
        caretOffset = tail
        activeIndex = -1
        // Entering a re-edit ends any date pick that was open, the mirror of
        // the clear that starting a pick does. Both live at once is not merely
        // untidy: a pick outranks `editingParam` when the calendar's month is
        // derived, so the panel would answer the wrong span — and committing
        // from it would splice text at the other span's offsets.
        editingIdentified = nil
        syncOptionSource()
    }

    /// Leave re-edit mode without picking an option. Caret and the param's
    /// state in `completedParams` are preserved.
    public func exitEditMode() {
        dateRangeSelection = nil
        guard editingParam != nil else { return }
        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        activeIndex = -1
        // The abandoned edit's ask must not answer into the active pill.
        syncOptionSource()
    }

    /// Remove the param currently being re-edited entirely: delete its text
    /// from the input, drop it from `completedParams`, exit re-edit, and park
    /// the caret where the param began. Drives the "Backspace while the param
    /// is selected for re-edit deletes the whole param" behavior. No-op when not
    /// re-editing or the param has already been modified out of `completedParams`.
    ///
    /// The chip is deleted as a unit, so the space that separated it goes with
    /// it — `"Send <chip> later"` becomes `"Send later"`, not `"Send  later"`.
    /// See ``ChipSpan/remove(from:start:end:)`` for why a stranded space is
    /// more than a cosmetic problem.
    @discardableResult
    public func removeEditingParam() -> Bool {
        guard let editing = editingParam,
              let anchor = editingAnchor,
              let tail = editingTail else { return false }
        guard completedParams.contains(where: { $0.id == editing.id }) else { return false }
        guard let removal = ChipSpan.remove(from: text, start: anchor, end: tail) else { return false }

        text = removal.text
        completedParams.removeAll { $0.id == editing.id }
        editingParam = nil
        editingAnchor = nil
        editingTail = nil
        caretOffset = anchor
        filterBase = ChipSpan.rebase(
            offset: filterBase,
            chipStart: anchor,
            removed: removal.removed,
            newLength: text.utf16.count
        )
        activeIndex = -1
        refreshSegments()
        scheduleDebouncedFetch()
        return true
    }

    /// Atomic replace of `text[editingAnchor..<editingTail]` with
    /// `replacement`. Returns `false` when the bold pill was already
    /// replaced or the editing range is invalid. Input views should
    /// `preventDefault` on `true`.
    ///
    /// An **empty** replacement is a delete of the whole selected chip — the
    /// other route to the same outcome as ``removeEditingParam()`` — so it
    /// drops the stranded separating space the same way. A non-empty
    /// replacement keeps the separator: the new text still needs it.
    @discardableResult
    public func replaceEditingRange(with replacement: String) -> Bool {
        guard let editing = editingParam,
              let anchor = editingAnchor,
              let tail = editingTail else { return false }
        guard completedParams.contains(where: { $0.id == editing.id }) else { return false }

        let utf16 = text.utf16
        guard anchor >= 0, tail <= utf16.count, anchor <= tail else { return false }
        guard let anchorIdx = utf16.index(utf16.startIndex, offsetBy: anchor).samePosition(in: text),
              let tailIdx = utf16.index(utf16.startIndex, offsetBy: tail).samePosition(in: text) else {
            return false
        }

        var seamRemoval: ChipSpan.Removal?
        if replacement.isEmpty, let removal = ChipSpan.remove(from: text, start: anchor, end: tail) {
            text = removal.text
            seamRemoval = removal
        } else {
            text = String(text[..<anchorIdx]) + replacement + String(text[tailIdx...])
        }
        completedParams.removeAll { $0.id == editing.id }
        // Same removal, same rebase as `removeEditingParam()` — the two routes
        // to a whole-chip delete must not disagree about where `filterBase`
        // lands, or the surviving offset aims at the wrong word (§6.5).
        if let seamRemoval {
            filterBase = ChipSpan.rebase(
                offset: filterBase,
                chipStart: anchor,
                removed: seamRemoval.removed,
                newLength: text.utf16.count
            )
        }
        let newTail = anchor + replacement.utf16.count
        editingTail = newTail
        caretOffset = newTail
        activeIndex = -1
        refreshSegments()

        tryPromoteEdit()
        // First keystroke is view-swallowed (no `textViewDidChange`) — run the
        // promote/exit tail here too, else it's deferred a keystroke.
        afterReEditMutation()
        return true
    }

    /// Called by the input view after the system applies an input event.
    /// Extends `editingTail` forward; exits edit mode if the caret
    /// backspaced past `editingAnchor`. Triggers the exact-match promotion
    /// check.
    public func handleCaretAfterInput(offset: Int?) {
        // The view reports the caret where the space was typed, but the space
        // was answered by picking a place, which rewrote the text and moved
        // the caret past it. Keep that caret, or it would land inside the
        // place name and close the dropdown the next question opens in.
        if let picked = spacePickCaret {
            spacePickCaret = nil
            caretOffset = picked
            syncLocationMirror()
            return
        }
        caretOffset = offset
        defer { syncLocationMirror() }
        guard editingParam != nil,
              let anchor = editingAnchor,
              let offset else {
            return
        }
        if offset < anchor {                     // backspaced before the anchor
            exitEditMode()
            scheduleDebouncedFetch()
            return
        }
        if let tail = editingTail {
            editingTail = max(tail, offset)
        }
        tryPromoteEdit()
        afterReEditMutation()
    }

    /// Re-edit-mutation tail (first + later keystrokes): promoted → fetch; else re-check exit.
    ///
    /// Callers run `tryPromoteEdit()` first, so `nil` here means the typed
    /// replacement was promoted. Immediate, like a tapped re-edit: the swap
    /// leaves the tokenized raw query identical, so the debounced path's
    /// length gate would never send the new answer.
    private func afterReEditMutation() {
        if editingParam == nil {
            fetchNow()
        } else {
            maybeExitReEditOnNoMatch()
        }
    }

    /// React's `maybeExitReEditOnNoMatch`: no tappable cached option left → exit + fetch.
    func maybeExitReEditOnNoMatch() {
        guard let editing = editingParam, let anchor = editingAnchor else { return }
        // Still bold (param in completedParams) → empty query matches all; don't exit.
        guard !completedParams.contains(where: { $0.id == editing.id }) else { return }
        // An override's answer for this phrase may still be on its way: wait
        // for its miss rather than judge by the previous answer.
        if optionSource.owns(parameter: editing.suggestionParameter, query: optionQuery) { return }
        let caret = caretOffset ?? anchor
        let editQuery = Self.substringUTF16(
            from: text, start: anchor, length: max(0, caret - anchor)) ?? ""
        let matched = Filtering.filter(editing.options, matching: editQuery)
        if matched.contains(where: { $0.isTappable }) { return }
        // Reset stale `filterBase` to text length so post-exit filtering works.
        exitEditMode()
        filterBase = (text as NSString).length
        scheduleFetch()
    }

    /// Called from `textViewDidChangeSelection`. Exits edit mode when the
    /// caret moves outside `[editingAnchor, editingTail]`.
    /// The offset a caret may reach while still counting as "on" a span: its
    /// tail, plus any run of spaces immediately following it.
    private func spanBoundary(after tail: Int) -> Int {
        let utf16 = Array(text.utf16)
        var end = min(tail, utf16.count)
        while end < utf16.count, utf16[end] == 32 { end += 1 }
        return end
    }

    public func handleCaretMove(offset: Int?) {
        // Moving the caret out of an identified span ends the pick. Without
        // this the calendar would stay up while the caret sat elsewhere.
        //
        // The boundary runs past any whitespace directly after the span, not to
        // its bare tail. A trailing span is the common case — "fly to vegas on
        // september 5th" — and a tap on it parks the caret at the end of the
        // text, which is one PAST the tail when the input ends in a space. On a
        // bare-tail comparison the pick was opened and destroyed by the same
        // gesture, so tapping such a date appeared to do nothing at all.
        // Clamped because the offset comes from the text VIEW, whose storage
        // carries a layout-only trailing space the controller's own `text` does
        // not have. A tap at the end of the input therefore reports one past
        // the end of `text` — beyond any span, including one that runs to it.
        if let identified = editingIdentified, let offset,
           offset < identified.anchor
            || min(offset, text.utf16.count) > spanBoundary(after: identified.tail) {
            caretOffset = offset
            editingIdentified = nil
            activeIndex = -1
            return
        }
        if editingParam != nil,
           let anchor = editingAnchor,
           let tail = editingTail,
           let offset,
           offset < anchor || offset > tail {
            caretOffset = offset
            dateRangeSelection = nil
            editingParam = nil
            editingAnchor = nil
            editingTail = nil
            activeIndex = -1
            return
        }
        caretOffset = offset
        // Caret landed strictly inside a completed param → enter re-edit, so
        // tapping (or arrowing into) an old selection reopens its options.
        // Boundary positions are excluded, so parking the caret just before or
        // after a param doesn't trigger it (mirrors React's click-into-bold).
        if editingParam == nil, let offset, let id = paramContainingCaret(offset) {
            startEditingParam(id)
        }
    }

    /// The id of the completed param whose text range strictly contains
    /// `caret` (`anchor < caret < tail`), or nil. Single-character params have
    /// no strictly-interior caret position and so are re-editable only via
    /// Backspace.
    private func paramContainingCaret(_ caret: Int) -> UUID? {
        for param in completedParams {
            guard let anchor = anchor(of: param.id) else { continue }
            let tail = anchor + param.text.utf16.count
            if caret > anchor, caret < tail { return param.id }
        }
        return nil
    }

    // MARK: - Focus

    /// Reports a focus transition from the Tier 1 view's first-responder
    /// state. Fires `onFocus` / `onBlur` and re-derives `isDropdownOpen`.
    /// Idempotent — a no-op when the value is unchanged, so repeated
    /// `becomeFirstResponder` calls don't double-fire callbacks.
    public func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        let wasFocused = isWidgetFocused
        isFocused = focused
        notifyFocusChange(from: wasFocused)
    }

    // MARK: - Error / shimmer reset
    //
    // Derived state (`filteredOptions`, `isDropdownOpen`, …) lives in
    // AIAutocompleteController+Derived.swift.

    /// Clears `error` on demand. Nothing auto-dismisses on a timer or on user
    /// input; the one implicit clear is the next fetch (tdb.md §5.5).
    public func dismissError() {
        error = nil
    }

    /// Clears `newParamID` so the next select re-fires the shimmer animation.
    public func clearNewParamID() {
        newParamID = nil
    }

    // MARK: - Segments / identified params

    /// Re-derives `segments`, dropping any identified param that no longer
    /// locates in `text` outside completed-param coverage.
    ///
    /// This is the single choke point every text / `completedParams` mutation
    /// already passes through — typing, Backspace-into-pill, re-edit
    /// replacement, selection, exact-match promotion — so the "identified
    /// never overrides or overlaps completed" invariant is enforced in one
    /// place instead of at each mutation site. React reaches the same
    /// invariant with a store subscriber; the Swift port has no listener
    /// cascade, so it hangs off the shared derive instead. Idempotent, so
    /// re-running after the fetch response (which reconciles its own
    /// candidates) is harmless. `internal` so controller extensions that
    /// mutate `text` can re-derive through the same choke point.
    func refreshSegments() {
        let previousText = lastDerivedText
        if !identifiedParams.isEmpty {
            let reconciled = Segments.reconcileIdentified(
                text: text,
                completedParams: completedParams,
                identifiedParams: identifiedParams
            )
            if !reconciled.invalid.isEmpty {
                identifiedParams = reconciled.valid
            }
        }
        segments = Segments.derive(
            text: text,
            completedParams: completedParams,
            identifiedParams: identifiedParams
        )
        lastDerivedText = text
        rebindIdentifiedEdit()
        updatePendingSpan(previousText: previousText)
    }

    // MARK: - Fetch (internal)

    /// `internal` so `fetchNow()` in the refetch extension can fire a request
    /// without going through either debounce tier.
    func scheduleFetch() {
        currentTask?.cancel()
        requestVersion &+= 1
        let myVersion = requestVersion
        let textAtRequest = text
        let skippedAtRequest = skippedParams
        let request = makeRequest()
        let startingStateProductId = startingStateProductId(for: request)
        let client = self.client

        isLoading = true
        // The fetch that owns `isLoading` owns `error` too (tdb.md §5.5).
        error = nil
        runProductSearch()

        currentTask = Task { [weak self] in
            // Reported to the debug observer (if any) before the version guard,
            // so even superseded/cancelled fetches are captured. nil in
            // production — a single optional read.
            let clockStart = ContinuousClock.now
            // Defense in depth: the current fetch must not exit with `isLoading`
            // set. Every branch below clears it (a superseded fetch leaves it to
            // its successor), but being wrong is a permanent skeleton with no
            // `error`, so any exit added later inherits the guarantee.
            defer {
                if let self, self.requestVersion == myVersion, self.isLoading {
                    self.isLoading = false
                }
            }
            do {
                let response = try await Self.response(
                    to: request,
                    startingStateProductId: startingStateProductId,
                    client: client
                )
                Self.networkObserver?(request, response, nil, clockStart.duration(to: .now))
                guard !Task.isCancelled, let self, self.requestVersion == myVersion else {
                    return
                }
                self.requestId = request.meta.requestId
                self.apply(
                    response: response,
                    textAtRequest: textAtRequest,
                    skippedAtRequest: skippedAtRequest
                )
                self.isLoading = false
                self.noteFunnelResponse(requestId: request.meta.requestId, meta: response.meta)
                // Every applied response hands the consumer the query as it
                // now stands. Fired here rather than inside `apply` so the
                // state it reports is fully settled — `apply` can promote an
                // exact match into a completed param and replaces the
                // identified set wholesale. Superseded, cancelled and failed
                // requests return above and never reach this line.
                self.emitResult()
            } catch let aiError as AIAutocompleteError {
                Self.networkObserver?(request, nil, aiError, clockStart.duration(to: .now))
                guard !Task.isCancelled, let self, self.requestVersion == myVersion else {
                    return
                }
                self.isLoading = false
                switch aiError {
                case .cancelled:
                    break
                default:
                    self.error = aiError
                    self.configuration.onError?(aiError)
                }
            } catch {
                // Wrap non-typed errors from an injected client; the production
                // client always throws AIAutocompleteError.
                let wrapped = AIAutocompleteError.unknown(error)
                Self.networkObserver?(request, nil, wrapped, clockStart.duration(to: .now))
                guard !Task.isCancelled, let self, self.requestVersion == myVersion else {
                    return
                }
                self.isLoading = false
                self.error = wrapped
                self.configuration.onError?(wrapped)
            }
        }
    }

    private func makeRequest() -> AutocompleteRequest {
        let built = QueryBuilder.build(text: text, completedParams: completedParams)
        // `maskCompletedText` withholds the visible text from the server (the
        // placeholder + type still go up). Wire encoding omits a `nil` `text`
        // entirely via `encodeIfPresent`. The submit result is never masked.
        let includeText = !configuration.maskCompletedText
        let wireParams = built.completedParams.map { state in
            CompletedParam(
                placeholder: state.placeholder,
                parameter: state.parameter,
                text: includeText ? (state.value ?? state.text) : nil
            )
        }
        // The identified echo carries the user's own text verbatim, so
        // `maskCompletedText` withholds it wholesale — the same stance this
        // SDK already takes on telemetry option text (tdb.md §5.3.1, §11.5),
        // and a deliberate divergence from React, which always echoes.
        // Omitted (not sent empty) when there is nothing to echo.
        let identifiedWire = includeText
            ? IdentifiedParam.wireForm(of: identifiedParams)
            : []
        return AutocompleteRequest(
            data: AutocompleteRequest.Body(
                rawQuery: built.rawQuery,
                completedParams: SkippedParams.folded(into: wireParams, skipped: skippedParams),
                identifiedParams: identifiedWire.isEmpty ? nil : identifiedWire,
                recentlySuggested: recentlySuggestedHint,
                additionalContext: additionalContext,
                // Sorted: a Swift dictionary has no key order, and a stable
                // list keeps requests deterministic. The server reads a set.
                clientOptionParameters: configuration.optionOverrides.keys.sorted()
            ),
            meta: AutocompleteRequest.Meta(
                requestId: UUID().uuidString,
                sessionId: sessionId.uuidString,
                requestAt: Date().formatted(.iso8601),
                language: resolvedLanguage,
                currency: currency,
                clientVersion: Self.sdkVersion,
                // Attributes the prediction to the SDK surface that asked (also on telemetry).
                source: configuration.telemetrySource,
                timezone: TimeZone.current.identifier
            )
        )
    }

    /// Applies a response: derives `filterBase` / `filterInProgress` from
    /// the in-progress input item, merges overrides, derives `placeholder`,
    /// runs the post-response exact-match promotion check.
    private func apply(
        response: AutocompleteResponse,
        textAtRequest: String,
        skippedAtRequest: [SkippedParamState]
    ) {
        phraseExactMatch = response.meta.phraseExactMatch == true
        // A traditional autocomplete suggestion wins: the rest of the response
        // (its pills and identified spans) is ignored.
        let completion = Self.traditionalAutocompleteAnswer(in: response.data.suggestions)
        let responseInput = completion == nil ? response.data.input : []
        var merged = completion ?? OptionOverridesEngine.strip(
            from: response.data.suggestions,
            using: configuration.optionOverrides
        )
        // A skip made while this request was on the wire isn't in its
        // `completed_params`, so the response can still offer the type the user
        // just dismissed — see `SkippedParams.reconciled`.
        merged = SkippedParams.reconciled(
            merged,
            skippedAtRequest: skippedAtRequest,
            skippedNow: skippedParams,
            placeholderParameter: Self.placeholderSuggestionParameter
        )

        let lastInput = responseInput.last
        let newFilterInProgress: Bool
        let newFilterBase: Int
        if let item = lastInput, item.state == .inProgress {
            newFilterInProgress = true
            newFilterBase = Self.utf16Range(ofLast: item.text, in: text)?.lowerBound ?? textAtRequest.utf16.count
        } else {
            newFilterInProgress = false
            newFilterBase = textAtRequest.utf16.count
        }

        let placeholderText = merged
            .filter { $0.parameter == Self.placeholderSuggestionParameter }
            .map(\.text)
            .joined(separator: " ")

        // §7.3 post-response exact-match — uses the fresh values, not the
        // controller-current ones (which still reflect the prior response).
        // The format is resolved from the INCOMING suggestion, not from state:
        // this runs as the response lands, so `activeFormatType` still
        // describes the suggestion being replaced. A word still being typed
        // under `commitOnWordEnd` never becomes a chip here.
        let wordOpen = isWordOpen
        if !wordOpen,
           let active = merged.first(where: { $0.parameter != Self.placeholderSuggestionParameter }),
           !active.isTraditionalAutocomplete, !active.isMultiSelect,
           !FormatType.resolve(active).isPicker {
            if let match = exactMatchAtResponseTime(
                in: active.options ?? [],
                filterBase: newFilterBase,
                placeholderText: placeholderText,
                isInProgress: newFilterInProgress
            ) {
                let otherOptions = (active.options ?? [])
                    .filter { $0.text != match.text }
                    .map(\.text)
                let rawQueryBefore = QueryBuilder.build(text: text, completedParams: completedParams).rawQuery

                let extraParam = CompletedParamState(
                    placeholder: "", parameter: match.parameter ?? active.parameter, text: match.text,
                    suggestionParameter: active.parameter, suggestionPlaceholder: active.text,
                    options: active.options ?? [], metadata: match.metadata, type: active.type,
                    value: match.value, icon: match.icon, iconSvg: match.iconSvg, imageURL: match.imageURL
                )
                completedParams.append(extraParam)
                newParamID = extraParam.id
                refreshSegments()
                merged.removeAll { $0.parameter == active.parameter && $0.text == active.text }

                fireOptionTelemetry(chipOrigin: .typed, optionEventData(
                    selectedText: match.text, otherTexts: otherOptions, rawQuery: rawQueryBefore,
                    key: active.parameter, serverOptions: active.options ?? []
                ))
            }
        }

        filterInProgress = newFilterInProgress
        filterBase = newFilterBase
        placeholder = placeholderText.isEmpty ? nil : placeholderText
        activeIndex = -1

        // Identified tokens from the response become candidate identified
        // params, REPLACING the previous set wholesale — latest response wins.
        // `refreshSegments` then validates them positionally against the
        // CURRENT text and completed params (including one just auto-matched
        // above), since the text may have moved on while the request was in
        // flight, and drops whatever no longer locates cleanly.
        // Under `commitOnWordEnd`, a candidate the open word ends with is held
        // back until the word ends.
        waitIdentified(from: responseInput, typedAtRequest: textAtRequest)
        identifiedParams = admittingIdentified(from: responseInput, wordOpen: wordOpen)
        refreshSegments()

        suggestions = merged
        // `suggestions` was just replaced wholesale, so any deferred work
        // pinned to the previous set is stale. See `scheduleSuggestionRemoval`.
        responseGeneration &+= 1
        isReady = response.data.isReady ?? false
        // Replaced wholesale, nil included: the previous report described a
        // previous query, so a response that read no catalog must not leave an
        // older one on screen next to fresh suggestions.
        customFields = response.data.customFields
        landProducts(for: customFields)
        lastRawQuery = response.data.rawQuery

        // Once the server has produced options, later loads may show the
        // skeleton (the dropdown stays open through them); the first load that
        // hasn't reached this point yet keeps the dropdown closed.
        if !hasDeliveredOptions, !filteredOptions.isEmpty {
            hasDeliveredOptions = true
        }
        // An overridden pill lands with no options; this asks the consumer.
        syncOptionSource()
        syncLocationMirror()
    }

    /// Same decision as `typedExactMatch(in:)`, but over the fresh
    /// response-derived filter state instead of the controller-current one.
    ///
    /// Like its instance counterpart this is ungated: a response that lands
    /// while the user has already typed an exact match promotes it, even when
    /// that response is the mount fetch's (whose `raw_query` is empty and whose
    /// `filterBase` is 0). The gate that used to sit here made that case
    /// unreachable.
    private func exactMatchAtResponseTime(
        in options: [SuggestionOption],
        filterBase: Int,
        placeholderText: String,
        isInProgress: Bool
    ) -> SuggestionOption? {
        let effectiveBase = Filtering.effectiveFilterBase(
            text: text,
            filterBase: min(filterBase, text.utf16.count),
            placeholderText: placeholderText
        )
        return Filtering.findTypedExactMatch(
            in: options,
            text: text,
            filterBase: effectiveBase,
            isInProgress: isInProgress,
            phraseExactMatch: phraseExactMatch
        )
    }

    // Sync exact-match lives in `AIAutocompleteController+SyncExactMatch.swift`.

    // MARK: - Derived helpers (internal)

    /// First non-`placeholder` suggestion — the "active pill".
    var activeSuggestion: Suggestion? {
        suggestions.first { $0.parameter != Self.placeholderSuggestionParameter }
    }

    /// Every non-`placeholder` suggestion, in order — the ones the user can
    /// act on. Mirrors React's derived `actionableSuggestions`.
    var actionableSuggestions: [Suggestion] {
        suggestions.filter { $0.parameter != Self.placeholderSuggestionParameter }
    }

    // UTF-16 string helpers live in `AIAutocompleteController+TextUtils.swift`.

    // MARK: - Telemetry

    /// Fire-and-forget `/telemetry/events` POST. Wrapped in a `Task` so the
    /// caller doesn't pay the network cost on the main actor; failures are
    /// swallowed by the client. The Task is intentionally not stored or
    /// cancelled — telemetry must land across `reset()`.
    ///
    /// While funnel telemetry is off (or not yet known), funnel events are
    /// dropped here, and `option` / `pill` go out exactly as they did before
    /// the funnel existed, with no visitor id and no request id.
    func fireTelemetry(_ kind: TelemetryEvent.Kind, queryData: JSONValue?) {
        let funnelOn = isFunnelTelemetryOn
        if !funnelOn, kind.isFunnelEvent { return }
        let event = TelemetryEvent(
            source: configuration.telemetrySource,
            sessionId: sessionId.uuidString,
            visitorId: resolvedVisitorId(),
            requestId: funnelOn ? funnel.lastRequestId : nil,
            type: kind,
            language: resolvedLanguage,
            queryData: queryData
        )
        let client = self.client
        Task { await client.sendTelemetry(event) }
    }

    // Event payload builders live in `AIAutocompleteController+Telemetry.swift`.
    // Selection timers live in `AIAutocompleteController+Refetch.swift`.
}
