import AppKit
import Foundation
import VitrineDomain

/// Converts styled RTF clipboard payloads copied from terminal emulators (Ghostty, iTerm2,
/// Apple Terminal, kitty, WezTerm, Alacritty) into 24-bit ANSI SGR sequences so retroactive
/// copy-paste preserves terminal colors without hijacking IDE syntax-highlighted code pastes.
nonisolated public enum RichClipboardANSI {
    /// Bounds RTF decoding to avoid large rich-document stalls.
    public static let maximumRTFBytes = 1_048_576

    private static let sourceBundleType = NSPasteboard.PasteboardType("org.nspasteboard.source")
    private static let knownTerminalBundlePrefixes = [
        "com.mitchellh.ghostty",
        "com.googlecode.iterm2",
        "com.apple.Terminal",
        "net.kovidgoyal.kitty",
        "com.github.wez.wezterm",
        "org.alacritty",
        "dev.warp.Warp-Stable",
    ]

    /// Reads RTF from `pasteboard` when `plainText` carries no ANSI escapes yet, returning
    /// ANSI-encoded text only when the payload looks like terminal output (either explicitly
    /// sourced from a terminal app, or monospaced multi-color output that is not detected as a
    /// source-code language from an IDE). Safe off the main thread; the RTF is fetched only
    /// once the plain-text checks pass.
    public static func extractANSI(
        from pasteboard: NSPasteboard = .general,
        matching plainText: String
    ) -> String? {
        // Listing types reads no data, so plain-text clipboards skip language detection.
        guard !plainText.isEmpty, pasteboard.availableType(from: [.rtf]) != nil,
            !ANSIParser.containsANSI(plainText)
        else { return nil }
        let sourceBundle = pasteboard.string(forType: sourceBundleType) ?? ""
        let fromKnownTerminal = knownTerminalBundlePrefixes.contains {
            sourceBundle.hasPrefix($0)
        }
        if !fromKnownTerminal {
            // Avoid rewriting syntax-highlighted code copied from Xcode/VS Code/JetBrains
            // into raw ANSI escape sequences when no terminal source is declared.
            let detected = LanguageDetector.detect(plainText)
            guard detected == .plaintext || detected == .terminal else { return nil }
        }
        guard let data = pasteboard.data(forType: .rtf),
            !data.isEmpty, data.count <= maximumRTFBytes,
            let attributed = NSAttributedString(rtf: data, documentAttributes: nil),
            normalizedText(attributed.string) == normalizedText(plainText)
        else { return nil }
        return ansiString(from: attributed)
    }

    private struct RGB: Equatable, Hashable {
        let r: Int
        let g: Int
        let b: Int
    }

    /// Converts a monospaced `NSAttributedString` with multiple foreground colors into ANSI
    /// 24-bit SGR text. Uniform canvas backgrounds shared by every run are omitted so the
    /// rendered card uses Vitrine's active theme background instead of clashing bands.
    public static func ansiString(from attributed: NSAttributedString) -> String? {
        let fullRange = NSRange(location: 0, length: attributed.length)
        guard fullRange.length > 0 else { return nil }

        struct RunStyle: Equatable {
            var fg: RGB?
            var bg: RGB?
            var bold: Bool
            var italic: Bool
            var underline: Bool
        }

        var distinctColors = Set<RGB>()
        var distinctBackgrounds = Set<RGB?>()
        var segments: [(text: String, style: RunStyle)] = []
        let source = attributed.string as NSString

        var allMonospaced = true
        attributed.enumerateAttributes(in: fullRange, options: []) { attrs, range, stop in
            let text = source.substring(with: range)
            let hasVisibleText = text.contains(where: { !$0.isWhitespace })
            let font = attrs[.font] as? NSFont
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            if hasVisibleText, let font, !traits.contains(.monoSpace),
                !font.isFixedPitch
            {
                allMonospaced = false
                stop.pointee = true
                return
            }

            let fg = srgbTuple(attrs[.foregroundColor] as? NSColor)
            let bg = srgbTuple(attrs[.backgroundColor] as? NSColor)
            if hasVisibleText {
                if let fg { distinctColors.insert(fg) }
                distinctBackgrounds.insert(bg)
            }
            let underlineStyle = (attrs[.underlineStyle] as? Int) ?? 0
            let style = RunStyle(
                fg: fg,
                bg: bg,
                bold: traits.contains(.bold),
                italic: traits.contains(.italic),
                underline: underlineStyle != 0)
            segments.append((text, style))
        }

        guard allMonospaced, distinctColors.count >= 2 else { return nil }

        // If every non-whitespace run shares one uniform background color, treat it as the
        // source terminal's canvas background and omit `48;2;...` so Vitrine's theme applies.
        let uniformCanvasBackground: RGB? =
            distinctBackgrounds.count == 1 ? (distinctBackgrounds.first ?? nil) : nil

        var output = ""
        output.reserveCapacity(attributed.length + segments.count * 18)
        var current: RunStyle? = nil

        for segment in segments {
            var effective = segment.style
            if effective.bg == uniformCanvasBackground { effective.bg = nil }
            if effective != current {
                var codes: [String] = ["0"]
                if effective.bold { codes.append("1") }
                if effective.italic { codes.append("3") }
                if effective.underline { codes.append("4") }
                if let fg = effective.fg {
                    codes.append("38;2;\(fg.r);\(fg.g);\(fg.b)")
                }
                if let bg = effective.bg {
                    codes.append("48;2;\(bg.r);\(bg.g);\(bg.b)")
                }
                output += "\u{1B}[\(codes.joined(separator: ";"))m"
                current = effective
            }
            output += segment.text
        }
        output += "\u{1B}[0m"
        return output
    }

    private static func srgbTuple(_ color: NSColor?) -> RGB? {
        guard let srgb = color?.usingColorSpace(.sRGB), srgb.alphaComponent > 0.01 else {
            return nil
        }
        return RGB(
            r: Int((min(max(srgb.redComponent, 0), 1) * 255).rounded()),
            g: Int((min(max(srgb.greenComponent, 0), 1) * 255).rounded()),
            b: Int((min(max(srgb.blueComponent, 0), 1) * 255).rounded())
        )
    }

    private static func normalizedText(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
