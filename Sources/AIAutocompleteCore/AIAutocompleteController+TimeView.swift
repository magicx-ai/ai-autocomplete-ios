import Foundation

// The time wheel's state: what time it shows for the active time pill, how the
// user moves it, and how that time becomes an answer.
//
// Ported from the JS SDK's `derive/state.ts` (`timeView`) and
// `AIAutocomplete.setTime` / `stepTime` / `commitTime`. As with the datepicker,
// the core owns the value and the wheel only reports turns, which is what lets
// a keyboard and a touch drive the same time. Unlike the calendar, the wheel
// is not a list: `filteredOptions` is empty for a time pill, and the answer is
// committed through ``commitTime()`` rather than by tapping an option.
extension AIAutocompleteController {

    // MARK: - Derived

    /// What the time wheel shows. `nil` unless ``activeFormatType`` is
    /// ``FormatType/time``.
    ///
    /// A turn the user made is honoured only while it is still tagged with the
    /// current pill (see `dateViewKey`); otherwise the wheel opens on the
    /// answer being re-edited, else the middle of the times the server
    /// suggested, else the next whole hour — and reports itself untouched.
    public var timeView: TimeView? {
        guard activeFormatType == .time else { return nil }
        if let draft = timeDraft, draft.key == dateViewKey {
            return TimeView(minutes: draft.minutes, isTouched: true)
        }
        let editing = editingAnchor == nil ? nil : editingParam
        let options = editing?.options ?? activeSuggestion?.options ?? []
        return TimeView(
            minutes: TimeOfDay.initial(editingText: editing?.text, options: options),
            isTouched: false
        )
    }

    // MARK: - Moving and committing

    /// Moves the time wheel to `minutes` past midnight, snapped to its
    /// ``TimeOfDay/stepMinutes`` step. No-op unless a time pill is active.
    ///
    /// Moving the wheel commits nothing: ``commitTime()`` answers the pill.
    public func setTime(minutes: Int) {
        guard timeView != nil else { return }
        timeDraft = TimeDraft(minutes: TimeOfDay.snap(minutes), key: dateViewKey)
    }

    /// Moves the time wheel by `delta` minutes around the clock — the JS SDK's
    /// ArrowDown / ArrowUp, which step by ``TimeOfDay/stepMinutes``. No-op
    /// unless a time pill is active.
    public func stepTime(by delta: Int) {
        guard let view = timeView else { return }
        setTime(minutes: view.minutes + delta)
    }

    /// Puts a moved wheel back on its suggested starting time — the JS SDK's
    /// Escape. No-op when the wheel has not been moved.
    public func resetTime() {
        guard timeView?.isTouched == true else { return }
        timeDraft = nil
    }

    /// Answers the active time pill with the time the wheel shows: `7:30 PM`,
    /// with `metadata[TimeOfDay.metadataKey] = "19:30"`. No-op unless a time
    /// pill is active.
    ///
    /// The answer goes through ``selectOption(_:)`` like a tapped option, so
    /// re-edit replacement, telemetry and the follow-up request all reuse the
    /// ordinary answer path.
    public func commitTime() {
        guard let view = timeView else { return }
        let before = completedParams
        selectOption(TimeOfDay.option(minutes: view.minutes, parameter: calendarParameter))
        // Answered: drop the draft. The key check can't be relied on here — the
        // pill stays on screen while the follow-up request loads, and the
        // server may suggest the same parameter again, so the key never
        // changes. Only on an actual commit, so a refused selection keeps the
        // user's turn.
        if completedParams != before {
            timeDraft = nil
        }
    }

    /// Drops a wheel turn made for a pill that is no longer the one being
    /// answered — the JS SDK's `timeDraft` store subscriber.
    ///
    /// `timeView` already ignores a stale draft, but pill keys recur
    /// (`pill:<parameter>` after a skip and a re-suggest, `edit:<id>` on
    /// re-entering the same edit). A draft left behind would come back as
    /// touched, opening the wheel on the old time instead of its suggestion.
    /// Called from the observers of every input the key is built from.
    func dropStaleTimeDraft() {
        guard let draft = timeDraft, draft.key != dateViewKey else { return }
        timeDraft = nil
    }
}
