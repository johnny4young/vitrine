import Foundation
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
                "dockerfile": header.1, "elixir": header.1, "haskell": header.1,
                "mojolicious": header.1, "scala": header.1,
                "dart": held.1, "java": held.1, "python": held.1, "swift": held.1,
            ])
        #expect(script.contains("\nVERSION=\"\(version)\""))
        #expect(bundle.hasSuffix(try text("scripts/highlightjs-patch.js")))
        #expect(try text("docs/ARCHITECTURE.md").contains("`Highlight.js` \(version)"))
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
