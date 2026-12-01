import UIKit

// Mapping the displayed text back to `controller.text`, split out of
// `PillTextView.swift` to keep it under the file-length limit.

extension PillTextView {

    /// The typed text, with the trailing pills (attachment characters) and the
    /// layout-only pill separator removed — this is what maps to
    /// `controller.text`.
    static func extractPlainText(from attributed: NSAttributedString) -> String {
        let mutable = NSMutableString(string: attributed.string)
        // Drop the display-only runs first (the pill separators and the ghost
        // placeholder), highest-location-first so earlier ranges stay valid as
        // characters shift, then the attachment characters. Both marker runs are
        // non-overlapping, so a single descending sort handles them together.
        var stripRanges: [NSRange] = []
        let whole = NSRange(location: 0, length: attributed.length)
        for key in [NSAttributedString.Key.pillSeparator, .placeholderGhost] {
            attributed.enumerateAttribute(key, in: whole) { value, range, _ in
                if value != nil { stripRanges.append(range) }
            }
        }
        for range in stripRanges.sorted(by: { $0.location > $1.location }) {
            mutable.deleteCharacters(in: range)
        }
        mutable.replaceOccurrences(
            of: "\u{FFFC}",
            with: "",
            options: [],
            range: NSRange(location: 0, length: mutable.length)
        )
        return mutable as String
    }
}
