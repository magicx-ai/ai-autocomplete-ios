//
//  AppearanceEditorView.swift
//  SwiftUIDemo
//
//  Live editor for the shared AIAutocompleteAppearance. Every control binds
//  straight into DemoSettings.appearance, so both tabs restyle as you drag.
//  Presented as a sheet from the nav-bar paintbrush button.
//

import AIAutocompleteUIKit
import SwiftUI

/// Form of appearance controls bound to the shared ``DemoSettings/appearance``.
/// Designers/PMs can tweak tokens at runtime and see both integration tabs
/// update live.
struct AppearanceEditorView: View {
    @Environment(DemoSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Local @Bindable is the documented way to derive bindings from an
        // @Observable held in the environment.
        @Bindable var settings = settings
        let appearance = $settings.appearance

        return NavigationStack {
            Form {
                Section("Color scheme") {
                    Picker("Mode", selection: $settings.colorSchemeOverride) {
                        ForEach(DemoColorScheme.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                // Animations/haptics span the whole component — the
                // cross-cutting knobs live up top. Each surface's font size
                // lives in its own section (pills follow their container).
                Section("General") {
                    Toggle("Animations", isOn: appearance.animations)
                    Toggle("Haptics", isOn: appearance.haptics)
                }

                Section("Text field") {
                    verticalPositionRow
                    sliderRow("Font size", value: fontSize, in: 12...28)
                    sliderRow("Line spacing", value: appearance.lineSpacing, in: 0...16)
                    Stepper(value: maxInputLines, in: 1...10) {
                        LabeledContent("Max input lines", value: "\(maxInputLines.wrappedValue)")
                    }
                    sliderRow("Corner radius", value: appearance.inputCornerRadius, in: 0...40)
                    AppearanceColorRow(title: "Background", uiColor: appearance.inputBackgroundColor)
                    AppearanceColorRow(title: "Border", uiColor: appearance.inputBorderColor)
                    AppearanceColorRow(title: "Text", uiColor: appearance.textColor)
                    AppearanceColorRow(title: "Placeholder", uiColor: appearance.placeholderColor)
                    AppearanceColorRow(title: "Caret", uiColor: appearance.caretColor)
                }

                Section("Pills") {
                    VStack(alignment: .leading, spacing: 4) {
                        // Caption: a segmented picker hides its own label, so spell
                        // out that these options control where the parameter pills go.
                        Text("Placement")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Pill placement", selection: $settings.pillPlacement) {
                            ForEach(DemoPillPlacement.allCases) { placement in
                                Text(placement.label).tag(placement)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    pillCornerRadiusRow
                    VStack(alignment: .leading, spacing: 4) {
                        // Caption: a segmented picker hides its own label, so spell
                        // out that these options control the pill's outline stroke.
                        Text("Border style")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Border style", selection: appearance.pillBorderStyle) {
                            Text("Dashed").tag(AIAutocompleteAppearance.PillBorderStyle.dashed)
                            Text("Solid").tag(AIAutocompleteAppearance.PillBorderStyle.solid)
                            Text("None").tag(AIAutocompleteAppearance.PillBorderStyle.none)
                        }
                        .pickerStyle(.segmented)
                    }
                    // Only meaningful while an outline exists at all.
                    if settings.appearance.pillBorderStyle != .none {
                        Toggle("Outline inactive pills", isOn: appearance.showsInactivePillBorders)
                    }
                    AppearanceColorRow(title: "Border", uiColor: appearance.pillBorderColor)
                    AppearanceColorRow(title: "Background", uiColor: appearance.pillBackgroundColor)
                    AppearanceColorRow(title: "Text", uiColor: appearance.pillTextColor)
                }

                Section("Completed params") {
                    // Independent emphases — both can be on; neither = plain text.
                    Toggle("Highlight", isOn: emphasisToggle(.highlight))
                    Toggle("Bold", isOn: emphasisToggle(.bold))
                    // The fill colors and capsule paddings only apply while
                    // Highlight is on.
                    if settings.appearance.completedParamEmphasis.contains(.highlight) {
                        AppearanceColorRow(
                            title: "Background",
                            uiColor: appearance.completedParamBackgroundColor)
                        AppearanceColorRow(
                            title: "Active background",
                            uiColor: appearance.completedParamActiveBackgroundColor)
                        AppearanceColorRow(title: "Text", uiColor: completedParamTextColor)
                        AppearanceColorRow(title: "Promotion glint", uiColor: completedParamShimmerColor)
                        sliderRow(
                            "Horizontal padding",
                            value: appearance.completedParamHorizontalPadding, in: 0...16)
                        VStack(alignment: .leading, spacing: 2) {
                            sliderRow(
                                "Vertical padding",
                                value: appearance.completedParamVerticalPadding, in: 0...12)
                            Text("Expands the chip into the line gap — keep at or below half of the input's line spacing, or wrapped chips overlap the line above.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Dropdown") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Position")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Dropdown position", selection: $settings.optionsPosition) {
                            ForEach(DropdownPosition.allCases) { position in
                                Text(position.label).tag(position)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Surface style", selection: appearance.dropdownSurface) {
                        Text("Solid").tag(AIAutocompleteAppearance.DropdownSurface.solid)
                        Text("Glass").tag(AIAutocompleteAppearance.DropdownSurface.glass)
                    }
                    .pickerStyle(.segmented)
                    Stepper(value: appearance.columns, in: 1...4) {
                        LabeledContent("Columns", value: "\(settings.appearance.columns)")
                    }
                    maxVisibleOptionRowsRow
                    optionLeadingInsetRow
                    sliderRow("Option vertical padding", value: appearance.optionVerticalPadding, in: 0...24)
                    sliderRow("Font size", value: dropdownFontSize, in: 10...24)
                    Picker("Selected option weight", selection: appearance.optionSelectedFontWeight) {
                        Text("Regular").tag(UIFont.Weight.regular)
                        Text("Medium").tag(UIFont.Weight.medium)
                        Text("Semibold").tag(UIFont.Weight.semibold)
                        Text("Bold").tag(UIFont.Weight.bold)
                        Text("Heavy").tag(UIFont.Weight.heavy)
                    }
                    Toggle("Brand footer", isOn: appearance.showBrandFooter)
                    sliderRow("Corner radius", value: appearance.dropdownCornerRadius, in: 0...40)
                    AppearanceColorRow(title: "Background", uiColor: appearance.dropdownBackgroundColor)
                    AppearanceColorRow(title: "Border", uiColor: appearance.dropdownBorderColor)
                    AppearanceColorRow(title: "Option text", uiColor: appearance.optionTextColor)
                    AppearanceColorRow(title: "Selected option text", uiColor: appearance.optionSelectedTextColor)
                    AppearanceColorRow(title: "Option highlight", uiColor: appearance.optionHighlightBackgroundColor)
                    AppearanceColorRow(title: "Shimmer", uiColor: appearance.shimmerColor)
                }

                Section {
                    Button("Reset to Defaults", role: .destructive) {
                        settings.appearance = .default
                    }
                }
            }
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Moves the input along the screen — a demo-layout stress-test knob (not an
    /// SDK appearance token), so it binds to ``DemoSettings/inputVerticalOffset``
    /// rather than the appearance. Sliding it squeezes the space the dropdown
    /// has on its side of the input, exercising the screen/keyboard clamping.
    /// Binding for one completed-param emphasis flag (the flags are an
    /// OptionSet, so each toggle inserts/removes its own member).
    private func emphasisToggle(
        _ flag: AIAutocompleteAppearance.CompletedParamEmphasis
    ) -> Binding<Bool> {
        Binding(
            get: { settings.appearance.completedParamEmphasis.contains(flag) },
            set: { on in
                if on {
                    settings.appearance.completedParamEmphasis.insert(flag)
                } else {
                    settings.appearance.completedParamEmphasis.remove(flag)
                }
            }
        )
    }

    private var verticalPositionRow: some View {
        let binding = Binding<CGFloat>(
            get: { settings.inputVerticalOffset },
            set: { settings.inputVerticalOffset = $0 }
        )
        return VStack(alignment: .leading, spacing: 2) {
            LabeledContent(
                "Vertical position",
                value: "\(Int((settings.inputVerticalOffset * 100).rounded()))%"
            )
            Slider(value: binding, in: 0...1)
            Text("Offset from the input's anchored edge — the top when the dropdown is below, the bottom when it's above.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Pill corner radius needs its own row: an "always a capsule" value (any
    /// radius past the slider's max — chips clamp to half their height) would
    /// read as a baffling raw number like "999" on a 0–24 slider. Such values
    /// display as "Capsule" (and the thumb pins to the end); dragging writes a
    /// concrete radius, with the max position writing 999 to force the capsule.
    private var pillCornerRadiusRow: some View {
        let maxSlider: CGFloat = 24
        let current = settings.appearance.pillCornerRadius
        let binding = Binding<CGFloat>(
            get: { min(current, maxSlider) },
            set: { settings.appearance.pillCornerRadius = $0 >= maxSlider ? 999 : $0 }
        )
        return VStack(alignment: .leading, spacing: 2) {
            LabeledContent("Corner radius", value: current >= maxSlider ? "Capsule" : "\(Int(current.rounded()))")
            Slider(value: binding, in: 0...maxSlider)
        }
    }

    /// Bridges the `UIFont` token to a scalar point-size slider. Dragging it
    /// replaces the (Dynamic Type) default with a fixed system font at that size
    /// — fine for a runtime preview editor.
    private var fontSize: Binding<CGFloat> {
        Binding(
            get: { settings.appearance.font.pointSize },
            set: { settings.appearance.font = .systemFont(ofSize: $0) }
        )
    }

    /// The dropdown text size — drives `optionFont`; the dropdown's pill chips
    /// follow it automatically (pills track the container they render in).
    /// Reads the option font, falling back to `font` for a nil-ed token.
    private var dropdownFontSize: Binding<CGFloat> {
        Binding(
            get: { settings.appearance.optionFont?.pointSize ?? settings.appearance.font.pointSize },
            set: { settings.appearance.optionFont = .systemFont(ofSize: $0) }
        )
    }

    /// Bridges the optional chip-text-color token to the color row: reads the
    /// effective color (`textColor` while the token is nil), and picking one
    /// writes a concrete value. "Follow textColor again" stays reachable via
    /// Reset to Defaults — fine for a runtime preview editor.
    private var completedParamTextColor: Binding<UIColor> {
        Binding(
            get: { settings.appearance.completedParamTextColor ?? settings.appearance.textColor },
            set: { settings.appearance.completedParamTextColor = $0 }
        )
    }

    /// Bridges the optional glint-band token like the chip text color above:
    /// reads the effective auto-pick (the chip fill) while the token is nil;
    /// picking a color writes a concrete value, and Reset restores auto.
    private var completedParamShimmerColor: Binding<UIColor> {
        Binding(
            get: {
                settings.appearance.completedParamShimmerColor
                    ?? settings.appearance.completedParamBackgroundColor
            },
            set: { settings.appearance.completedParamShimmerColor = $0 }
        )
    }

    /// Bridges the optional `maxInputLines` token to a non-optional stepper. The
    /// demo always sets a concrete cap; `nil` (unlimited) stays reachable via the
    /// SDK API.
    private var maxInputLines: Binding<Int> {
        Binding(
            get: { settings.appearance.maxInputLines ?? 5 },
            set: { settings.appearance.maxInputLines = $0 }
        )
    }

    /// The dropdown's visible-row cap. The SDK reads `nil` / `<= 0` as "no cap"
    /// (the grid grows to the space/keyboard bound), so the stepper's `0`
    /// position maps to `nil` and shows "No cap"; 1…10 write a concrete cap.
    /// Flipping between "No cap" and a small number here is the fastest way to
    /// feel the difference the token makes on a long option list.
    private var maxVisibleOptionRowsRow: some View {
        let binding = Binding<Int>(
            get: { settings.appearance.maxVisibleOptionRows ?? 0 },
            set: { settings.appearance.maxVisibleOptionRows = $0 <= 0 ? nil : $0 }
        )
        return Stepper(value: binding, in: 0...10) {
            LabeledContent(
                "Max visible rows",
                value: binding.wrappedValue == 0 ? "No cap" : "\(binding.wrappedValue)")
        }
    }

    /// What the option leading inset derives to at the stock 10pt input inset —
    /// the value the slider starts from when it pins the token.
    private static let stockOptionLeadingInset: CGFloat = 5

    /// The option list's leading inset. `nil` — the default — keeps the option
    /// text on the line the input's typed text starts on, however the field is
    /// padded; pinning it hands the inset to the slider instead.
    private var optionLeadingInsetRow: some View {
        let pinned = Binding<Bool>(
            get: { settings.appearance.optionLeadingInset != nil },
            set: { settings.appearance.optionLeadingInset = $0 ? Self.stockOptionLeadingInset : nil }
        )
        let inset = Binding<CGFloat>(
            get: { settings.appearance.optionLeadingInset ?? Self.stockOptionLeadingInset },
            set: { settings.appearance.optionLeadingInset = $0 }
        )
        return VStack(alignment: .leading, spacing: 2) {
            Toggle("Pin option leading inset", isOn: pinned)
            if pinned.wrappedValue {
                sliderRow("Option leading inset", value: inset, in: 0...40)
            } else {
                LabeledContent("Option leading inset", value: "Follows input text")
            }
        }
    }

    /// A labeled slider row showing its rounded current value.
    private func sliderRow(_ title: String, value: Binding<CGFloat>, in range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent(title, value: "\(Int(value.wrappedValue.rounded()))")
            Slider(value: value, in: range)
        }
    }
}

// MARK: - Color row

/// A `ColorPicker` row bound to a `UIColor` token (bridging UIKit ↔ SwiftUI
/// color). Picking a color collapses a dynamic (light/dark) default to a static
/// value — expected when the user explicitly customizes it.
private struct AppearanceColorRow: View {
    let title: String
    @Binding var uiColor: UIColor

    var body: some View {
        ColorPicker(
            title,
            selection: Binding(
                get: { Color(uiColor: uiColor) },
                set: { uiColor = UIColor($0) }
            ),
            supportsOpacity: true
        )
    }
}

#Preview {
    AppearanceEditorView()
        .environment(DemoSettings())
}
