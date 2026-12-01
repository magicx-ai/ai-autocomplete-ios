import UIKit
import XCTest
@testable import AIAutocompleteUIKit

/// The starting-state placeholder typing itself in (JS
/// `render/placeholderTypewriter.ts`), and the ghost run it draws.
@MainActor
final class PlaceholderTypewriterTests: XCTestCase {

    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Sequencing

    func testAPhraseTypesInFromNothingAndEndsWhole() async {
        let typewriter = PlaceholderTypewriter()
        var frames: [String?] = []
        let first = typewriter.sync("Create a", animated: true) { frames.append(typewriter.frame.text) }
        XCTAssertNil(first.text, "nothing before the first character")

        await waitUntil { typewriter.frame.text == "Create a" }

        XCTAssertEqual(typewriter.frame, .init(text: "Create a", alpha: 1))
        XCTAssertEqual(frames.first, "C", "one character at a time")
        XCTAssertEqual(frames.count, "Create a".count)
        XCTAssertFalse(typewriter.isAnimating)
    }

    func testWithoutMotionThePhraseAppearsWhole() {
        let typewriter = PlaceholderTypewriter()
        let frame = typewriter.sync("Create a", animated: false) {}
        XCTAssertEqual(frame, .init(text: "Create a", alpha: 1))
        XCTAssertFalse(typewriter.isAnimating)
    }

    func testTheSamePhraseNeverRestarts() async {
        let typewriter = PlaceholderTypewriter()
        _ = typewriter.sync("Create a", animated: true) {}
        await waitUntil { typewriter.frame.text?.count == 3 }
        let midway = typewriter.sync("Create a", animated: true) {}
        XCTAssertEqual(midway.text?.count, 3, "a re-render doesn't reset the typing")
    }

    func testAnEmptyPhraseDropsTheGhostAtOnce() async {
        let typewriter = PlaceholderTypewriter()
        _ = typewriter.sync("Create a", animated: true) {}
        await waitUntil { typewriter.frame.text?.count == 2 }
        let cleared = typewriter.sync(nil, animated: true) {}
        XCTAssertEqual(cleared, .init(text: nil, alpha: 1))
        XCTAssertFalse(typewriter.isAnimating, "the user's own typing never waits on the animation")
    }

    func testFinishEndsOnTheWholePhraseWithoutAFrame() async {
        // What an IME composition triggers: a frame would rewrite the text
        // storage under the marked text, so the sequence ends silently and
        // the next render draws the phrase complete.
        let typewriter = PlaceholderTypewriter()
        var frames = 0
        _ = typewriter.sync("Create a", animated: true) { frames += 1 }
        await waitUntil { typewriter.frame.text?.count == 2 }
        let before = frames

        typewriter.finish()
        try? await Task.sleep(for: .milliseconds(200))

        XCTAssertEqual(typewriter.frame, .init(text: "Create a", alpha: 1))
        XCTAssertFalse(typewriter.isAnimating)
        XCTAssertEqual(frames, before, "no redraw after finishing")
        XCTAssertEqual(
            typewriter.sync("Create a", animated: true) {}, .init(text: "Create a", alpha: 1),
            "the same phrase stays whole rather than typing again"
        )
    }

    func testANewPhraseFadesTheOldOneOutThenTypesFromNothing() async {
        let typewriter = PlaceholderTypewriter()
        _ = typewriter.sync("Create a", animated: false) {}
        var alphas: [CGFloat] = []
        var texts: [String?] = []
        let first = typewriter.sync("Find me", animated: true) {
            alphas.append(typewriter.frame.alpha)
            texts.append(typewriter.frame.text)
        }
        XCTAssertEqual(first, .init(text: "Create a", alpha: 1), "the outgoing phrase stays until it fades")

        await waitUntil { typewriter.frame.text == "Find me" }

        XCTAssertEqual(alphas.prefix(PlaceholderTypewriter.fadeSteps).last ?? 1, 0, accuracy: 0.001)
        XCTAssertTrue(texts.contains { $0 == nil }, "an empty beat between the two phrases")
        XCTAssertEqual(typewriter.frame, .init(text: "Find me", alpha: 1))
    }

    // MARK: - The ghost run

    func testAPartlyTypedPhraseRendersOnlyItsPrefixAndNeverReachesTheText() {
        let attributed = PillTextView.makeAttributedText(
            segments: [], unfilledSuggestions: [], activeIndex: -1, appearance: .default, placeholder: "Crea")
        XCTAssertTrue(attributed.string.hasPrefix("Crea"))
        XCTAssertEqual(attributed.attribute(.placeholderGhost, at: 0, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "")
    }

    func testTheFadeScalesTheTokensOwnOpacityAndRestsUntouched() {
        var appearance = AIAutocompleteAppearance.default
        appearance.placeholderColor = UIColor(white: 0.5, alpha: 0.8)
        let faded = PillTextView.makeAttributedText(
            segments: [], unfilledSuggestions: [], activeIndex: -1, appearance: appearance,
            placeholder: "Create a", placeholderAlpha: 0.5)
        let fadedColor = faded.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        XCTAssertEqual(fadedColor?.resolvedColor(with: .current).cgColor.alpha ?? 1, 0.4, accuracy: 0.001)

        let resting = PillTextView.makeAttributedText(
            segments: [], unfilledSuggestions: [], activeIndex: -1, appearance: appearance, placeholder: "Create a")
        XCTAssertEqual(resting.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor,
                       appearance.placeholderColor)
    }

    func testNoPhraseRendersNoGhostRun() {
        let attributed = PillTextView.makeAttributedText(
            segments: [], unfilledSuggestions: [], activeIndex: -1, appearance: .default, placeholder: nil)
        XCTAssertEqual(attributed.string, "")
    }
}
