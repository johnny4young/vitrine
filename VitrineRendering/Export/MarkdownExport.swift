import Foundation
import VitrineDomain

/// Builds a portable Markdown document that pairs a rendered snapshot with the
/// copyable source shown in it.
///
/// The image source may be a neighboring filename (CLI sidecars) or a self-contained
/// data URI (clipboard export). User-controlled labels and destinations are escaped,
/// and the code fence always outgrows every backtick run in the source.
public enum MarkdownExport {
    public static func document(for config: SnapshotConfig, imageSource: String) -> String {
        let body = config.sidecarText
        let fenceLanguage = config.language == .terminal ? "text" : config.language.rawValue
        let fence = codeFence(for: body)
        let alt = altText(
            config.altText?.text ?? config.metadata.filename
                ?? (config.usesImageContent
                    ? "Image styled with Vitrine" : "Code rendered with Vitrine"))
        let destination = imageDestination(imageSource)
        if config.usesImageContent { return "![\(alt)](\(destination))\n" }
        let trailingNewline = body.hasSuffix("\n") ? "" : "\n"
        return """
            ![\(alt)](\(destination))

            \(fence)\(fenceLanguage)
            \(body)\(trailingNewline)\(fence)
            """ + "\n"
    }

    private static func codeFence(for body: String) -> String {
        var longestBacktickRun = 0
        var currentRun = 0
        for character in body {
            currentRun = character == "`" ? currentRun + 1 : 0
            longestBacktickRun = max(longestBacktickRun, currentRun)
        }
        return String(repeating: "`", count: max(3, longestBacktickRun + 1))
    }

    /// Escapes Markdown image alt text so a source filename cannot break the image
    /// syntax or inject a new line into the generated document.
    private static func altText(_ text: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(text.count)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        // By scalar, so a combining mark cannot carry a delimiter past the escaping.
        for scalar in lines.unicodeScalars {
            switch scalar {
            case "\\":
                escaped += "\\\\"
            case "[", "]", "<", ">", "`", "*", "_", "!":
                escaped += "\\\(scalar)"
            case "\n", "\r":
                escaped += " "
            default:
                escaped.unicodeScalars.append(scalar)
            }
        }
        return escaped
    }

    /// Keeps plain filenames readable, but switches to an angle-bracket destination
    /// for data URIs and paths containing Markdown-significant characters.
    private static func imageDestination(_ source: String) -> String {
        let plainSafeCharacters = CharacterSet.alphanumerics.union(
            CharacterSet(charactersIn: "-._~/"))
        if source.unicodeScalars.allSatisfy({ plainSafeCharacters.contains($0) }) {
            return source
        }
        let replacements = [
            ("\\", "\\\\"), ("<", "\\<"), (">", "\\>"), ("\n", "%0A"), ("\r", "%0D"),
        ]
        let escaped = replacements.reduce(source) {
            $0.replacingOccurrences(of: $1.0, with: $1.1, options: .literal)
        }
        return "<\(escaped)>"
    }
}
