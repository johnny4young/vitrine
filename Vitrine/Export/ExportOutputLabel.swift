import Foundation
import VitrineDomain

/// How an output size and format read in chrome: "1200 × 630", "PNG 2×".
nonisolated enum ExportOutputLabel {
    /// A PDF is vector, so it has no pixel multiplier to report.
    static func format(_ format: ExportFormat, scale: Int) -> String {
        format == .pdf ? format.displayName : "\(format.displayName) \(scale)×"
    }

    /// "1600 × 900".
    static func dimensions(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    static func spokenDimensions(_ size: CGSize, bundle: Bundle = .main) -> String {
        let (width, height) = (Int(size.width.rounded()), Int(size.height.rounded()))
        return String(localized: "\(width) by \(height)", bundle: bundle)
    }

    /// "X / Twitter 1600 × 900". Some preset names already carry their size, so it is
    /// removed before the size is added.
    static func destination(_ preset: ExportPreset) -> String {
        guard let size = preset.sizing.fixedSize else { return preset.displayName }
        return "\(name(of: preset, size: size)) \(dimensions(size))"
    }

    static func spokenDestination(_ preset: ExportPreset, bundle: Bundle = .main) -> String {
        guard let size = preset.sizing.fixedSize else { return preset.displayName }
        return "\(name(of: preset, size: size)) \(spokenDimensions(size, bundle: bundle))"
    }

    private static func name(of preset: ExportPreset, size: CGSize) -> String {
        let (width, height) = (Int(size.width.rounded()), Int(size.height.rounded()))
        return preset.displayName
            .replacingOccurrences(of: "\(width)×\(height)", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
