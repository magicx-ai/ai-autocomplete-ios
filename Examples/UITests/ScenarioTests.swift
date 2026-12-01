import XCTest

/// The behavioral scenarios every merged change must keep passing, run once per
/// host through the two subclasses at the bottom of this file. Each scenario
/// drives the real demo app on the simulator with the software keyboard up,
/// against a ``FixtureServer`` so responses and request counts are exact.
///
/// The assertions record how `main` behaves; a change that moves one of them
/// either broke something or must update the scenario in the same PR.
class ScenarioTests: XCTestCase {
    /// Overridden by each concrete subclass.
    class var host: Host? { nil }

    /// The abstract base contributes no tests of its own.
    override class var defaultTestSuite: XCTestSuite {
        host == nil ? XCTestSuite(name: "ScenarioTests (abstract)") : super.defaultTestSuite
    }

    var server: FixtureServer!
    var ui: AutocompleteApp!

    override func setUpWithError() throws {
        continueAfterFailure = false
        let host = try XCTUnwrap(Self.host)
        server = try FixtureServer(scenario: .standard)
        try server.start()
        ui = AutocompleteApp(host: host)
    }

    override func tearDown() {
        attachScreenshot(named: "end")
        ui?.app.terminate()
        server?.stop()
        XCUIDevice.shared.appearance = .light
    }

    // MARK: - Helpers

    /// Screenshots are kept on success too: they are the visual record the
    /// baseline comparison reads.
    func attachScreenshot(named name: String) {
        guard let ui, ui.app.state == .runningForeground else { return }
        let attachment = XCTAttachment(screenshot: ui.app.screenshot())
        attachment.name = "\(Self.host?.rawValue ?? "host")-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Checkpoint: layout invariants plus a named screenshot.
    func checkpoint(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        ui.assertLayoutInvariants(step, file: file, line: line)
        attachScreenshot(named: step)
    }

    /// Launches, waits for the mount response, focuses the input (raising the
    /// software keyboard) and waits for the dropdown to open.
    func startFocused(position: String = "below", extraArguments: [String] = []) {
        ui.launch(server: server, position: position, extraArguments: extraArguments)
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        ui.focusInput()
        ui.waitForState("dropdown to open on focus") { $0.isOpen && $0.isFocused }
    }

    var requestCount: Int { server.suggestRequests.count }

    func waitForRequests(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while requestCount < count, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(requestCount, count, "expected \(count) /suggest requests", file: file, line: line)
    }

    /// Lets debounce timers (100/300 ms) and the selection window (~170 ms)
    /// run out, then asserts no request beyond `count` was sent.
    func assertRequestsStay(at count: Int, file: StaticString = #filePath, line: UInt = #line) {
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(requestCount, count, "an unexpected /suggest request was sent", file: file, line: line)
    }

    func lastRequestParams() -> [String] {
        (server.suggestRequests.last?.completedParams ?? []).map {
            "\($0["parameter"] as? String ?? ""):\($0["text"] as? String ?? "")"
        }
    }

    func param(_ parameter: String, _ text: String) -> AppState.Param {
        .init(parameter: parameter, text: text)
    }

    // MARK: - 1. Cold start

    func test01ColdStartOpensDropdownWithInitialOptions() {
        ui.launch(server: server)
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        XCTAssertEqual(requestCount, 1, "mount sends exactly one request")
        XCTAssertEqual(server.suggestRequests.first?.rawQuery, "")
        XCTAssertEqual(
            server.suggestRequests.first?.data["client_option_parameters"] as? [String], [],
            "with no option overrides the request still names an empty list"
        )
        XCTAssertEqual(
            server.suggestRequests.first?.meta["source"] as? String, "full-sdk",
            "a request from the built-in views names its surface"
        )
        XCTAssertEqual(ui.state?.isOpen, false, "dropdown stays closed until the input has focus")

        ui.focusInput()
        let state = ui.waitForState("dropdown to open on focus") { $0.isOpen && $0.isFocused }
        XCTAssertEqual(state?.options, ["email", "automation", "insight", "report"])
        XCTAssertEqual(state?.pills.first { $0 != "placeholder" }, "task")
        XCTAssertEqual(ui.input.value as? String, "create a", "the placeholder ghost shows in the empty input")
        XCTAssertTrue(ui.option("email").waitForExistence(timeout: 3), "first option is drawn")
        assertRequestsStay(at: 1)
        checkpoint("cold-start")
    }

    func test01bAutoFocusRaisesKeyboardAndKeepsIt() {
        ui.launch(server: server, extraArguments: ["-UITestAutoFocus", "YES"])
        XCTAssertTrue(ui.keyboard.waitForExistence(timeout: 10), "autoFocus raises the keyboard without a tap")
        ui.waitForState("dropdown to open once the mount response lands") { $0.isOpen && $0.isFocused && !$0.isLoading }
        // Nothing may take focus back, e.g. a focus binding still reading false.
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        XCTAssertEqual(ui.state?.isFocused, true)
        XCTAssertTrue(ui.keyboard.exists)
        assertRequestsStay(at: 1)
        checkpoint("auto-focus")
    }

    func test01cLanguageOptionIsSentAsMetaLanguage() {
        ui.launch(server: server, extraArguments: ["-UITestLanguage", "es-MX"])
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        XCTAssertEqual(server.suggestRequests.first?.meta["language"] as? String, "es-MX")
    }

    func test01eTelemetryCarriesTheSameLanguageAsSuggest() {
        startFocused(extraArguments: ["-UITestLanguage", "es-MX"])
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        let deadline = Date().addingTimeInterval(5)
        while server.telemetryBodies.isEmpty, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(server.telemetryBodies.isEmpty, "answering an option sends a telemetry event")
        for body in server.telemetryBodies {
            XCTAssertEqual(body["language"] as? String, "es-MX", "telemetry event: \(body)")
        }
    }

    func test01fCurrencyOptionRidesTheRequestMeta() {
        ui.launch(server: server, extraArguments: ["-UITestCurrency", "CAD:1.35:CA"])
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        let meta = server.suggestRequests.first?.meta ?? [:]
        XCTAssertEqual(meta["currency"] as? String, "CAD")
        XCTAssertEqual(meta["currency_rate"] as? Double, 1.35)
        XCTAssertEqual(meta["country"] as? String, "CA")
    }

    func test01dWithoutLanguageOptionTheDeviceLanguageIsSent() {
        ui.launch(server: server)
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        let language = server.suggestRequests.first?.meta["language"] as? String ?? ""
        XCTAssertFalse(language.isEmpty, "the request always names a language")
        let meta = server.suggestRequests.first?.meta ?? [:]
        XCTAssertNil(meta["currency"], "no currency option, no currency keys")
        XCTAssertNil(meta["currency_rate"])
        XCTAssertNil(meta["country"])
        XCTAssertNotEqual(language, "es-MX")
    }

    func test01gProductIdReadsTheStartingStateInsteadOfSuggest() {
        ui.launch(server: server, extraArguments: ["-UITestProductId", "shoes-01", "-UITestLanguage", "es-MX"])
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        XCTAssertEqual(server.startingStatePaths, ["/api/starting-state/shoes-01/es"],
                       "the mount reads the product's cacheable starting state in the request language")
        XCTAssertEqual(requestCount, 0, "a starting state that reads sends no /suggest")
        ui.focusInput()
        let state = ui.waitForState("dropdown to open") { $0.isOpen }
        XCTAssertEqual(state?.options, ["email", "automation", "insight", "report"])
        ui.tapOption("email")
        waitForRequests(1)
        XCTAssertEqual(lastRequestParams(), ["task:email"], "an answer still goes to /suggest")
    }

    func test01hUnreadableStartingStateFallsBackToSuggest() {
        server.serveStartingState = false
        ui.launch(server: server, extraArguments: ["-UITestProductId", "shoes-01"])
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        XCTAssertEqual(server.startingStatePaths.count, 1)
        XCTAssertEqual(requestCount, 1, "the same fetch falls back to /suggest")
        XCTAssertEqual(ui.state?.errors, 0, "the fallback is not an error")
    }

    // MARK: - 2. Typing filters client-side

    func test02TypingFiltersOptionsWithoutFetching() {
        startFocused()
        ui.type("create a ")
        waitForRequests(2)
        ui.waitForState("response for the typed lead-in") { !$0.isLoading && $0.text == "create a " }

        ui.type("em")
        let filtered = ui.waitForState("options to filter to the match") { $0.options == ["email"] }
        XCTAssertEqual(filtered?.isOpen, true)
        assertRequestsStay(at: 2)
        checkpoint("filtered")

        // Nothing matches "emzz", so the client asks the server again and
        // shows whatever it answers with.
        ui.type("zz")
        let deadline = Date().addingTimeInterval(5)
        while server.suggestRequests.last?.rawQuery != "create a emzz", Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(server.suggestRequests.last?.rawQuery, "create a emzz", "a no-match query reaches the server")
        let refetched = ui.waitForState("the refetched options") { $0.text == "create a emzz" && !$0.isLoading && $0.isOpen }
        XCTAssertEqual(refetched?.options, ["email", "automation", "insight", "report"])
        assertRequestsStay(at: requestCount)
        checkpoint("no-match-refetched")
    }

    // MARK: - 3. Exact match promotes to a chip

    func test03TypedExactMatchBecomesCompletedParam() {
        startFocused()
        ui.type("create a ")
        waitForRequests(2)
        ui.type("email")
        let state = ui.waitForState("typed exact match to promote") { $0.params == [self.param("task", "email")] }
        XCTAssertEqual(state?.text, "create a email", "the chip keeps the casing the user typed")
        waitForRequests(3)
        XCTAssertEqual(lastRequestParams(), ["task:email"])
        XCTAssertEqual(server.suggestRequests.last?.rawQuery, "create a {{TASK_1}}")
        ui.waitForState("next pill's options") { $0.options == ["formal", "casual", "friendly"] && !$0.isLoading }
        assertRequestsStay(at: 3)
        checkpoint("promoted")
    }

    func test03bCommitOnWordEndWaitsForTheWordToEnd() {
        startFocused(extraArguments: ["-UITestCommitOnWordEnd", "YES"])
        ui.type("create a ")
        waitForRequests(2)
        ui.waitForState("response for the typed lead-in") { !$0.isLoading && $0.text == "create a " }
        ui.type("email")
        ui.waitForState("the exact match to be offered") { $0.text == "create a email" && $0.options == ["email"] }
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(ui.state?.params, [], "a word still being typed is not promoted")
        checkpoint("word-open")

        ui.type(" ")
        ui.waitForState("the word ending to promote it") { $0.params == [self.param("task", "email")] }
        checkpoint("word-ended")
    }

    // MARK: - 4. Tapping an option

    func test04TappingOptionCompletesParamWithOneRequest() {
        startFocused()
        ui.tapOption("email")
        let first = ui.waitForState("tapped option to become a chip") { $0.params == [self.param("task", "email")] }
        XCTAssertEqual(first?.text, "Create a email ")
        waitForRequests(2)
        XCTAssertEqual(lastRequestParams(), ["task:email"])
        let answered = ui.waitForState("next pill's options") {
            $0.options == ["formal", "casual", "friendly"] && !$0.isLoading
        }
        XCTAssertEqual(
            answered?.requestID, server.suggestRequests.last?.meta["request_id"] as? String,
            "controller.requestId names the request whose response is on screen"
        )
        XCTAssertNotEqual(answered?.requestID, "")
        XCTAssertEqual(answered?.results, 2, "onResult fires once per applied response: mount, then the answer")
        XCTAssertTrue(ui.keyboard.exists, "keyboard stays up after a tap")
        XCTAssertEqual(ui.state?.isFocused, true)
        assertRequestsStay(at: 2)
        checkpoint("one-chip")

        ui.tapOption("formal")
        ui.waitForState("second chip") { $0.params.count == 2 && $0.options == ["sales", "execs", "leads"] && !$0.isLoading }
        waitForRequests(3)
        XCTAssertEqual(lastRequestParams(), ["task:email", "tone:formal"])
        XCTAssertTrue(ui.keyboard.exists)
        assertRequestsStay(at: 3)
        checkpoint("two-chips")
    }

    /// Types a word the server then answers for, and taps one of its options
    /// with `completes_word` set as given. The flag is about the last word the
    /// server has seen: "zz" matches no cached option, so it is sent, and the
    /// response's options are offered for the text ending in it.
    private func tapEmailAfterServerSeesTypedWord(completesWord: Bool) -> AppState? {
        server.scenario = FixtureScenario(placeholder: "create a", pills: [
            .init(parameter: "task", text: "[type]", options: ["email", "report"], completesWord: completesWord)
        ])
        startFocused()
        ui.type("create a ")
        waitForRequests(2)
        ui.waitForState("response for the typed lead-in") { !$0.isLoading && $0.text == "create a " }
        ui.type("zz")
        let deadline = Date().addingTimeInterval(5)
        while server.suggestRequests.last?.rawQuery != "create a zz", Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(server.suggestRequests.last?.rawQuery, "create a zz")
        ui.waitForState("options for the typed word") {
            $0.text == "create a zz" && $0.options == ["email", "report"] && !$0.isLoading
        }
        ui.tapOption("email")
        return ui.waitForState("tapped option to become a chip") { $0.params == [self.param("task", "email")] }
    }

    func test04bCompletesWordTrueReplacesTheTypedWord() {
        let state = tapEmailAfterServerSeesTypedWord(completesWord: true)
        XCTAssertEqual(state?.text, "create a email ", "the option completes the word being typed, so it replaces it")
        checkpoint("completes-word")
    }

    func test04cCompletesWordFalseAppendsAfterTheTypedWord() {
        let state = tapEmailAfterServerSeesTypedWord(completesWord: false)
        XCTAssertEqual(state?.text, "create a zz email ", "the option follows the typed text as is")
    }

    func test04dAnswerSharingTextWithAnEarlierChipKeepsBothChips() {
        server.scenario = FixtureScenario(placeholder: "find a", pills: [
            .init(parameter: "size", text: "[size]", options: ["m", "l"]),
            .init(parameter: "material", text: "[material]", options: ["mesh", "cotton"])
        ])
        startFocused()
        ui.tapOption("m")
        ui.waitForState("size chip") { $0.params == [self.param("size", "m")] && $0.options.contains("mesh") && !$0.isLoading }
        ui.tapOption("mesh")
        let state = ui.waitForState("material chip") { $0.params.count == 2 || $0.params.first?.parameter == "material" }
        XCTAssertEqual(state?.params, [param("size", "m"), param("material", "mesh")],
                       "picking \"mesh\" must not swallow the earlier \"m\" answer as a duplicated prefix")
        XCTAssertEqual(state?.text, "Find a m mesh ")
        checkpoint("shared-text-chips")
    }

    // MARK: - 5. Skip

    func test05SkipFetchesOnlyOnLastCachedPill() {
        startFocused()
        XCTAssertFalse(ui.skipButton.exists, "no skip button until the user has typed something")
        ui.type("create a ")
        waitForRequests(2)
        ui.waitForState("response for the typed lead-in") { !$0.isLoading && $0.text == "create a " }
        XCTAssertTrue(ui.skipButton.waitForExistence(timeout: 3), "skip button is on the pill bar")

        ui.skipButton.tap()
        ui.waitForState("first pill skipped") { $0.skipped == ["task"] && $0.options == ["formal", "casual", "friendly"] }
        assertRequestsStay(at: 2)

        ui.skipButton.tap()
        ui.waitForState("second pill skipped") { $0.skipped == ["task", "tone"] && $0.options == ["sales", "execs", "leads"] }
        assertRequestsStay(at: 2)
        checkpoint("two-skipped")

        ui.skipButton.tap()
        ui.waitForState("last pill skipped") { $0.skipped.count == 3 }
        waitForRequests(3)
        XCTAssertEqual(lastRequestParams(), ["task:skipped", "tone:skipped", "audience:skipped"])
        XCTAssertTrue(ui.keyboard.exists, "keyboard stays up after skip")
        assertRequestsStay(at: 3)
        checkpoint("all-skipped")
    }

    // MARK: - 6. Re-edit by picking another option

    /// Enters re-edit the way the keyboard offers it: the first backspace
    /// after a chip removes the trailing space, the second selects the chip.
    private func answerTwoThenReEditLast() {
        startFocused()
        ui.tapOption("email")
        ui.waitForState("first chip") { $0.params.count == 1 && $0.options.contains("formal") && !$0.isLoading }
        ui.tapOption("formal")
        ui.waitForState("second chip") { $0.params.count == 2 && $0.options.contains("sales") && !$0.isLoading }
        waitForRequests(3)
        ui.tapDelete()
        ui.waitForState("trailing space removed") { $0.text == "Create a email formal" && !$0.isLoading }
        waitForRequests(4)
        ui.tapDelete()
        ui.waitForState("chip selected for re-edit") {
            $0.pills == ["tone"] && $0.options == ["formal", "casual", "friendly"] && $0.params.count == 2
        }
        assertRequestsStay(at: 4)
    }

    func test06ReEditByTappingAnotherOption() {
        answerTwoThenReEditLast()
        checkpoint("re-edit-open")
        ui.tapOption("casual")
        let state = ui.waitForState("answer replaced") {
            $0.params == [self.param("task", "email"), self.param("tone", "casual")]
        }
        XCTAssertEqual(state?.text.hasPrefix("Create a email casual"), true)
        waitForRequests(5)
        XCTAssertEqual(lastRequestParams(), ["task:email", "tone:casual"])
        ui.waitForState("follow-up options after the re-edit") { $0.options == ["sales", "execs", "leads"] && !$0.isLoading }
        XCTAssertTrue(ui.keyboard.exists)
        assertRequestsStay(at: 5)
        checkpoint("re-edit-done")
    }

    // MARK: - 7. Re-edit by typing

    func test07ReEditByTypingFiltersThenPromotes() {
        answerTwoThenReEditLast()
        ui.type("ca")
        ui.waitForState("first keystroke replaces the chip and filters") {
            $0.options == ["casual"] && $0.params == [self.param("task", "email")]
        }
        assertRequestsStay(at: 4)
        checkpoint("re-edit-typing")
        ui.type("sual")
        ui.waitForState("typed replacement promotes") {
            $0.params == [self.param("task", "email"), self.param("tone", "casual")]
        }
        // CLAUDE.md "Re-edit": replacing an answer refetches once committed.
        waitForRequests(5)
        XCTAssertEqual(lastRequestParams(), ["task:email", "tone:casual"])
        ui.waitForState("follow-up options after the re-edit") { $0.options == ["sales", "execs", "leads"] && !$0.isLoading }
        assertRequestsStay(at: 5)
    }

    func test07bReEditExitsWhenNothingMatches() {
        answerTwoThenReEditLast()
        ui.type("zz")
        let state = ui.waitForState("re-edit to exit on no match") {
            $0.params == [self.param("task", "email")] && $0.text.hasSuffix("zz") && !$0.isLoading
        }
        XCTAssertNotEqual(state?.pills, ["tone"], "the re-edit pill is gone")
        XCTAssertGreaterThan(requestCount, 4, "leaving re-edit refetches")
        checkpoint("re-edit-exit")
    }

    // MARK: - 8. Backspace through a chip

    func test08BackspaceSelectsThenDeletesWholeChip() {
        startFocused()
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        waitForRequests(2)

        ui.tapDelete()
        ui.waitForState("trailing space removed") { $0.text == "Create a email" && $0.params.count == 1 }
        ui.tapDelete()
        ui.waitForState("chip selected, still present") { $0.pills == ["task"] && $0.params.count == 1 }
        checkpoint("chip-selected")
        ui.tapDelete()
        let state = ui.waitForState("whole chip removed in one press") { $0.params.isEmpty }
        XCTAssertEqual(state?.text, "Create a ")
        ui.waitForState("original options back") {
            $0.options == ["email", "automation", "insight", "report"] && !$0.isLoading
        }
        checkpoint("chip-deleted")
    }

    // MARK: - 9. Wrapping input

    func test09LongAnswersWrapInputAndDropdownFollows() {
        server.scenario = FixtureScenario(placeholder: "draft a", pills: [
            .init(parameter: "task", text: "[type]", options: ["quarterly performance summary"]),
            .init(parameter: "audience", text: "[audience]", options: ["marketing leadership team"]),
            .init(parameter: "detail", text: "[detail]", options: ["with regional revenue breakdowns"]),
            .init(parameter: "when", text: "[when]", options: ["before thursday standup", "after the offsite"])
        ])
        startFocused()
        let oneLine = ui.input.frame.height
        for (index, answer) in ["quarterly performance summary", "marketing leadership team",
                                "with regional revenue breakdowns"].enumerated() {
            ui.tapOption(answer)
            ui.waitForState("chip \(index + 1)") { $0.params.count == index + 1 && !$0.isLoading }
            ui.assertLayoutInvariants("wrap-\(index + 1)")
        }
        ui.waitForState("last pill's options") { $0.options.first == "before thursday standup" && $0.isOpen }
        XCTAssertGreaterThan(ui.input.frame.height, oneLine * 1.5, "the input grew to fit the wrapped chips")
        XCTAssertGreaterThanOrEqual(ui.optionList.frame.minY, ui.input.frame.maxY - 0.5, "dropdown moved below the taller input")
        checkpoint("wrapped")
    }

    // MARK: - 10. Keyboard dismiss and return

    func test10DismissingKeyboardClosesDropdownAndRefocusReopens() {
        startFocused()
        ui.dismissKeyboardButton.tap()
        ui.waitForState("blur to close the dropdown") { !$0.isFocused && !$0.isOpen }
        XCTAssertTrue(ui.keyboard.waitForNonExistence(timeout: 3), "keyboard went away")
        checkpoint("blurred")

        ui.focusInput()
        let state = ui.waitForState("dropdown to reopen") { $0.isOpen && $0.isFocused }
        XCTAssertEqual(state?.options, ["email", "automation", "insight", "report"])
        assertRequestsStay(at: 1)
        checkpoint("refocused")
    }

    /// A tap on the page (no control, no field) puts the keyboard away but leaves
    /// the dropdown up; the next page tap closes it.
    func test10cPageTapKeepsTheDropdownUntilTheNextTap() {
        startFocused()
        ui.app.staticTexts["aia.state"].tap()
        XCTAssertTrue(ui.keyboard.waitForNonExistence(timeout: 3), "keyboard went away")
        ui.waitForState("the dropdown to stay up after the blur") { !$0.isFocused && $0.isOpen }
        checkpoint("held")

        ui.app.staticTexts["aia.state"].tap()
        ui.waitForState("the next page tap to close it") { !$0.isFocused && !$0.isOpen }
        assertRequestsStay(at: 1)
        checkpoint("released")
    }

    /// SwiftUI only: a consumer blurs the field by clearing the `@FocusState`
    /// it passed to `.focused(_:)`.
    func test10bClearingFocusStateBlursTheInput() throws {
        try XCTSkipUnless(Self.host == .swiftui, "@FocusState forwarding is the SwiftUI wrapper's API")
        startFocused()
        ui.app.buttons["aia.clearFocusState"].tap()
        ui.waitForState("clearing the binding to blur the input") { !$0.isFocused && !$0.isOpen }
        XCTAssertTrue(ui.keyboard.waitForNonExistence(timeout: 3), "keyboard went away")

        ui.focusInput()
        ui.waitForState("the field to take focus again") { $0.isFocused && $0.isOpen }
    }

    // MARK: - 11. Calendar

    private var dateScenario: FixtureScenario {
        FixtureScenario(placeholder: "book a", pills: [
            .init(parameter: "when", text: "[date]", options: [], kind: "date", dateFormat: "YYYY-MM-DD"),
            .init(parameter: "stay", text: "[stay]", options: [], kind: "date_range",
                  dateFormat: "YYYY-MM-DD", separator: " to "),
            .init(parameter: "tone", text: "[tone]", options: ["formal", "casual"])
        ])
    }

    func test11DatePillShowsCalendarAndCommitsPickedDay() {
        server.scenario = dateScenario
        startFocused()
        XCTAssertEqual(ui.state?.showsCalendar, true)
        XCTAssertTrue(ui.calendarDay(15).waitForExistence(timeout: 5), "the calendar's day cells are drawn")
        let keyboardTop = ui.keyboard.frame.minY
        XCTAssertLessThanOrEqual(ui.calendarDay(15).frame.maxY, keyboardTop, "the day is reachable above the keyboard")
        checkpoint("calendar")

        ui.calendarDay(15).tap()
        let state = ui.waitForState("picked day to commit") { $0.params.first?.parameter == "when" }
        XCTAssertEqual(state?.params.first?.text.hasSuffix("-15"), true, "commits in the server's YYYY-MM-DD format")
        waitForRequests(2)
        XCTAssertTrue(ui.keyboard.exists)
        checkpoint("date-committed")
    }

    func test11bDatePickerTypesTheServersLeadInBeforeTheDate() {
        server.scenario = FixtureScenario(placeholder: "book a", pills: [
            .init(parameter: "when", text: "[date]", options: [], kind: "date", dateFormat: "YYYY-MM-DD", leadIn: "from")
        ])
        startFocused()
        XCTAssertTrue(ui.calendarDay(15).waitForExistence(timeout: 5))
        ui.calendarDay(15).tap()
        let state = ui.waitForState("picked day to commit") { $0.params.first?.parameter == "when" }
        let date = state?.params.first?.text ?? ""
        XCTAssertTrue(date.hasSuffix("-15"), "the completed param holds the date alone, got '\(date)'")
        XCTAssertEqual(state?.text, "Book a from \(date) ", "the lead-in is typed as plain text before the date")
        waitForRequests(2)
        XCTAssertEqual(lastRequestParams(), ["when:\(date)"], "the server receives only the date")
        checkpoint("date-lead-in")
    }

    func test11cTimePillShowsAWheelAndDoneCommitsIt() {
        server.scenario = FixtureScenario(placeholder: "book a", pills: [
            .init(parameter: "start_time", text: "[time]", options: ["6 PM", "7 PM"], kind: "time")
        ])
        startFocused()
        let wheel = ui.app.datePickers.firstMatch
        XCTAssertTrue(wheel.waitForExistence(timeout: 5), "the time wheel replaces the option list")
        XCTAssertGreaterThan(wheel.frame.height, 100, "the wheel is laid out at its own height")
        XCTAssertLessThanOrEqual(wheel.frame.maxY, ui.keyboard.frame.minY, "the wheel sits above the keyboard")
        let done = ui.app.buttons["Done"].firstMatch
        XCTAssertTrue(done.exists)
        checkpoint("time-wheel")

        done.tap()
        let state = ui.waitForState("Done to commit the time") { $0.params.first?.parameter == "start_time" }
        XCTAssertFalse(state?.params.first?.text.isEmpty ?? true)
        waitForRequests(2)
        checkpoint("time-committed")
    }

    func test11dMultiSelectTogglesPicksAndDoneCommitsThemInOneRequest() {
        server.scenario = FixtureScenario(placeholder: "find a", pills: [
            .init(parameter: "color", text: "[color]", options: ["red", "blue", "green"], kind: "multi_select")
        ])
        startFocused()
        ui.tapOptionCheckbox("red")
        ui.tapOptionCheckbox("blue")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(ui.state?.params, [], "a checkbox tap only toggles a pick")
        assertRequestsStay(at: 1)
        checkpoint("multi-select-picks")

        let done = ui.app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'done'")).firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 3), "the Done row is on screen")
        done.tap()
        let state = ui.waitForState("Done to commit every pick") { $0.params.count == 2 }
        XCTAssertEqual(state?.params.map(\.parameter), ["color", "color"])
        XCTAssertEqual(state?.text.contains("red and blue"), true, "picks read as a phrase: \(state?.text ?? "")")
        waitForRequests(2)
        assertRequestsStay(at: 2)
        checkpoint("multi-select-done")
    }

    func test11eMultiSelectRowTapAnswersWithEveryPickInOneRequest() {
        server.scenario = FixtureScenario(placeholder: "find a", pills: [
            .init(parameter: "color", text: "[color]", options: ["red", "blue", "green"], kind: "multi_select")
        ])
        startFocused()
        ui.tapOptionCheckbox("red")
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        assertRequestsStay(at: 1)

        ui.tapOption("blue")
        let state = ui.waitForState("a row tap to answer with every pick") { $0.params.count == 2 }
        XCTAssertEqual(state?.params.map(\.parameter), ["color", "color"])
        XCTAssertEqual(state?.text.contains("red and blue"), true, "picks read as a phrase: \(state?.text ?? "")")
        waitForRequests(2)
        assertRequestsStay(at: 2)
        checkpoint("multi-select-row-answer")
    }

    // MARK: - 12. Traditional autocomplete

    func test12TraditionalAutocompleteShowsHeaderAndCompletesWord() {
        server.scenario.traditional = ["sho": ["shoes", "shorts"]]
        startFocused()
        ui.type("sho")
        ui.waitForState("traditional completions") { $0.options == ["shoes", "shorts"] && !$0.isLoading }
        XCTAssertTrue(ui.app.otherElements["Smart Suggestion"].waitForExistence(timeout: 3), "the header is drawn")
        checkpoint("traditional")

        ui.tapOption("shoes")
        // The pick opens the query, so it is sentence-cased: "Shoes".
        let state = ui.waitForState("completion to replace the fragment") { $0.params == [self.param("product", "Shoes")] }
        XCTAssertEqual(state?.text, "Shoes ", "the typed fragment is replaced, not appended to")
        XCTAssertTrue(ui.keyboard.exists)
        checkpoint("traditional-picked")
    }

    func test12bSubmittingATypedCompletionPromotesIt() {
        server.scenario.traditional = ["sho": ["shoes", "shorts"]]
        startFocused()
        ui.type("shoes")
        ui.waitForState("completions for the whole typed word") {
            $0.text == "shoes" && $0.options.contains("shoes") && !$0.isLoading
        }
        XCTAssertEqual(ui.state?.params, [], "typing alone never promotes a completion")

        ui.submitButton.tap()
        let state = ui.waitForState("submit to fire") { $0.submits == 1 }
        XCTAssertEqual(state?.lastSubmitQuery, "shoes")
        XCTAssertEqual(state?.lastSubmitParams, [param("product", "shoes")],
                       "the phrase equal to one completion is submitted as a completed param")
    }

    // MARK: - 13. Submit

    func test13SubmitButtonReportsResultAndResets() {
        startFocused()
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        waitForRequests(2)
        ui.submitButton.tap()
        assertSubmittedAndReset(requestsAfter: 3)
    }

    func test13bReturnKeyReportsResultAndResets() {
        startFocused()
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        waitForRequests(2)
        ui.returnKey.tap()
        assertSubmittedAndReset(requestsAfter: 3)
    }

    func test13cResetOnSubmitOffKeepsTheQueryInPlace() {
        startFocused(extraArguments: ["-UITestResetOnSubmit", "NO"])
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && $0.options.contains("formal") && !$0.isLoading }
        waitForRequests(2)

        ui.submitButton.tap()
        let state = ui.waitForState("submit to fire") { $0.submits == 1 }
        XCTAssertEqual(state?.lastSubmitQuery, "Create a email")
        XCTAssertEqual(state?.text, "Create a email ", "the query stays in the input")
        XCTAssertEqual(state?.params, [param("task", "email")], "the answers stay in place")
        assertRequestsStay(at: 2)
        XCTAssertEqual(ui.state?.text, "Create a email ")

        ui.returnKey.tap()
        ui.waitForState("the return key to submit again without resetting") { $0.submits == 2 }
        XCTAssertEqual(ui.state?.params, [param("task", "email")])
        assertRequestsStay(at: 2)
        checkpoint("kept-after-submit")
    }

    private func assertSubmittedAndReset(requestsAfter: Int, file: StaticString = #filePath, line: UInt = #line) {
        let state = ui.waitForState("submit to fire and the input to reset", file: file, line: line) {
            $0.submits == 1 && $0.text.isEmpty && $0.params.isEmpty && !$0.isLoading
        }
        XCTAssertEqual(state?.lastSubmitQuery, "Create a email", file: file, line: line)
        XCTAssertEqual(state?.lastSubmitParams, [param("task", "email")], file: file, line: line)
        waitForRequests(requestsAfter, file: file, line: line)
        XCTAssertEqual(server.suggestRequests.last?.rawQuery, "", "a fresh session starts with an empty request", file: file, line: line)
        ui.waitForState("initial options after reset", file: file, line: line) {
            $0.options == ["email", "automation", "insight", "report"]
        }
        assertRequestsStay(at: requestsAfter, file: file, line: line)
        checkpoint("after-submit", file: file, line: line)
    }

    // MARK: - 13d. Funnel telemetry

    private func telemetryEvents(_ type: String) -> [[String: Any]] {
        server.telemetryBodies.filter { $0["type"] as? String == type }
    }

    private func waitForTelemetry(_ type: String, count: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(5)
        while telemetryEvents(type).count < count, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertGreaterThanOrEqual(telemetryEvents(type).count, count, "expected a \(type) event", file: file, line: line)
    }

    func test13dFunnelTelemetryRecordsTheSearchWhenTheServerSwitchesItOn() {
        server.scenario.funnelTelemetry = true
        server.scenario.visibleImpression = true
        ui.launch(server: server)
        ui.waitForState("initial suggestions to load") { !$0.pills.isEmpty && !$0.isLoading }
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(telemetryEvents("impression").isEmpty, "no impression while the dropdown is closed")

        ui.focusInput()
        ui.waitForState("dropdown to open") { $0.isOpen }
        waitForTelemetry("impression")

        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        waitForTelemetry("search_started")
        waitForTelemetry("option")
        let option = telemetryEvents("option").last?["query_data"] as? [String: Any]
        XCTAssertEqual(option?["key"] as? String, "task", "the option event names the pill it answered")
        XCTAssertEqual(option?["chip_origin"] as? String, "tap")

        ui.submitButton.tap()
        waitForTelemetry("submit")
        let submit = telemetryEvents("submit").last?["query_data"] as? [String: Any]
        let pills = submit?["completed_pills"] as? [[String: Any]]
        XCTAssertEqual(pills?.first?["key"] as? String, "task")
        XCTAssertEqual(pills?.first?["value"] as? String, "email")
    }

    func test13eWithoutTheServerSwitchNoFunnelEventsGoOut() {
        startFocused()
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && !$0.isLoading }
        ui.submitButton.tap()
        ui.waitForState("submit") { $0.submits == 1 }
        RunLoop.current.run(until: Date().addingTimeInterval(1.0))
        let types = Set(server.telemetryBodies.compactMap { $0["type"] as? String })
        XCTAssertTrue(types.isDisjoint(with: ["search_started", "impression", "submit"]), "funnel events sent: \(types)")
        let option = telemetryEvents("option").last?["query_data"] as? [String: Any]
        XCTAssertNotNil(option, "the option event still goes out")
        XCTAssertNil(option?["chip_origin"], "funnel fields stay off the option event")
    }

    // MARK: - 13g. Product list layout

    func test13gProductListStacksTheCardsAsRows() {
        server.scenario.matchedItems = [
            [
                "source_id": "p1", "title": "Trail Runner", "vendor": "Acme",
                "price": "120.00", "compare_at_price": "160.00", "currency": "USD"
            ],
            ["source_id": "p2", "title": "Road Racer", "available": false],
            ["source_id": "p3", "title": "Hill Climber"]
        ]
        startFocused(extraArguments: ["-UITestProductsLayout", "list"])
        ui.waitForState("product list") { $0.products == ["p1", "p2", "p3"] }
        let first = ui.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Trail Runner'")).firstMatch
        let second = ui.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Road Racer'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "the first row is drawn")
        XCTAssertTrue(second.exists, "the sold-out row is drawn too")
        XCTAssertLessThan(first.frame.maxY, second.frame.minY + 1, "rows stack top to bottom")
        XCTAssertGreaterThan(first.frame.width, first.frame.height * 2, "a row is wider than it is tall")
        checkpoint("product-list")

        let before = requestCount
        second.tap()
        ui.waitForState("onProductSelect") { $0.productSelects == ["p2"] }
        assertRequestsStay(at: before)
    }

    // MARK: - 13h. Product image fallback

    func test13hProductTilesWithoutAPictureShowTheTitlesInitial() {
        // The initial is decorative (VoiceOver reads the title), so the
        // checkpoint screenshot is what shows it; the run pins that the
        // option reaches both hosts and the cards still answer a tap.
        server.scenario.matchedItems = [
            ["source_id": "p1", "title": "trail runner", "vendor": "Acme"],
            ["source_id": "p2", "title": "Éclair Racer"]
        ]
        startFocused(extraArguments: ["-UITestProductImageFallback", "initial"])
        ui.waitForState("product strip") { $0.products == ["p1", "p2"] }
        let card = ui.app.buttons.matching(NSPredicate(format: "label CONTAINS 'trail runner'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        checkpoint("product-initials")

        let before = requestCount
        card.tap()
        ui.waitForState("onProductSelect") { $0.productSelects == ["p1"] }
        assertRequestsStay(at: before)
    }

    // MARK: - 13i. Option overrides

    func test13iAnOptionOverrideAnswersThePillAndTheServerIsTheFallback() {
        // The app answers `task` itself; the server's options never show, and
        // typing asks the app, not the server, until the app has nothing.
        startFocused(extraArguments: ["-UITestOptionOverride", "YES"])
        ui.waitForState("the app's options for the pill") { $0.options == ["memo", "brief", "bulletin"] }
        let base = requestCount

        ui.type("create a b")
        ui.waitForState("the app's answer for the phrase") { $0.options == ["brief", "bulletin"] }
        checkpoint("override-answer")
        assertRequestsStay(at: base)

        // Nothing in the app's list starts with "bz": the phrase goes to the
        // server, once.
        ui.type("z")
        waitForRequests(base + 1)
        XCTAssertEqual(server.suggestRequests.last?.rawQuery, "create a bz", "the miss reaches the server")
        assertRequestsStay(at: base + 1)
    }

    // MARK: - 13f. Product strip

    func test13fProductStripShowsTheMatchedItemsAndReportsATap() {
        server.scenario.matchedItems = [
            [
                "source_id": "p1", "title": "Trail Runner", "vendor": "Acme",
                "price": "120.00", "compare_at_price": "160.00", "currency": "USD"
            ],
            ["source_id": "p2", "title": "Road Racer", "available": false]
        ]
        startFocused()
        ui.waitForState("product strip") { $0.products == ["p1", "p2"] }
        let card = ui.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Trail Runner'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5), "the first card is drawn")
        XCTAssertTrue(
            card.label.contains("120") && card.label.contains("160"),
            "the price and the struck price are drawn: \(card.label)"
        )
        XCTAssertTrue(
            ui.app.buttons.matching(NSPredicate(format: "label CONTAINS 'Road Racer'")).firstMatch.exists,
            "the sold-out card is drawn too"
        )
        XCTAssertTrue(ui.option("email").exists, "the options stay above the strip")
        checkpoint("product-strip")

        let before = requestCount
        card.tap()
        ui.waitForState("onProductSelect") { $0.productSelects == ["p1"] }
        assertRequestsStay(at: before)
    }

    // MARK: - 14. Dropdown above the input

    func test14DropdownAboveStaysBetweenScreenTopAndInput() {
        startFocused(position: "above")
        XCTAssertLessThanOrEqual(ui.optionList.frame.maxY, ui.input.frame.minY + 0.5, "the list sits above the input")
        checkpoint("above-open")
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && $0.options.contains("formal") && !$0.isLoading }
        ui.tapOption("formal")
        ui.waitForState("second chip") { $0.params.count == 2 && $0.options.contains("sales") && !$0.isLoading }
        XCTAssertLessThanOrEqual(ui.optionList.frame.maxY, ui.input.frame.minY + 0.5)
        checkpoint("above-two-chips")
    }

    // MARK: - 15. Failed request

    func test15FailedRequestKeepsCachedOptionsUsable() {
        startFocused()
        server.failNextSuggests(1)
        ui.tapOption("email")
        let resultsBefore = ui.state?.results
        XCTAssertEqual(resultsBefore, 1, "the mount response delivered one result")
        let failed = ui.waitForState("the failure to surface and the cached next pill to be offered") {
            $0.errors == 1 && !$0.isLoading && $0.options == ["formal", "casual", "friendly"]
        }
        XCTAssertEqual(failed?.params, [param("task", "email")], "the answer survives the failed request")
        XCTAssertEqual(failed?.results, 1, "a failed request delivers no result")
        checkpoint("after-failure")

        ui.tapOption("formal")
        ui.waitForState("recovery on the next answer") { $0.params.count == 2 && $0.options.contains("sales") && !$0.isLoading }
        XCTAssertEqual(ui.state?.errors, 1)
    }

    // MARK: - 16. Dark mode and large Dynamic Type

    func test16DarkModeAndLargeTextKeepLayoutIntact() {
        XCUIDevice.shared.appearance = .dark
        startFocused(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        checkpoint("dark-large-open")
        ui.tapOption("email")
        ui.waitForState("chip") { $0.params.count == 1 && $0.options.contains("formal") && !$0.isLoading }
        waitForRequests(2)
        checkpoint("dark-large-chip")
    }
}

final class UIKitScenarioTests: ScenarioTests {
    override class var host: Host? { .uikit }
}

final class SwiftUIScenarioTests: ScenarioTests {
    override class var host: Host? { .swiftui }
}
