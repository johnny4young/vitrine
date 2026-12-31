import CoreGraphics
import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

/// The asciinema `.cast` importer: JSON-lines recordings replay their output
/// events into terminal bytes for the existing ANSI pipeline, and anything that
/// is not a real recording falls back to the ordinary text-load path.
@Suite("Asciinema cast import")
struct AsciinemaCastTests {
    private let esc = "\u{1B}"
    private let header = #"{"version": 2, "width": 80, "height": 24}"#

    @Test func concatenatesOutputEvents() {
        let cast = """
            \(header)
            [0.1, "o", "$ ls\\r\\n"]
            [0.5, "o", "README.md\\r\\n"]
            """
        #expect(AsciinemaCast.terminalText(from: cast) == "$ ls\r\nREADME.md\r\n")
    }

    @Test func acceptsCRLFLineEndings() {
        let cast = header + "\r\n" + #"[0.1, "o", "ok"]"# + "\r\n"
        #expect(AsciinemaCast.terminalText(from: cast) == "ok")
    }

    @Test func keepsUnicodeLineSeparatorsInsideEvents() {
        // JSON allows raw U+2028, U+2029, and NEL inside strings; only CR/LF end a line.
        let cast = header + "\n" + "[0.1, \"o\", \"a\u{2028}b\u{85}c\"]"
        #expect(AsciinemaCast.terminalText(from: cast) == "a\u{2028}b\u{85}c")
    }

    @Test func skipsNonOutputEvents() {
        // Input echoes, resizes, and markers carry no screen bytes.
        let cast = """
            \(header)
            [0.1, "i", "l"]
            [0.2, "r", "120x40"]
            [0.3, "o", "ok"]
            [0.4, "m", "chapter 1"]
            """
        #expect(AsciinemaCast.terminalText(from: cast) == "ok")
    }

    @Test func decodesEscapedANSIInEventPayloads() {
        let cast = header + "\n" + #"[0.1, "o", "\u001b[32mok\u001b[0m\r\n"]"#
        #expect(AsciinemaCast.terminalText(from: cast) == "\(esc)[32mok\(esc)[0m\r\n")
    }

    @Test func acceptsVersion3AndRejectsOthers() {
        let v3 = #"{"version": 3}"# + "\n" + #"[0.1, "o", "hi"]"#
        #expect(AsciinemaCast.terminalText(from: v3) == "hi")
        let v1 = #"{"version": 1, "stdout": []}"#
        #expect(AsciinemaCast.terminalText(from: v1) == nil)
    }

    @Test func rejectsNonCastContent() {
        #expect(AsciinemaCast.terminalText(from: "let x = 1") == nil)
        #expect(AsciinemaCast.terminalText(from: "") == nil)
        // Ordinary JSON has no version header and must not masquerade as a cast.
        #expect(AsciinemaCast.terminalText(from: #"{"name": "config"}"#) == nil)
    }

    @Test func skipsMalformedEventLines() {
        // A truncated trailing event (a recording cut mid-write) must not lose the
        // rest of the session.
        let cast = header + "\n" + #"[0.1, "o", "kept"]"# + "\n" + #"[0.2, "o", "trunc"#
        #expect(AsciinemaCast.terminalText(from: cast) == "kept")
    }

    @Test func recognizesTheCastExtension() {
        #expect(AsciinemaCast.isCastFilename("demo.cast"))
        #expect(AsciinemaCast.isCastFilename("Demo.CAST"))
        #expect(!AsciinemaCast.isCastFilename("demo.txt"))
        #expect(!AsciinemaCast.isCastFilename("cast"))
    }

    @Test func decodeRoutesCastFilesToTheTerminalRenderer() throws {
        let cast = header + "\n" + #"[0.1, "o", "\u001b[32mok\u001b[0m\r\n"]"#
        let loaded = try FileInputLoader.decode(data: Data(cast.utf8), filename: "demo.cast")
        #expect(loaded.language == .terminal)
        #expect(loaded.text == "\(esc)[32mok\(esc)[0m\r\n")
        #expect(loaded.filename == "demo.cast")
    }

    @Test func malformedCastFileFallsBackToPlainLoad() throws {
        let text = "not a recording"
        let loaded = try FileInputLoader.decode(data: Data(text.utf8), filename: "demo.cast")
        #expect(loaded.text == text)
        #expect(loaded.castRecording == nil)
    }

    @Test func timedRecordingParsesOutputAndResizeEventsInV2AndV3() throws {
        let v2 = """
            {"version": 2, "width": 80, "height": 24, "idle_time_limit": 2.5}
            [0.1, "o", "$ ls\\r\\n"]
            [0.4, "r", "100x30"]
            [1.2, "o", "README.md\\r\\n"]
            [1.3, "m", "ignored marker"]
            [2.0, "o", "done\\r\\n"]
            """
        let rec2 = try #require(AsciinemaCast.recording(from: v2))
        #expect(rec2.version == 2)
        #expect(rec2.width == 80)
        #expect(rec2.height == 24)
        #expect(rec2.idleTimeLimit == 2.5)
        #expect(
            rec2.events == [
                .init(time: 0.1, kind: .output("$ ls\r\n")),
                .init(time: 0.4, kind: .resize(columns: 100, rows: 30)),
                .init(time: 1.2, kind: .output("README.md\r\n")),
                .init(time: 2.0, kind: .output("done\r\n")),
            ])
        #expect(rec2.terminalText == "$ ls\r\nREADME.md\r\ndone\r\n")
        #expect(rec2.terminalText == AsciinemaCast.terminalText(from: v2))

        // Asciinema v3 uses per-event intervals and nested `term` dimensions.
        let v3 = """
            {"version": 3, "term": {"cols": 90, "rows": 28}}
            [0.2, "o", "a"]
            [0.3, "m", "mark"]
            [0.5, "r", "120x40"]
            [0.5, "o", "b"]
            """
        let rec3 = try #require(AsciinemaCast.recording(from: v3))
        #expect(rec3.version == 3)
        #expect(rec3.width == 90)
        #expect(rec3.height == 28)
        #expect(rec3.events.count == 3)
        #expect(abs(rec3.events[0].time - 0.2) < 0.001)
        #expect(abs(rec3.events[1].time - 1.0) < 0.001)
        #expect(abs(rec3.events[2].time - 1.5) < 0.001)
    }

    @Test func playbackRedactsTypedSecretsRetroactivelyAndForwards() throws {
        let token = "gh" + "p_" + String(repeating: "K", count: 36)
        let prefix = String(token.prefix(12))
        let suffix = String(token.dropFirst(12))
        let cast = """
            {"version": 2, "width": 80, "height": 24}
            [0.0, "o", "$ export TOKEN="]
            [0.3, "o", "\(prefix)"]
            [0.6, "o", "\(suffix)\\r\\n"]
            [1.0, "o", "ok\\r\\n"]
            """
        let recording = try #require(AsciinemaCast.recording(from: cast))
        let timeline = CastPlayback.replay(recording, options: .init(redactSecrets: true))
        #expect(timeline.frames.count >= 3)
        // The first frame shows only the variable's name.
        #expect(timeline.redactedFrameCount == timeline.frames.count - 1)
        for frame in timeline.frames.dropFirst() {
            let text = frame.plainLines.joined(separator: "\n")
            let runText = frame.runs.map(\.text).joined()
            #expect(!text.contains(token))
            #expect(!text.contains(prefix))
            #expect(!runText.contains(token))
            #expect(!runText.contains(prefix))
            #expect(frame.redactedLineRanges.contains(1...1))
        }
    }

    @MainActor
    @Test func castVideoRedactsSecretPixelsComparedToUnredactedRender() async throws {
        let token = "AK" + "IA" + String(repeating: "M", count: 16)
        let cast = """
            {"version": 2, "width": 60, "height": 10}
            [0.0, "o", "key=\(token)\\r\\n"]
            [0.5, "o", "ready\\r\\n"]
            """
        let recording = try #require(AsciinemaCast.recording(from: cast))
        var config = SnapshotConfig()
        config.language = .terminal
        config.showShadow = false

        let redacted = try CastVideoFrameRenderer(
            config: config,
            recording: recording,
            options: .init(maxFramesPerSecond: 15, redactSecrets: true),
            scale: { CodeStepVideoFormat.gif.scale(for: $0, requested: 1) })
        let unredacted = try CastVideoFrameRenderer(
            config: config,
            recording: recording,
            options: .init(maxFramesPerSecond: 15, redactSecrets: false),
            scale: { CodeStepVideoFormat.gif.scale(for: $0, requested: 1) })

        for frame in redacted.timeline.frames {
            #expect(!frame.plainLines.joined(separator: "\n").contains(token))
            #expect(!frame.redactedLineRanges.isEmpty)
        }
        let redactedImg = try redacted.image(at: 0)
        let unredactedImg = try unredacted.image(at: 0)
        #expect(pixelBytes(of: redactedImg) != pixelBytes(of: unredactedImg))

        let gifData = try await CastVideoExporter.data(redacted, format: .gif)
        #expect(gifData.starts(with: Data("GIF8".utf8)))
    }

    @Test func playbackRedactsSoftWrappedTokensScrolledPrivateKeysAndBottomRowTyping() throws {
        // 1. Soft-wrapped JWT wider than a 40-column terminal must be redacted across all wrapped rows.
        let jwt =
            "eyJ" + "hbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9."
            + "eyJ" + "zdWIiOiIxMjM0NTY3ODkwIiwibmFtZSI6IkFsaWNlIn0."
            + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
        let wrappedCast = """
            {"version": 2, "width": 40, "height": 10}
            [0.0, "o", "\(jwt)\\r\\n"]
            """
        let wrappedTimeline = CastPlayback.replay(
            try #require(AsciinemaCast.recording(from: wrappedCast)))
        #expect(wrappedTimeline.redactedFrameCount == wrappedTimeline.frames.count)
        for frame in wrappedTimeline.frames {
            let text = frame.plainLines.joined()
            #expect(!text.contains("eyJ" + "hbGci"))
            #expect(!text.contains("SflKxwRJ"))
            #expect(frame.redactedLineRanges.contains(1...4))
        }

        // 2. Private key longer than the terminal height (BEGIN banner scrolls off viewport).
        let pemBegin = "-----BEGIN " + "RSA PRIVATE KEY-----"
        let pemEnd = "-----END " + "RSA PRIVATE KEY-----"
        let keyBody = (1...8).map { "MIIEowIBAAKCAQEBodyLine\($0)ABCDEF" }.joined(
            separator: "\\r\\n")
        let pemCast = """
            {"version": 2, "width": 80, "height": 4}
            [0.0, "o", "\(pemBegin)\\r\\n\(keyBody)\\r\\n\(pemEnd)\\r\\n"]
            """
        let pemTimeline = CastPlayback.replay(try #require(AsciinemaCast.recording(from: pemCast)))
        #expect(pemTimeline.redactedFrameCount == pemTimeline.frames.count)
        for frame in pemTimeline.frames {
            let text = frame.plainLines.joined(separator: "\n")
            #expect(!text.contains("MIIEowIBAAKCAQEBodyLine"))
        }

        // 3. Secret typed on the bottom row whose final chunk includes Enter (scrolls up by 1 row).
        let token = "gh" + "p_" + String(repeating: "Z", count: 36)
        let prefix = String(token.prefix(12))
        let suffix = String(token.dropFirst(12))
        let bottomCast = """
            {"version": 2, "width": 80, "height": 3}
            [0.0, "o", "line1\\r\\nline2\\r\\n"]
            [0.2, "o", "$ export T=\(prefix)"]
            [0.5, "o", "\(suffix)\\r\\n"]
            """
        let bottomTimeline = CastPlayback.replay(
            try #require(AsciinemaCast.recording(from: bottomCast)))
        for frame in bottomTimeline.frames {
            let text = frame.plainLines.joined(separator: "\n")
            #expect(!text.contains(prefix))
            #expect(!text.contains(token))
        }
    }

    @MainActor
    @Test func castVideoRefusesManualRedactionsAndBlurBoxes() throws {
        let cast = """
            {"version": 2, "width": 40, "height": 10}
            [0.0, "o", "hello\\r\\n"]
            """
        let recording = try #require(AsciinemaCast.recording(from: cast))

        var redactedConfig = SnapshotConfig()
        redactedConfig.redactedLineRanges = [1...1]
        #expect(throws: CastVideoError.unavailable) {
            _ = try CastVideoFrameRenderer(
                config: redactedConfig, recording: recording, scale: { _ in 1 })
        }

        var blurredConfig = SnapshotConfig()
        blurredConfig.annotations.append(
            Annotation(
                kind: .blur, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.5),
                text: "", color: Annotation.defaultColor, thickness: Annotation.defaultThickness))
        #expect(throws: CastVideoError.unavailable) {
            _ = try CastVideoFrameRenderer(
                config: blurredConfig, recording: recording, scale: { _ in 1 })
        }

        // A crop or a mark would be dropped, and a cropped row shown again.
        var croppedConfig = SnapshotConfig()
        croppedConfig.terminalCrop = TerminalCrop(rows: 2...2)
        var highlightedConfig = SnapshotConfig()
        highlightedConfig.highlightedLineRanges = [1...1]
        for config in [croppedConfig, highlightedConfig] {
            #expect(throws: CastVideoError.unavailable) {
                _ = try CastVideoFrameRenderer(
                    config: config, recording: recording, scale: { _ in 1 })
            }
        }

        // Empty recording throws .emptyRecording.
        let emptyRecording = AsciinemaCast.Recording(version: 2, width: 80, height: 24, events: [])
        #expect(throws: CastVideoError.emptyRecording) {
            _ = try CastVideoFrameRenderer(
                config: SnapshotConfig(), recording: emptyRecording, scale: { _ in 1 })
        }
    }

    @MainActor
    @Test func playbackHandlesResizeBurstCoalescingTruncationHyperlinksAndMP4() async throws {
        let token = "gh" + "p_" + String(repeating: "H", count: 36)
        let cast = """
            {"version": 2, "width": 80, "height": 24}
            [0.0, "o", "\\u001b]8;;https://example.com?t=\(token)\\u0007click\\u001b]8;;\\u0007\\r\\n"]
            [0.005, "o", "burst"]
            [0.5, "r", "100x30"]
            [0.6, "o", ""]
            [10.0, "o", "cut-off"]
            """
        let recording = try #require(AsciinemaCast.recording(from: cast))
        let timeline = CastPlayback.replay(
            recording,
            options: .init(
                idleLimit: nil, maxFramesPerSecond: 15, maximumDuration: 2.0, finalHold: 0.3,
                redactSecrets: true))
        #expect(timeline.isTruncated)
        #expect(!timeline.frames.isEmpty)
        for frame in timeline.frames {
            for run in frame.runs {
                #expect(run.style.hyperlink == nil)
            }
        }

        var config = SnapshotConfig()
        config.language = .terminal
        config.showShadow = false
        let renderer = try CastVideoFrameRenderer(
            config: config,
            timeline: timeline,
            fixedSize: CGSize(width: 400, height: 220),
            scale: { CodeStepVideoFormat.mp4.scale(for: $0, requested: 1) })
        let mp4 = try await CastVideoExporter.data(renderer, format: .mp4)
        #expect(mp4.count > 128)
    }

    private func timeline(
        width: Int, height: Int, events: [(Double, String)], cap: Double = 120
    ) -> CastPlayback.Timeline {
        CastPlayback.replay(
            AsciinemaCast.Recording(
                version: 2, width: width, height: height,
                events: events.map { .init(time: $0.0, kind: .output($0.1)) }),
            options: .init(maximumDuration: cap))
    }

    /// The longest piece of `secret` that any frame shows.
    private func longestLeak(of secret: String, in timeline: CastPlayback.Timeline) -> Int {
        let characters = Array(secret)
        let screens = timeline.frames.map { $0.plainLines.joined() }
        return (1...characters.count).last { length in
            (0...(characters.count - length)).contains { start in
                let piece = String(characters[start..<(start + length)])
                return screens.contains { $0.contains(piece) }
            }
        } ?? 0
    }

    private static func randomText(_ length: Int) -> String {
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }

    @Test func wrappedKeyBodyStaysCoveredAfterItsBannerScrollsAway() {
        let body = (0..<20).map { _ in Self.randomText(64) }
        let banner = "-----BEGIN " + "RSA PRIVATE KEY-----"
        let end = "-----END " + "RSA PRIVATE KEY-----"
        let output = ([banner] + body + [end, "$ "]).joined(separator: "\r\n")
        let timeline = timeline(width: 50, height: 24, events: [(0, output)])
        for line in body {
            #expect(longestLeak(of: line, in: timeline) < 8)
        }
    }

    @Test func wrappedTokenStaysCoveredWhenItsStartIsNeverOnScreen() {
        let token =
            "ey" + "J" + Self.randomText(60) + ".ey" + "J" + Self.randomText(60) + "."
            + Self.randomText(43)
        let timeline = timeline(
            width: 40, height: 4, events: [(0, "\(token)\r\none\r\ntwo"), (1, "\r\nthree")])
        #expect(timeline.redactedFrameCount >= 1)
        #expect(longestLeak(of: token, in: timeline) < 8)
    }

    @Test func tokenTypedOnAnAlternateScreenOrPastTheCapIsCoveredFromItsFirstPart() {
        let token = "gh" + "p_" + Self.randomText(36)
        let typed = token.enumerated().map { (Double($0.offset) * 0.1, String($0.element)) }
        let alternate = timeline(
            width: 30, height: 4,
            events: [(0, "\u{1B}[?1049h\u{1B}[1;3r\u{1B}[3;1H$ ")] + typed.map { ($0.0 + 1, $0.1) })
        #expect(longestLeak(of: token, in: alternate) < 8)

        let capped = timeline(width: 80, height: 4, events: typed, cap: 2)
        #expect(capped.isTruncated)
        #expect(longestLeak(of: token, in: capped) < 8)
    }

    @Test func clearedScreensAndAnUnclosedKeyBannerDoNotCoverOtherOutput() throws {
        let token = "gh" + "p_" + Self.randomText(36)
        let banner = "-----BEGIN " + "PRIVATE KEY-----"
        let timeline = timeline(
            width: 80, height: 10,
            events: [
                (0, "$ cat t\r\n\(token)\r\n$ head -1 key.pem\r\n\(banner)\r\n$ clear"),
                (1, "\u{1B}[2J\u{1B}[H$ make\r\nbuilding\r\nlinking\r\ndone"),
            ])
        let first = try #require(timeline.frames.first)
        #expect(first.redactedLineRanges == [2...2, 4...4])
        let last = try #require(timeline.frames.last)
        #expect(last.redactedLineRanges.isEmpty)
        #expect(last.plainLines == ["$ make", "building", "linking", "done"])
    }

    @Test func personalDataThatStaysVisibleIsReported() {
        let token = "gh" + "p_" + Self.randomText(36)
        let timeline = timeline(
            width: 80, height: 10, events: [(0, "\(token)\r\nmail alice@company.dev")])
        #expect(timeline.visibleFindingKinds == ["email-address"])
    }

    @MainActor
    @Test func everyFrameHasTheSameCardSize() throws {
        let timeline = timeline(
            width: 80, height: 24,
            events: [
                (0, "$ "), (1, "ls\r\n"), (2, String(repeating: "a long row ", count: 6)),
                (3, "\r\none\r\ntwo\r\n"),
            ])
        var config = SnapshotConfig()
        config.language = .terminal
        let renderer = try CastVideoFrameRenderer(
            config: config, timeline: timeline, scale: { _ in 1 })
        let sizes = timeline.frames.map { frame in
            config.code = ANSIRenderer.styledText(from: frame.runs)
            return ExportManager.naturalCanvasSize(
                config, cardMinimumWidth: renderer.cardMinimumWidth)
        }
        #expect(sizes.count >= 4)
        #expect(sizes.allSatisfy { $0.height == renderer.frameSize.height }, "\(sizes)")
        #expect(
            sizes.allSatisfy { abs($0.width - renderer.frameSize.width) <= 1 }, "\(sizes)")
    }

    @Test func secretIndexHandlesRepeatedKeywordsBasicAuthAndWebhooks() {
        // 1. Repeated keyword ("token") after the assigned secret must still index the secret value.
        let assigned = "my_super_secret_123456"
        let repeatedTimeline = timeline(
            width: 80, height: 10,
            events: [
                (0.0, "$ export token=" + String(assigned.prefix(15))),
                (0.4, String(assigned.dropFirst(15)) + " # token\r\n"),
                (0.8, "$ echo $token\r\n\(assigned)\r\n"),
                (1.2, "benign line mentioning token\r\n"),
            ])
        #expect(longestLeak(of: assigned, in: repeatedTimeline) < 8)
        #expect(
            repeatedTimeline.frames.last?.plainLines.contains {
                $0.contains("benign line mentioning token")
            } == true)

        // 2. Basic Auth token before `:x-oauth-basic` must be indexed instead of `x-oauth-basic`.
        let pat = "gh" + "p_" + String(repeating: "Q", count: 36)
        let basicTimeline = timeline(
            width: 100, height: 10,
            events: [
                (0.0, "$ curl -u " + String(pat.prefix(20))),
                (0.4, String(pat.dropFirst(20)) + ":x-oauth-basic https://api.github.com\r\n"),
                (0.8, "\(pat)\r\n"),
            ])
        #expect(longestLeak(of: pat, in: basicTimeline) < 8)

        // 3. Slack webhook URLs index the secret segment without over-redacting unrelated /services/ lines.
        let slackSecret = "AbCdEfGhIjKlMnOpQrStUvWx"
        let slackTimeline = timeline(
            width: 120, height: 10,
            events: [
                (0.0, "https://hooks.slack.com/services/T00000000/B00000000/\(slackSecret)\r\n"),
                (0.4, "\(slackSecret)\r\n"),
                (0.8, "GET /services/health 200 OK\r\n"),
            ])
        #expect(longestLeak(of: slackSecret, in: slackTimeline) < 8)
        #expect(
            slackTimeline.frames.last?.plainLines.contains {
                $0.contains("GET /services/health 200 OK")
            } == true)
    }

    @Test func secretIndexFollowsARepeatedSecretAndDropsTheGitHost() {
        let pat = "gh" + "p_" + String(repeating: "R", count: 36)
        let timeline = timeline(
            width: 120, height: 10,
            events: [
                (0.0, "$ echo \(pat); gh auth login --with-token \(pat)\r\n"),
                (0.4, "$ git remote add origin \(pat)@github.com:owner/repo\r\n"),
                (0.8, "usage: gh auth login --with-token < file\r\n"),
                (1.2, "Author: Dev <noreply@github.com>\r\n"),
            ])
        let lines = timeline.frames.last?.plainLines ?? []
        #expect(longestLeak(of: pat, in: timeline) < 8)
        #expect(lines.contains { $0.contains("usage: gh auth login --with-token < file") })
        #expect(lines.contains { $0.contains("Author: Dev <noreply@github.com>") })
    }

    @Test func secretIndexKeepsAPasswordWhoseSeparatorsLookLikeAHost() {
        let password = "Qz7kLmN0pRsTuVwX@yZ1234567"
        let printed = [(0.4, "\(password)\r\n")]
        let short = timeline(
            width: 120, height: 10, events: [(0.0, "$ export password=\(password)\r\n")] + printed)
        #expect(longestLeak(of: password, in: short) < 8)

        // The word alone is no finding here, so none of its parts may stand in for it.
        let value = "hunter2hunter2hunter2"
        let filler = (0..<80).map { "word\($0)" }.joined(separator: ",")
        let minified = timeline(
            width: 200, height: 20,
            events: [
                (0.0, "\(filler),password=\(value):tail\r\n"), (0.4, "\(value)\r\n"),
            ])
        #expect(longestLeak(of: value, in: minified) < 8)
    }

    /// Two values share one name, so the name alone must not pass for the secret.
    @Test(arguments: ["token=<1> token=<2>", "token:<1> token:<2>", "Bearer <1> Bearer <2>"])
    func secretIndexKeepsBothValuesOfARepeatedName(_ template: String) {
        let first = "Xk9mQ2vL7pRt4wZs8nBf5hGj3rTy6"
        let second = "Hd3fJ6bN1cYg5uEa0qMw8kPz2xVs4"
        let line = template.replacing("<1>", with: first).replacing("<2>", with: second)
        let timeline = timeline(
            width: 120, height: 10,
            events: [(0.0, "\(line)\r\n"), (0.4, "\(first)\r\n\(second)\r\n")])
        #expect(longestLeak(of: first, in: timeline) < 8)
        #expect(longestLeak(of: second, in: timeline) < 8)
    }

    @Test func secretIndexKeepsTheCredentialsOfARepeatedURL() {
        let pat =
            "gh" + "p_" + String(repeating: "W", count: 18) + String(repeating: "Y", count: 18)
        let url = "https://\(pat):x-oauth-basic@github.com/o/r"
        let repeated = timeline(
            width: 200, height: 10,
            events: [
                (0.0, "$ git clone \(url) || git clone \(url)\r\n"), (0.4, "\(pat.prefix(20))\r\n"),
            ])
        #expect(longestLeak(of: pat, in: repeated) < 8)

        let user = "deploy-account-production"
        let passwords = ["Xk9mQ2vL7pRt4wZs8n", "Hd3fJ6bN1cYg5uEa0q"]
        let urls = passwords.map { "https://\(user):\($0)@example.com" }
        let shared = timeline(
            width: 200, height: 10,
            events: [
                (0.0, urls.joined(separator: " ") + "\r\n"),
                (0.4, passwords.joined(separator: "\r\n") + "\r\n"),
            ])
        for password in passwords { #expect(longestLeak(of: password, in: shared) < 8) }
    }

    @Test(arguments: ["me", "dev", "deploy", "deploy-account-production"], [1, 2, 70])
    func secretIndexCoversEveryURLPassword(user: String, copies: Int) {
        for password in ["s3cr3t", "pa5sw0rd", "a1:b2c3d4", "Xk9mQ2vL7p:Rt4wZs8nBf5h"] {
            let url = "https://\(user):\(password)@example.com"
            let line = Array(repeating: url, count: copies).joined(separator: " ")
            let timeline = timeline(
                width: 240, height: 40, events: [(0.0, "\(line)\r\n"), (0.4, "\(password)\r\n")])
            #expect(
                !timeline.frames.contains { $0.plainLines.contains { $0.contains(password) } },
                "\(password)")
        }
    }

    @Test func secretIndexKeepsTheTailOfANamedPassword() {
        let tail = "yZ1234567uV"
        let timeline = timeline(
            width: 120, height: 10,
            events: [
                (0.0, "password:Qz7kLmN0pRsTuVwX@\(tail)\r\n"), (0.4, "\(tail)\r\n"),
            ])
        #expect(longestLeak(of: tail, in: timeline) < 8)
    }

    @Test func secretIndexOfAMinifiedLineStaysLinear() {
        let pat = "gh" + "p_" + String(repeating: "M", count: 36)
        let words = (0..<4_000).map { "module\($0):exportedName\($0)" }
        let line = words.joined(separator: ",") + ",\(pat)"
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            #expect(
                longestLeak(of: pat, in: timeline(width: 200, height: 10, events: [(0, line)])) < 8)
        }
        #expect(elapsed < .seconds(5), "\(elapsed)")
    }

    @MainActor
    @Test func castVideoPreflightRequiresConfirmationForHeadersAndPersonalData() {
        var cleanConfig = SnapshotConfig()
        cleanConfig.language = .terminal
        let cleanCleared = CastVideoExportView.clearsPreflight(
            baseConfig: cleanConfig, visibleKinds: [],
            resolve: { _, _, _ in
                Issue.record("Clean cast should not prompt")
                return .cancel
            })
        #expect(cleanCleared)

        var secretHeaderConfig = cleanConfig
        secretHeaderConfig.windowTitle = "gh" + "p_" + String(repeating: "A", count: 36)
        var headerAction: ExportPreflight.Action?
        var headerReport: ExportPreflight?
        let cancelledHeader = CastVideoExportView.clearsPreflight(
            baseConfig: secretHeaderConfig, visibleKinds: [],
            resolve: { report, action, _ in
                headerReport = report
                headerAction = action
                return .cancel
            })
        #expect(!cancelledHeader)
        #expect(headerAction == .export)
        #expect(headerReport?.findings.contains { $0.location == .label } == true)

        let proceededHeader = CastVideoExportView.clearsPreflight(
            baseConfig: secretHeaderConfig, visibleKinds: [],
            resolve: { _, _, _ in .proceed })
        #expect(proceededHeader)

        var transcriptReport: ExportPreflight?
        let cancelledPersonalData = CastVideoExportView.clearsPreflight(
            baseConfig: cleanConfig, visibleKinds: ["email-address"],
            resolve: { report, _, _ in
                transcriptReport = report
                return .cancel
            })
        #expect(!cancelledPersonalData)
        #expect(
            transcriptReport?.findings.contains {
                $0.location == .terminalTranscript && $0.kind == "email-address"
            } == true)
    }

    @MainActor
    @Test func castRecordingExposesToolbarAndCommandPaletteEntryPoints() throws {
        let cast = """
            {"version": 2, "width": 40, "height": 10}
            [0.0, "o", "hello\\r\\n"]
            """
        let recording = try #require(AsciinemaCast.recording(from: cast))
        let env = AppEnvironment(defaults: InMemoryUserDefaults())
        let session = EditorSession(
            identity: .primary, environment: env, feedback: .noOp, presentation: .noOp)
        defer { session.discard() }

        #expect(session.activeCastRecording == nil)
        #expect(
            EditorView.castVideoCommands(hasCastRecording: session.activeCastRecording != nil) {}
                .isEmpty)

        session.linkCastRecording(recording, filename: "demo.cast")
        #expect(session.activeCastRecording != nil)
        let commands = EditorView.castVideoCommands(
            hasCastRecording: session.activeCastRecording != nil
        ) {}
        #expect(commands.map(\.id) == ["export.castVideo"])
    }

    private func pixelBytes(of image: CGImage) -> Data {
        let width = image.width
        let height = image.height
        var bytes = Data(count: width * height * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                let context = CGContext(
                    data: base, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }
}
