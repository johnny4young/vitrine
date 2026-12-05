import SwiftUI
import VitrineDomain

/// Bar, Blur or Color for redacted rows; the pre-flight sheet and the inspector share it.
struct RedactionCoverPicker: View {
    @Binding var cover: RedactionCover
    /// Prefixes the segment identifiers, so each surface can be addressed on its own.
    var identifier = "redaction-cover"

    var body: some View {
        TokenSegmentedPicker(
            options: RedactionCover.allCases.map { ($0, Text(verbatim: Self.name($0))) },
            selection: $cover,
            optionIdentifiers: RedactionCover.allCases.map { "\(identifier)-\($0.rawValue)" }
        )
        .fixedSize()
        .accessibilityLabel(Text(verbatim: Self.label()))
        .accessibilityIdentifier(identifier)
    }

    /// The control's label. Opaque keys, since "Cover" already names a carousel slide.
    static func label(bundle: Bundle = .main) -> String {
        String(localized: "redaction.cover", defaultValue: "Cover", bundle: bundle)
    }

    static func name(_ cover: RedactionCover, bundle: Bundle = .main) -> String {
        switch cover {
        case .bar: String(localized: "redaction.cover.bar", defaultValue: "Bar", bundle: bundle)
        case .blur:
            String(localized: "redaction.cover.blur", defaultValue: "Blur", bundle: bundle)
        case .color:
            String(localized: "redaction.cover.color", defaultValue: "Color", bundle: bundle)
        }
    }
}
