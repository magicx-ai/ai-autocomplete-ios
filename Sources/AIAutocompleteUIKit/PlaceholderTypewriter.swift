import UIKit

/// Types the starting-state placeholder into the input one character at a time
/// instead of popping it in whole. Mirrors the JS SDK's
/// `render/placeholderTypewriter.ts`; change both together.
///
/// About 33 ms per character, no caret, a brief hold after a word boundary.
/// When the phrase changes, the old one fades out (120 ms), the field sits
/// empty for a beat (50 ms), then the new phrase types in from nothing.
/// Characters appear at full opacity; the only fade is the outgoing phrase.
///
/// Display state only. `controller.placeholder` stays the full phrase at all
/// times, because Core does prefix arithmetic against it (filter-base
/// promotion, prefix suppression for the fetch and the dropdown, the pending
/// span, exact-match promotion, and the selection prefix that writes the
/// whole phrase into the text). A half-typed phrase reaching any of those
/// would corrupt the query, so the typed prefix lives here and is drawn as the
/// `.placeholderGhost` run, which `extractPlainText` strips.
@MainActor
final class PlaceholderTypewriter {

    /// What the input draws this pass: the typed prefix (`nil` before the first
    /// character) and the ghost run's opacity.
    struct Frame: Equatable {
        let text: String?
        let alpha: CGFloat
    }

    /// Delay between characters (JS `PLACEHOLDER_TYPE_MS`).
    static let typeInterval: Duration = .milliseconds(33)
    /// Extra hold after a space or hyphen (JS `PLACEHOLDER_WORD_PAUSE_MS`).
    static let wordPause: Duration = .milliseconds(70)
    /// Fade-out of the outgoing phrase (JS `PLACEHOLDER_FADE_OUT_MS`).
    static let fadeOutMilliseconds = 120
    /// Empty beat before the next phrase types in (JS `PLACEHOLDER_SWAP_GAP_MS`).
    static let swapGap: Duration = .milliseconds(50)
    /// Frames the fade is stepped over. The ghost is a run in the text
    /// storage, not a layer, so there is nothing for Core Animation to
    /// interpolate: the opacity is stepped and the text re-rendered.
    static let fadeSteps = 6

    /// The phrase being typed toward: the de-dupe key that stops a re-render
    /// from restarting it.
    private(set) var target: String?
    private var shown = ""
    private var alpha: CGFloat = 1
    private var task: Task<Void, Never>?
    private var onFrame: (@MainActor () -> Void)?

    /// The frame on screen now.
    var frame: Frame { Frame(text: shown.isEmpty ? nil : shown, alpha: alpha) }

    /// Whether a type or fade sequence is in flight.
    var isAnimating: Bool { task != nil }

    /// Brings the drawn placeholder in line with `phrase` and returns the frame
    /// to draw now. Idempotent, and called on every render:
    ///
    /// - `nil` / `""` (no placeholder, or the input has content): dropped at
    ///   once. The user's own typing never waits on an animation.
    /// - The phrase already targeted: no change, so unrelated re-renders never
    ///   restart or stutter it.
    /// - A new phrase: typed in, after the one on screen (if any) fades out.
    ///   Without `animated` (Reduce Motion, `animations: false`) it appears
    ///   whole, as it did before the typewriter.
    ///
    /// `onFrame` is called for each later step, to re-render.
    func sync(_ phrase: String?, animated: Bool, onFrame: @escaping @MainActor () -> Void) -> Frame {
        self.onFrame = onFrame
        let phrase = phrase ?? ""
        guard !phrase.isEmpty else {
            stop()
            target = nil
            shown = ""
            alpha = 1
            return frame
        }
        guard phrase != target else { return frame }
        let outgoing = !shown.isEmpty
        stop()
        target = phrase
        guard animated else {
            shown = phrase
            alpha = 1
            return frame
        }
        if !outgoing {
            shown = ""
            alpha = 1
        }
        task = Task { [weak self] in
            await self?.play(phrase, fadingOut: outgoing)
        }
        return frame
    }

    /// Ends the sequence in flight on the whole phrase at full opacity, without
    /// a frame callback: the next render draws it complete. For when a redraw
    /// mid-sequence would do harm (an IME composition in progress).
    func finish() {
        stop()
        guard let target else { return }
        shown = target
        alpha = 1
    }

    /// Cancels the sequence in flight, leaving the frame where it is.
    func stop() {
        task?.cancel()
        task = nil
    }

    private func play(_ phrase: String, fadingOut: Bool) async {
        if fadingOut {
            let step = Duration.milliseconds(Self.fadeOutMilliseconds / Self.fadeSteps)
            for index in 1...Self.fadeSteps {
                guard await pause(step, for: phrase) else { return }
                alpha = 1 - CGFloat(index) / CGFloat(Self.fadeSteps)
                onFrame?()
            }
            shown = ""
            alpha = 1
            onFrame?()
            guard await pause(Self.swapGap, for: phrase) else { return }
        }
        for character in phrase {
            guard await pause(Self.typeInterval, for: phrase) else { return }
            shown.append(character)
            onFrame?()
            if character == " " || character == "-" {
                guard await pause(Self.wordPause, for: phrase) else { return }
            }
        }
        task = nil
    }

    /// Sleeps, then reports whether `phrase` is still the one to write: false
    /// once cancelled or superseded.
    private func pause(_ duration: Duration, for phrase: String) async -> Bool {
        try? await Task.sleep(for: duration)
        return !Task.isCancelled && target == phrase
    }
}

extension UIColor {
    /// `self` with its own opacity scaled by `fraction`, so a translucent
    /// placeholder token fades from its own alpha rather than from 1. `self`
    /// untouched at 1, keeping a dynamic color dynamic at rest.
    func fading(to fraction: CGFloat) -> UIColor {
        guard fraction < 1 else { return self }
        return UIColor { traits in
            let resolved = self.resolvedColor(with: traits)
            return resolved.withAlphaComponent(resolved.cgColor.alpha * max(0, fraction))
        }
    }
}
