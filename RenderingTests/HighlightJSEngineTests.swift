import AppKit
import Testing
import VitrineDomain

@testable import VitrineRendering

@MainActor
@Suite("Highlight.js engine")
struct HighlightJSEngineTests {
    /// Each input takes seconds in Highlight.js 11.11.1, or if the patch scans a tag twice.
    @Test(arguments: [
        ("markdown", String(repeating: "[a](", count: 1536)),
        ("c", String(repeating: "a ", count: 8192)),
        ("csharp", String(repeating: "ab ", count: 16384)),
        ("typescript", String(repeating: "\n", count: 49152)),
        ("perl", "sub foo" + String(repeating: " ", count: 49152) + "{"),
        ("ruby", String(repeating: "\n", count: 49152)),
        ("xml", String(repeating: "<script>", count: 20)),
        ("xml", String(repeating: "<script a={></script>", count: 4000)),
    ])
    func backtrackingInputFinishesQuickly(_ language: String, _ code: String) throws {
        let engine = try #require(HighlightJSEngine())
        let took = ContinuousClock().measure {
            _ = engine.html(for: code, languageName: language)
        }
        #expect(took < .seconds(1))
    }

    @Test func largePlainTextIsDetectedFromItsOpening() throws {
        let engine = try #require(HighlightJSEngine())
        let diff = String(repeating: "@@ -1,2 +1,2 @@\n-old line\n+new line\n", count: 250)
        let ini = String(repeating: "[section]\nname = value\n; note\n", count: 3000)
        let html = try #require(engine.html(for: diff + ini, languageName: nil))
        #expect(html.contains("<span class=\"hljs-deletion\">-old line</span>"))
    }

    /// The INI grammar rejects the last line, which must not cost the rest its colors.
    private static let iniWithIllegalEnd =
        String(repeating: "[section]\nname = value\n; note\n", count: 300) + "plain words?\n"

    @Test func textIllegalAfterTheSampleKeepsTheColors() throws {
        let engine = try #require(HighlightJSEngine())
        let html = try #require(engine.html(for: Self.iniWithIllegalEnd, languageName: nil))
        #expect(html.contains("<span class=\"hljs-section\">[section]</span>"))
        #expect(html.hasSuffix("plain words?\n"))
    }

    @Test func customThemesDetectLargePlainTextFromItsOpening() throws {
        let engine = try #require(HighlightJSEngine())
        let palette = ThemePalette(
            background: try #require(HexColor("#000000")),
            foreground: try #require(HexColor("#FFFFFF")),
            function: HexColor("#FF0000"))
        let text = try #require(
            CustomThemeRenderer(engine: engine).attributedString(
                for: Self.iniWithIllegalEnd, language: .plaintext, palette: palette,
                font: .monospacedSystemFont(ofSize: 13, weight: .regular)))
        let color = text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        let bracket = try #require(color?.usingColorSpace(.sRGB))
        #expect(bracket.greenComponent < 0.1, "the section header must use the INI title color")
    }

    @Test func sampleCutInsideACharacterKeepsTheText() throws {
        let engine = try #require(HighlightJSEngine())
        let code = String(repeating: "文", count: 4000)
        #expect(engine.html(for: code, languageName: nil) == code)
    }

    /// Auto-detection tries every bundled grammar, so this list is also its candidate list.
    @Test func bundleHoldsExactlyTheVendoredGrammars() throws {
        let engine = try #require(HighlightJSEngine())
        let expected = """
            bash c cpp csharp css dart diff dockerfile elixir go graphql haskell ini java \
            javascript json kotlin less lua makefile markdown mojolicious objectivec perl php \
            php-template plaintext python python-repl r ruby rust scala scss shell sql swift \
            typescript vbnet wasm xml yaml
            """
        #expect(
            engine.supportedLanguages().sorted() == expected.split(separator: " ").map(String.init))
    }
}
