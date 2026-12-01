import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class PillTextViewTests: XCTestCase {
    private func makeParam(text: String, icon: String? = nil) -> CompletedParamState {
        CompletedParamState(
            placeholder: "[type]",
            parameter: "task",
            text: text,
            suggestionParameter: "task",
            suggestionPlaceholder: "[type]",
            options: [],
            icon: icon
        )
    }

    private func suggestion(_ parameter: String, _ text: String) -> Suggestion {
        Suggestion(parameter: parameter, text: text, required: true, options: nil)
    }

    /// Whether `font` carries the completed-param emphasis weight — either the
    /// symbolic bold trait or a weight trait of medium and up (the `.bold`
    /// emphasis renders as semibold 600, which doesn't set the symbolic trait).
    private func isEmphasizedWeight(_ font: UIFont?) -> Bool {
        guard let descriptor = font?.fontDescriptor else { return false }
        if descriptor.symbolicTraits.contains(.traitBold) { return true }
        let traits = descriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any]
        guard let raw = traits?[.weight] as? CGFloat else { return false }
        return raw >= UIFont.Weight.medium.rawValue
    }

    func testTappingATrailingIdentifiedDateSurvivesTheCaretLanding() async {
        // The bug this pins: a tap opens the pick, then the caret landing that
        // same gesture produced closed it again, so tapping a date appeared to
        // do nothing. The span is the last thing in the input — the common case
        // — and the text VIEW's storage carries a layout-only trailing space
        // that the controller's `text` does not, so the caret reports one past
        // the end of `text`, beyond a span that runs to it.
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)

        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th")
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "travel_date", text: "september 5th", type: .init(kind: "date"))
        ]
        controller.refreshSegments()
        try? await Task.sleep(for: .milliseconds(60))
        view.layoutIfNeeded()

        let pid = controller.identifiedParams[0].id
        // The run is stamped and hit-testable — the tap can find it at all.
        XCTAssertFalse(view.identifiedGlyphArea(pid).isEmpty, "the run must be hit-testable")
        XCTAssertTrue(controller.startEditingIdentified(pid))

        // The caret landing the tap produces, reported in the view's own
        // coordinates, which run one past the controller's text.
        controller.handleCaretMove(offset: view.textStorage.length)

        XCTAssertNotNil(controller.editingIdentified, "the tap's own caret must not close the pick")
        XCTAssertEqual(controller.activeFormatType, .date)
    }

    func testCaretGenuinelyOutsideTheSpanStillEndsThePick() async {
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th")
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "travel_date", text: "september 5th", type: .init(kind: "date"))
        ]
        controller.refreshSegments()
        XCTAssertTrue(controller.startEditingIdentified(controller.identifiedParams[0].id))

        // Before the span is still outside it — the tolerance is only for the
        // whitespace after, not for anywhere in the input.
        controller.handleCaretMove(offset: 0)

        XCTAssertNil(controller.editingIdentified)
    }

    func testTappingADateMidSentenceOpensTheCalendar() async {
        // The case every earlier test missed: the span is NOT the last thing in
        // the input, so the caret lands mid-text. Without the pick counting as
        // an edit mode, the dropdown's caret-at-end rule closes the panel the
        // instant the tap opens it, and the calendar never appears.
        //
        // Driven through `handleTap(at:)` with a point inside the run's own
        // glyph rect — the earlier tests called `startEditingIdentified`
        // directly and so proved nothing about tapping.
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 160)

        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th and back later")
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "travel_date", text: "september 5th", type: .init(kind: "date"))
        ]
        controller.refreshSegments()
        try? await Task.sleep(for: .milliseconds(60))
        view.layoutIfNeeded()

        let pid = controller.identifiedParams[0].id
        guard let rect = view.identifiedGlyphArea(pid).first else {
            return XCTFail("the run must be hit-testable")
        }
        view.handleTap(at: CGPoint(x: rect.midX, y: rect.midY))
        // The caret the tap leaves behind sits inside the span, well short of
        // the end of the input.
        controller.handleCaretMove(offset: 22)

        XCTAssertNotNil(controller.editingIdentified, "the tap must open the pick")
        XCTAssertEqual(controller.activeFormatType, .date)
        XCTAssertTrue(controller.isDropdownOpen, "and the panel must actually be open")
        XCTAssertNotNil(controller.dateView)
    }

    func testUnfilledSuggestionsDropsPlaceholder() {
        let result = PillTextView.unfilledSuggestions([
            suggestion("placeholder", "Create a"),
            suggestion("task", "[type]"),
            suggestion("audience", "[audience]")
        ])
        XCTAssertEqual(result.map(\.parameter), ["task", "audience"])
    }

    func testUnfilledSuggestionsDropsEmptyTextPills() {
        // A not-ready response can carry a half-formed suggestion with no text;
        // rendering it would produce a bare dashed oval. Whitespace-only counts
        // as empty too.
        let result = PillTextView.unfilledSuggestions([
            suggestion("task", "[type]"),
            suggestion("audience", ""),
            suggestion("when", "  ")
        ])
        XCTAssertEqual(result.map(\.parameter), ["task"])
    }

    func testReservedSeparatorKernsOnlyParamFacingEdges() {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14)]
        // A single space between two params carries kern on its one character,
        // summing the reserve for both sides.
        let both = PillTextView.reservedSeparatorText(
            " ", attributes: attrs, padLeading: true, padTrailing: true, pad: 4)
        let bothKern = both.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(bothKern)
        XCTAssertGreaterThan(bothKern ?? 0, 0)
        // A separator between two params reserves both paddings *plus* the extra
        // inter-chip gap, so it exceeds twice a single param-facing side.
        let one = PillTextView.reservedSeparatorText(
            " ", attributes: attrs, padLeading: false, padTrailing: true, pad: 4)
        let oneKern = one.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat
        XCTAssertGreaterThan(oneKern ?? 0, 0)
        XCTAssertGreaterThan(bothKern ?? 0, (oneKern ?? 0) * 2)
        // A separator that touches no completed param is left untouched.
        let none = PillTextView.reservedSeparatorText(
            " ", attributes: attrs, padLeading: false, padTrailing: false, pad: 4)
        XCTAssertNil(none.attribute(.kern, at: 0, effectiveRange: nil))
    }

    func testReservedSeparatorMultiCharKernsBothEndsNotInterior() {
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14)]
        let run = PillTextView.reservedSeparatorText(
            " and ", attributes: attrs, padLeading: true, padTrailing: true, pad: 4)
        let length = (" and " as NSString).length
        XCTAssertNotNil(run.attribute(.kern, at: 0, effectiveRange: nil), "leading edge kerned")
        XCTAssertNotNil(run.attribute(.kern, at: length - 1, effectiveRange: nil), "trailing edge kerned")
        XCTAssertNil(run.attribute(.kern, at: 2, effectiveRange: nil), "interior not kerned")
    }

    func testMakeAttributedTextReservesSpaceBetweenAdjacentCompletedParams() {
        let paramA = makeParam(text: "Urgent")
        let paramB = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [
                .completed(value: "Urgent", param: paramA), .text(" "),
                .completed(value: "Email", param: paramB)
            ],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        // The single space between the two chips carries a positive kern so the
        // padded capsules don't collide. The storage gains a layout-only
        // trailing separator (chip-bearing text is never line-final, so the
        // last reservation kern always has a follower glyph to render against);
        // the logical text is unchanged.
        let spaceIndex = ("Urgent" as NSString).length
        let kern = attributed.attribute(.kern, at: spaceIndex, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(kern)
        XCTAssertGreaterThan(kern ?? 0, 0)
        XCTAssertEqual(attributed.string, "Urgent Email ")
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "Urgent Email")
    }

    // MARK: - Chip icons

    func testCompletedIconsResolveTheParamsSymbolButSkipATextOpeningParam() {
        let param = makeParam(text: "Email", icon: "envelope")
        // A param that opens the text has no preceding character to carry the
        // reservation kern, so it draws no icon — there would be no gap to
        // hold the glyph clear of the first word.
        let opening = PillTextView.completedIcons(
            in: [.completed(value: "Email", param: param)],
            appearance: .default,
            enabled: true)
        XCTAssertTrue(opening.isEmpty)

        let preceded = PillTextView.completedIcons(
            in: [.text("Create a "), .completed(value: "Email", param: param)],
            appearance: .default,
            enabled: true)
        XCTAssertNotNil(preceded[param.id])
    }

    func testCompletedIconsHonorTheFlagTheEmphasisAndUnknownSymbolNames() {
        let param = makeParam(text: "Email", icon: "envelope")
        let segments: [Segment] = [.text("Create a "), .completed(value: "Email", param: param)]

        XCTAssertTrue(
            PillTextView.completedIcons(in: segments, appearance: .default, enabled: false).isEmpty,
            "showChipIcons == false draws nothing")

        var bold = AIAutocompleteAppearance.default
        bold.completedParamEmphasis = .bold
        XCTAssertTrue(
            PillTextView.completedIcons(in: segments, appearance: bold, enabled: true).isEmpty,
            "no capsule to sit inside, and no reservation is made either")

        let unknown = makeParam(text: "Email", icon: "not.a.real.sf.symbol")
        XCTAssertTrue(
            PillTextView.completedIcons(
                in: [.text("Create a "), .completed(value: "Email", param: unknown)],
                appearance: .default,
                enabled: true).isEmpty,
            "an icon name outside SF Symbols draws nothing, like markup the web's sanitizer rejects")
    }

    func testMakeAttributedTextReservesExtraRoomAheadOfAChipIcon() {
        func kernBeforeChip(icon: String?) -> CGFloat {
            let param = makeParam(text: "Email", icon: icon)
            let attributed = PillTextView.makeAttributedText(
                segments: [.text("Create a "), .completed(value: "Email", param: param)],
                unfilledSuggestions: [],
                activeIndex: -1,
                appearance: .default
            )
            let separatorIndex = ("Create a" as NSString).length
            return attributed.attribute(.kern, at: separatorIndex, effectiveRange: nil) as? CGFloat ?? 0
        }

        // The icon is drawn into reserved whitespace rather than inserted as a
        // character, so the room it needs has to show up as extra kern ahead of
        // the param's glyphs — and the logical text must not change.
        XCTAssertGreaterThan(kernBeforeChip(icon: "envelope"), kernBeforeChip(icon: nil))
    }

    func testWrittenTextFontWeightStylesTypedTextButNotCompletedParams() {
        // The web SDK's `--aia-written-text-font-weight`: the typed query takes
        // the weight; completed chips keep their own typography.
        var appearance = AIAutocompleteAppearance.default
        appearance.writtenTextFontWeight = .bold
        let param = makeParam(text: "Urgent")
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("Make it "), .completed(value: "Urgent", param: param)],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: appearance
        )
        let typedFont = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        let paramIndex = ("Make it " as NSString).length
        let paramFont = attributed.attribute(.font, at: paramIndex, effectiveRange: nil) as? UIFont
        XCTAssertTrue(isEmphasizedWeight(typedFont), "typed text carries the written-text weight")
        XCTAssertFalse(isEmphasizedWeight(paramFont), "the completed chip keeps the base font")
        XCTAssertEqual(paramFont, appearance.font)
    }

    func testWrittenTextFontWeightStylesThePlaceholder() {
        var appearance = AIAutocompleteAppearance.default
        appearance.writtenTextFontWeight = .bold
        let attributed = PillTextView.makeAttributedText(
            segments: [],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: appearance,
            placeholder: "Create a"
        )
        let font = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(isEmphasizedWeight(font))
    }

    func testBoldStyleSkipsSpacingReservationAndBoldsParams() {
        // Bold-only emphasis turns the chips off; the chip-pad kern reservation
        // exists solely for them, so the separator between two completed params
        // must carry no kern and the text stays condensed.
        var appearance = AIAutocompleteAppearance.default
        appearance.completedParamEmphasis = .bold
        let paramA = makeParam(text: "Urgent")
        let paramB = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [
                .completed(value: "Urgent", param: paramA), .text(" "),
                .completed(value: "Email", param: paramB)
            ],
            unfilledSuggestions: [suggestion("when", "[when]")],
            activeIndex: 0,
            appearance: appearance
        )
        let spaceIndex = ("Urgent" as NSString).length
        XCTAssertNil(attributed.attribute(.kern, at: spaceIndex, effectiveRange: nil))
        // The pill separator after the trailing completed param is unkerned too.
        let sepIndex = ("Urgent Email" as NSString).length
        XCTAssertNil(attributed.attribute(.kern, at: sepIndex, effectiveRange: nil))
        XCTAssertEqual(attributed.string, "Urgent Email \u{FFFC}")
        // Without the chip fill carrying emphasis, completed params fall back to
        // the semibold weight; surrounding free text stays regular.
        let completedFont = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(isEmphasizedWeight(completedFont))
        let spaceFont = attributed.attribute(.font, at: spaceIndex, effectiveRange: nil) as? UIFont
        XCTAssertFalse(isEmphasizedWeight(spaceFont))
    }

    func testDirectlyAbuttingParamsReserveBothPadsPlusGap() {
        // Backspace can leave two params directly abutting ("memourgent") or
        // text flush against a param ("amemo"). The abutting-param reserve must
        // cover both capsules' pads plus the standard inter-chip gap (larger
        // than the appended-char reserve); a non-whitespace-ending text run
        // before a param reserves the pad plus clearance.
        let paramA = makeParam(text: "Urgent")
        let paramB = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [.completed(value: "Urgent", param: paramA), .completed(value: "Email", param: paramB)],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        let lastOfFirst = ("Urgent" as NSString).length - 1
        let paramPairKern = attributed.attribute(.kern, at: lastOfFirst, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(paramPairKern)

        let appended = PillTextView.makeAttributedText(
            segments: [.completed(value: "Urgent", param: paramA), .text("x")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        let appendKern = appended.attribute(.kern, at: lastOfFirst, effectiveRange: nil) as? CGFloat
        XCTAssertGreaterThan(paramPairKern ?? 0, appendKern ?? 0)

        // Text run ending in a letter right before a param ("…a" + "memo"):
        // its trailing reserve exceeds the whitespace-ending case.
        let abutting = PillTextView.reservedSeparatorText(
            "Create a", attributes: [.font: UIFont.systemFont(ofSize: 14)],
            padLeading: false, padTrailing: true, pad: 4)
        let spaced = PillTextView.reservedSeparatorText(
            "Create a ", attributes: [.font: UIFont.systemFont(ofSize: 14)],
            padLeading: false, padTrailing: true, pad: 4)
        let abuttingKern = abutting.attribute(
            .kern, at: ("Create a" as NSString).length - 1, effectiveRange: nil) as? CGFloat
        let spacedKern = spaced.attribute(
            .kern, at: ("Create a " as NSString).length - 1, effectiveRange: nil) as? CGFloat
        XCTAssertGreaterThan(abuttingKern ?? 0, spacedKern ?? 0)
    }

    func testCombinedEmphasisWeightsTheRunAndKeepsChipReservation() {
        // Both flags: semibold text AND the chip's kern reservation — the two
        // emphases are independent and combinable.
        var appearance = AIAutocompleteAppearance.default
        appearance.completedParamEmphasis = [.highlight, .bold]
        let paramA = makeParam(text: "Urgent")
        let paramB = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [
                .completed(value: "Urgent", param: paramA), .text(" "),
                .completed(value: "Email", param: paramB)
            ],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: appearance
        )
        let completedFont = attributed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(isEmphasizedWeight(completedFont))
        let spaceIndex = ("Urgent" as NSString).length
        let kern = attributed.attribute(.kern, at: spaceIndex, effectiveRange: nil) as? CGFloat
        XCTAssertGreaterThan(kern ?? 0, 0, "chip reservation stays active alongside bold")
    }

    func testNoneStyleRendersParamsAsPlainUnspacedText() {
        // Empty emphasis: no chips, no reserved spacing, no weight — a completed
        // param reads like free text but keeps its `.pillParamID` stamp for
        // re-edit.
        var appearance = AIAutocompleteAppearance.default
        appearance.completedParamEmphasis = []
        let param = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("Send a "), .completed(value: "Email", param: param)],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: appearance
        )
        let paramIndex = ("Send a " as NSString).length
        let font = attributed.attribute(.font, at: paramIndex, effectiveRange: nil) as? UIFont
        XCTAssertFalse(isEmphasizedWeight(font))
        XCTAssertNil(attributed.attribute(.kern, at: paramIndex - 1, effectiveRange: nil))
        XCTAssertNotNil(attributed.attribute(.pillParamID, at: paramIndex, effectiveRange: nil))
    }

    func testAppendedCharAfterParamReservesRoomOutsideTheChip() {
        // Typing at a completed param's trailing boundary appends free text
        // (Segments splits it out); the run's last char reserves kern so the
        // typed char clears the chip's painted trailing pad.
        let param = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [.completed(value: "Email", param: param), .text("x more")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        let lastParamChar = ("Email" as NSString).length - 1
        let kern = attributed.attribute(.kern, at: lastParamChar, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(kern)
        XCTAssertGreaterThan(kern ?? 0, 0)
        // A following segment that starts with a space needs no reserve — the
        // space itself provides the separation.
        let spaced = PillTextView.makeAttributedText(
            segments: [.completed(value: "Email", param: param), .text(" more")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        XCTAssertNil(spaced.attribute(.kern, at: lastParamChar, effectiveRange: nil))
        // Bold-only reserves a slimmer gap (no chip pad to clear, but the char
        // would otherwise read as one word with the weighted glyphs).
        var bold = AIAutocompleteAppearance.default
        bold.completedParamEmphasis = .bold
        let boldRun = PillTextView.makeAttributedText(
            segments: [.completed(value: "Email", param: param), .text("x more")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: bold
        )
        let boldKern = boldRun.attribute(.kern, at: lastParamChar, effectiveRange: nil) as? CGFloat
        XCTAssertNotNil(boldKern)
        XCTAssertGreaterThan(boldKern ?? 0, 0)
        XCTAssertLessThan(boldKern ?? 0, kern ?? 0, "bold gap is slimmer than the chip reserve")
        // Empty emphasis reserves nothing — its params are deliberately plain.
        var plain = AIAutocompleteAppearance.default
        plain.completedParamEmphasis = []
        let plainRun = PillTextView.makeAttributedText(
            segments: [.completed(value: "Email", param: param), .text("x more")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: plain
        )
        XCTAssertNil(plainRun.attribute(.kern, at: lastParamChar, effectiveRange: nil))
    }

    func testMakeAttributedTextRendersSegmentsThenPills() {
        let param = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("Create a "), .completed(value: "Email", param: param)],
            unfilledSuggestions: [suggestion("audience", "[audience]")],
            activeIndex: 0,
            appearance: .default
        )
        // Typed text, then a layout-only pill-separator space (so a wrap falls
        // there, not between text and attachment), then one attachment character
        // for the trailing pill.
        XCTAssertEqual(attributed.string, "Create a Email \u{FFFC}")
        // extractPlainText drops both the separator and the attachment.
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "Create a Email")
    }

    func testCompletedSegmentIsRegularWeightAndStampedWithParamID() {
        // Figma "RichTextPill": completed params are regular-weight text (the
        // chip fill behind them, drawn by `updateCompletedPills`, carries the
        // emphasis — not a bold font), still stamped with the param id so the
        // chip renderer and re-edit geometry can find the run.
        let param = makeParam(text: "Email")
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("Create a "), .completed(value: "Email", param: param)],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default
        )
        let paramIndex = ("Create a " as NSString).length // first char of "Email"
        let font = attributed.attribute(.font, at: paramIndex, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.fontDescriptor.symbolicTraits.contains(.traitBold), false)
        XCTAssertEqual(font, AIAutocompleteAppearance.default.font)

        let stamped = attributed.attribute(.pillParamID, at: paramIndex, effectiveRange: nil) as? String
        XCTAssertEqual(stamped, param.id.uuidString)
    }

    func testActivePillFlaggedByIndex() {
        let attributed = PillTextView.makeAttributedText(
            segments: [],
            unfilledSuggestions: [suggestion("task", "[type]"), suggestion("audience", "[audience]")],
            activeIndex: 1,
            appearance: .default
        )
        let attachments = (0..<attributed.length).compactMap {
            attributed.attribute(.attachment, at: $0, effectiveRange: nil) as? PillAttachment
        }
        XCTAssertEqual(attachments.count, 2)
        XCTAssertFalse(attachments[0].isActive)
        XCTAssertTrue(attachments[1].isActive)
        XCTAssertEqual(attachments[1].actionableIndex, 1)
    }

    func testPlaceholderGhostRendersBeforePillsWhenInputEmpty() {
        let attributed = PillTextView.makeAttributedText(
            segments: [],
            unfilledSuggestions: [suggestion("task", "[type]")],
            activeIndex: 0,
            appearance: .default,
            placeholder: "Create a"
        )
        // Ghost placeholder, a layout-only separator, then the pill attachment.
        XCTAssertEqual(attributed.string, "Create a \u{FFFC}")
        // The ghost run is tagged so it can be stripped from the model value.
        let ghost = attributed.attribute(.placeholderGhost, at: 0, effectiveRange: nil) as? Bool
        XCTAssertEqual(ghost, true)
        // Ghost + separator are display-only — `controller.text` stays empty.
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "")
    }

    func testPlaceholderGhostSuppressedOnceInputHasContent() {
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("hi")],
            unfilledSuggestions: [],
            activeIndex: -1,
            appearance: .default,
            placeholder: "Create a"
        )
        XCTAssertEqual(attributed.string, "hi")
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "hi")
    }

    func testExtractPlainTextStripsAllAttachments() {
        let attributed = PillTextView.makeAttributedText(
            segments: [.text("hi ")],
            unfilledSuggestions: [suggestion("a", "[a]"), suggestion("b", "[b]")],
            activeIndex: -1,
            appearance: .default
        )
        XCTAssertEqual(PillTextView.extractPlainText(from: attributed), "hi ")
    }

    // MARK: - shouldChangeTextIn (return-key submit + newline flattening)

    /// A `PillTextView` over a stub-backed controller, plus a box capturing
    /// every `onSubmit` result.
    private struct Harness {
        let view: PillTextView
        let controller: AIAutocompleteController
        let submits: SubmitLog
    }

    private func makeView() -> Harness {
        let submits = SubmitLog()
        var config = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))
        )
        config.onSubmit = { submits.results.append($0) }
        let controller = AIAutocompleteController(
            configuration: config,
            client: StubAutocompleteClient()
        )
        let view = PillTextView(controller: controller, appearance: .default)
        return Harness(view: view, controller: controller, submits: submits)
    }

    private func shouldChange(_ view: PillTextView, range: NSRange, text: String) -> Bool {
        view.textView(view, shouldChangeTextIn: range, replacementText: text)
    }

    func testReturnKeySubmitsAndBlocksNewline() {
        let harness = makeView()
        let (view, controller, submits) = (harness.view, harness.controller, harness.submits)
        controller.updateText("book a flight")

        let allowed = shouldChange(view, range: NSRange(location: 13, length: 0), text: "\n")

        XCTAssertFalse(allowed, "the return key must never insert a literal newline")
        XCTAssertEqual(submits.results.map(\.query), ["book a flight"])
        XCTAssertEqual(controller.text, "", "submitAndReset clears the query for the next input")
    }

    func testReturnKeyOnEmptyInputBlocksNewlineWithoutSubmitting() {
        let harness = makeView()
        let (view, submits) = (harness.view, harness.submits)

        let allowed = shouldChange(view, range: NSRange(location: 0, length: 0), text: "\n")

        XCTAssertFalse(allowed)
        XCTAssertTrue(submits.results.isEmpty, "submitAndReset's empty-input guard must hold")
    }

    func testReturnKeyDuringIMECompositionPassesThrough() throws {
        let harness = makeView()
        let (view, submits) = (harness.view, harness.submits)
        // Marked text needs a live text-input session: host the view in a key
        // window and make it first responder before starting a composition.
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(view)
        window.makeKeyAndVisible()
        view.becomeFirstResponder()
        defer {
            view.resignFirstResponder()
            view.removeFromSuperview()
            window.isHidden = true
        }
        view.setMarkedText("な", selectedRange: NSRange(location: 1, length: 0))
        guard view.markedTextRange != nil else {
            throw XCTSkip("marked text unavailable in this host environment")
        }

        let allowed = shouldChange(view, range: NSRange(location: 0, length: 1), text: "\n")

        XCTAssertTrue(allowed, "mid-composition return belongs to the keyboard (candidate confirm)")
        XCTAssertTrue(submits.results.isEmpty)
    }

    func testPlainInsertPassesThrough() {
        let harness = makeView()
        let (view, submits) = (harness.view, harness.submits)

        let allowed = shouldChange(view, range: NSRange(location: 0, length: 0), text: "a")

        XCTAssertTrue(allowed, "newline-free edits must reach the text view untouched")
        XCTAssertTrue(submits.results.isEmpty)
    }

    func testCRLFPasteFlattensEachBreakToASingleSpace() {
        // Regression for the grapheme-cluster trap: "\r\n" is one grapheme that
        // does not `contain("\n")`, so Windows-origin clipboards bypassed a
        // grapheme-level guard entirely (see lessons.md).
        let harness = makeView()
        let (view, controller, submits) = (harness.view, harness.controller, harness.submits)

        let allowed = shouldChange(view, range: NSRange(location: 0, length: 0), text: "line1\r\nline2")

        XCTAssertFalse(allowed, "the raw paste is blocked; the flattened text is re-inserted")
        XCTAssertEqual(view.text, "line1 line2", "CRLF flattens to one space per pair")
        XCTAssertEqual(controller.text, "line1 line2", "the re-insert must sync the model")
        XCTAssertTrue(submits.results.isEmpty, "a paste is never a submit")
    }

    func testMultiNewlinePasteFlattensAllBreaksToSpaces() {
        let harness = makeView()
        let (view, controller) = (harness.view, harness.controller)

        let allowed = shouldChange(view, range: NSRange(location: 0, length: 0), text: "find\nall\n\nusers")

        XCTAssertFalse(allowed)
        // One space per break — consecutive newlines yield consecutive spaces,
        // matching the React SDK's `replace(/\r?\n/g, " ")`.
        XCTAssertEqual(view.text, "find all  users")
        XCTAssertEqual(controller.text, "find all  users")
    }

    // MARK: - Caret reveal (parity with the JS SDK's `scrollCaretIntoView`)

    func testCaretRevealPushesForwardWhenTheCaretIsPastTheVisibleEnd() {
        let delta = PillTextView.caretRevealDelta(
            caretMin: 210, caretMax: 226, visibleMin: 100, visibleMax: 220)
        // 226 - 220, plus the 2pt margin so the caret isn't flush to the edge.
        XCTAssertEqual(delta, 8, accuracy: 0.001)
    }

    func testCaretRevealPullsBackWhenTheCaretIsBeforeTheVisibleStart() {
        let delta = PillTextView.caretRevealDelta(
            caretMin: 90, caretMax: 106, visibleMin: 100, visibleMax: 220)
        // -(100 - 90) and the margin again, this time scrolling the other way.
        XCTAssertEqual(delta, -12, accuracy: 0.001)
    }

    func testCaretRevealLeavesAnAlreadyVisibleCaretAlone() {
        let delta = PillTextView.caretRevealDelta(
            caretMin: 120, caretMax: 136, visibleMin: 100, visibleMax: 220)
        XCTAssertEqual(delta, 0, accuracy: 0.001)
    }

    func testCaretRevealTreatsTheExactEdgesAsVisible() {
        // Flush against an edge still counts as in view: the margin is only ever
        // spent correcting a caret that is genuinely outside. A visible caret is
        // never re-clamped, which is what keeps the reveal from re-anchoring the
        // scroll position on an incidental render.
        let delta = PillTextView.caretRevealDelta(
            caretMin: 100, caretMax: 220, visibleMin: 100, visibleMax: 220)
        XCTAssertEqual(delta, 0, accuracy: 0.001)
    }

    func testCaretRevealRequestIsDroppedWhenTheInputDoesNotScroll() {
        // Under the `maxInputLines` cap the input grows instead of scrolling, so
        // there is nothing to reveal — the request must be consumed rather than
        // left armed to fire on some later, unrelated layout pass.
        let controller = AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))))
        let view = PillTextView(controller: controller, appearance: .default)
        view.frame = CGRect(x: 0, y: 0, width: 340, height: 120)
        view.layoutIfNeeded()
        XCTAssertFalse(view.isScrollEnabled, "short content must not scroll")

        let offsetBefore = view.contentOffset
        view.needsCaretReveal = true
        view.revealCaretIfNeeded()

        XCTAssertFalse(view.needsCaretReveal, "the request must be consumed, not held")
        XCTAssertEqual(view.contentOffset, offsetBefore, "a non-scrolling input must not move")
    }
}

/// Always-empty-success `AutocompleteClient`, so `submitAndReset()`'s
/// post-submit `start()` refetch stays off the network. File-scoped (not
/// nested in the test class) so it doesn't inherit `@MainActor` isolation.
private struct StubAutocompleteClient: AutocompleteClient {
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        AutocompleteResponse(
            data: .init(rawQuery: "", input: [], suggestions: [], isReady: true),
            meta: .init(requestId: "test-request", requestAt: "2026-06-12T00:00:00Z")
        )
    }
}

/// Reference-semantics capture box for `onSubmit` results. `@MainActor`
/// because the controller fires `onSubmit` on the main actor.
@MainActor
private final class SubmitLog {
    var results: [AutocompleteResult] = []

}
