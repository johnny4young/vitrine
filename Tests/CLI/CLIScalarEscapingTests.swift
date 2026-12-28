import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import VitrineCLICore

@Suite("CLI checks around joining scalars")
struct CLIScalarEscapingTests {
    nonisolated static let marks = ["\u{0301}", "\u{FE0F}"]

    @Test(arguments: marks)
    func runHeaderMasksAValueThatStartsWithAJoiningScalar(mark: String) {
        let value = "\(mark)abc123"
        for arguments in [
            ["x", "--token=\(value)"], ["x", "https://h/?token=\(value)"],
            ["x", "-H", "Authorization:\(value)"], ["x", "-u", "me:\(value)"],
            ["x", "-p\(value)"],
        ] {
            #expect(
                Data(CLIRunHeader.command(arguments).utf8).range(of: Data("abc123".utf8)) == nil)
        }
    }

    @Test(arguments: marks)
    func stagedFileNameKeepsNoSeparator(mark: String) {
        let name = CLIMCPCommand.sanitizedFilename("../\(mark)x")
        #expect(name?.utf8.contains(UInt8(ascii: "/")) == false)
    }

    nonisolated static let joiners = ["\u{0301}", "\u{FE0F}", "\u{200D}", "\u{0600}"]

    private func has(_ text: String, _ part: String) -> Bool {
        Data(text.utf8).range(of: Data(part.utf8)) != nil
    }

    @Test(arguments: joiners)
    func runHeaderMasksACredentialBesideAJoiningScalar(mark: String) {
        for arguments in [
            ["x", "https://h/?a=1&\(mark)token=abc123"], ["x", "https://h/?\(mark)token=abc123"],
            ["x", "https://h/#\(mark)access_token=abc123"], ["x", "--token\(mark)=abc123"],
            ["x", "--token\(mark)", "abc123"], ["x", "https://h/?token\(mark)=abc123"],
            ["curl", "-H", "X-Api-Key\(mark): abc123"], ["x", "https:/\(mark)/me:abc123@host/"],
        ] {
            #expect(!has(CLIRunHeader.command(arguments), "abc123"), "\(arguments)")
        }
    }

    @Test(arguments: joiners)
    func runHeaderShowsAHarmlessWordAsTyped(mark: String) {
        for argument in ["fix:\(mark)x", "note:\(mark)ok", "-u\u{0308}ber", "a=\(mark)b"] {
            let header = CLIRunHeader.command(["git", argument])

            #expect(has(header, argument))
            #expect(!header.contains(CLIRunHeader.mask))
        }
    }

    @Test(arguments: joiners)
    func copiedCommandCarriesOnlyTheLeaf(mark: String) {
        var style = SnapshotConfig()
        style.metadata = SnapshotMetadata(filename: "/Users/alice/\(mark)a.swift")
        let outcome = CLIReproductionCommand(
            style: style, destinationPresetID: nil, scale: SettingsDefaults.exportScale,
            format: .png, profile: .fallback, watermark: nil
        ).outcome()

        guard case .command(let line) = outcome else {
            Issue.record("Expected a command")
            return
        }
        #expect(has(line, "\(mark)a.swift"))
        #expect(!has(line, "alice"))
    }

    @Test(arguments: ["--manifest", "--skipped-report"])
    func batchReportCannotReplaceAnInputNamedWithAJoiningScalar(flag: String) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("escaping-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("input", isDirectory: true)
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        try Data("let a = 1\n".utf8).write(to: input.appendingPathComponent("A.swift"))
        let report = input.appendingPathComponent("\u{0301}notes.json")
        try Data("keep".utf8).write(to: report)
        let options = try CLIArguments.parse([
            "batch", input.path, "--out", root.appendingPathComponent("output").path, flag,
            report.path,
        ])

        #expect(throws: CLIError.self) { try CLIRenderer.runBatch(options) }
        #expect(try Data(contentsOf: report) == Data("keep".utf8))
    }

    @Test func runHeaderMasksAWebhookAfterAKeycap() {
        let token = "Zq8sLm2V" + "x9Rt4Kp7" + "Wn3BqQ12"
        let url = "https://hooks.slack.com/services/T0123456789/B0123456789/" + token

        let header = CLIRunHeader.command(["curl", "1\u{FE0F}\u{20E3}" + url])

        #expect(!has(header, token))
    }

    @Test(arguments: [
        ("https://h/?token=abc123&q=हिन्दी", "q=हिन्दी"),
        ("https://me:abc123@h/cafe\u{0301}", "cafe\u{0301}"),
        ("https://h/?token=abc123&by=👨\u{200D}👩\u{200D}👧", "👨\u{200D}👩\u{200D}👧"),
    ])
    func runHeaderKeepsTheRestOfAMaskedWordAsTyped(argument: String, kept: String) {
        let header = CLIRunHeader.command(["x", argument])

        #expect(has(header, kept))
        #expect(!has(header, "abc123"))
    }

    @Test func runHeaderShowsDecomposedProseAsTyped() {
        let prose = "password: Überprüfungsprozessen".decomposedStringWithCanonicalMapping

        #expect(has(CLIRunHeader.command(["git", prose]), prose))
    }

    /// Reading a name past its accent must not uncover what the word as typed hides.
    @Test(arguments: [("-H", "", " to\u{0301}ken: abc"), ("x", "", ".toke\u{0301}n=abc")])
    func runHeaderHidesATokenBesideAnAccentedName(flag: String, head: String, tail: String) {
        let token = "gh" + "p_" + String(repeating: "x", count: 36)

        let header = CLIRunHeader.command(["curl", flag, head + token + tail])

        #expect(!has(header, token))
    }

    @Test(arguments: ["toke\u{0301}n=abc123", "https://h/?toke\u{0301}n=abc123"])
    func runHeaderStillHidesTheValueOfAnAccentedName(argument: String) {
        #expect(!has(CLIRunHeader.command(["x", argument]), "abc123"))
    }

    /// A value that reads as a secret only past a joiner must not narrow the word's mask.
    @Test func runHeaderKeepsTheWholeWordMaskOfAToken() {
        let token = "gh" + "p_" + String(repeating: "x", count: 36)
        let argument = token + "=API_TOKEN\u{FE0F}=hunter2" + "correcthorse99"

        #expect(!has(CLIRunHeader.command(["x", argument]), token))
    }
}
