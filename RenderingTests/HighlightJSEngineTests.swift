import AppKit
import JavaScriptCore
import Testing
import VitrineDomain

@testable import VitrineRendering

@MainActor
@Suite("Highlight.js engine")
struct HighlightJSEngineTests {
    /// Each input takes seconds in an unpatched Highlight.js.
    private nonisolated static let backtrackingInput: [(String?, String)] = [
        (nil, "//" + String(repeating: " ", count: 2000) + "x"),
        ("swift", "let a = 1 //" + String(repeating: " ", count: 16384)),
        ("css", "/* " + String(repeating: " ", count: 16384)),
        ("python", "#" + String(repeating: " ", count: 16384)),
        ("markdown", String(repeating: "[a](", count: 1536)),
        ("c", String(repeating: "a ", count: 8192)),
        ("csharp", String(repeating: "ab ", count: 16384)),
        ("csharp", String(repeating: "A<b> a<b> c<d> ", count: 3277)),
        ("typescript", String(repeating: "\n", count: 49152)),
        ("typescript", "function a<" + String(repeating: "a(b, ", count: 9830)),
        ("nginx", "a ~" + String(repeating: "a", count: 65536)),
        ("nginx", "a " + String(repeating: "a.", count: 16384)),
        ("erlang", String(repeating: "\"", count: 32768)),
        ("erlang", "{" + String(repeating: "a", count: 32768)),
        ("perl", "sub foo" + String(repeating: " ", count: 49152) + "{"),
        ("ruby", String(repeating: "\n", count: 49152)),
        ("xml", String(repeating: "<script>", count: 20)),
        ("xml", String(repeating: "<script />", count: 4000)),
        ("xml", String(repeating: "<style><script>", count: 20)),
    ]

    @Test(arguments: backtrackingInput)
    func backtrackingInputFinishesQuickly(_ language: String?, _ code: String) throws {
        let engine = try #require(HighlightJSEngine())
        let took = ContinuousClock().measure {
            _ = engine.html(for: code, languageName: language)
        }
        #expect(took < .seconds(1))
    }

    /// One wrong token here costs the whole snippet, or the rest of it, its colors.
    @Test(arguments: [
        ("ruby", "a.sub!(%r|/+\\z|, 1)\nputs 2", "hljs-number\">2"),
        ("ruby", "a.each do # note\n  |x| x\nend", "hljs-params\">x"),
        ("xml", "<script>\n<?php if ($x): ?>\nvar a;\n</script>", "hljs-keyword\">var"),
        ("xml", "<script>\n<% if x %>\nvar a;\n</script>", "hljs-keyword\">var"),
        ("xml", "<script src=/a/b/>var a;</script>", "hljs-keyword\">var"),
        ("xml", "<style name=\"A\"><item name=\"b\">c</item></style>", "hljs-name\">item"),
        ("markdown", "Use the <script> tag, then <b>c</b>.", "hljs-name\">b"),
    ])
    func embeddedAndMultilineCodeKeepsItsColors(
        _ language: String, _ code: String, _ expected: String
    ) throws {
        let engine = try #require(HighlightJSEngine())
        let html = try #require(engine.html(for: code, languageName: language))
        #expect(html.contains(expected))
    }

    /// These languages are not in the picker, so only detection can color them.
    @Test(arguments: [
        (
            "erlang",
            "-module(counter).\n-export([loop/1]).\nloop(N) ->\n  receive\n    stop -> {ok, N}\n  end.\n"
        ),
        (
            "nginx",
            "server {\n  listen 80;\n  location / {\n    proxy_pass http://localhost;\n  }\n}\n"
        ),
        ("vim", "set nocompatible\nfunction! Foo()\n  let l:x = 1\n  echo \"hi\"\nendfunction\n"),
    ])
    func plainTextDetectsLanguagesOutsideThePicker(_ language: String, _ code: String) throws {
        let engine = try #require(HighlightJSEngine())
        #expect(detectedLanguage(of: code, in: engine) == language)
    }

    @Test(arguments: [
        (
            "python",
            String(repeating: "# This module is distributed under a licence.\n", count: 180),
            "def load(path):\n    with open(path) as f:\n        return [x for x in f if x is not None]\n\n"
        ),
        (
            "swift", String(repeating: "// This is a line of a long file header.\n", count: 220),
            "import Foundation\nstruct A {\n  func f() -> String {\n    guard let y else { return \"\" }\n  }\n}\n"
        ),
        (
            "javascript", String(repeating: "\n", count: 9216),
            "const a = require(\"x\");\nfunction f(b) { return b.map((c) => c + 1); }\n"
        ),
    ])
    func longHeaderDoesNotDecideTheLanguage(
        _ language: String, _ header: String, _ code: String
    ) throws {
        let engine = try #require(HighlightJSEngine())
        let document = header + String(repeating: code, count: 100)
        #expect(detectedLanguage(of: document, in: engine) == language)
    }

    @Test func detectionSamplesKeepWholeLinesAndCharacters() {
        let lines = (0..<4000).map { "line \($0)" }
        let samples = HighlightJSEngine.detectionSamples(of: lines.joined(separator: "\n"))
            .map { $0.components(separatedBy: "\n") }
        #expect(Set(samples.joined()).isSubset(of: lines))
        #expect(samples[0].first == lines.first && samples[2].last == lines.last)
        #expect(samples[1].contains("line 2050"))

        let unbroken = HighlightJSEngine.detectionSamples(
            of: String(repeating: "a文🎨", count: 4000)
        ).joined()
        #expect(Set(unbroken) == ["a", "文", "🎨"])
        #expect((8000...8192).contains(unbroken.utf8.count))
    }

    private func detectedLanguage(of code: String, in engine: HighlightJSEngine) -> String? {
        engine.autoDetected(code)?.objectForKeyedSubscript("language")?.toString()
    }

    @Test func longDiffWithFewHeadersIsADiff() throws {
        let engine = try #require(HighlightJSEngine())
        let changes = String(
            repeating: " func load() -> Int {\n-    let a = 1\n+    let a = 2\n     return a\n }\n",
            count: 200)
        let diff =
            "commit 1a2b3c\nAuthor: A <a@b.c>\n\n    Change the values.\n\n"
            + "diff --git a/A.swift b/A.swift\nindex 1a2b3c..4d5e6f 100644\n"
            + "--- a/A.swift\n+++ b/A.swift\n@@ -1,800 +1,800 @@\n" + changes
        #expect(detectedLanguage(of: diff, in: engine) == "diff")
        #expect(HighlightJSEngine.isDiff(diff.replacingOccurrences(of: "\n", with: "\r\n")))
    }

    @Test(arguments: [
        "The header is:\n\n@@ -1,2 +1,2 @@\n\nIt names the lines.\nThen comes the text.\n",
        "# Fix\n\n```diff\ndiff --git a/a b/a\n@@ -1 +1 @@\n-old\n+new\n```\n\nIt works.\nTry it.\nBye.\n",
        "10:01 apply a.patch\n@@ -1,2 +1,2 @@\n10:02 hunk failed\n10:03 stop\n",
        "- one\n- two\n+ three\n@@ -a +b\n",
    ])
    func textThatQuotesAHunkIsNotADiff(_ text: String) {
        #expect(!HighlightJSEngine.isDiff(text))
    }

    private nonisolated static let brokenSelector = "a [b\r\nc\r\n] { }\r\n"
    private nonisolated static let unusualLineBreaks: [(Language, String)] = [
        (
            .plaintext,
            "# service notes\r\nallowed hosts [\r\n  a.internal\r\n  b.internal\r\n]\r\n"
                + (0..<200).map {
                    "step \($0): restart worker, then check the queue; it must end\r\n"
                }
                .joined() + "API_TOKEN=abc123\r\nend"
        ),
        (.javascript, "const a = css`\r\n" + brokenSelector + "`;\r\nTOKEN"),
        (.css, brokenSelector + "a [b\rc\u{2028}d\u{2029}e\n] { }\nTOKEN"),
        (.swift, "let a = 1\rlet b = 2\u{2028}let c = 3\nTOKEN"),
        (.swift, "let a = 1\r\nTOKEN\r"),
        (.plaintext, "TOKEN\r"),
    ]

    /// Redactions name source lines and cover rendered rows, so an extra row uncovers a secret.
    @Test(arguments: unusualLineBreaks)
    func renderedRowsMatchSourceLines(_ language: Language, _ code: String) throws {
        let engine = try #require(HighlightJSEngine())
        let palette = ThemePalette(
            background: try #require(HexColor("#000000")),
            foreground: try #require(HexColor("#FFFFFF")))
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let builtIn = HighlightManager.shared.attributedString(
            for: code, language: language, theme: .oneDark, font: font)
        let custom = try #require(
            CustomThemeRenderer(engine: engine).attributedString(
                for: code, language: language, palette: palette, font: font))
        for text in [builtIn, custom] {
            let rows = LineSplitter.attributedLines(of: AttributedString(text))
            #expect(rows.count == LineSplitter.lineCount(of: code))
            let token = rows.firstIndex { String($0.characters).contains("TOKEN") }
            let lines = code.components(separatedBy: "\n")
            #expect(token == lines.firstIndex { $0.contains("TOKEN") })
        }
        #expect(builtIn.string == code)
    }

    @Test func largePlainTextIsDetectedFromSamples() throws {
        let engine = try #require(HighlightJSEngine())
        let diff = String(repeating: "@@ -1,2 +1,2 @@\n-old line\n+new line\n", count: 250)
        let ini = String(repeating: "[section]\nname = value\n; note\n", count: 3000)
        let html = try #require(engine.html(for: diff + ini, languageName: nil))
        #expect(html.contains("<span class=\"hljs-deletion\">-old line</span>"))
    }

    /// The INI grammar rejects the last line, which must not cost the rest its colors.
    private static let iniWithIllegalEnd =
        String(repeating: "[section]\nname = value\n; note\n", count: 300) + "plain words?\n"

    @Test func illegalTextKeepsTheColors() throws {
        let engine = try #require(HighlightJSEngine())
        let html = try #require(engine.html(for: Self.iniWithIllegalEnd, languageName: nil))
        #expect(html.contains("<span class=\"hljs-section\">[section]</span>"))
        #expect(html.hasSuffix("plain words?\n"))
    }

    @Test func customThemesDetectLargePlainTextFromSamples() throws {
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
            bash c cpp csharp css dart diff dockerfile elixir erlang go graphql handlebars haskell \
            ini java javascript json kotlin less lua makefile markdown mojolicious nginx \
            objectivec perl php php-template plaintext python python-repl r ruby rust scala \
            scss shell sql swift typescript vbnet vim wasm xml yaml
            """
        #expect(
            engine.supportedLanguages().sorted() == expected.split(separator: " ").map(String.init))
    }
}
