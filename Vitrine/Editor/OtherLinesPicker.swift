import SwiftUI
import VitrineDomain

/// The other-lines modes' names, shared by the inspector, the gutter menu and the recipe bar.
enum OtherLinesText {
    static func label(bundle: Bundle = .main) -> String {
        String(localized: "Other lines", bundle: bundle)
    }

    static func name(_ mode: OtherLinesMode, bundle: Bundle = .main) -> String {
        switch mode {
        case .normal:
            String(localized: "other-lines.normal", defaultValue: "Normal", bundle: bundle)
        case .dim: String(localized: "other-lines.dim", defaultValue: "Dim", bundle: bundle)
        case .blur: String(localized: "other-lines.blur", defaultValue: "Blur", bundle: bundle)
        case .grey: String(localized: "other-lines.grey", defaultValue: "Grey", bundle: bundle)
        }
    }
}

/// The inspector's Other lines row. Longer translations put the picker under its label, across
/// the full width, rather than wrapping the segments onto two lines.
struct OtherLinesRow: View {
    @Binding var mode: OtherLinesMode

    var body: some View {
        ViewThatFits(in: .horizontal) {
            InspectorRow(label: Text("Other lines")) {
                // The one-line track, so a picker that doesn't fit fails over instead of wrapping.
                OtherLinesPicker(mode: $mode, fillsWidth: true).fixedSize()
            }
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
                Text("Other lines")
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .accessibilityHidden(true)
                OtherLinesPicker(mode: $mode, fillsWidth: true)
            }
        }
    }
}

/// Normal, Dim, Blur or Grey for the lines outside the highlight.
struct OtherLinesPicker: View {
    @Binding var mode: OtherLinesMode
    var fillsWidth = false

    var body: some View {
        TokenSegmentedPicker(
            options: OtherLinesMode.allCases.map { ($0, Text(verbatim: OtherLinesText.name($0))) },
            selection: $mode,
            fillsWidth: fillsWidth,
            optionIdentifiers: OtherLinesMode.allCases.map { "other-lines-\($0.rawValue)" }
        )
        .accessibilityLabel("Other lines")
        .accessibilityIdentifier("other-lines-picker")
    }
}
