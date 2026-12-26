import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine
@testable import VitrineRendering

/// A combining mark or variation selector joins the grapheme of the character before it, so
/// escaping and path checks have to compare scalars.
@Suite("Escaping around joining scalars")
struct ScalarEscapingTests {
    nonisolated static let marks = ["\u{0301}", "\u{FE0F}"]

    /// Code-unit search; `String.contains` compares graphemes.
    private func has(_ text: String, _ part: String) -> Bool {
        (text as NSString).range(of: part, options: .literal).location != NSNotFound
    }

    private func temporaryDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "escaping-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test(arguments: marks)
    func htmlEscapesEveryReservedCharacter(mark: String) {
        let input = "x&\(mark)<\(mark)>\(mark)\"\(mark)'\(mark)y"
        var config = SnapshotConfig(code: input, language: .swift)
        config.metadata.filename = input
        let html = HTMLExport.document(for: config, imageSource: input)

        let attribute = "x&amp;\(mark)&lt;\(mark)&gt;\(mark)&quot;\(mark)&#39;\(mark)y"
        let content = "x&amp;\(mark)&lt;\(mark)&gt;\(mark)\"\(mark)'\(mark)y"
        #expect(has(html, "src=\"\(attribute)\" alt=\"\(attribute)\""))
        #expect(has(html, "<title>\(content)</title>"))
        #expect(has(html, ">\(content)</code>"))
    }

    @Test func htmlEscapesAfterAPrependingScalar() {
        let config = SnapshotConfig(code: "\u{0600}<b>\u{0600}&", language: .swift)
        let html = HTMLExport.document(for: config, imageSource: "\u{0600}\"")

        #expect(has(html, ">\u{0600}&lt;b&gt;\u{0600}&amp;</code>"))
        #expect(has(html, "src=\"\u{0600}&quot;\""))
    }

    @Test(arguments: marks + ["\u{200D}"])
    func markdownEscapesLabelAndDestination(mark: String) {
        var config = SnapshotConfig(code: "a", language: .swift)
        config.metadata.filename = "a]\(mark)\u{0600}[b"
        let markdown = MarkdownExport.document(for: config, imageSource: "c >\(mark).png")

        #expect(has(markdown, "![a\\]\(mark)\u{0600}\\[b](<c \\>\(mark).png>)"))
    }

    @Test(arguments: marks)
    func shellQuotingClosesAroundAQuote(mark: String) {
        let quoted = CLIReproductionCommand.shellQuoted("a'\(mark)b\\\(mark)")

        #expect(Array(quoted.utf8) == Array("'a'\\''\(mark)b'\\\\'\(mark)'".utf8))
    }

    @Test(arguments: marks)
    func installCommandQuotesTheTargetPath(mark: String) {
        let command = CLIToolInstaller.terminalCommand(
            for: URL(fileURLWithPath: "/nowhere/a'\(mark)b/vitrine-cli"),
            into: URL(fileURLWithPath: "/nowhere/bin"))

        #expect(has(command, "a'\"'\"'\(mark)b"))
    }

    @Test(arguments: marks)
    func fileNamesKeepNoSeparator(mark: String) throws {
        #expect(!DiffSource.isValidPath("/\(mark)x"))
        #expect(!DiffSource.isValidPath("a/\(mark)/.."))

        var config = SnapshotConfig()
        config.metadata.filename = ".\(mark)a:\(mark)b\\\(mark)c.txt"
        let stem = SuggestedFilename.basename(for: config)
        #expect(!stem.utf8.contains { $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "\\") })
        #expect(stem.utf8.first != UInt8(ascii: "."))

        #expect(EmbeddedProject.strippingPath("/\(mark)a/b.swift") == "b.swift")
        #expect(EmbeddedProject.strippingPath("~/\(mark)a/b.swift") == "b.swift")
    }

    @Test(arguments: marks)
    func writersRejectASeparatorInAName(mark: String) throws {
        // Nested, so a write that leaves the folder still lands inside what gets removed.
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: "inner")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = "../\(mark)x"

        #expect(throws: (any Error).self) {
            try BatchOutputFiles.plan(filenames: [name], in: directory)
        }
        #expect(throws: DocumentationPackageWriter.WriteError.invalidName) {
            try DocumentationPackageWriter.writeSynchronously(
                DocumentationPackage(config: SnapshotConfig(), png: Data(), representations: []),
                parent: directory, name: name)
        }

        let nested = directory.appending(path: "a")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data().write(to: nested.appending(path: "\(mark)f.png"))
        let store = BackgroundImageStore(directory: directory)
        #expect(store.url(for: ImageReference(fileName: "a/\(mark)f.png")) == nil)

        try Data().write(to: directory.appending(path: "a\\\(mark)f.png"))
        #expect(store.url(for: ImageReference(fileName: "a\\\(mark)f.png")) == nil)
        #expect(throws: DocumentationPackageWriter.WriteError.invalidName) {
            try DocumentationPackageWriter.writeSynchronously(
                DocumentationPackage(config: SnapshotConfig(), png: Data(), representations: []),
                parent: directory, name: "a\\\(mark)b")
        }
    }
}
