import Foundation
import VitrineDomain

/// How an output size and format read in chrome: "1200 × 630 · PNG 2×".
enum ExportOutputLabel {
    /// A PDF is vector, so it has no pixel multiplier to report.
    static func format(_ format: ExportFormat, scale: Int) -> String {
        format == .pdf ? format.displayName : "\(format.displayName) \(scale)×"
    }

    static func shown(size: CGSize, format: ExportFormat, scale: Int) -> String {
        dimensions(size) + " · " + self.format(format, scale: scale)
    }

    static func spoken(
        size: CGSize, format: ExportFormat, scale: Int, bundle: Bundle = .main
    ) -> String {
        spokenDimensions(size, bundle: bundle) + ", " + self.format(format, scale: scale)
    }

    /// "1600 × 900".
    static func dimensions(_ size: CGSize) -> String {
        "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }

    static func spokenDimensions(_ size: CGSize, bundle: Bundle = .main) -> String {
        let (width, height) = (Int(size.width.rounded()), Int(size.height.rounded()))
        return String(localized: "\(width) by \(height)", bundle: bundle)
    }
}
