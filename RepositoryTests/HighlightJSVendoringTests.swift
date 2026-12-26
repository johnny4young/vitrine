import Foundation
import JavaScriptCore
import Testing

@Suite("Vendored Highlight.js")
struct HighlightJSVendoringTests {
    @Test func bundleScriptAndDocsNameOneVersion() throws {
        let bundle = try text("VitrineRendering/Resources/HighlightJS/highlight.min.js")
        let header = try #require(bundle.firstMatch(of: #/Highlight\.js v([0-9.]+) /#))
        let version = String(header.1)
        let script = try text("scripts/vendor-highlightjs.sh")
        let held = try #require(script.firstMatch(of: #/\nHELD_VERSION="([0-9.]+)"/#))
        let grammars = bundle.matches(
            of: #/`([a-z]+)` grammar compiled for Highlight\.js ([0-9.]+) /#)
        let versions = Dictionary(uniqueKeysWithValues: grammars.map { ($0.1, $0.2) })
        #expect(
            versions == [
                "dockerfile": header.1, "elixir": header.1, "erlang": header.1,
                "handlebars": header.1, "haskell": header.1, "mojolicious": header.1,
                "nginx": header.1, "scala": header.1, "vim": header.1,
                "dart": held.1, "java": held.1, "python": held.1, "ruby": held.1,
                "swift": held.1, "xml": held.1,
            ])
        #expect(script.contains("\nVERSION=\"\(version)\""))
        #expect(bundle.hasSuffix(try text("scripts/highlightjs-patch.js")))
        #expect(try text("docs/ARCHITECTURE.md").contains("`Highlight.js` \(version)"))
    }

    /// Without its rule, the patch would leave the slow grammar in place and nobody would notice.
    @Test func patchStopsWhenARuleItReplacesIsMissing() throws {
        let bundle = try text("VitrineRendering/Resources/HighlightJS/highlight.min.js")
        let patch = try text("scripts/highlightjs-patch.js")
        for (change, error) in [
            ("", nil),
            ("hljs.getLanguage('ruby').contains = [];", "ruby has no rule"),
            ("hljs.getLanguage('xml').contains = [];", "xml has no rule"),
            ("hljs.getLanguage('csharp').contains = [];", "csharp has no rule"),
            ("hljs.getLanguage('cpp').contains = [];", "cpp has no rule"),
            ("hljs.getLanguage('typescript').contains = [];", "typescript has no rule"),
            ("hljs.getLanguage('nginx').contains = [];", "nginx has no rule"),
            ("hljs.getLanguage('erlang').contains = [];", "erlang has no rule"),
            ("hljs.COMMENT = () => ({ contains: [] });", "comments have no rule"),
            (
                "hljs.getLanguage('xml').contains.find((mode) => mode.starts).starts = {};",
                "style changed"
            ),
        ] as [(String, String?)] {
            let context = try #require(JSContext())
            context.evaluateScript(String(bundle.dropLast(patch.count)) + change + patch)
            let thrown = context.exception?.toString()
            #expect(error.map { thrown?.contains($0) == true } ?? (thrown == nil), "\(change)")
        }
    }

    /// The bundle is committed, so only the scheduled check compares its bytes with npm.
    @Test func freshnessCheckCoversHighlightJS() throws {
        let checker = try text("scripts/check-dependency-freshness.sh")
        #expect(checker.contains("\ncheck_highlightjs\n"))
        #expect(checker.contains("scripts/vendor-highlightjs.sh\" --check"))
    }

    private func text(_ path: String) throws -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }
}
