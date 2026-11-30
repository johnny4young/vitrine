import SwiftUI
import VitrineDomain

/// The shadow modes' names, shared by the pickers and the recipe bar.
enum ShadowModeText {
    static func name(_ mode: ShadowMode, bundle: Bundle = .main) -> String {
        switch mode {
        case .off: String(localized: "shadow.mode.off", defaultValue: "Off", bundle: bundle)
        case .soft: String(localized: "Soft", bundle: bundle)
        case .adaptive: String(localized: "Adaptive", bundle: bundle)
        }
    }
}

/// Off, Soft or Adaptive, for the Shadow rows of the inspector and Settings.
struct ShadowModePicker: View {
    @Binding var mode: ShadowMode

    var body: some View {
        TokenSegmentedPicker(
            options: ShadowMode.allCases.map { ($0, Text(verbatim: ShadowModeText.name($0))) },
            selection: $mode,
            optionIdentifiers: ShadowMode.allCases.map { "shadow-mode-\($0.rawValue)" }
        )
        .help("Adaptive tints the shadow with the background’s color.")
        .accessibilityLabel("Shadow")
        .accessibilityIdentifier("shadow-mode-picker")
    }
}

/// The shadow's blur radius; a hidden shadow keeps its depth for when it comes back.
struct ShadowDepthSlider: View {
    @Binding var depth: Double
    let mode: ShadowMode
    var width: CGFloat = 110

    var body: some View {
        ValueSlider(
            label: "Shadow depth", value: $depth, range: Self.range, step: 2,
            identifier: "shadow-radius-slider", width: width
        )
        .disabled(mode == .off)
    }

    /// Zero depth is no shadow, which the picker's Off already says.
    static let range = 2...SettingsDefaults.shadowRadiusRange.upperBound
}
