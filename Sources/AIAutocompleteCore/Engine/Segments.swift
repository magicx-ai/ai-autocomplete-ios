import Foundation

// Forward-cursor walk over `text` against `[CompletedParamState]` and
// `[IdentifiedParamState]`. `derive` produces render-ready segments;
// `reconcile` / `reconcileIdentified` return the anchored / orphaned split.
// Ports React's `utils/segments.ts`.

enum Segments {
    /// `valid` keeps params anchored at or after the running cursor (in
    /// declaration order); `invalid` collects orphans. Surfaces orphans so
    /// the controller can restore their cached options.
    struct Reconciliation: Equatable {
        let valid: [CompletedParamState]
        let invalid: [CompletedParamState]
    }

    /// Same split for identified params. `invalid` entries are simply
    /// dropped — there is no cached state behind them to restore.
    struct IdentifiedReconciliation: Equatable {
        let valid: [IdentifiedParamState]
        let invalid: [IdentifiedParamState]
    }

    /// An identified chip found by hit-testing, with the UTF-16 span it
    /// occupies in `text`. A named type rather than a tuple: three members
    /// trips SwiftLint's `large_tuple`, and the members are exactly the
    /// arguments `ChipSpan.remove(from:start:end:)` wants next.
    struct ChipHit: Equatable {
        let param: IdentifiedParamState
        /// UTF-16 offset where the chip begins.
        let start: Int
        /// UTF-16 offset just past the chip's last unit.
        let end: Int
    }

    /// A multi_select group chip found by hit-testing, with its UTF-16 span.
    struct GroupHit: Equatable {
        let group: UUID
        /// UTF-16 offset where the chip begins.
        let start: Int
        /// UTF-16 offset just past the chip's last unit.
        let end: Int
    }

    /// A located param and the text range it occupies.
    private struct Located<Param> {
        let range: Range<String.Index>
        let param: Param
    }

    /// Locates completed params in `text` left-to-right, first occurrence
    /// each (whole-word occurrences preferred — see `ParamTextLocator`),
    /// advancing the cursor past every match — the shared walk behind
    /// `derive` and `reconcile`.
    private static func locateCompleted(
        text: String,
        completedParams: [CompletedParamState]
    ) -> (located: [Located<CompletedParamState>], missing: [CompletedParamState]) {
        var located: [Located<CompletedParamState>] = []
        var missing: [CompletedParamState] = []
        var cursor = text.startIndex

        for param in completedParams {
            guard let range = ParamTextLocator.range(of: param.text, in: text, from: cursor) else {
                missing.append(param)
                continue
            }
            located.append(Located(range: range, param: param))
            cursor = range.upperBound
        }

        return (located, missing)
    }

    /// The UTF-16 offset just past the last completed param located in `text`
    /// (0 when none locate) — the end of the span that holds earlier answers.
    /// Mirrors React's `completedParamsEnd`.
    static func completedParamsEnd(text: String, completedParams: [CompletedParamState]) -> Int {
        guard let last = locateCompleted(text: text, completedParams: completedParams).located.last else {
            return 0
        }
        return text.utf16.distance(from: text.startIndex, to: last.range.upperBound)
    }

    /// Locates identified params in `text` left-to-right, skipping any
    /// occurrence that overlaps completed-param coverage — identified params
    /// NEVER override or overlap completed params. A param that doesn't
    /// cleanly locate is reported missing.
    private static func locateIdentified(
        text: String,
        completed: [Located<CompletedParamState>],
        identifiedParams: [IdentifiedParamState]
    ) -> (located: [Located<IdentifiedParamState>], missing: [IdentifiedParamState]) {
        var located: [Located<IdentifiedParamState>] = []
        var missing: [IdentifiedParamState] = []
        var cursor = text.startIndex

        for param in identifiedParams {
            let found = ParamTextLocator.range(of: param.text, in: text, from: cursor) { candidate in
                !completed.contains {
                    $0.range.lowerBound < candidate.upperBound && candidate.lowerBound < $0.range.upperBound
                }
            }
            guard let found else {
                missing.append(param)
                continue
            }
            located.append(Located(range: found, param: param))
            cursor = found.upperBound
        }

        return (located, missing)
    }

    /// Walks `completedParams` in order with a forward cursor, then places
    /// `identifiedParams` in the text left uncovered by them. Searches each
    /// param's text strictly at or after the previous match; silently skips
    /// params whose text appears before the cursor.
    static func derive(
        text: String,
        completedParams: [CompletedParamState],
        identifiedParams: [IdentifiedParamState] = []
    ) -> [Segment] {
        let completed = mergingGroups(locateCompleted(text: text, completedParams: completedParams).located)
        let identified = locateIdentified(
            text: text,
            completed: completed,
            identifiedParams: identifiedParams
        ).located

        // Both walks run left-to-right independently, so merge by start
        // position to emit one ordered span list. A merged multi_select group
        // shows the whole joined span ("Red, Blue and Green"), so its value is
        // read from the text rather than from the first member.
        var pills: [(range: Range<String.Index>, segment: Segment)] =
            completed.map { ($0.range, .completed(value: String(text[$0.range]), param: $0.param)) }
        pills += identified.map { ($0.range, .identified(value: $0.param.text, param: $0.param)) }
        pills.sort { $0.range.lowerBound < $1.range.lowerBound }

        var result: [Segment] = []
        var cursor = text.startIndex
        for pill in pills {
            if pill.range.lowerBound > cursor {
                result.append(.text(String(text[cursor..<pill.range.lowerBound])))
            }
            result.append(pill.segment)
            cursor = pill.range.upperBound
        }

        if cursor < text.endIndex {
            result.append(.text(String(text[cursor...])))
        }

        return result
    }

    /// The UTF-16 span of the **identified** chip whose trailing edge sits
    /// exactly at `offset`, or `nil` when no identified chip ends there.
    ///
    /// Walks the already-derived `segments` — the exact thing the input
    /// renders — rather than re-deriving param positions, so chip hit-testing
    /// stays in step with `derive` by construction: params whose text repeats
    /// earlier in the input, and identified params that had to dodge completed
    /// coverage, are already placed. Mirrors React's `findChipSpanAt`,
    /// narrowed to the one chip kind iOS needs it for — completed chips reach
    /// the same outcome through the re-edit lifecycle (tdb.md §6.5).
    static func identifiedChip(
        in segments: [Segment],
        endingAt offset: Int
    ) -> ChipHit? {
        var position = 0
        for segment in segments {
            let start = position
            switch segment {
            case .text(let value), .completed(let value, _):
                position += value.utf16.count
            case .identified(let value, let param):
                position += value.utf16.count
                if position == offset {
                    return ChipHit(param: param, start: start, end: position)
                }
            }
        }
        return nil
    }

    /// Same walk as `derive`, returning a `valid` / `invalid` split.
    /// A param whose text appears before the cursor left by a preceding
    /// param is marked invalid — pills follow insertion order.
    static func reconcile(
        text: String,
        completedParams: [CompletedParamState]
    ) -> Reconciliation {
        let walk = locateCompleted(text: text, completedParams: completedParams)
        // A multi_select answer stands or falls as one chip: when any of its
        // values no longer locates, every value of that group is invalid.
        let broken = Set(walk.missing.compactMap(\.group))
        guard !broken.isEmpty else {
            return Reconciliation(valid: walk.located.map(\.param), invalid: walk.missing)
        }
        let valid = walk.located.map(\.param).filter { param in
            param.group.map { !broken.contains($0) } ?? true
        }
        let validIDs = Set(valid.map(\.id))
        return Reconciliation(valid: valid, invalid: completedParams.filter { !validIDs.contains($0.id) })
    }

    /// Folds the consecutive located values of one multi_select group into a
    /// single span that runs from the first value to the last, keyed by the
    /// first value's param — the one chip the input shows for the group.
    private static func mergingGroups(
        _ located: [Located<CompletedParamState>]
    ) -> [Located<CompletedParamState>] {
        var merged: [Located<CompletedParamState>] = []
        for entry in located {
            if let group = entry.param.group, let previous = merged.last, previous.param.group == group {
                merged[merged.count - 1] = Located(
                    range: previous.range.lowerBound..<entry.range.upperBound,
                    param: previous.param
                )
            } else {
                merged.append(entry)
            }
        }
        return merged
    }

    /// The UTF-16 span of the **multi_select group** chip whose trailing edge
    /// sits exactly at `offset`, or `nil`. Walks the derived `segments`, as
    /// ``identifiedChip(in:endingAt:)`` does, so the hit matches what renders.
    static func groupChip(
        in segments: [Segment],
        endingAt offset: Int
    ) -> GroupHit? {
        var position = 0
        for segment in segments {
            let start = position
            switch segment {
            case .text(let value), .identified(let value, _):
                position += value.utf16.count
            case .completed(let value, let param):
                position += value.utf16.count
                if position == offset, let group = param.group {
                    return GroupHit(group: group, start: start, end: position)
                }
            }
        }
        return nil
    }

    /// Which identified params still locate in `text` outside completed-param
    /// coverage. Mirrors `reconcile` for identified state: a param whose text
    /// was edited away — or that now only occurs inside a completed param —
    /// is invalid and must be dropped, leaving its plain text in the input.
    static func reconcileIdentified(
        text: String,
        completedParams: [CompletedParamState],
        identifiedParams: [IdentifiedParamState]
    ) -> IdentifiedReconciliation {
        let completed = locateCompleted(text: text, completedParams: completedParams).located
        let walk = locateIdentified(
            text: text,
            completed: completed,
            identifiedParams: identifiedParams
        )
        return IdentifiedReconciliation(valid: walk.located.map(\.param), invalid: walk.missing)
    }
}
