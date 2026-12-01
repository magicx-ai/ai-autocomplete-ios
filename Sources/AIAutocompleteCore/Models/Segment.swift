import Foundation

/// One span of rendered input — free text or a bold inline pill. Drives
/// the UIKit pill-text-view rendering; the SwiftUI wrapper reads the same
/// list.
public enum Segment: Sendable, Equatable {
    case text(String)

    /// `value` is the user-visible pill text; `param` carries identity and
    /// cached suggestion metadata for re-edit.
    case completed(value: String, param: CompletedParamState)

    /// A span the server identified in the user's own text. Rendered like a
    /// completed param but **not** re-editable — there are no cached options
    /// behind it, and it disappears the moment the text stops matching.
    case identified(value: String, param: IdentifiedParamState)
}
