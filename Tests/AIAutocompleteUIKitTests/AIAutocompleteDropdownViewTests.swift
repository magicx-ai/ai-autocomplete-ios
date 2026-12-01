import UIKit
import XCTest
@testable import AIAutocompleteCore
@testable import AIAutocompleteUIKit

@MainActor
final class AIAutocompleteDropdownViewTests: XCTestCase {
    private func makeController() -> AIAutocompleteController {
        AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        )
    }

    func testEmbedsGridAndStyles() {
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: .default)
        // Surface styling lives on the clipped content container; the view's own
        // layer stays unmasked so it can cast the drop shadow.
        let container = dropdown.contentContainer
        XCTAssertTrue(container.subviews.contains { $0 is SuggestionGridView })
        XCTAssertEqual(container.backgroundColor, AIAutocompleteAppearance.default.dropdownBackgroundColor)
        XCTAssertEqual(container.layer.cornerRadius, AIAutocompleteAppearance.default.dropdownCornerRadius)
        // The dropdown reads as a distinct card via the hairline border.
        XCTAssertEqual(container.layer.borderWidth, AIAutocompleteAppearance.default.dropdownBorderWidth)
        XCTAssertEqual(container.layer.borderColor, AIAutocompleteAppearance.default.dropdownBorderColor.cgColor)
    }

    func testEmbedsTheCalendarBodyAlongsideTheGrid() {
        // Both bodies are built up front and swapped by visibility, so the
        // calendar must be in the hierarchy even before a date pill is active.
        //
        // This test also pins the dependency that made it necessary: the
        // identified-date feature was once built on a branch that carried the
        // controller half but not this view, so the calendar could not render
        // at all. A test that names `DatePickerView` fails to COMPILE in that
        // situation, which is the earliest possible signal.
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: .default)

        XCTAssertTrue(dropdown.contentContainer.subviews.contains { $0 is DatePickerView })
    }

    func testTappingADateTheUserWroteSwapsInTheCalendar() async {
        // The end-to-end path this feature actually promises: a span the server
        // identified as a date, picked up by the controller, swapping the
        // dropdown's body from the option grid to the calendar.
        //
        // Asserted through the view rather than the controller on purpose. The
        // controller half once shipped on a branch without this view, so every
        // core assertion passed while nothing rendered — only a test that
        // reaches the hierarchy catches that.
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        dropdown.frame = CGRect(x: 0, y: 0, width: 340, height: 420)

        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th")
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "travel_date", text: "september 5th", type: .init(kind: "date"))
        ]
        controller.refreshSegments()
        XCTAssertTrue(controller.startEditingIdentified(controller.identifiedParams[0].id))

        // The observation bridge drives the view, so let it turn.
        try? await Task.sleep(for: .milliseconds(60))
        dropdown.layoutIfNeeded()

        let picker = dropdown.contentContainer.subviews.first { $0 is DatePickerView }
        let grid = dropdown.contentContainer.subviews.first { $0 is SuggestionGridView }
        XCTAssertEqual(picker?.isHidden, false, "the calendar must be the visible body")
        XCTAssertEqual(grid?.isHidden, true, "the option grid must give way to it")
        // Opened on the month the span names, not the current one.
        XCTAssertEqual(controller.dateView?.month, 9)
    }

    func testCalendarHasItsOwnHeightInAConstraintSizedHost() async throws {
        // The UIKit Tier 1 view pins the dropdown by its edges and lets its
        // constraints decide the height; nothing imposes `intrinsicContentSize`
        // the way a SwiftUI host does. The calendar only shares the grid's
        // span, and with no options that span is the footer band, so without a
        // height of its own the calendar laid out a few points tall and drew
        // nothing (visible only in the UIKit host, never in the SwiftUI one).
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 340, height: 700))
        dropdown.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(dropdown)
        NSLayoutConstraint.activate([
            dropdown.topAnchor.constraint(equalTo: host.topAnchor),
            dropdown.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            dropdown.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])

        controller.setFocused(true)
        controller.updateText("Fly to vegas on september 5th")
        controller.identifiedParams = [
            IdentifiedParamState(parameter: "travel_date", text: "september 5th", type: SuggestionType(kind: "date"))
        ]
        controller.refreshSegments()
        XCTAssertTrue(controller.startEditingIdentified(controller.identifiedParams[0].id))

        try? await Task.sleep(for: .milliseconds(60))
        host.layoutIfNeeded()

        let picker = try XCTUnwrap(dropdown.contentContainer.subviews.first { $0 is DatePickerView } as? DatePickerView)
        XCTAssertGreaterThan(picker.preferredHeight, 200, "an inline month is a few hundred points tall")
        XCTAssertEqual(picker.frame.height, picker.preferredHeight, accuracy: 1)
        XCTAssertGreaterThanOrEqual(dropdown.frame.height, picker.preferredHeight - 1)
    }

    func testTimeWheelTracksItsHeightInAConstraintSizedHost() async throws {
        // Same host shape as the calendar test, and the same hazard: the wheel
        // only shares the grid's span. The wheel ends on its own Done button,
        // so turning the brand footer on neither shows the footer under it nor
        // reserves the footer's band inside it.
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 340, height: 800))
        dropdown.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(dropdown)
        NSLayoutConstraint.activate([
            dropdown.topAnchor.constraint(equalTo: host.topAnchor),
            dropdown.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            dropdown.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        controller.setFocused(true)
        controller.suggestions = [Suggestion(
            parameter: "start_time", text: "[time]", required: true,
            options: [SuggestionOption(text: "7 PM", isTappable: true)],
            type: SuggestionType(kind: "time")
        )]
        try? await Task.sleep(for: .milliseconds(60))
        host.layoutIfNeeded()

        let wheel = try XCTUnwrap(dropdown.contentContainer.subviews.first { $0 is TimeWheelView } as? TimeWheelView)
        XCTAssertFalse(wheel.isHidden, "the wheel is the body")
        let before = wheel.preferredHeight
        XCTAssertGreaterThan(before, 100)
        XCTAssertEqual(wheel.frame.height, before, accuracy: 1)

        var appearance = AIAutocompleteAppearance.default
        appearance.showBrandFooter = true
        dropdown.appearance = appearance
        try? await Task.sleep(for: .milliseconds(60))
        host.layoutIfNeeded()
        host.layoutIfNeeded()

        XCTAssertTrue(dropdown.footer.isHidden, "no footer under the wheel's Done button")
        XCTAssertEqual(wheel.preferredHeight, before, accuracy: 0.5, "no footer band is reserved inside the wheel")
        XCTAssertEqual(wheel.frame.height, wheel.preferredHeight, accuracy: 1)
    }

    func testFooterIsHiddenUnderTheMultiSelectDoneButton() async throws {
        // Given a host that opted into the brand footer
        var appearance = AIAutocompleteAppearance.default
        appearance.showBrandFooter = true
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: appearance)
        XCTAssertFalse(dropdown.footer.isHidden)

        // When a multi_select question, which ends on its own Done button, opens
        controller.setFocused(true)
        controller.suggestions = [Suggestion(
            parameter: "toppings", text: "[toppings]", required: true,
            options: [
                SuggestionOption(text: "Olives", isTappable: true),
                SuggestionOption(text: "Basil", isTappable: true)
            ],
            type: SuggestionType(kind: "multi_select")
        )]
        try? await Task.sleep(for: .milliseconds(60))

        // Then the Done row shows and the footer does not, also after a restyle
        let done = try XCTUnwrap(dropdown.contentContainer.subviews.first { $0 is MultiSelectDoneView })
        XCTAssertFalse(done.isHidden)
        XCTAssertTrue(dropdown.footer.isHidden)
        dropdown.appearance = appearance
        XCTAssertTrue(dropdown.footer.isHidden)
    }

    func testEmbedsBrandFooterAtCardBottom() {
        // The "AI Autocomplete" brand row (Mobile frame's Brand row; React's
        // DropdownFooter mobile variant) is part of the card and counts toward
        // the dropdown's intrinsic height — via the band the grid reserves for
        // it. Hidden in the stock appearance; this opts in.
        var appearance = AIAutocompleteAppearance.default
        appearance.showBrandFooter = true
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: appearance)
        XCTAssertTrue(dropdown.contentContainer.subviews.contains { $0 === dropdown.footer })
        XCTAssertEqual(
            dropdown.intrinsicContentSize.height,
            DropdownFooterView.preferredHeight,
            "An empty grid is exactly the footer's band"
        )
        // The brand cluster is a link, exposed to VoiceOver (see
        // DropdownFooterViewTests) — not decorative chrome.
        XCTAssertTrue(dropdown.footer.isAccessibilityElement)
        XCTAssertTrue(dropdown.footer.accessibilityTraits.contains(.link))
        // Default (`.below`) placement pins the footer to the card's bottom edge.
        XCTAssertTrue(dropdown.contentContainer.constraints.contains {
            $0.firstItem === dropdown.footer && $0.firstAttribute == .bottom
                && $0.secondItem === dropdown.contentContainer && $0.secondAttribute == .bottom
        })
    }

    func testShowBrandFooterTogglesFooterAndItsBand() {
        // Hidden by default: no brand row, and an empty grid reserves no band.
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: .default)
        XCTAssertTrue(dropdown.footer.isHidden)
        XCTAssertEqual(
            dropdown.intrinsicContentSize.height, 0,
            "with no footer, an empty grid reserves no band at all")
        // The toggle is live — opting in through the appearance setter brings
        // the footer and its band back, and flipping again re-hides them.
        var shown = AIAutocompleteAppearance.default
        shown.showBrandFooter = true
        dropdown.appearance = shown
        XCTAssertFalse(dropdown.footer.isHidden)
        XCTAssertEqual(dropdown.intrinsicContentSize.height, DropdownFooterView.preferredHeight)
        dropdown.appearance = .default
        XCTAssertTrue(dropdown.footer.isHidden)
        XCTAssertEqual(dropdown.intrinsicContentSize.height, 0)
    }

    func testFooterOverlapsTheGridsReservedBandInsteadOfTakingItsOwnRow() {
        // The grid runs the card's whole span and reserves the footer's height as
        // scroll content on its far edge, so the options pass *behind* the footer
        // while scrolling instead of the footer being evicted for space. The
        // footer therefore adds nothing of its own to the card's height.
        var appearance = AIAutocompleteAppearance.default
        appearance.dropdownMaxHeight = 100
        appearance.showBrandFooter = true
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: appearance)
        let grid = dropdown.contentContainer.subviews.compactMap { $0 as? SuggestionGridView }.first
        XCTAssertNotNil(grid)
        XCTAssertEqual(grid?.reservedBandInset, DropdownFooterView.preferredHeight)

        let options = (0..<20).map { SuggestionOption(text: "Option \($0)", isTappable: true) }
        grid?.update(options: options, isLoading: false)
        XCTAssertEqual(
            dropdown.intrinsicContentSize.height,
            grid?.preferredContentHeight,
            "the footer lives inside the grid's box")
        XCTAssertEqual(grid?.collectionView.contentInset.bottom, DropdownFooterView.preferredHeight)
        // The grid spans down to the card's bottom edge — under the footer —
        // with only the product strip after it, which is zero-height while it
        // has no cards.
        let strip = dropdown.productStrip
        XCTAssertEqual(strip?.preferredHeight, 0)
        XCTAssertTrue(dropdown.contentContainer.constraints.contains {
            $0.firstItem === strip && $0.firstAttribute == .top
                && $0.secondItem === grid && $0.secondAttribute == .bottom
        })
        XCTAssertTrue(dropdown.contentContainer.constraints.contains {
            $0.firstItem === strip && $0.firstAttribute == .bottom
                && $0.secondItem === dropdown.contentContainer && $0.secondAttribute == .bottom
        })
    }

    func testFooterPinsToCardTopForAbovePlacement() {
        // When the dropdown floats above the input, the card's far edge is its
        // TOP — the brand row mirrors there (top-right) instead of hugging the
        // input-adjacent bottom edge.
        let controller = AIAutocompleteController(
            configuration: .init(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")),
                optionsPosition: .above
            )
        )
        let dropdown = AIAutocompleteDropdownView(controller: controller)
        XCTAssertTrue(dropdown.contentContainer.constraints.contains {
            $0.firstItem === dropdown.footer && $0.firstAttribute == .top
                && $0.secondItem === dropdown.contentContainer && $0.secondAttribute == .top
        })
    }

    func testDefaultAppearanceDrawsNoDropdownShadow() {
        // Flat by default, like the web SDK.
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: .default)
        XCTAssertEqual(dropdown.layer.shadowOpacity, 0)
        XCTAssertNil(dropdown.layer.shadowPath)
    }

    func testAppliesStockDropdownShadowAndNilRemovesIt() {
        var withShadow = AIAutocompleteAppearance.default
        withShadow.dropdownShadow = .default
        let dropdown = AIAutocompleteDropdownView(controller: makeController(), appearance: withShadow)
        let shadow = AIAutocompleteAppearance.Shadow.default
        XCTAssertEqual(dropdown.layer.shadowOpacity, 1)
        XCTAssertEqual(dropdown.layer.shadowOffset, shadow.offset)
        XCTAssertEqual(dropdown.layer.shadowRadius, shadow.radius)
        XCTAssertEqual(dropdown.layer.shadowColor, shadow.color.cgColor)
        XCTAssertFalse(dropdown.layer.masksToBounds)              // a masked layer clips its shadow
        XCTAssertTrue(dropdown.contentContainer.layer.masksToBounds)  // content still clips to the card

        var noShadow = withShadow
        noShadow.dropdownShadow = nil
        dropdown.appearance = noShadow
        XCTAssertEqual(dropdown.layer.shadowOpacity, 0)
        XCTAssertNil(dropdown.layer.shadowPath)
    }

    func testHiddenWhenDropdownClosed() {
        // A fresh, unfocused controller with no suggestions → isDropdownOpen
        // is false → the dropdown hides itself.
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller)
        XCTAssertFalse(controller.isDropdownOpen)
        XCTAssertTrue(dropdown.isHidden)
    }

    func testAppearanceUpdatePropagatesToGrid() {
        let dropdown = AIAutocompleteDropdownView(controller: makeController())
        var custom = AIAutocompleteAppearance.default
        custom.dropdownBackgroundColor = .systemRed
        dropdown.appearance = custom
        XCTAssertEqual(dropdown.contentContainer.backgroundColor, .systemRed)
    }

    func testKeyboardForwardingIsSafeWhenEmpty() {
        let dropdown = AIAutocompleteDropdownView(controller: makeController())
        dropdown.moveHighlight(by: 1)         // no options → no-op, no crash
        XCTAssertFalse(dropdown.selectHighlighted())
        dropdown.clearHighlight()
    }

    func testOptionGroupKeyIdentifiesTheSuggestionOnScreen() {
        // Mirrors the JS SDK's `${type} ${text}` group key: two different pills
        // never collide, the same pill's key is stable across re-renders (so
        // filtering keeps the scroll position), and no suggestion is empty.
        let parameter = Suggestion(parameter: "task", text: "Type", required: true, options: nil)
        let goal = Suggestion(parameter: "goal", text: "Goal", required: true, options: nil)
        XCTAssertEqual(AIAutocompleteDropdownView.optionGroupKey(for: parameter), "task Type")
        XCTAssertEqual(
            AIAutocompleteDropdownView.optionGroupKey(for: parameter),
            AIAutocompleteDropdownView.optionGroupKey(
                for: Suggestion(parameter: "task", text: "Type", required: false, options: [])),
            "identity is parameter + text — a fresh response for the same pill is the same group")
        XCTAssertNotEqual(
            AIAutocompleteDropdownView.optionGroupKey(for: parameter),
            AIAutocompleteDropdownView.optionGroupKey(for: goal))
        XCTAssertEqual(AIAutocompleteDropdownView.optionGroupKey(for: nil), "")
    }

    func testSkipButtonHidesWhileTheInputIsEmpty() {
        // The pristine, never-typed state stays free of the skip affordance:
        // there is nothing to skip *past* yet. Mirrors the JS SDK's
        // `!state.isInputEmpty` term in `renderDropdown`'s `showsSkip`.
        // `text` is assigned directly (rather than via `updateText`) to keep the
        // helper under test isolated from the fetch/debounce path.
        let controller = makeController()
        XCTAssertTrue(controller.text.isEmpty)
        XCTAssertFalse(AIAutocompleteDropdownView.showsSkipButton(for: controller))

        // Whitespace alone is still empty — JS trims before the check.
        controller.text = "   "
        XCTAssertFalse(AIAutocompleteDropdownView.showsSkipButton(for: controller))

        controller.text = "e"
        XCTAssertTrue(AIAutocompleteDropdownView.showsSkipButton(for: controller))
    }

    func testSkipButtonStaysHiddenWhenTheConsumerOptedOut() {
        var configuration = AIAutocompleteController.Configuration(
            apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test")))
        configuration.showSkipButton = false
        let controller = AIAutocompleteController(configuration: configuration)
        controller.text = "email"
        XCTAssertFalse(AIAutocompleteDropdownView.showsSkipButton(for: controller))
    }

    func testSharesProvidedController() {
        let controller = makeController()
        let dropdown = AIAutocompleteDropdownView(controller: controller)
        XCTAssertTrue(dropdown.controller === controller)
    }

    // MARK: - Fade in and out (the playground's genui motion)

    func testTheBoxFadesOnTheGenuiTiming() {
        // JS: enter 320ms after 40ms, leave 280ms, cubic-bezier(0.25, 0.1, 0.25, 1).
        XCTAssertEqual(AIAutocompleteDropdownView.openFadeDuration, 0.32, accuracy: 0.0001)
        XCTAssertEqual(AIAutocompleteDropdownView.openFadeDelay, 0.04, accuracy: 0.0001)
        XCTAssertEqual(AIAutocompleteDropdownView.closeFadeDuration, 0.28, accuracy: 0.0001)
        let timing = AIAutocompleteDropdownView.fadeTiming
        XCTAssertEqual(timing.controlPoint1, CGPoint(x: 0.25, y: 0.1))
        XCTAssertEqual(timing.controlPoint2, CGPoint(x: 0.25, y: 1))
    }

    func testOpenFadeKeepsTheCardTappable() {
        // A tap that lands while the card is fading in has to reach whatever it
        // hit; the fade animates the card's own container, so without this the
        // first frames of every open quietly eat taps on options, the header
        // and the skip button. The drop needs real touch delivery to observe,
        // so what is pinned here is the setting that prevents it.
        XCTAssertTrue(AIAutocompleteDropdownView.makeOpenFade().isUserInteractionEnabled)
    }

    func testASecondPickDuringTheSelectionWindowIsRefused() throws {
        // The card freezes the answered pill's options for Core's ~170 ms
        // `inSelectionAnimation` window, so a fast second tap lands on a list
        // that has already been answered. Before the gate it recorded a second
        // completed param for the same pill.
        let controller = offlineController()
        controller.suggestions = [
            Suggestion(parameter: "task", text: "[type]", required: true, options: [
                SuggestionOption(text: "Email", isTappable: true),
                SuggestionOption(text: "Slack", isTappable: true)
            ])
        ]
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        let grid = try XCTUnwrap(
            dropdown.contentContainer.subviews.compactMap { $0 as? SuggestionGridView }.first)
        let options = try XCTUnwrap(controller.suggestions.first?.options)

        grid.onSelectOption?(options[0])
        XCTAssertTrue(controller.inSelectionAnimation)
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])

        // Inside the window: refused, by the grid and by the calendar alike.
        grid.onSelectOption?(options[1])
        let datePicker = try XCTUnwrap(
            dropdown.contentContainer.subviews.compactMap { $0 as? DatePickerView }.first)
        datePicker.onSelectOption?(options[1])
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email"])

        // Once the window closes the same tap answers normally — the gate is
        // the window, not a blanket refusal. (Clearing the flag by hand stands
        // in for the window elapsing; the pill is still the answered one.)
        controller.inSelectionAnimation = false
        grid.onSelectOption?(options[1])
        XCTAssertEqual(controller.completedParams.map(\.text), ["Email", "Slack"])
    }

    func testTheTimeWheelsDoneIsRefusedDuringTheSelectionWindow() throws {
        let controller = offlineController()
        controller.suggestions = [
            Suggestion(parameter: "start_time", text: "[time]", required: true, options: [],
                       type: SuggestionType(kind: "time"))
        ]
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        let wheel = try XCTUnwrap(
            dropdown.contentContainer.subviews.compactMap { $0 as? TimeWheelView }.first)
        XCTAssertNotNil(controller.timeView)

        controller.inSelectionAnimation = true
        wheel.onDone?()
        XCTAssertEqual(controller.completedParams, [])

        controller.inSelectionAnimation = false
        wheel.onDone?()
        XCTAssertEqual(controller.completedParams.count, 1)
    }

    /// A controller whose client never reaches the network: answering an option
    /// fires a `/suggest` request, and a unit test must not make one.
    private func offlineController() -> AIAutocompleteController {
        AIAutocompleteController(
            configuration: .init(apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))),
            client: OfflineClient())
    }

    func testWithholdsTheCalendarWhileARequestIsInFlight() async {
        // Ported from the JS SDK's `fix/calendar-waits-for-response`: the body
        // drew a live calendar while a request was in flight, over a pill bar
        // that was already showing skeletons — inviting a date answered against
        // suggestions the response was about to replace. The option grid takes
        // the body back for that window and draws its skeleton bars instead.
        //
        // Production reaches the state through the undebounced request a
        // selection fires (the server suggests a plain param before a date
        // one, so answering the first hands the date pill the active slot
        // before the response lands). The typed request below leaves the
        // controller in that same state — date pill active, `inlineLoading`
        // true — without racing the ~170ms selection-animation timer.
        let client = GatedAutocompleteClient(response: Self.dateResponse)
        let controller = AIAutocompleteController(
            configuration: AIAutocompleteController.Configuration(
                apiConfig: .apiKey(APIKeyConfig(apiKey: "mk_test"))),
            client: client)
        let dropdown = AIAutocompleteDropdownView(controller: controller, appearance: .default)
        dropdown.frame = CGRect(x: 0, y: 0, width: 340, height: 420)
        controller.setFocused(true)
        controller.start()

        let picker = dropdown.contentContainer.subviews.first { $0 is DatePickerView }
        let grid = dropdown.contentContainer.subviews.first { $0 is SuggestionGridView }

        await waitFor("the calendar to take the body", on: dropdown) { picker?.isHidden == false }
        XCTAssertEqual(grid?.isHidden, true, "the option grid gives way to the calendar")

        // The client holds this one open, so the controller stays loading with
        // the date pill still active.
        controller.updateText("dinner with sam ")
        await waitFor("the calendar to be withheld", on: dropdown) { picker?.isHidden == true }
        XCTAssertTrue(controller.inlineLoading, "the calendar is withheld *because* a fetch is open")
        XCTAssertNotNil(controller.dateView, "the date pill is still the one being answered")
        XCTAssertEqual(grid?.isHidden, false, "the grid is back, drawing its skeleton bars")

        await client.release()
        await waitFor("the calendar to return once the response lands", on: dropdown) {
            picker?.isHidden == false
        }
        XCTAssertEqual(grid?.isHidden, true, "the grid gives the body back")
    }

    /// One date pill, so the calendar is the dropdown's body from the first
    /// response onward. `rawQuery: ""` keeps client-side filtering inert, which
    /// is what lets the test type without narrowing anything away.
    private static let dateResponse = AutocompleteResponse(
        data: AutocompleteResponse.Body(
            rawQuery: "",
            input: [],
            suggestions: [
                Suggestion(parameter: "due_date", text: "[due]", required: true, options: [
                    SuggestionOption(text: "Tomorrow", isTappable: true)
                ], type: SuggestionType(kind: "date"))
            ],
            isReady: true),
        meta: AutocompleteResponse.Meta(requestId: "r", requestAt: "2026-09-11T00:00:00Z"))

    /// Polls until `condition` holds, laying the dropdown out each turn so the
    /// observation bridge's work is on screen before it is measured. Fails the
    /// test on timeout rather than hanging the suite — and waits on the state
    /// itself rather than sleeping "past" a timer, which only guarantees a
    /// minimum (see lessons.md).
    private func waitFor(
        _ description: String,
        on dropdown: AIAutocompleteDropdownView,
        timeout: TimeInterval = 3,
        condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            dropdown.layoutIfNeeded()
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out waiting for \(description)")
    }
}

private struct OfflineClient: AutocompleteClient {
    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        throw AIAutocompleteError.cancelled
    }
}

/// Answers the first request immediately, then holds every later one open until
/// ``release()`` — so a test can observe the dropdown while a request is
/// genuinely in flight. An actor, so the call count and the flag share one
/// isolation domain with no locks.
private actor GatedAutocompleteClient: AutocompleteClient {
    private let response: AutocompleteResponse
    private var callCount = 0
    private var released = false

    init(response: AutocompleteResponse) {
        self.response = response
    }

    /// Lets the held request — and any after it — complete.
    func release() {
        released = true
    }

    func suggest(_ request: AutocompleteRequest) async throws -> AutocompleteResponse {
        callCount += 1
        if callCount > 1 {
            // Polled rather than parked on a continuation: every turn suspends,
            // so the actor stays reentrant for `release()`, and a cancelled
            // test task propagates out of `Task.sleep` instead of spinning.
            while !released {
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        return response
    }
}
