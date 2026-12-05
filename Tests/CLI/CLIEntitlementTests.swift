import CryptoKit
import Foundation
import Testing
import VitrineDomain

@testable import VitrineCLICore

/// Offline CLI license verification and the compile-time boundary around local Debug unlocking.
@Suite("CLI entitlement")
struct CLIEntitlementTests: CLITestSupport {
    @Test func aSignatureValidTokenUnlocksAndTamperingIsRejected() throws {
        let key = Curve25519.Signing.PrivateKey()
        let verifier = LicenseVerifier(publicKey: key.publicKey)
        let token = try LicenseSigner.sign(
            LicenseToken(licenseID: "CLI-1", issuedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            with: key)

        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let tokenURL = dir.appendingPathComponent("pro.token")
        try token.write(to: tokenURL, atomically: true, encoding: .utf8)

        // A signature-valid token at the path unlocks, with no env bypass.
        #expect(
            CLIEntitlement.isProUnlocked(
                tokenURL: tokenURL, verifier: verifier, environment: [:]))

        // A tampered token is refused.
        try ("x." + token).write(to: tokenURL, atomically: true, encoding: .utf8)
        #expect(
            !CLIEntitlement.isProUnlocked(
                tokenURL: tokenURL, verifier: verifier, environment: [:]))

        // A token signed by a different key is refused by this verifier.
        try token.write(to: tokenURL, atomically: true, encoding: .utf8)
        let otherVerifier = LicenseVerifier(publicKey: Curve25519.Signing.PrivateKey().publicKey)
        #expect(
            !CLIEntitlement.isProUnlocked(
                tokenURL: tokenURL, verifier: otherVerifier, environment: [:]))
    }

    @Test func aMissingTokenIsLocked() throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("absent.token")
        #expect(!CLIEntitlement.isProUnlocked(tokenURL: url, environment: [:]))
    }

    #if DEBUG
        @Test func theDebugEnvBypassUnlocksLocally() throws {
            // VITRINE_PRO_UNLOCK=1 unlocks for local development even with no token —
            // Debug only, so a release CLI never has this path.
            let directory = try makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("absent.token")
            #expect(
                CLIEntitlement.isProUnlocked(
                    tokenURL: url, environment: ["VITRINE_PRO_UNLOCK": "1"]))
        }
    #endif

    /// Guardrail: the env bypass must be inside `#if DEBUG` so a release CLI can only be
    /// unlocked by a signature-valid token (mirrors the `DebugUnlockProvider` guard).
    @Test func theEnvBypassIsCompiledOutOfRelease() throws {
        let source = try String(
            contentsOf: repoFile("Vitrine", "CLI", "CLIEntitlement.swift"), encoding: .utf8)
        let lines = source.components(separatedBy: "\n")
        // Match the bypass *code* (the environment read), not the doc-comment mention
        // that precedes it — the comment carries no `#if` and would defeat the scan.
        let index = try #require(
            lines.firstIndex { $0.contains("environment[\"VITRINE_PRO_UNLOCK\"]") },
            "the env bypass should be present in the source")
        let nearestConditional = lines[..<index].last {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("#if")
        }
        #expect(
            nearestConditional?.contains("#if DEBUG") == true,
            "the CLI env bypass must be inside #if DEBUG so it never ships")
    }

    @Test func proRequiredReportsAClearMessageAndFailureExitCode() {
        #expect(
            CLIError.proRequired.message.contains(
                "vgrab, vpane, vitrine run, and render --edit are free"))
        #expect(CLIError.proRequired.exitCode == 1)
    }

    @Test func commandDefaultsKeepGeneralAutomationPro() throws {
        let free = try CLIArguments.parse([
            "terminal-capture", "capture.log", "--terminal-width", "120",
            "--filename", "vitrine · main", "--title", "$ make test", "--copy",
        ])
        #expect(free.command == .terminalCapture)
        #expect(!free.command.requiresPro)
        #expect(free.language == .terminal)

        #expect(CLIOptions.Command.allCases.filter { !$0.requiresPro } == [.terminalCapture])
        #expect(
            CLIOptions.Command.allCases.filter(\.requiresPro) == [
                .render, .multiSize, .batch, .steps,
            ])
    }

    @Test func freeTerminalCaptureNeverEvaluatesTheProUnlockCheck() throws {
        var checkCount = 0

        try CLIEntitlement.authorize(
            CLIOptions(command: .terminalCapture, inputPath: "capture.log", outputPath: "")
        ) {
            checkCount += 1
            return false
        }

        #expect(checkCount == 0)
    }

    @Test(arguments: CLIOptions.Command.allCases.filter(\.requiresPro))
    func everyAdvancedCommandRequiresProAndChecksOnlyOnce(_ command: CLIOptions.Command) throws {
        var lockedCheckCount = 0
        #expect(throws: CLIError.proRequired) {
            try CLIEntitlement.authorize(
                CLIOptions(command: command, inputPath: "input", outputPath: "output")
            ) {
                lockedCheckCount += 1
                return false
            }
        }
        #expect(lockedCheckCount == 1)

        var unlockedCheckCount = 0
        try CLIEntitlement.authorize(
            CLIOptions(command: command, inputPath: "input", outputPath: "output")
        ) {
            unlockedCheckCount += 1
            return true
        }
        #expect(unlockedCheckCount == 1)
    }

    @Test(arguments: [
        ["render", "input.swift", "--edit"],
        ["render", "--stdin", "--edit"],
        ["render", "--git-staged", "--edit"],
        ["render", "--git-diff", "HEAD~1..HEAD", "--edit"],
        ["terminal-capture", "capture.log", "--edit"],
    ])
    func editorHandoffNeverEvaluatesPro(_ arguments: [String]) throws {
        let options = try CLIArguments.parse(arguments)
        var checks = 0
        try CLIEntitlement.authorize(options) {
            checks += 1
            return false
        }
        #expect(checks == 0)
    }

    @Test(arguments: [
        ["--copy"], ["--out", "image.png"], ["--text-sidecar"],
        ["--markdown-sidecar"], ["--html-sidecar"],
    ])
    func handoffCannotAuthorizeAnOutput(_ flags: [String]) {
        #expect(throws: CLIError.incompatibleOptions("Cannot combine --edit with \(flags[0]).")) {
            try CLIArguments.parse(["render", "input.swift", "--edit"] + flags)
        }
    }

    @Test(arguments: [
        ["render", "input.swift", "--copy"],
        ["render", "input.swift", "--out", "image.png"],
        ["multi-size", "input.swift", "--out", "images"],
        ["batch", "inputs", "--out", "images"],
    ])
    func outputOperationsRemainLocked(_ arguments: [String]) throws {
        let options = try CLIArguments.parse(arguments)
        #expect(throws: CLIError.proRequired) {
            try CLIEntitlement.authorize(options) { false }
        }
    }

    @Test(arguments: [
        ["--diff-bands"], ["--no-diff-bands"], ["--diff-stats"], ["--no-diff-stats"],
        ["--diff-context", "1"], ["--diff-view", "split"], ["--diff-word-marks"],
        ["--diff-hunks", "2"], ["--diff-line-numbers", "both"],
    ])
    func explicitGitRenderStylesStillRejectHandoff(_ flags: [String]) {
        #expect(
            throws: CLIError.incompatibleOptions(
                "Cannot combine --edit with render-only style options.")
        ) {
            try CLIArguments.parse(["render", "--git-staged", "--edit"] + flags)
        }
    }

    @Test func executableAuthorizesBeforeInitializingAppKit() throws {
        let source = try String(
            contentsOf: repoFile("VitrineCLI", "CLICommandLine.swift"), encoding: .utf8)
        let authorization = try #require(
            source.range(of: "try CLIEntitlement.authorize(options)"))
        let appInitialization = try #require(source.range(of: "NSApplication.shared"))

        #expect(authorization.lowerBound < appInitialization.lowerBound)
        #expect(!source.contains("options.command.requiresPro"))
    }
}
