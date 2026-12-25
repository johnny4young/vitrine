import Foundation
import Testing

@Suite("Vendored Highlight.js")
struct HighlightJSVendoringTests {
    @Test func bundleScriptAndDocsNameOneVersion() throws {
        let bundle = try text("VitrineRendering/Resources/HighlightJS/highlight.min.js")
        let header = try #require(bundle.firstMatch(of: #/Highlight\.js v([0-9.]+) /#))
        let version = String(header.1)
        let grammars = bundle.matches(of: #/grammar compiled for Highlight\.js ([0-9.]+) /#)
        #expect(grammars.count == 6)
        #expect(grammars.allSatisfy { $0.1 == version })
        #expect(try text("scripts/vendor-highlightjs.sh").contains("VERSION=\"\(version)\""))
        #expect(try text("docs/ARCHITECTURE.md").contains("`Highlight.js` \(version)"))
    }

    @Test func freshnessCheckCoversHighlightJS() throws {
        #expect(try text("scripts/check-dependency-freshness.sh").contains("\ncheck_highlightjs\n"))
    }

    private func text(_ path: String) throws -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }
}
