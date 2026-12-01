import Foundation

// Builds the `(rawQuery, completedParams)` pair sent to `/api/suggest`.
// Placeholders are generated per-request rather than stored on the param
// because their index shifts as the user edits. Ports React's
// `utils/buildQuery.ts`.

enum QueryBuilder {
    struct Result: Equatable {
        let rawQuery: String
        let completedParams: [CompletedParamState]
    }

    /// Walks `completedParams` in order. For each, generates a
    /// per-type-indexed placeholder (`{{TASK_1}}`, `{{GOAL_1}}`,
    /// `{{GOAL_2}}`, …) and replaces one occurrence of the param's text in
    /// the running result. Type keys are uppercased with whitespace runs
    /// collapsed to underscores (`"users who"` → `USERS_WHO`). Identity
    /// (`id`) is preserved so observation-based renderers diff stably.
    ///
    /// Substitution advances a position cursor (params are appended in text
    /// order in every normal flow), so a short param value — a quantity
    /// `"1"`, say — can never match *inside* an already-inserted placeholder
    /// (the `1` in `{{SIZE_1}}`) and splice into it. A param that only
    /// locates before the cursor (out-of-order state) falls back to a
    /// from-zero rescan that still rejects any match overlapping a
    /// previously inserted placeholder.
    ///
    /// If a param's text isn't found in the result — or only occurs inside
    /// an inserted placeholder — the placeholder is still emitted on the
    /// returned state but no substitution happens. Reconciliation flags
    /// out-of-sync params before fetch, so this shouldn't occur in steady
    /// state.
    static func build(
        text: String,
        completedParams: [CompletedParamState]
    ) -> Result {
        var result = text
        var typeCounts: [String: Int] = [:]
        var updated: [CompletedParamState] = []
        updated.reserveCapacity(completedParams.count)
        // Placeholders already substituted into `result`. Re-located by value
        // on each pass rather than carried as indices, which a later
        // `replaceSubrange` would invalidate.
        var insertedPlaceholders: [String] = []
        // UTF-16 offset in `result` to search from, matching the offset
        // convention used across the SDK (tdb.md §6.5).
        var cursor = 0

        for param in completedParams {
            let count = (typeCounts[param.parameter] ?? 0) + 1
            typeCounts[param.parameter] = count

            let typeKey = param.parameter
                .uppercased()
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: "_")
            let placeholder = "{{\(typeKey)_\(count)}}"

            let occupied = insertedPlaceholders.compactMap { result.range(of: $0) }
            let match = firstClean(param.text, in: result, fromUTF16: cursor, avoiding: occupied)
                ?? firstClean(param.text, in: result, fromUTF16: 0, avoiding: occupied)

            if let match {
                let start = utf16Offset(of: match.lowerBound, in: result)
                let matchedLength = utf16Offset(of: match.upperBound, in: result) - start
                result.replaceSubrange(match, with: placeholder)
                let delta = placeholder.utf16.count - matchedLength
                // In-order match: park the cursor past the insertion. Fallback
                // match before the cursor: keep the same logical position,
                // shifted by the length change.
                cursor = start >= cursor ? start + placeholder.utf16.count : cursor + delta
                insertedPlaceholders.append(placeholder)
            }

            updated.append(param.withPlaceholder(placeholder))
        }

        return Result(rawQuery: result, completedParams: updated)
    }

    /// First occurrence of `needle` at or after the UTF-16 offset `from` that
    /// does not overlap any range in `avoiding`, or `nil` — whole-word
    /// occurrences preferred (`ParamTextLocator`), so a size `"m"` becomes
    /// `{{SIZE_1}}` on the standalone "m", never inside an earlier "Women's".
    /// An empty `needle` never matches — a param with no text is left
    /// unsubstituted rather than splicing a placeholder at the cursor.
    private static func firstClean(
        _ needle: String,
        in haystack: String,
        fromUTF16 from: Int,
        avoiding occupied: [Range<String.Index>]
    ) -> Range<String.Index>? {
        // An unrepresentable offset (past the end, or mid-surrogate) yields no
        // cursor match, leaving the from-zero rescan to decide.
        let searchStart = index(atUTF16: from, in: haystack) ?? haystack.endIndex
        return ParamTextLocator.range(of: needle, in: haystack, from: searchStart) { found in
            !occupied.contains {
                $0.lowerBound < found.upperBound && found.lowerBound < $0.upperBound
            }
        }
    }

    /// `String.Index` at the given UTF-16 offset, or `nil` when the offset is
    /// out of range or lands inside a surrogate pair.
    private static func index(atUTF16 offset: Int, in source: String) -> String.Index? {
        let utf16 = source.utf16
        guard offset >= 0, offset <= utf16.count else { return nil }
        return utf16.index(utf16.startIndex, offsetBy: offset).samePosition(in: source)
    }

    /// UTF-16 offset of `index` within `source`.
    private static func utf16Offset(of index: String.Index, in source: String) -> Int {
        guard let position = index.samePosition(in: source.utf16) else { return 0 }
        return source.utf16.distance(from: source.utf16.startIndex, to: position)
    }
}

private extension CompletedParamState {
    /// Copy with `placeholder` replaced; `id` and the rest are untouched.
    func withPlaceholder(_ newPlaceholder: String) -> CompletedParamState {
        CompletedParamState(
            id: id,
            placeholder: newPlaceholder,
            parameter: parameter,
            text: text,
            suggestionParameter: suggestionParameter,
            suggestionPlaceholder: suggestionPlaceholder,
            options: options,
            metadata: metadata,
            type: type,
            value: value,
            group: group,
            icon: icon,
            iconSvg: iconSvg,
            imageURL: imageURL
        )
    }
}
