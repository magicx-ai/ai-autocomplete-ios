import XCTest

/// Which demo app hosts the SDK view under test.
enum Host: String {
    /// `UIKitDemo`: the bundled `AIAutocompleteView` in a plain view controller.
    case uikit
    /// `SwiftUIDemo`: the SDK's `AIAutocomplete` SwiftUI wrapper.
    case swiftui

    var bundleIdentifier: String {
        switch self {
        case .uikit: return "com.magicx.autocomplete.UIKitDemo"
        case .swiftui: return "com.magicx.autocomplete.SwiftUIDemo"
        }
    }
}

/// The controller state the demo host publishes through `aia.state`.
struct AppState {
    struct Param: Equatable, CustomStringConvertible {
        let parameter: String
        let text: String
        var description: String { "\(parameter):\(text)" }
    }

    let text: String
    let params: [Param]
    let skipped: [String]
    let pills: [String]
    let isOpen: Bool
    let isLoading: Bool
    let isFocused: Bool
    let options: [String]
    let showsCalendar: Bool
    let submits: Int
    let errors: Int
    /// `controller.requestId`; empty before the first response applies.
    let requestID: String
    /// How many times `onResult` has fired.
    let results: Int
    let lastSubmitQuery: String?
    let lastSubmitParams: [Param]
    /// `controller.products` ids, in strip order.
    let products: [String]
    /// Product ids `onProductSelect` reported, in order.
    let productSelects: [String]

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }
        func params(_ value: Any?) -> [Param] {
            (value as? [[String: Any]] ?? []).map {
                Param(parameter: $0["parameter"] as? String ?? "", text: $0["text"] as? String ?? "")
            }
        }
        text = dict["text"] as? String ?? ""
        self.params = params(dict["params"])
        skipped = dict["skipped"] as? [String] ?? []
        pills = dict["pills"] as? [String] ?? []
        isOpen = dict["open"] as? Bool ?? false
        isLoading = dict["loading"] as? Bool ?? false
        isFocused = dict["focused"] as? Bool ?? false
        options = dict["options"] as? [String] ?? []
        showsCalendar = dict["calendar"] as? Bool ?? false
        submits = dict["submits"] as? Int ?? 0
        errors = dict["errors"] as? Int ?? 0
        requestID = dict["requestId"] as? String ?? ""
        results = dict["results"] as? Int ?? 0
        let submit = dict["lastSubmit"] as? [String: Any]
        lastSubmitQuery = submit?["query"] as? String
        lastSubmitParams = params(submit?["params"])
        products = dict["products"] as? [String] ?? []
        productSelects = dict["productSelects"] as? [String] ?? []
    }
}

/// Page object over one demo app: launches it against a ``FixtureServer`` and
/// exposes the elements and model state the scenarios assert on.
final class AutocompleteApp {
    let host: Host
    let app: XCUIApplication

    init(host: Host) {
        self.host = host
        app = XCUIApplication(bundleIdentifier: host.bundleIdentifier)
    }

    func launch(
        server: FixtureServer,
        position: String = "below",
        pills: String = "dropdown",
        extraArguments: [String] = []
    ) {
        app.launchArguments = extraArguments + [
            "-UITestEndpoint", server.suggestURL,
            "-UITestPosition", position,
            "-UITestPills", pills,
            // Keep the software keyboard free of first-run overlays and of
            // edits the test did not type.
            "-KeyboardAutocorrection", "NO",
            "-KeyboardAutocapitalization", "NO",
            "-KeyboardPrediction", "NO",
            "-KeyboardDidShowContinuousPathIntroduction", "YES"
        ]
        app.launch()
    }

    // MARK: - Elements

    var input: XCUIElement { app.textViews.firstMatch }
    var keyboard: XCUIElement { app.keyboards.firstMatch }
    var optionList: XCUIElement { app.collectionViews.firstMatch }
    var dismissKeyboardButton: XCUIElement { app.buttons["aia.dismissKeyboard"] }

    var submitButton: XCUIElement { app.buttons["Submit"].firstMatch }
    var returnKey: XCUIElement { keyboard.buttons["search"].firstMatch }
    /// The pill bar's skip button ("Skip [type]").
    var skipButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'skip'")).firstMatch
    }

    /// The dropdown row showing `text`.
    func option(_ text: String) -> XCUIElement {
        optionList.staticTexts[text].firstMatch
    }

    /// The calendar's cell for a day of the visible month.
    func calendarDay(_ day: Int) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label MATCHES %@", ".*, [A-Za-z]+ \(day)$")).firstMatch
    }

    func tapOption(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = option(text)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "option '\(text)' is not on screen", file: file, line: line)
        row.tap()
    }

    /// Taps a multi_select row's checkbox: just ahead of the option's label, inside
    /// the band `SuggestionCell.isCheckboxTap` reads as the checkbox. A tap on the
    /// label itself (``tapOption(_:file:line:)``) answers the question instead.
    func tapOptionCheckbox(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = option(text)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "option '\(text)' is not on screen", file: file, line: line)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
            .withOffset(CGVector(dx: -6, dy: 0))
            .tap()
    }

    // MARK: - State

    var state: AppState? {
        let element = app.staticTexts["aia.state"]
        guard element.exists else { return nil }
        return AppState(json: element.label)
    }

    /// Polls the published state until `condition` holds. Fails the test with
    /// `message` and the last state seen when it does not within `timeout`.
    @discardableResult
    func waitForState(
        _ message: String,
        timeout: TimeInterval = 8,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: (AppState) -> Bool
    ) -> AppState? {
        let deadline = Date().addingTimeInterval(timeout)
        var last: AppState?
        repeat {
            last = state
            if let last, condition(last) { return last }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        } while Date() < deadline
        XCTFail("Timed out waiting for: \(message). Last state: \(String(describing: last))", file: file, line: line)
        return last
    }

    // MARK: - Actions

    /// Taps the input and waits for the software keyboard to finish rising.
    func focusInput(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(input.waitForExistence(timeout: 10), "input never appeared", file: file, line: line)
        input.tap()
        XCTAssertTrue(
            keyboard.waitForExistence(timeout: 5),
            "software keyboard did not appear; is the simulator's hardware keyboard still connected?",
            file: file, line: line
        )
        waitForKeyboardToSettle()
    }

    /// Types by tapping the on-screen keys, one per character, so the input
    /// receives exactly what a user's thumbs would send.
    func type(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        for character in text {
            let name = character == " " ? "space" : String(character)
            let key = keyboard.keys[name]
            XCTAssertTrue(key.waitForExistence(timeout: 3), "no on-screen key for '\(name)'", file: file, line: line)
            key.tap()
        }
    }

    func tapDelete(times: Int = 1) {
        for _ in 0..<times { keyboard.keys["delete"].tap() }
    }

    private func waitForKeyboardToSettle() {
        var previous = CGRect.null
        for _ in 0..<20 {
            let frame = keyboard.frame
            if frame == previous, frame.height > 100 { return }
            previous = frame
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    // MARK: - Invariants

    /// The layout rules that must hold after every step while the keyboard is
    /// up: the option list is on screen, clear of the keyboard, and the input
    /// is visible above the keyboard.
    func assertLayoutInvariants(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        let screen = app.windows.firstMatch.frame
        let keyboardTop = keyboard.exists ? keyboard.frame.minY : screen.maxY

        let inputFrame = input.frame
        XCTAssertLessThanOrEqual(
            inputFrame.maxY, keyboardTop + 0.5,
            "[\(step)] input (\(inputFrame)) is under the keyboard (top \(keyboardTop))", file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(
            inputFrame.minY, screen.minY,
            "[\(step)] input (\(inputFrame)) is off the top of the screen", file: file, line: line
        )

        guard state?.isOpen == true, optionList.exists else { return }
        let list = optionList.frame
        XCTAssertGreaterThan(list.height, 1, "[\(step)] dropdown is open but the option list has no height", file: file, line: line)
        XCTAssertLessThanOrEqual(
            list.maxY, keyboardTop + 0.5,
            "[\(step)] option list (\(list)) runs under the keyboard (top \(keyboardTop))", file: file, line: line
        )
        XCTAssertGreaterThanOrEqual(
            list.minY, screen.minY,
            "[\(step)] option list (\(list)) runs off the top of the screen", file: file, line: line
        )
        XCTAssertTrue(
            list.maxY <= inputFrame.minY + 0.5 || list.minY >= inputFrame.maxY - 0.5,
            "[\(step)] option list (\(list)) overlaps the input (\(inputFrame))", file: file, line: line
        )
    }
}
