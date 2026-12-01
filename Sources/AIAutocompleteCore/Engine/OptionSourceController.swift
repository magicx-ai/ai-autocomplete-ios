import Foundation
import os

// Drives `optionOverrides`: asks the consumer for a pill's options and hands
// the answer back to the controller, which writes it into that pill.
//
// Two triggers, no timer of its own:
// - **A pill becomes active** (`sync`, called wherever the pill on screen can
//   change): asked immediately, with whatever the user has already typed for
//   it. A pill that arrives mid-sentence is the normal case, so `""` is not
//   assumed.
// - **The phrase changes** (`tick`, called by the controller's debounced fetch
//   attempt): the same 100 ms / 300 ms cadence and the same
//   two-characters-or-wait rule the server request follows, measured against
//   the phrase last asked. One scheduler, so the two can't drift apart.
//
// While an override owns the pill on screen the server is not asked — the tick
// tells the scheduler so. The server becomes the fallback the moment the
// override answers empty for a typed phrase, and that phrase is remembered so
// the consumer isn't asked the same question again when the server's answer
// re-suggests the very same parameter (which would otherwise loop: miss →
// server → same pill → ask → miss → …).
//
// Mirrors the JS SDK's `OptionSourceController`. Two deliberate differences,
// both because this is Swift and not the DOM: cancellation is `Task`
// cancellation rather than an `AbortSignal` passed to the consumer, and there
// is no synchronous answer — every override is `async`, so a "plain array"
// answer is instead recognised by arriving inside `loadingGrace` and never
// showing the loading state.

@MainActor
final class OptionSourceController {
    /// Which pill an override is answering for.
    enum Mode: Equatable {
        case pill
        case edit
    }

    /// What a scheduler tick got back — see ``tick(target:minDiff:)``.
    enum Tick: Equatable {
        /// The override was just asked for the new phrase; the tick is spent
        /// and the slow timer can be dropped.
        case asked
        /// The override owns the pill but this tick didn't warrant a new ask
        /// (phrase unchanged, or the delta is under `minDiff` — the slow timer
        /// will re-check). No server request either way.
        case owns
        /// No override owns the pill for this phrase; the scheduler's own
        /// gates decide.
        case no
    }

    /// The pill an override is being asked about.
    struct Target: Equatable {
        let mode: Mode
        /// Identity of the pill on screen. A response replaces every
        /// suggestion, so a new key is what "this pill just became active"
        /// looks like — and writing an answer must not change it, or the next
        /// `sync` would read the answered pill as a new one and ask forever.
        let key: String
        let parameter: String
        let suggestion: Suggestion
        let query: String
    }

    /// How long an ask may take before the dropdown shows its loading state.
    /// The JS core applies a plain-array answer synchronously and only shows
    /// the skeleton for a promise; every Swift override is `async`, so the
    /// same distinction is drawn in time — a fixed or in-memory list answers
    /// within a frame or two and never flashes the skeleton.
    static let loadingGrace: Duration = .milliseconds(32)

    /// An answer (empty or not) for the pill on screen. The controller stores
    /// it, then re-runs exact-match promotion (the user may have finished
    /// typing an option while the override was answering) or falls back to
    /// the server.
    var onCommit: (@MainActor (Target, [SuggestionOption]) -> Void)?

    /// The consumer request behind the pill on screen changed. `nil` means no
    /// override owns it.
    var onSearchChange: (@MainActor (OptionSearch?) -> Void)?

    private struct Ask {
        let key: String
        let parameter: String
        let query: String
        var task: Task<Void, Never>?
        var loadingTask: Task<Void, Never>?

        init(key: String, parameter: String, query: String) {
            self.key = key
            self.parameter = parameter
            self.query = query
        }
    }

    private struct Miss: Equatable {
        let parameter: String
        let query: String
    }

    private static let log = Logger(subsystem: "com.magicx.aiautocomplete", category: "optionOverrides")

    private let overrides: OptionOverrides
    /// The ask in flight, or the last one answered, for the pill on screen.
    private var current: Ask?
    /// Bumped by every cancel; an answer whose version has moved on is dropped.
    private var version: UInt64 = 0
    /// The last (parameter, phrase) the consumer answered empty for. One slot:
    /// only the pill on screen matters.
    private var lastMiss: Miss?
    private var hasLoggedError = false

    init(overrides: OptionOverrides) {
        self.overrides = overrides
    }

    /// True when no parameter is overridden at all — the whole mechanism is off.
    var isEmpty: Bool { overrides.isEmpty }

    /// Whether `parameter` has an override at all.
    func hasOverride(_ parameter: String) -> Bool { overrides[parameter] != nil }

    /// Whether the consumer, not the server, is answering `parameter` for
    /// `query`: there is an override and it has not already said there is
    /// nothing for this phrase. Read by the re-edit no-match exit, which must
    /// wait for the consumer rather than judge a pending answer by the
    /// previous one.
    func owns(parameter: String, query: String) -> Bool {
        hasOverride(parameter) && !missCovers(parameter: parameter, query: query)
    }

    /// A pill (or re-edit) coming on screen is asked at once; leaving clears.
    func sync(target: Target?) {
        guard let target else {
            if current != nil {
                cancel()
                current = nil
            }
            onSearchChange?(nil)
            return
        }
        if current?.key == target.key { return }
        ask(target)
    }

    /// The fetch scheduler's debounce tick. `minDiff` is the scheduler's own
    /// character-delta rule for this tick (2 on the fast timer, 1 on the slow).
    func tick(target: Target?, minDiff: Int) -> Tick {
        guard let target else { return .no }
        if missCovers(parameter: target.parameter, query: target.query) { return .no }
        if let current, current.key == target.key {
            if current.query == target.query { return .owns }
            // The server gate's shape: the fast tick wants two characters of
            // change and the slow tick takes any change; a deletion always
            // counts.
            let nextLength = target.query.utf16.count
            let lastLength = current.query.utf16.count
            let shorter = nextLength < lastLength
            if minDiff > 1, !shorter, abs(nextLength - lastLength) < minDiff { return .owns }
        }
        ask(target)
        return .asked
    }

    /// A new session: nothing answered, nothing missed.
    func reset() {
        cancel()
        current = nil
        lastMiss = nil
        onSearchChange?(nil)
    }

    /// Teardown: abandon anything in flight, keep the miss memory (the session
    /// is unchanged — the controller merely stopped). A search left loading is
    /// settled, so no skeleton outlives the ask.
    func dispose() {
        cancel()
        if let current {
            onSearchChange?(OptionSearch(parameter: current.parameter, query: current.query, isLoading: false))
        }
        current = nil
    }

    /// Lets tests wait for an ask in flight to settle.
    func awaitInFlightAsk() async {
        await current?.task?.value
    }

    // MARK: - Asking

    private func ask(_ target: Target) {
        cancel()
        let version = self.version
        guard let override = overrides[target.parameter],
              !missCovers(parameter: target.parameter, query: target.query) else {
            // Nothing to ask: the consumer already said there is nothing for
            // this phrase. Record the pill as covered so the tick doesn't
            // re-ask, and mark the search settled so no loading state lingers.
            current = Ask(key: target.key, parameter: target.parameter, query: target.query)
            onSearchChange?(OptionSearch(parameter: target.parameter, query: target.query, isLoading: false))
            return
        }

        var ask = Ask(key: target.key, parameter: target.parameter, query: target.query)
        ask.loadingTask = Task { [weak self] in
            try? await Task.sleep(for: Self.loadingGrace)
            guard !Task.isCancelled, let self, self.version == version else { return }
            self.onSearchChange?(OptionSearch(parameter: target.parameter, query: target.query, isLoading: true))
        }
        ask.task = Task { [weak self] in
            var answer: [SuggestionOption] = []
            do {
                answer = try await override(target.query, target.suggestion)
            } catch {
                // A superseded ask that reports its cancellation by throwing is
                // not a failure: the newer ask owns the pill from here.
                if Task.isCancelled || Self.isCancellation(error) { return }
                // A consumer failure is contained by contract and reads as "no
                // options for this phrase", which hands the phrase to the
                // server exactly as a genuine empty answer does.
                self?.logOnce(error)
                answer = []
            }
            guard !Task.isCancelled, let self, self.version == version else { return }
            self.commit(target, answer.map { $0.withDefaultParameter(target.parameter) }, version: version)
        }
        current = ask
    }

    private func commit(_ target: Target, _ answer: [SuggestionOption], version: UInt64) {
        guard version == self.version, current?.key == target.key else { return }
        current?.loadingTask?.cancel()
        current?.loadingTask = nil

        if answer.isEmpty {
            lastMiss = Miss(parameter: target.parameter, query: target.query)
        } else if lastMiss?.parameter == target.parameter {
            lastMiss = nil
        }

        onSearchChange?(OptionSearch(parameter: target.parameter, query: target.query, isLoading: false))
        onCommit?(target, answer)
    }

    private func missCovers(parameter: String, query: String) -> Bool {
        lastMiss == Miss(parameter: parameter, query: query)
    }

    /// Abandon whatever is in flight. The version bump invalidates an answer
    /// that is already past its cancellation check.
    private func cancel() {
        current?.task?.cancel()
        current?.loadingTask?.cancel()
        version &+= 1
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func logOnce(_ error: Error) {
        guard !hasLoggedError else { return }
        hasLoggedError = true
        let reason = error.localizedDescription
        Self.log.warning("""
        An optionOverrides entry threw, treated as no options. \
        Later failures on this instance are not logged: \(reason, privacy: .public)
        """)
    }
}
