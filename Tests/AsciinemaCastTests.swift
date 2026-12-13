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
        #expect(timeline.redactedFrameCount == timeline.frames.count)
        for frame in timeline.frames {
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
