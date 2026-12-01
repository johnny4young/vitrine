import AppKit
import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@MainActor
@Suite("Rich clipboard ANSI & installed fonts")
struct RichClipboardANSITests {
    @Test func convertsMultiColorMonospacedTextTo24BitANSIAndOmitsUniformCanvasBackground() throws {
        let attributed = NSMutableAttributedString()
        let baseMono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let boldFont = NSFontManager.shared.convert(baseMono, toHaveTrait: .boldFontMask)
        let italicFont = NSFontManager.shared.convert(baseMono, toHaveTrait: .italicFontMask)
        let terminalCanvas = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.12, alpha: 1)

        attributed.append(
            NSAttributedString(
                string: "PASS ",
                attributes: [
                    .foregroundColor: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1),
                    .backgroundColor: terminalCanvas,
                    .font: boldFont,
                ]))
        attributed.append(
            NSAttributedString(
                string: "src/app.ts",
                attributes: [
                    .foregroundColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                    .backgroundColor: terminalCanvas,
                    .font: italicFont,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                ]))

        let ansi = try #require(RichClipboardANSI.ansiString(from: attributed))
        #expect(ANSIParser.containsANSI(ansi))
        #expect(ansi.contains("38;2;0;255;0"))
        #expect(ansi.contains("38;2;255;255;255"))
        #expect(ansi.contains(";1;"))
        #expect(ansi.contains(";4;"))
        // Uniform canvas background is omitted so Vitrine's theme background shows cleanly.
        #expect(!ansi.contains("48;2;"))
        #expect(ANSIParser.parse(ansi).map(\.text).joined() == "PASS src/app.ts")
    }

    @Test func keepsExplicitHighlightBackgroundWhenOnlySomeRunsCarryIt() throws {
        let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let attributed = NSMutableAttributedString()
        attributed.append(
            NSAttributedString(
                string: "ERR",
                attributes: [
                    .foregroundColor: NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
                    .backgroundColor: NSColor(srgbRed: 0.8, green: 0, blue: 0, alpha: 1),
                    .font: mono,
                ]))
        attributed.append(
            NSAttributedString(
                string: " detail",
                attributes: [
                    .foregroundColor: NSColor(srgbRed: 0.9, green: 0.9, blue: 0.2, alpha: 1),
                    .font: mono,
                ]))
        let ansi = try #require(RichClipboardANSI.ansiString(from: attributed))
        #expect(ansi.contains("48;2;204;0;0"))
    }

    @Test func ignoresMonochromeAndProportionalRichText() {
        let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let monochrome = NSAttributedString(
            string: "let x = 1",
            attributes: [
                .foregroundColor: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                .font: mono,
            ])
        #expect(RichClipboardANSI.ansiString(from: monochrome) == nil)

        let proportional = NSMutableAttributedString()
        let sans = NSFont.systemFont(ofSize: 13)
        proportional.append(
            NSAttributedString(
                string: "Visit ",
                attributes: [.foregroundColor: NSColor.black, .font: sans]))
        proportional.append(
            NSAttributedString(
                string: "docs",
                attributes: [.foregroundColor: NSColor.systemBlue, .font: sans]))
        #expect(RichClipboardANSI.ansiString(from: proportional) == nil)
    }

    @Test func extractANSIRectsSwiftCodeFromNonTerminalPasteboardAndAcceptsTerminalOutput() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        func writeRTF(_ parts: [(String, NSColor)], sourceBundle: String? = nil) throws -> String {
            let attr = NSMutableAttributedString()
            for (text, color) in parts {
                attr.append(
                    NSAttributedString(
                        string: text, attributes: [.foregroundColor: color, .font: mono]))
            }
            let rtf = try #require(
                attr.rtf(
                    from: NSRange(location: 0, length: attr.length), documentAttributes: [:]))
            pasteboard.clearContents()
            pasteboard.setString(attr.string, forType: .string)
            pasteboard.setData(rtf, forType: .rtf)
            if let sourceBundle {
                pasteboard.setString(
                    sourceBundle, forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))
            }
            return attr.string
        }

        // Plain Swift code copied from an IDE (no terminal source) must NOT become raw ANSI.
        let swiftText = try writeRTF([
            ("import ", NSColor(srgbRed: 0.8, green: 0.2, blue: 0.8, alpha: 1)),
            ("Foundation\nfunc greet() -> Int { return 42 }", NSColor.white),
        ])
        #expect(RichClipboardANSI.extractANSI(from: pasteboard, matching: swiftText) == nil)

        // Plain terminal test output without IDE syntax upgrades cleanly.
        let cliText = try writeRTF([
            ("OK ", NSColor(srgbRed: 0, green: 0.9, blue: 0.2, alpha: 1)),
            ("12 passed in 0.4s", NSColor.white),
        ])
        let upgraded = try #require(
            RichClipboardANSI.extractANSI(from: pasteboard, matching: cliText))
        #expect(ANSIParser.containsANSI(upgraded))

        // Text explicitly sourced from Ghostty always upgrades even if it contains code tokens.
        let ghosttyText = try writeRTF(
            [
                ("func ", NSColor(srgbRed: 0.8, green: 0.2, blue: 0.8, alpha: 1)),
                ("main() {}", NSColor.white),
            ],
            sourceBundle: "com.mitchellh.ghostty")
        #expect(RichClipboardANSI.extractANSI(from: pasteboard, matching: ghosttyText) != nil)

        // Mismatched plain text is ignored.
        #expect(RichClipboardANSI.extractANSI(from: pasteboard, matching: "different text") == nil)
    }

    @Test func filterInstalledMonospacedAndSupportedLookupWorkCleanly() {
        let result = CodeFont.filterInstalledMonospaced(
            families: [
                ".SF NS Mono", "JetBrains Mono", "Berkeley Mono", "Helvetica", "Iosevka",
                "berkeley mono",
            ],
            isFixedPitch: { family in
                ["JetBrains Mono", "Berkeley Mono", "Iosevka", "berkeley mono"].contains(family)
            })
        #expect(result == ["Berkeley Mono", "Iosevka"])
        #expect(CodeFont.isSupported(CodeFont.default))
        #expect(!CodeFont.isSupported("Definitely Not A Real Font 9999"))
        #expect(CodeFont.available.starts(with: CodeFont.all))
    }
}
