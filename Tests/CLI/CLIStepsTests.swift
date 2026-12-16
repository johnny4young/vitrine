import AVFoundation
import Foundation
import ImageIO
import Testing
import VitrineDomain
import VitrineRendering

@testable import VitrineCLICore

/// `vitrine steps`: the parser's contract and the videos it writes.
@MainActor
@Suite("CLI steps video")
struct CLIStepsTests: CLITestSupport {
    private static let first = "let greeting = \"hello\"\n"
    private static let second = "let greeting = \"hello, world\"\nprint(greeting)\n"

    /// Small type and padding keep the frames, and so the encode, cheap.
    private static let fast = ["--font-size", "10", "--padding", "16", "--scale", "1"]

    private func parse(_ arguments: [String]) throws -> CLIOptions {
        try CLIArguments.parse(["steps"] + arguments)
    }

    private func writeSteps(in directory: URL) throws -> [String] {
        [
            try writeInput(Self.first, named: "One.swift", in: directory),
            try writeInput(Self.second, named: "Two.swift", in: directory),
        ]
    }

    // MARK: - Parsing

    @Test func twoStepFilesParseWithTheDefaults() throws {
        let options = try parse(["a.swift", "b.swift", "--out", "demo.MP4"])
        #expect(options.command == .steps)
        #expect(options.stepInputPaths == ["a.swift", "b.swift"])
        #expect(options.inputPath == "a.swift")
        #expect(options.stepVideoFormat == .mp4)
        #expect(options.stepTransition == .morph)
        #expect(options.stepDurations.isEmpty)
        #expect(options.sourceFileURLs.map(\.lastPathComponent) == ["a.swift", "b.swift"])
    }

    @Test func gifExtensionAndFadeTransitionParse() throws {
        let options = try parse([
            "a.swift", "b.swift", "c.swift", "--out", "demo.gif", "--transition", "fade",
            "--theme", "dracula", "--preset", "opengraph", "--line-numbers",
        ])
        #expect(options.stepVideoFormat == .gif)
        #expect(options.stepTransition == .fade)
        #expect(options.stepInputPaths.count == 3)
        #expect(options.themeID == "dracula")
    }

    @Test func stepFileCountIsBounded() {
        #expect(
            throws: CLIError.incompatibleOptions(
                "steps needs at least two step files, one per step in order.")
        ) {
            try parse(["a.swift", "--out", "demo.mp4"])
        }
        let limit = CodeStepTimeline.stepLimit
        let files = (0...limit).map { "step\($0).swift" }
        #expect(
            throws: CLIError.incompatibleOptions(
                "steps takes at most \(limit) step files; got \(limit + 1).")
        ) {
            try parse(files + ["--out", "demo.mp4"])
        }
        #expect(throws: Never.self) {
            try parse(Array(files.dropLast()) + ["--out", "demo.mp4"])
        }
    }

    @Test(arguments: ["demo.png", "demo.mov", "demo"])
    func outputMustBeAVideo(_ output: String) {
        #expect(
            throws: CLIError.incompatibleOptions(
                "steps writes a video: --out must end in .mp4 or .gif.")
        ) {
            try parse(["a.swift", "b.swift", "--out", output])
        }
    }

    @Test func outputIsRequired() {
        #expect(throws: CLIError.missingRequired("--out output path")) {
            try parse(["a.swift", "b.swift"])
        }
    }

    @Test func oneDurationHoldsEveryStepAndSeveralMapInOrder() throws {
        let single = try parse([
            "a.swift", "b.swift", "c.swift", "--out", "demo.mp4", "--step-duration", "2",
        ])
        #expect(single.stepDurations == [2, 2, 2])

        let each = try parse([
            "a.swift", "b.swift", "--out", "demo.mp4",
            "--step-duration", "0.5", "--step-duration", "10",
        ])
        #expect(each.stepDurations == [0.5, 10])
    }

    @Test(arguments: [3, 4])
    func durationCountMustMatchTheSteps(_ count: Int) {
        let durations = (0..<count).flatMap { _ in ["--step-duration", "1"] }
        let files = count == 3 ? ["a.swift", "b.swift"] : ["a.swift", "b.swift", "c.swift"]
        #expect(
            throws: CLIError.incompatibleOptions(
                "--step-duration was given \(count) times for \(files.count) steps; "
                    + "give it once, or once per step.")
        ) {
            try parse(files + ["--out", "demo.mp4"] + durations)
        }
    }

    @Test(arguments: ["0.4", "10.1", "-1", "nan", "inf", "soon"])
    func durationOutsideTheHoldRangeIsRefused(_ raw: String) {
        #expect(throws: CLIError.invalidValue(flag: "--step-duration", value: raw)) {
            try parse(["a.swift", "b.swift", "--out", "demo.mp4", "--step-duration", raw])
        }
    }

    @Test func unknownTransitionIsRefused() {
        #expect(throws: CLIError.invalidValue(flag: "--transition", value: "wipe")) {
            try parse(["a.swift", "b.swift", "--out", "demo.mp4", "--transition", "wipe"])
        }
    }

    @Test(arguments: [
        ["--redact-secrets"], ["--redact-lines", "1"], ["--blur-box", "0.1,0.1,0.5,0.5"],
        ["--image", "photo.png"], ["--copy"], ["--edit"], ["--format", "png"], ["--stdin"],
        ["--git-staged"], ["--git-diff", "HEAD"], ["--presets", "all"],
        ["--focal-point", "0.5,0.5"], ["--terminal-width", "80"], ["--text-sidecar"],
        ["--transparent"], ["--lines", "1-2"], ["--recursive"], ["--clipboard-path"],
    ])
    func optionsAVideoCannotHonorAreRefused(_ flags: [String]) {
        #expect(throws: CLIError.incompatibleOptions("Cannot combine steps with \(flags[0]).")) {
            try parse(["a.swift", "b.swift", "--out", "demo.mp4"] + flags)
        }
    }

    @Test func terminalLanguageIsRefused() {
        #expect(throws: CLIError.incompatibleOptions("steps does not animate terminal output.")) {
            try parse(["a.log", "b.log", "--out", "demo.mp4", "--language", "terminal"])
        }
    }

    @Test(arguments: ["render", "multi-size", "batch"])
    func stepOptionsBelongToStepsOnly(_ command: String) {
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine \(command) with --step-duration.")
        ) {
            try CLIArguments.parse([command, "input", "--out", "output", "--step-duration", "1"])
        }
    }

    @Test func helpListsStepOptionsAndLeavesOutWhatStepsRefuses() {
        let help = CLIUsage.text(for: .steps)
        #expect(help.contains("vitrine steps <step-file> <step-file>"))
        #expect(help.contains("--step-duration"))
        #expect(help.contains("--transition"))
        #expect(help.contains("--theme"))
        for refused in ["--redact-secrets", "--copy", "--stdin", "--format <", "--blur-box"] {
            #expect(!help.contains(refused), "\(refused)")
        }
        #expect(!CLIUsage.text(for: .render).contains("--step-duration"))
        #expect(CLIUsage.text.contains("vitrine steps <step-file>"))
    }

    // MARK: - Entitlement

    @Test func stepsRequiresPro() throws {
        let options = try parse(["a.swift", "b.swift", "--out", "demo.mp4"])
        #expect(options.command.requiresPro)
        #expect(throws: CLIError.proRequired) {
            try CLIEntitlement.authorize(options) { false }
        }
        try CLIEntitlement.authorize(options) { true }
    }

    // MARK: - Rendering

    @Test func rendersAnMP4OfTheTimelineLength() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("demo.mp4")
        let options = try parse(
            try writeSteps(in: directory)
                + [
                    "--out", output.path, "--json",
                    "--step-duration", "0.5", "--step-duration", "0.7",
                ] + Self.fast)

        let summary = try await CLIRenderer.runSteps(options)

        let size = try #require(
            try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int)
        #expect(size > 0)
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration).seconds
        let expected = 0.5 + CodeStepTimeline.transition + 0.7
        #expect(abs(duration - expected) < 0.1)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let natural = try await track.load(.naturalSize)

        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(summary.utf8)) as? [String: Any])
        #expect(json["command"] as? String == "steps")
        #expect(json["status"] as? String == "rendered")
        #expect(json["output"] as? String == output.path)
        #expect(json["format"] as? String == "mp4")
        #expect(json["steps"] as? Int == 2)
        #expect(json["framesPerSecond"] as? Int == 30)
        #expect(json["durationSeconds"] as? Double == 1.8)
        #expect(json["width"] as? Int == Int(natural.width))
        #expect(json["height"] as? Int == Int(natural.height))
    }

    @Test func rendersAnAnimatedGIFWithAFade() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("demo.gif")
        let options = try parse(
            try writeSteps(in: directory)
                + ["--out", output.path, "--step-duration", "0.5", "--transition", "fade"]
                + Self.fast)

        let summary = try await CLIRenderer.runSteps(options)

        #expect(summary.hasPrefix("Rendered \(output.path) ("))
        #expect(summary.hasSuffix("2 steps, 1.6 s)"))
        let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
        #expect(CGImageSourceGetCount(source) > 2)
    }

    @Test func aStepWithASecretWritesNothing() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Assembled at run time so no secret-shaped literal is committed.
        let key = "AKIA" + String(repeating: "Q", count: 16)
        let clean = try writeInput(Self.first, named: "One.swift", in: directory)
        let leaking = try writeInput(
            "let accessKey = \"\(key)\"\n", named: "Two.swift", in: directory)
        let output = directory.appendingPathComponent("demo.mp4")
        let options = try parse([clean, leaking, "--out", output.path] + Self.fast)

        let expected = CLIError.stepHasSecret(step: 2, path: leaking)
        await #expect(throws: expected) {
            try await CLIRenderer.runSteps(options)
        }
        #expect(expected.message.hasPrefix("Step 2 (\"\(leaking)\")"))
        #expect(!expected.message.contains(key))
        #expect(!expected.isUsageError)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    /// What `steps` warns about, rendering for real so the notice stays wired to the command.
    private func warnings(
        _ sources: [String], arguments: [String] = []
    ) async throws -> [String] {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = try sources.enumerated().map {
            try writeInput($1, named: "Part\($0 + 1).swift", in: directory)
        }
        let output = directory.appendingPathComponent("demo.gif")
        var warnings: [String] = []
        try await CLIRenderer.runSteps(
            try parse(
                files + ["--out", output.path, "--step-duration", "0.5"] + Self.fast + arguments),
            warn: { warnings.append($0) })
        #expect(FileManager.default.fileExists(atPath: output.path))
        return warnings
    }

    @Test func cleanStepsWarnAboutNothing() async throws {
        #expect(try await warnings([Self.first, Self.second]).isEmpty)
    }

    @Test func personalDataInALaterStepNamesThatFile() async throws {
        let email = "ana" + "@" + "studio.dev"
        let warnings = try await warnings([Self.first, "let a = 1\nlet to = \"\(email)\"\n"])
        #expect(
            warnings == [
                "vitrine: warning: step 2 (Part2.swift): possible secrets or personal data at "
                    + "line 2 (email-address); output unchanged\n"
            ])
    }

    @Test func aTokenInTheWindowTitleIsReportedOnceBesideTheSteps() async throws {
        let email = "ana" + "@" + "studio.dev"
        let token = "gh" + "p_" + String(repeating: "x", count: 36)
        let warnings = try await warnings(
            ["let to = \"\(email)\"\n", "let cc = \"\(email)\"\n"],
            arguments: ["--window-title", token])
        #expect(
            warnings == [
                "vitrine: warning: step 1 (Part1.swift): possible secrets or personal data at "
                    + "line 1 (email-address); output unchanged\n",
                "vitrine: warning: step 2 (Part2.swift): possible secrets or personal data at "
                    + "line 1 (email-address); output unchanged\n",
                "vitrine: warning: possible secrets at header or annotation text (github-token); "
                    + "output unchanged\n",
            ])
    }

    @Test func noOverwriteKeepsAnExistingVideo() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("demo.gif")
        let original = Data("an earlier export".utf8)
        try original.write(to: output)
        let steps = try writeSteps(in: directory)
        let arguments = steps + ["--out", output.path, "--step-duration", "0.5"] + Self.fast

        await #expect(throws: CLIError.outputExists(path: output.path)) {
            try await CLIRenderer.runSteps(try parse(arguments + ["--no-overwrite"]))
        }
        #expect(try Data(contentsOf: output) == original)

        try await CLIRenderer.runSteps(try parse(arguments))
        #expect(try Data(contentsOf: output) != original)
    }

    @Test func outputCannotReplaceAStepFile() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try writeInput(Self.first, named: "one.gif", in: directory)
        let second = try writeInput(Self.second, named: "two.gif", in: directory)
        let options = try parse([first, second, "--out", second, "--language", "swift"])

        await #expect(throws: CLIError.self) {
            try await CLIRenderer.runSteps(options)
        }
        #expect(try String(contentsOfFile: second, encoding: .utf8) == Self.second)
    }

    @Test func anEmptyStepIsRefused() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try writeInput(Self.first, named: "One.swift", in: directory)
        let blank = try writeInput("  \n", named: "Two.swift", in: directory)
        let output = directory.appendingPathComponent("demo.mp4")

        await #expect(throws: CLIError.inputEmpty(path: blank)) {
            try await CLIRenderer.runSteps(try parse([first, blank, "--out", output.path]))
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    // MARK: - Cast recordings

    @Test func castOptionsValidateAgainstStepFilesAndIdleLimitBounds() throws {
        let parsed = try parse(["--cast", "session.cast", "--out", "demo.mp4", "--idle-limit", "2"])
        #expect(parsed.castInputPath == "session.cast")
        #expect(parsed.castIdleLimit == 2.0)

        #expect(throws: CLIError.incompatibleOptions("--idle-limit requires --cast.")) {
            try parse(["a.swift", "b.swift", "--out", "demo.mp4", "--idle-limit", "2"])
        }
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine --cast with step input files.")
        ) {
            try parse(["--cast", "session.cast", "a.swift", "--out", "demo.mp4"])
        }
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine --cast with --step-duration.")
        ) {
            try parse(["--cast", "session.cast", "--out", "demo.mp4", "--step-duration", "2"])
        }
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine --cast with --transition.")
        ) {
            try parse(["--cast", "session.cast", "--out", "demo.mp4", "--transition", "fade"])
        }
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine --cast with --language.")
        ) {
            try parse(["--cast", "session.cast", "--out", "demo.mp4", "--language", "swift"])
        }
        #expect(
            throws: CLIError.incompatibleOptions("Cannot combine --cast with --format-code.")
        ) {
            try parse(["--cast", "session.cast", "--out", "demo.mp4", "--format-code"])
        }
        #expect(throws: CLIError.invalidValue(flag: "--idle-limit", value: "0")) {
            try parse(["--cast", "session.cast", "--out", "demo.mp4", "--idle-limit", "0"])
        }
        #expect(CLIUsage.text(for: .steps).contains("--cast"))
        #expect(CLIUsage.text(for: .steps).contains("--idle-limit"))
    }

    @Test func castCLIExportHonorsIdleLimitAndRedactsSecrets() async throws {
        let directory = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let token = "gh" + "p_" + String(repeating: "R", count: 36)
        let cast = """
            {"version": 2, "width": 80, "height": 24}
            [0.0, "o", "$ echo \(token)\\r\\n"]
            [6.0, "o", "done alice@company.dev\\r\\n"]
            """
        let input = try writeInput(cast, named: "session.cast", in: directory)
        let uncappedOut = directory.appendingPathComponent("uncapped.gif")
        let cappedOut = directory.appendingPathComponent("capped.gif")
        let humanOut = directory.appendingPathComponent("human.gif")

        let uncappedJSON = try await CLIRenderer.runSteps(
            try parse(["--cast", input, "--out", uncappedOut.path, "--json"] + Self.fast))
        var warnings: [String] = []
        let cappedJSON = try await CLIRenderer.runSteps(
            try parse(
                ["--cast", input, "--out", cappedOut.path, "--idle-limit", "2", "--json"]
                    + Self.fast),
            warn: { warnings.append($0) })
        let humanSummary = try await CLIRenderer.runSteps(
            try parse(
                ["--cast", input, "--out", humanOut.path, "--idle-limit", "1"] + Self.fast))

        struct Summary: Decodable {
            let durationSeconds: Double
            let steps: Int
        }
        let uncapped = try JSONDecoder().decode(Summary.self, from: Data(uncappedJSON.utf8))
        let capped = try JSONDecoder().decode(Summary.self, from: Data(cappedJSON.utf8))

        #expect(FileManager.default.fileExists(atPath: uncappedOut.path))
        #expect(FileManager.default.fileExists(atPath: cappedOut.path))
        #expect(humanSummary.contains("frames"))
        #expect(warnings.count == 1)
        #expect(warnings[0].contains("email-address"))
        #expect(uncapped.durationSeconds >= 6.0)
        #expect(capped.durationSeconds <= 3.0)
        #expect(capped.durationSeconds < uncapped.durationSeconds)

        // Invalid cast file is rejected cleanly.
        let invalid = try writeInput("not a cast", named: "bad.cast", in: directory)
        let badOut = directory.appendingPathComponent("bad.gif")
        await #expect(
            throws: CLIError.incompatibleOptions(
                "steps --cast requires a valid asciinema v2 or v3 .cast recording.")
        ) {
            try await CLIRenderer.runSteps(try parse(["--cast", invalid, "--out", badOut.path]))
        }
    }

    @Test func stepsHelpDocumentsCastAndIdleLimitOptions() {
        let help = CLIUsage.text(for: .steps)
        #expect(help.contains("--cast"))
        #expect(help.contains("--idle-limit"))
        #expect(CLIUsage.text.contains("vitrine steps --cast"))
    }
}
