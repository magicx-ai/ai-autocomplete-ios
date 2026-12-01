//
//  QAHarnessScreen.swift
//  SwiftUIDemo
//
//  Deterministic visual-QA harness, shown instead of the tab bar when the app
//  is launched with `-QAScenario <name>` (ContentView branches on it). Points
//  the controller at a local mock suggest server (127.0.0.1:8999 — the
//  simulator shares the host's loopback) and programmatically selects options
//  until a target number of completed params exists, so a screenshot captures a
//  reproducible mid-flow state (completed-param chips + trailing pills) without
//  taps, typing, or the production API. Scenario content lives in the mock
//  server; this screen just forwards the name via an `X-QA-Scenario` header.
//
//  Driven entirely through the SDK's public API (`filteredOptions` /
//  `selectOption`), so the seeded state exercises the real selection pipeline —
//  promotion, segments, animation — not a synthetic snapshot.
//

import AIAutocompleteCore
import AIAutocompleteSwiftUI
import AIAutocompleteUIKit
import SwiftUI

/// QA harness: seeds a scripted autocomplete state and renders it with the
/// stock appearance for screenshot comparison.
struct QAHarnessScreen: View {
    let scenario: String
    /// Appearance under test. A `-bold` / `-none` / `-hlbold` scenario suffix
    /// selects that `completedParamEmphasis` (bold only / neither / both) so
    /// every combination screenshots from the same scenario content (no suffix
    /// = the default highlight-only).
    private let appearance: AIAutocompleteAppearance

    @State private var controller: AIAutocompleteController
    /// Rendered above the input so a screenshot self-reports whether seeding
    /// finished (and with how many params) or timed out.
    @State private var status = "seeding…"

    init(scenario: String) {
        self.scenario = scenario
        var base = scenario
        var appearance = AIAutocompleteAppearance.default
        // `-pd` puts the pills in the dropdown's pill bar instead of inline.
        var pillPlacement = AIAutocompleteController.PillPlacement.inline
        if base.hasSuffix("-pd") {
            base = String(base.dropLast("-pd".count))
            pillPlacement = .dropdown
        }
        let emphasisSuffixes: [(String, AIAutocompleteAppearance.CompletedParamEmphasis)] = [
            ("-hlbold", [.highlight, .bold]),
            ("-bold", .bold),
            ("-none", [])
        ]
        for (suffix, emphasis) in emphasisSuffixes where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
            appearance.completedParamEmphasis = emphasis
        }
        // `-QAColumns N` renders the dropdown grid with N columns (default 1),
        // so multi-column layouts are exercisable from launch args.
        let columns = UserDefaults.standard.integer(forKey: "QAColumns")
        if columns > 1 { appearance.columns = columns }
        self.appearance = appearance
        // `-QAOptionCount N` forwards a synthetic option count to the mock so a
        // scenario's active pill returns exactly N options — a repeatable way to
        // drive the dropdown's row count (e.g. exercising `maxVisibleOptionRows`)
        // without a bespoke scenario. Absent or <= 0 leaves the scenario's own
        // option lists untouched.
        var headers = ["X-QA-Scenario": base]
        if UserDefaults.standard.object(forKey: "QAOptionCount") != nil {
            let count = UserDefaults.standard.integer(forKey: "QAOptionCount")
            if count > 0 { headers["X-QA-Option-Count"] = String(count) }
        }
        _controller = State(initialValue: AIAutocompleteController(configuration: .init(
            apiConfig: .apiKey(.init(
                endpoint: URL(string: "http://127.0.0.1:8999/suggest"),
                apiKey: "qa-local",
                extraHeaders: headers
            )),
            optionsPosition: UserDefaults.standard.bool(forKey: "QAAbove") ? .above : .below,
            pillPlacement: pillPlacement,
            autoFocus: false,
            onError: { error in print("[QAHarness] error: \(error)") }
        )))
    }

    var body: some View {
        // `-QAAbove 1` runs the dropdown in `.above` placement; the input is
        // anchored low on screen so the dropdown has real space to grow up into
        // (mirroring the chat-style layouts that use above placement).
        let isAbove = UserDefaults.standard.bool(forKey: "QAAbove")
        VStack(alignment: .leading, spacing: 12) {
            Text("QA \(scenario) — \(status)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            if isAbove { Spacer() }
            AIAutocomplete(controller: controller, appearance: appearance)
            // Live state dump: the screenshot doubles as a controller-state log,
            // so a headless QA run can diagnose seeding anomalies from the image.
            Text(stateDump)
                .font(.system(size: 10).monospaced())
                .foregroundStyle(.secondary)
            if !isAbove { Spacer() }
        }
        .padding(16)
        .task { await seed() }
    }

    private var stateDump: String {
        let params = controller.completedParams.map(\.text).joined(separator: "|")
        let segs = controller.segments.map { segment in
            switch segment {
            case .text(let value): "t(\(value))"
            case .completed(let value, _): "c(\(value))"
            @unknown default: "?"
            }
        }.joined(separator: " ")
        let pills = controller.suggestions.map(\.text).joined(separator: " ")
        return """
        text="\(controller.text)"
        params=[\(params)]
        segments: \(segs)
        suggestions: \(pills) active=\(controller.activeIndex)
        dropdownOpen=\(controller.isDropdownOpen) focused=\(controller.isFocused) \
        editing=\(controller.editingParam?.text ?? "nil")
        """
    }

    /// Selects the first tappable option of the active pill until `-QASelections`
    /// (default 3) completed params exist. Polls public state between selections
    /// to ride out the selection animation and the debounced fetch. After each
    /// selection it also waits for the *pill set* to change — the consumed
    /// suggestion is removed on a delayed schedule after the selection animation,
    /// and re-reading `filteredOptions` inside that window re-selects from the
    /// consumed pill's cached options (a duplicated param).
    private func seed() async {
        // `object(forKey:)` distinguishes an explicit `-QASelections 0` (seed
        // nothing — e.g. the no-options scenarios) from the argument being absent.
        let target = UserDefaults.standard.object(forKey: "QASelections") != nil
            ? UserDefaults.standard.integer(forKey: "QASelections")
            : 3
        var guardRail = 0
        while controller.completedParams.count < target, guardRail < 200 {
            guardRail += 1
            if controller.inSelectionAnimation || controller.filteredOptions.isEmpty {
                try? await Task.sleep(for: .milliseconds(80))
                continue
            }
            let options = controller.filteredOptions
            guard let option = options.first(where: \.isTappable) ?? options.first else { break }
            let pillsBefore = controller.suggestions
            controller.selectOption(option)
            // Ride out the animation + scheduled suggestion removal before the
            // next read; bounded so a stalled state can't hang the seed.
            var settle = 0
            while controller.suggestions == pillsBefore, settle < 40 {
                settle += 1
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        // `-QAAppend 1`: type a character at the FIRST completed param's
        // trailing boundary (no space), reproducing "append to the end of a
        // completed param" — the char must render as free text outside the chip.
        if UserDefaults.standard.bool(forKey: "QAAppend"),
           let first = controller.completedParams.first,
           let range = controller.text.range(of: first.text) {
            var text = controller.text
            text.insert(contentsOf: "zz", at: range.upperBound)
            controller.updateText(text)
        }
        // `-QABackspace 1`: delete the separator space *before* the middle
        // completed param and park the caret at the param's leading boundary —
        // the state a real Backspace leaves when the cursor blinks in front of
        // a chip (text abuts the param, no re-edit).
        if UserDefaults.standard.bool(forKey: "QABackspace"),
           controller.completedParams.count >= 2 {
            // Remove the separator space before the first two params: the first
            // becomes text-abuts-param ("…amemo"), the second param-abuts-param
            // ("memourgent") — both states one Backspace leaves behind.
            for param in controller.completedParams.prefix(2) {
                guard let range = controller.text.range(of: " " + param.text) else { continue }
                var text = controller.text
                text.removeSubrange(range.lowerBound..<text.index(after: range.lowerBound))
                controller.updateText(text)
            }
        }
        // `-QAReEdit 1`: after seeding, select the middle completed param for
        // re-edit (it has neighbours on both sides), so a screenshot captures
        // the active re-edit capsule against adjacent text.
        if UserDefaults.standard.bool(forKey: "QAReEdit"),
           controller.completedParams.count >= 2 {
            controller.startEditingParam(controller.completedParams[1].id)
            // `-QACaretIn 1`: additionally park the caret *inside* the editing
            // param (a real second tap inside the chip does this), so the
            // interior-caret rendering state is screenshot-able.
            if UserDefaults.standard.bool(forKey: "QACaretIn"),
               let anchor = controller.editingAnchor {
                controller.handleCaretMove(offset: anchor + 2)
            }
        }
        // `-QAFocus 1`: report the input as focused so focus-gated derived
        // state (the dropdown) is exercisable without a real keyboard session.
        if UserDefaults.standard.bool(forKey: "QAFocus") {
            controller.setFocused(true)
        }
        status = controller.completedParams.count >= target
            ? "done (\(controller.completedParams.count) params)"
            : "TIMED OUT (\(controller.completedParams.count)/\(target))"
    }
}
