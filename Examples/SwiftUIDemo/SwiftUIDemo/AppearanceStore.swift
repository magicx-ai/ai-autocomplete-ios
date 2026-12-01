//
//  AppearanceStore.swift
//  SwiftUIDemo
//
//  Persists the demo's edited AIAutocompleteAppearance to UserDefaults, so the
//  tweaks made in the Appearance editor survive relaunch. The appearance isn't
//  Codable (it stores UIColor / UIFont), so it round-trips through a flat
//  snapshot DTO that archives each color and font to Data via NSKeyedArchiver —
//  dynamic (light/dark) colors keep resolving correctly through the trip.
//

import AIAutocompleteUIKit
import Foundation
import UIKit

/// Reads / writes the shared appearance from `UserDefaults` under a single key.
///
/// Scoped to the demo: one key, synchronous access. Any decode miss (no value
/// yet, or a stale/garbled blob) returns `nil` so callers fall back to a seed —
/// the editor is never blocked by a bad save.
enum AppearanceStore {
    private static let key = "demo.appearance"

    /// Encodes and stores `appearance`. Silently no-ops on an encode failure —
    /// a demo never wants a persistence hiccup to interrupt editing.
    static func save(_ appearance: AIAutocompleteAppearance) {
        guard let data = try? JSONEncoder().encode(Snapshot(appearance)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// Returns the stored appearance, or `nil` if none is saved or it can't be
    /// decoded.
    static func load() -> AIAutocompleteAppearance? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return nil
        }
        return snapshot.appearance
    }
}

// MARK: - Snapshot

private extension AppearanceStore {
    /// Flat, `Codable` mirror of `AIAutocompleteAppearance`. Colors and fonts
    /// are archived to `Data` (both conform to `NSSecureCoding`); scalars and
    /// the surface enum store directly. Any token that fails to unarchive falls
    /// back to the corresponding `.default` value, so a partial blob still
    /// yields a usable appearance.
    struct Snapshot: Codable {
        let font: Data
        let textColor: Data
        let placeholderColor: Data
        let pillBackgroundColor: Data
        let pillTextColor: Data
        /// Pill outline color. Optional: absent in blobs saved before the pill
        /// border became editable — loads fall back to the default.
        let pillBorderColor: Data?
        /// Pill outline style. `true` = dashed, `false` = solid. Optional: absent
        /// in blobs saved before the style became editable — loads fall back to
        /// the dashed default. Superseded by `pillBorderNone` when that is `true`.
        let pillBorderDashed: Bool?
        /// `true` when the pill has no outline (`.none`), which overrides
        /// `pillBorderDashed`. Absent in older blobs — loads as "has an outline".
        let pillBorderNone: Bool?
        /// Completed-param emphasis. All optional: absent in blobs saved before
        /// the chips existed — loads fall back to the defaults (highlight on,
        /// bold off).
        let completedParamBackgroundColor: Data?
        let completedParamActiveBackgroundColor: Data?
        let completedParamHighlight: Bool?
        let completedParamBold: Bool?
        let dropdownBackgroundColor: Data
        /// Input border. Keeps the legacy key name from when input + dropdown
        /// shared one border token, so older saved blobs keep decoding.
        let borderColor: Data
        /// Optional: absent in blobs saved before the surface/border split —
        /// loads fall back to the legacy shared values above.
        let inputBackgroundColor: Data?
        let dropdownBorderColor: Data?
        let optionTextColor: Data
        let shimmerColor: Data
        let optionSelectedTextColor: Data
        let optionHighlightBackgroundColor: Data
        let caretColor: Data
        let submitButtonBackgroundColor: Data
        let submitButtonForegroundColor: Data
        /// The editor's "dropdown font" slider value (`optionFont`; the
        /// dropdown's pill chips follow it). Optional: absent in blobs saved
        /// before the slider existed — loads fall back to the stock 12pt.
        let dropdownFont: Data?
        let pillCornerRadius: Double
        let dropdownCornerRadius: Double
        /// The editor's "option leading inset" slider. Optional twice over:
        /// absent in blobs saved before the slider existed, and `nil` in the
        /// token itself, which means "follow the input's typed text". Either
        /// way a load falls back to the default (follow).
        let optionLeadingInset: Double?
        let columns: Int
        let maxInputLines: Int?
        let animations: Bool
        let dropdownGlass: Bool
        /// Input line spacing. Optional: absent in blobs saved before the
        /// slider existed — loads fall back to the default.
        let lineSpacing: Double?
        /// Option-layout token block — all optional: absent in blobs saved before
        /// these tokens became editable; loads fall back to the defaults.
        let optionVerticalPadding: Double?
        let showBrandFooter: Bool?
        /// `UIFont.Weight.rawValue` of the selected-option weight.
        let optionSelectedFontWeight: Double?
        /// Archived only while the (optional) token is set; `nil` both for
        /// older blobs and for "follow textColor".
        let completedParamTextColor: Data?
        let completedParamHorizontalPadding: Double?
        let completedParamVerticalPadding: Double?
        let showsInactivePillBorders: Bool?
        /// Promotion-glint band tint. Archived only while the (optional) token
        /// is set; `nil` means "follow the chip fill / surface automatically".
        let completedParamShimmerColor: Data?

        init(_ a: AIAutocompleteAppearance) {
            font = Self.archive(a.font)
            textColor = Self.archive(a.textColor)
            placeholderColor = Self.archive(a.placeholderColor)
            pillBackgroundColor = Self.archive(a.pillBackgroundColor)
            pillTextColor = Self.archive(a.pillTextColor)
            pillBorderColor = Self.archive(a.pillBorderColor)
            pillBorderDashed = a.pillBorderStyle == .dashed
            pillBorderNone = a.pillBorderStyle == .none
            completedParamBackgroundColor = Self.archive(a.completedParamBackgroundColor)
            completedParamActiveBackgroundColor = Self.archive(a.completedParamActiveBackgroundColor)
            completedParamHighlight = a.completedParamEmphasis.contains(.highlight)
            completedParamBold = a.completedParamEmphasis.contains(.bold)
            dropdownBackgroundColor = Self.archive(a.dropdownBackgroundColor)
            borderColor = Self.archive(a.inputBorderColor)
            inputBackgroundColor = Self.archive(a.inputBackgroundColor)
            dropdownBorderColor = Self.archive(a.dropdownBorderColor)
            optionTextColor = Self.archive(a.optionTextColor)
            shimmerColor = Self.archive(a.shimmerColor)
            optionSelectedTextColor = Self.archive(a.optionSelectedTextColor)
            optionHighlightBackgroundColor = Self.archive(a.optionHighlightBackgroundColor)
            caretColor = Self.archive(a.caretColor)
            dropdownFont = a.optionFont.map { Self.archive($0) }
            submitButtonBackgroundColor = Self.archive(a.submitButtonBackgroundColor)
            submitButtonForegroundColor = Self.archive(a.submitButtonForegroundColor)
            pillCornerRadius = a.pillCornerRadius
            dropdownCornerRadius = a.dropdownCornerRadius
            optionLeadingInset = a.optionLeadingInset.map { Double($0) }
            columns = a.columns
            maxInputLines = a.maxInputLines
            animations = a.animations
            dropdownGlass = a.dropdownSurface == .glass
            lineSpacing = a.lineSpacing
            optionVerticalPadding = a.optionVerticalPadding
            showBrandFooter = a.showBrandFooter
            optionSelectedFontWeight = a.optionSelectedFontWeight.rawValue
            completedParamTextColor = a.completedParamTextColor.map { Self.archive($0) }
            completedParamHorizontalPadding = a.completedParamHorizontalPadding
            completedParamVerticalPadding = a.completedParamVerticalPadding
            showsInactivePillBorders = a.showsInactivePillBorders
            completedParamShimmerColor = a.completedParamShimmerColor.map { Self.archive($0) }
        }

        /// Rebuilds the appearance, falling back to `.default` per token on any
        /// unarchive failure.
        /// The stored emphasis flags decoded back to the OptionSet; absent
        /// values fall back to the defaults (highlight on, bold off).
        private var decodedCompletedParamEmphasis: AIAutocompleteAppearance.CompletedParamEmphasis {
            var emphasis: AIAutocompleteAppearance.CompletedParamEmphasis = []
            if completedParamHighlight ?? true { emphasis.insert(.highlight) }
            if completedParamBold ?? false { emphasis.insert(.bold) }
            return emphasis
        }

        var appearance: AIAutocompleteAppearance {
            let fallback = AIAutocompleteAppearance.default
            return AIAutocompleteAppearance(
                font: Self.font(font) ?? fallback.font,
                // A snapshot saved before this field existed decodes as `nil`
                // (missing key on an optional); fall back to the default cap rather
                // than reading that as "unlimited", which would disable the cap.
                maxInputLines: maxInputLines ?? fallback.maxInputLines,
                textColor: Self.color(textColor) ?? fallback.textColor,
                placeholderColor: Self.color(placeholderColor) ?? fallback.placeholderColor,
                pillBackgroundColor: Self.color(pillBackgroundColor) ?? fallback.pillBackgroundColor,
                pillBorderColor: pillBorderColor.flatMap { Self.color($0) } ?? fallback.pillBorderColor,
                pillBorderStyle: (pillBorderNone ?? false)
                    ? AIAutocompleteAppearance.PillBorderStyle.none
                    : ((pillBorderDashed ?? true) ? .dashed : .solid),
                pillTextColor: Self.color(pillTextColor) ?? fallback.pillTextColor,
                completedParamEmphasis: decodedCompletedParamEmphasis,
                completedParamBackgroundColor: completedParamBackgroundColor
                    .flatMap { Self.color($0) } ?? fallback.completedParamBackgroundColor,
                completedParamActiveBackgroundColor: completedParamActiveBackgroundColor
                    .flatMap { Self.color($0) } ?? fallback.completedParamActiveBackgroundColor,
                pillCornerRadius: pillCornerRadius,
                dropdownCornerRadius: dropdownCornerRadius,
                optionLeadingInset: optionLeadingInset.map { CGFloat($0) } ?? fallback.optionLeadingInset,
                dropdownBackgroundColor: Self.color(dropdownBackgroundColor) ?? fallback.dropdownBackgroundColor,
                // Pre-split blobs carry only the shared surface/border —
                // seed both sides from them so saved tweaks migrate intact.
                inputBackgroundColor: inputBackgroundColor.flatMap { Self.color($0) }
                    ?? Self.color(dropdownBackgroundColor) ?? fallback.inputBackgroundColor,
                inputBorderColor: Self.color(borderColor) ?? fallback.inputBorderColor,
                dropdownBorderColor: dropdownBorderColor.flatMap { Self.color($0) }
                    ?? Self.color(borderColor) ?? fallback.dropdownBorderColor,
                optionTextColor: Self.color(optionTextColor) ?? fallback.optionTextColor,
                shimmerColor: Self.color(shimmerColor) ?? fallback.shimmerColor,
                columns: columns,
                animations: animations,
                optionSelectedTextColor: Self.color(optionSelectedTextColor) ?? fallback.optionSelectedTextColor,
                optionHighlightBackgroundColor: Self.color(optionHighlightBackgroundColor)
                    ?? fallback.optionHighlightBackgroundColor,
                caretColor: Self.color(caretColor) ?? fallback.caretColor,
                submitButtonBackgroundColor: Self.color(submitButtonBackgroundColor)
                    ?? fallback.submitButtonBackgroundColor,
                submitButtonForegroundColor: Self.color(submitButtonForegroundColor)
                    ?? fallback.submitButtonForegroundColor,
                optionFont: dropdownFont.flatMap { Self.font($0) } ?? fallback.optionFont,
                dropdownSurface: dropdownGlass ? .glass : .solid,
                lineSpacing: lineSpacing.map { CGFloat($0) } ?? fallback.lineSpacing,
                optionVerticalPadding: optionVerticalPadding.map { CGFloat($0) }
                    ?? fallback.optionVerticalPadding,
                showBrandFooter: showBrandFooter ?? fallback.showBrandFooter,
                optionSelectedFontWeight: optionSelectedFontWeight
                    .map { UIFont.Weight(rawValue: CGFloat($0)) } ?? fallback.optionSelectedFontWeight,
                completedParamTextColor: completedParamTextColor.flatMap { Self.color($0) }
                    ?? fallback.completedParamTextColor,
                completedParamHorizontalPadding: completedParamHorizontalPadding.map { CGFloat($0) }
                    ?? fallback.completedParamHorizontalPadding,
                completedParamVerticalPadding: completedParamVerticalPadding.map { CGFloat($0) }
                    ?? fallback.completedParamVerticalPadding,
                showsInactivePillBorders: showsInactivePillBorders ?? fallback.showsInactivePillBorders,
                completedParamShimmerColor: completedParamShimmerColor.flatMap { Self.color($0) }
                    ?? fallback.completedParamShimmerColor
            )
        }

        // MARK: Archive helpers

        private static func archive(_ value: NSObject) -> Data {
            (try? NSKeyedArchiver.archivedData(withRootObject: value, requiringSecureCoding: true)) ?? Data()
        }

        private static func color(_ data: Data) -> UIColor? {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIColor.self, from: data)
        }

        private static func font(_ data: Data) -> UIFont? {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: UIFont.self, from: data)
        }
    }
}
