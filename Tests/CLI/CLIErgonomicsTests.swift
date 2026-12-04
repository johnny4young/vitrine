import Foundation
import Testing
import VitrineDomain

@testable import VitrineCLICore

@MainActor
@Suite("CLI ergonomics, scoped help, and editor handoff")
struct CLIErgonomicsTests {
    @Test func compactErrorHintIsShortAndNamesTheSubcommand() {
        for command in ["render", "multi-size", "batch", "steps", "terminal-capture", "run"] {
            let hint = CLIUsage.compactErrorHint(for: command)
            let lines = hint.split(separator: "\n", omittingEmptySubsequences: false)
            #expect(lines.count == 2, "\(command)")
            #expect(hint.contains("vitrine \(command) --help"))
        }
        let fallback = CLIUsage.compactErrorHint(for: "unknown-cmd")
        #expect(fallback.split(separator: "\n").count == 2)
        #expect(fallback.contains("vitrine --help"))
    }

    @Test func subcommandHelpScopesOptionsToEachCommand() {
        let terminalHelp = CLIUsage.text(for: .terminalCapture)
        #expect(terminalHelp.contains("--terminal-width"))
        #expect(terminalHelp.contains("--redact-secrets"))
        #expect(!terminalHelp.contains("--recursive"))
        #expect(!terminalHelp.contains("--presets"))

        let renderHelp = CLIUsage.text(for: .render)
        #expect(renderHelp.contains("--copy"))
        #expect(renderHelp.contains("--git-diff"))
        #expect(!renderHelp.contains("--recursive"))
        #expect(!renderHelp.contains("--presets"))

        let batchHelp = CLIUsage.text(for: .batch)
        #expect(batchHelp.contains("--recursive"))
        #expect(!batchHelp.contains("--stdin"))
        #expect(!batchHelp.contains("--presets"))

        let multiHelp = CLIUsage.text(for: .multiSize)
        #expect(multiHelp.contains("--presets"))
        #expect(!multiHelp.contains("--recursive"))
        #expect(!multiHelp.contains("--copy"))
    }

    @Test func globalUsageAdvertisesCopyOnFileImageAndGitDiffModes() {
        #expect(CLIUsage.text.contains("vitrine render <input-file> (--out <image> | --copy)"))
        #expect(
            CLIUsage.text.contains("vitrine render --image <input-image> (--out <image> | --copy)"))
        #expect(CLIUsage.text.contains("vitrine render --git-diff <revision-range>"))
        #expect(CLIUsage.text.contains("(--out <image> | --copy)"))
        #expect(CLIUsage.text.contains("`vgrab`, `vpane`, and `vitrine run`"))
    }

    @Test func gitDiffSizeErrorsSuggestActionableNarrowingFlags() {
        let tooLarge = CLIError.gitDiffTooLarge.message
        #expect(tooLarge.contains("--git-path"))
        #expect(tooLarge.contains("--git-context"))

        let renderLarge = CLIError.gitDiffRenderTooLarge.message
        #expect(renderLarge.contains("--git-path"))
        #expect(renderLarge.contains("--diff-hunks"))
        #expect(renderLarge.contains("--diff-context"))
        #expect(!CLIError.gitDiffRenderTooLarge.isUsageError)
        #expect(CLIError.gitDiffRenderTooLarge.exitCode == 1)
    }

    @Test func editorHandoffRoundTripsOptionalHeaderAndRejectsControlCharacters() throws {
        let payload = EditorHandoff.Payload(
            content: "ok\n",
            language: .terminal,
            columns: 100,
            filename: "vitrine · main",
            title: "$ swift test")
        let url = try #require(EditorHandoff.stage(payload))
        let consumed = try #require(EditorHandoff.consume(url: url))
        #expect(consumed == payload)

        // Control characters (including C1 and line separators) are rejected, while long
        // outbound headers truncate within the UTF-8 byte budget so they still survive round-trip.
        let unsafe = EditorHandoff.Payload(
            content: "ok\n",
            language: .terminal,
            filename: "bad\u{2028}line",
            title: String(repeating: "x", count: 600))
        let unsafeURL = try #require(EditorHandoff.stage(unsafe))
        let sanitized = try #require(EditorHandoff.consume(url: unsafeURL))
        #expect(sanitized.filename == nil)
        let truncatedTitle = try #require(sanitized.title)
        #expect(truncatedTitle.hasSuffix("…"))
        #expect(truncatedTitle.utf8.count <= 512)
    }
}
