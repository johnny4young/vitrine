import AppKit
import Foundation
import ImageIO
import Testing
import VitrineDomain
import VitrineRendering

@testable import VitrineCLICore

@MainActor
@Suite("CLI alternative text")
struct CLIAlternativeTextTests: CLITestSupport {
    @Test func optionUsesSharedValidationAndDoesNotDrawAHeader() throws {
        let options = try CLIArguments.parse([
            "render", "input.swift", "--out", "image.png", "--markdown-sidecar", "--alt-text",
            "  Description 👩🏽‍💻  ",
        ])
        let config = options.makeConfig(code: "print(42)", language: .swift)
        #expect(config.altText?.text == "Description 👩🏽‍💻")
        #expect(config.metadata.isEmpty)
        #expect(
            CLIOutputWriter.markdownSidecarContents(for: config, imageName: "image.png").contains(
                "![Description 👩🏽‍💻]"))
        #expect(
            CLIOutputWriter.htmlSidecarContents(for: config, imageName: "image.png").contains(
                "alt=\"Description 👩🏽‍💻\""))
    }

    @Test(arguments: [
        ["render", "input.swift", "--edit", "--alt-text", "Description"],
        ["terminal-capture", "input.log", "--copy", "--alt-text", "Description"],
        ["render", "input.swift", "--out", "image.pdf", "--alt-text", "Description"],
        ["render", "input.swift", "--out", "image.pdf", "--text-sidecar", "--alt-text", "x"],
        ["batch", "folder", "--out", "shots", "--alt-text", "Description"],
        [
            "render", "input.swift", "--out", "image.png", "--alt-text",
            String(repeating: "x", count: 1_025),
        ],
    ])
    func invalidCombinationsAndOversizeDescriptionsFail(_ arguments: [String]) {
        #expect(throws: CLIError.self) { try CLIArguments.parse(arguments) }
    }

    @Test(arguments: [
        ["render", "input.swift", "--out", "image.png", "--alt-text", "Description"],
        ["render", "input.swift", "--out", "image.heic", "--alt-text", "Description"],
        ["render", "input.swift", "--copy", "--alt-text", "Description"],
        ["render", "input.swift", "--out", "image.pdf", "--copy", "--alt-text", "Description"],
        ["render", "input.swift", "--out", "image.pdf", "--html-sidecar", "--alt-text", "x"],
        ["multi-size", "input.swift", "--out", "folder", "--alt-text", "Description"],
        ["batch", "folder", "--out", "shots", "--markdown-sidecar", "--alt-text", "x"],
    ])
    func anOutputThatCarriesTheDescriptionAcceptsIt(_ arguments: [String]) throws {
        #expect(try CLIArguments.parse(arguments).altText != nil)
    }

    @Test func aPDFHintOffersCopyOnlyWhereTheCommandTakesIt() {
        func message(_ arguments: [String]) -> String {
            do {
                _ = try CLIArguments.parse(arguments)
                return ""
            } catch { return String(describing: error) }
        }
        #expect(
            message(["render", "in.swift", "--out", "x.pdf", "--alt-text", "x"]).contains("--copy"))
        let multiSize = message([
            "multi-size", "in.swift", "--out", "dir", "--format", "pdf", "--alt-text", "x",
        ])
        #expect(multiSize.contains("--alt-text"))
        #expect(!multiSize.contains("--copy"))
    }

    @Test func theImageFileAndTheCopyCarryTheDescription() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = try writeInput("print(42)", named: "input.swift", in: directory)
        let output = directory.appendingPathComponent("image.png")
        let pasteboard = NSPasteboard(name: NSPasteboard.Name(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let options = try CLIArguments.parse([
            "render", input, "--out", output.path, "--copy", "--alt-text", "Prints the answer",
        ])
        _ = try CLIRenderer.run(options, pasteboard: pasteboard)
        func description(_ data: Data) -> String? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                    as? [CFString: Any],
                let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            else { return nil }
            return png[kCGImagePropertyPNGDescription] as? String
        }
        #expect(description(try Data(contentsOf: output)) == "Prints the answer")
        #expect(description(try #require(pasteboard.data(forType: .png))) == "Prints the answer")
    }

    @Test func allSidecarsUseSafeSourceAndExplicitAlternativeText() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = try writeInput(
            "safe\nPRIVATE_REDACTED_SENTINEL", named: "input.swift", in: directory)
        let output = directory.appendingPathComponent("image.png")
        let options = try CLIArguments.parse([
            "render", input, "--out", output.path, "--sidecars", "all", "--redact-lines", "2",
            "--alt-text", "Readable [description] <&>", "--json",
        ])
        let json = try CLIRenderer.run(options)
        #expect(json.contains("rendered"))
        for ext in ["txt", "md", "html"] {
            let text = try String(
                contentsOf: output.deletingPathExtension().appendingPathExtension(ext),
                encoding: .utf8)
            #expect(!text.contains("PRIVATE_REDACTED_SENTINEL"))
            #expect(text.contains("[redacted]"))
        }
        let sidecar = { (ext: String) in
            try String(
                contentsOf: output.deletingPathExtension().appendingPathExtension(ext),
                encoding: .utf8)
        }
        #expect(try sidecar("md").contains(#"![Readable \[description\] \<&\>]"#))
        #expect(try sidecar("html").contains(#"alt="Readable [description] &lt;&amp;&gt;""#))
    }
}
