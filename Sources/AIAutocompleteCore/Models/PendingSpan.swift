import Foundation

// Wire / client pair for the "unresolved trailing text" hint. `PendingSpan`
// is client-only bookkeeping; `RecentlySuggested` is what goes on the wire.
// Ports React's `pendingSpan` state and `recently_suggested` payload.

// MARK: - RecentlySuggested (wire)

/// One entry of the `recently_suggested` hint: a suggestion that was on
/// screen when the user started typing the current unresolved trailing text.
///
/// `text` is the server's own suggestion label (e.g. `"[type]"`), never
/// user-entered text — which is why it is sent even under
/// `maskCompletedText`, exactly like the pill telemetry payload.
public struct RecentlySuggested: Encodable, Sendable, Equatable {
    /// Suggestion `parameter` that was on screen.
    public let parameter: String

    /// Suggestion label that was on screen.
    public let text: String

    /// Texts of the tappable options shown for this question. `nil` (and
    /// omitted from the wire) when none were shown.
    public let options: [String]?

    private enum CodingKeys: String, CodingKey {
        case parameter, text, options
    }

    public init(parameter: String, text: String, options: [String]? = nil) {
        self.parameter = parameter
        self.text = text
        self.options = options
    }
}

// MARK: - PendingSpan (client)

/// Open while the user has typed trailing text that nothing has resolved yet.
///
/// Anchored at the covered offset where that text began, and snapshotting the
/// actionable suggestions that were on screen at that moment — so the hint
/// survives later responses replacing what's visible. While a span is open,
/// every fetch carries `recently_suggested` (snapshot ∪ current on-screen
/// suggestions). It closes when the trailing text becomes covered by a
/// completed or identified param, is deleted back to the anchor, is consumed
/// by an option selection, or on `reset()`.
///
/// Deliberately **not** public: unlike React — where this lives in one flat
/// store object and is therefore visible by construction — nothing in the
/// view layer reads it, and it is a fetch-hint implementation detail.
struct PendingSpan: Sendable, Equatable {
    /// UTF-16 offset in `text` where the unresolved trailing text starts.
    let anchor: Int

    /// Actionable suggestions on screen when the span opened.
    let snapshot: [Suggestion]
}
