import Darwin
import Dispatch
import Foundation
import GhosttyVt
import Testing

@testable import VitrineDomain

@Suite("libghostty-vt terminal replay and ITU SGR")
struct GhosttyTerminalEngineTests {
    private let esc = "\u{1B}"

    @Test func graphemeClusterEmojisKeepRightBoxBordersAligned() {
        let stream =
            "\(esc)[?1049h\(esc)[2J"
            + "\(esc)[1;1H┌──────────────────┐"
            + "\(esc)[2;1H│ 日本語テスト     │"
            + "\(esc)[3;1H│ 👨‍👩‍👧‍👦 family        │"
            + "\(esc)[4;1H│ 👍🏽 skin          │"
            + "\(esc)[5;1H│ ⚠️  warn         │"
            + "\(esc)[6;1H│ 🇨🇴 flag          │"
            + "\(esc)[7;1H└──────────────────┘"
            + "\(esc)[?1049l"

        let lines = TerminalScreen.runs(stream, columns: 20).map(\.text).joined()
            .split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 7)
        #expect(lines[1].hasSuffix("│"))
        #expect(lines[2].contains("👨‍👩‍👧‍👦") && lines[2].hasSuffix("│"))
        #expect(lines[3].contains("👍🏽") && lines[3].hasSuffix("│"))
        #expect(lines[4].contains("⚠️") && lines[4].hasSuffix("│"))
        #expect(lines[5].contains("🇨🇴") && lines[5].hasSuffix("│"))
    }

    @Test func ituColonTruecolorAndUndercurlSurviveGridAndLineModes() {
        let gridStream =
            "\(esc)[2J\(esc)[1;1H"
            + "\(esc)[38:2::255:40:60;4:3mRED\(esc)[0m"
            + "\(esc)[48:5:27mBG\(esc)[0m"
        let gridRuns = TerminalScreen.runs(gridStream, columns: 40)
        let redRun = gridRuns.first { $0.text == "RED" }
        #expect(redRun?.style.foreground == .rgb(255, 40, 60))
        #expect(redRun?.style.underline == true)
        let bgRun = gridRuns.first { $0.text == "BG" }
        #expect(bgRun?.style.background == .indexed(27))

        let lineRuns = ANSIParser.parse(
            "\(esc)[38:2::255:40:60;4:3mRED\(esc)[4:0m\(esc)[38:2:10:20:30mSHORT\(esc)[48:5:202mIDX\(esc)[0m"
        )
        #expect(lineRuns.first { $0.text == "RED" }?.style.foreground == .rgb(255, 40, 60))
        #expect(lineRuns.first { $0.text == "RED" }?.style.underline == true)
        #expect(lineRuns.first { $0.text == "SHORT" }?.style.foreground == .rgb(10, 20, 30))
        #expect(lineRuns.first { $0.text == "SHORT" }?.style.underline == false)
        #expect(lineRuns.first { $0.text == "IDX" }?.style.background == .indexed(202))
    }

    @Test func altScreenSnapshotsRecoverFramesOnCleanExitPreClearAndSigkill() {
        let cleanExit = "prompt$\n\(esc)[?1049h\(esc)[2J\(esc)[1;1HHTOP\(esc)[?1049lprompt$"
        #expect(TerminalScreen.runs(cleanExit, columns: 40).map(\.text).joined() == "HTOP")

        let preClear = "\(esc)[?1049h\(esc)[1;1HLZG\(esc)[H\(esc)[J\(esc)[?1049lprompt$"
        #expect(TerminalScreen.runs(preClear, columns: 40).map(\.text).joined() == "LZG")

        let sigkill = "before\n\(esc)[?1049h\(esc)[1;1HLIVE"
        #expect(TerminalScreen.runs(sigkill, columns: 40).map(\.text).joined() == "LIVE")

        // A second empty alt-screen session must not resurrect an earlier session's frame.
        let twoSessions =
            "\(esc)[?1049h\(esc)[1;1HFIRST\(esc)[2J\(esc)[?1049lPRIMARY"
            + "\(esc)[?1049h\(esc)[2J\(esc)[?1049l"
        let output = TerminalScreen.runs(twoSessions, columns: 40).map(\.text).joined()
        #expect(!output.contains("FIRST"))
        #expect(output.contains("PRIMARY"))
    }

    @Test func osc8HyperlinksSurviveGhosttyReplay() {
        let stream = "\(esc)[2J\(esc)[1;1H\(esc)]8;;https://example.com\u{07}docs\(esc)]8;;\u{07}"
        let runs = TerminalScreen.runs(stream, columns: 40)
        #expect(runs.first { $0.text == "docs" }?.style.hyperlink == "https://example.com")
    }

    @Test func emptySubparametersInExtendedSGRDefaultToZeroWithoutResettingStyle() {
        let semiRuns = ANSIParser.parse("\(esc)[1;38;2;;128;0mSEMI\(esc)[0m")
        let semi = semiRuns.first { $0.text == "SEMI" }
        #expect(semi?.style.bold == true)
        #expect(semi?.style.dim == false)
        #expect(semi?.style.foreground == .rgb(0, 128, 0))

        let colonRuns = ANSIParser.parse(
            "\(esc)[38:2::255::mCOL\(esc)[38:2::10:20mSH\(esc)[38:5:mZ\(esc)[0m")
        #expect(colonRuns.first { $0.text == "COL" }?.style.foreground == .rgb(255, 0, 0))
        #expect(colonRuns.first { $0.text == "SH" }?.style.foreground == .rgb(10, 20, 0))
        #expect(colonRuns.first { $0.text == "Z" }?.style.foreground == .indexed(0))
    }

    @Test func cursorAddressedTUIsDoNotInflateInferredWidth() {
        // 50 cursor-addressed rows of 30 columns each without newlines must infer ~80, not 1000.
        var stream = "\(esc)[?1049h\(esc)[2J"
        for row in 1...50 {
            stream += "\(esc)[\(row);1H" + String(repeating: "x", count: 30)
        }
        stream += "\(esc)[?1049l"
        let inferred = TerminalScreen.inferDimensions(stream)
        #expect(inferred.columns == 80)
        #expect(inferred.rows == 50)
    }

    @Test func bareEscapeAbortsUnterminatedOSCAndPreservesAltScreenBoundary() {
        let stream =
            "\(esc)[?1049h\(esc)[1;1HFRAME\(esc)]0;unterminated-title\(esc)[?1049lprompt"
        let output = TerminalScreen.runs(stream, columns: 40).map(\.text).joined()
        #expect(output == "FRAME")
    }

    @Test func altScreenBareLineFeedPreservesColumnLikeNcursesCud1() {
        let stream = "\(esc)[?1049h\(esc)[1;5HA\nB\(esc)[?1049l"
        let lines = TerminalScreen.runs(stream, columns: 20).map(\.text).joined()
            .split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 2)
        #expect(lines[0] == "    A")
        #expect(lines[1] == "     B")
    }

    @Test func extremeCSICursorCoordinatesDoNotOverflowInferDimensions() {
        let maxInt = "\(Int.max)"
        let stream = "\(esc)[1;\(maxInt)Habc\(esc)[\(maxInt)C\(esc)[\(maxInt)Gxyz"
        let inferred = TerminalScreen.inferDimensions(stream)
        #expect(inferred.columns == 1000)
        #expect(inferred.rows == 24)
    }

    @Test(arguments: ["A", "A;redraw=last", "A;redraw=0"], [24, 80])
    func secretsStayRedactedAcrossAWrappedShellPromptAndAResize(mark: String, columns: Int) {
        func osc(_ command: String) -> String { "\(esc)]133;\(command)\u{07}" }
        // Assembled at runtime so the repository holds no secret-shaped literal.
        let secret = "gh" + "p_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3zA5"
        var events = [
            AsciinemaCast.Event(time: 0, kind: .output("out\r\n\(osc(mark))$ \(osc("B"))"))
        ]
        for (index, character) in "export T=\(secret)".enumerated() {
            events.append(
                .init(time: 1 + Double(index) * 0.1, kind: .output(String(character))))
        }
        events.append(.init(time: 8, kind: .resize(columns: columns, rows: 8)))
        events.append(
            .init(time: 9, kind: .output("\r\n\(osc("C"))\(esc)[2Jok \(secret)\r\n\(osc("D;0"))")))

        let timeline = CastPlayback.replay(
            .init(version: 2, width: 32, height: 8, events: events))
        #expect(timeline.redactedFrameCount > 0)
        for frame in timeline.frames {
            let text = frame.plainLines.joined()
            #expect(!text.contains(secret.prefix(8)) && !text.contains(secret.suffix(8)))
        }
    }

    /// How bash, zsh, a bash redraw and an absolute move start the next row, before `t`.
    @Test(
        arguments: [" \r", " \r\u{1B}[Kt\r", "t\r", " \u{1B}[G"],
        [
            ("$ T=", 32), ("\u{1B}[m\u{0F}\u{7}$ T=", 32), ("a\t$ T=", 40), ("🇨🇴 T=", 33),
            ("👨‍👩‍👧 T=", 33), ("\u{2764}\u{FE0F} T=", 33), ("\u{1B}[28CRPS1\r$ T=", 32),
        ])
    func promptMarkInTheSameFrameDoesNotRevealAWrappedSecret(
        wrap: String, prompt: (text: String, width: Int)
    ) {
        // Assembled at runtime so the repository holds no secret-shaped literal.
        let start = "gh" + "p_" + "aB3dE5fG7hJ9kL1mN3pQ5rS7"
        let output = "\(promptMark)\(prompt.text)\(start)\(wrap)tU9vW1xY3zA5\r\(promptMark)"
        #expect(redactedRows([.output(output)], width: prompt.width) == [[1...2]])
    }

    @Test(arguments: 0...14)
    func promptMarkSplitAcrossEventsDoesNotRevealAWrappedPassword(cut: Int) {
        let mark = "\(esc)]133;N;cl=line\u{07}"
        let events: [AsciinemaCast.Event.Kind] = [
            .output(wrappedPassword + mark.prefix(cut)), .output(String(mark.dropFirst(cut))),
        ]
        #expect(redactedRows(events, interval: 0.001) == [[1...2]])
    }

    /// Only the joined rows tell that the short pieces on each row are a password.
    @Test func wrappedPasswordStaysRedactedWhileItsRowsMove() {
        let rows = redactedRows([
            .output("\(esc)[2;1H\(wrappedPassword)\(promptMark)"), .resize(columns: 40, rows: 8),
            .resize(columns: 12, rows: 8), .resize(columns: 22, rows: 8),
            .output("\(esc)[?1049h\(esc)[2;1Hpassword:\r\nordinary-service-name"),
            .output("\(esc)[?1049l"), .output("\(esc)[8;1H\n"),
        ])
        #expect(rows == [[2...3], [2...3], [2...5], [2...3], [], [2...3], [1...2]])
    }

    @Test func promptMarkPastTheFirstColumnDoesNotRevealAWrappedPassword() {
        #expect(
            redactedRows([.output("\(wrappedPassword)\(esc)[A\(esc)[C\(promptMark)")]) == [[1...2]])
    }

    @Test func wideCharacterAtTheEdgeDoesNotRevealAWrappedPassword() {
        let output = "curl https://bob:abcd日c@db.example.com\r\(promptMark)"
        #expect(redactedRows([.output(output)]) == [[1...2]])
    }

    /// More ended wraps than one screen of prompts needs.
    @Test func manyEndedWrapsKeepTheNewestPasswordRedacted() {
        let older = String(
            repeating: "\(String(repeating: "w", count: 23))\r\(promptMark)\n", count: 383)
        let rows = redactedRows([.output(older + wrappedPassword + promptMark)], height: 1000)
        #expect(rows == [[767...768]])
    }

    @Test(arguments: [
        ("password: \rordinary-service-name\r\u{1B}]133;A\u{07}", 32),
        // As wide as the screen was before a window drag, but not wrapped.
        ("password:                     \rordinary-service-name\r\u{1B}]133;A\u{07}", 80),
        // A wrapped row that was erased and used again.
        (
            "https://example.com/abcd\r\u{1B}]133;A\u{07}\u{1B}[H\u{1B}[2K"
                + "password:\r\nordinary-service-name", 22
        ),
    ])
    func promptMarkDoesNotJoinSeparateLinesIntoASecret(output: String, width: Int) {
        let events: [AsciinemaCast.Event.Kind] = [
            .resize(columns: 30, rows: 8), .resize(columns: width, rows: 8), .output(output),
        ]
        #expect(redactedRows(events, width: width).joined().isEmpty)
    }

    /// The library keeps a blank row that it holds a reference to, which would push others off.
    @Test func erasedWrappedRowDoesNotChangeTheReflow() {
        let wrapped = "\(esc)[6;1H0123456789ab\r\(promptMark)"
        let rows = String(repeating: "abcdefg\r\n", count: 4)
        let timeline = CastPlayback.replay(
            recording(
                [
                    .output("\(wrapped)\(esc)[6;1H\(esc)[J\(esc)[H\(rows)"),
                    .resize(columns: 5, rows: 8),
                ], width: 10, interval: 0.001))
        #expect(
            timeline.frames.last?.plainLines == ["fg", "abcde", "fg", "abcde", "fg", "abcde", "fg"])
    }

    private let promptMark = "\u{1B}]133;A\u{07}"
    /// Wraps inside the password on a screen of 22 columns.
    private let wrappedPassword = "curl https://bob:hunter2@db.example.com\r"

    private func recording(
        _ events: [AsciinemaCast.Event.Kind], width: Int = 22, height: Int = 8, interval: Double = 1
    ) -> AsciinemaCast.Recording {
        .init(
            version: 2, width: width, height: height,
            events: events.enumerated().map { .init(time: Double($0) * interval, kind: $1) })
    }

    private func redactedRows(
        _ events: [AsciinemaCast.Event.Kind], width: Int = 22, height: Int = 8, interval: Double = 1
    ) -> [[ClosedRange<Int>]] {
        CastPlayback.replay(recording(events, width: width, height: height, interval: interval))
            .frames.map(\.redactedLineRanges)
    }
}

/// Input that makes older libghostty-vt releases loop while allocating, or abort. Every
/// engine call here goes through `withMemoryLimit`.
@Suite("libghostty-vt hostile terminal input")
struct GhosttyHostileInputTests {
    private let esc = "\u{1B}"

    /// Runs before every case, so no test body reaches a library without the fixes.
    init() throws {
        var major = 0
        var minor = 0
        try #require(
            ghostty_build_info(GHOSTTY_BUILD_INFO_VERSION_MAJOR, &major) == GHOSTTY_SUCCESS)
        try #require(
            ghostty_build_info(GHOSTTY_BUILD_INFO_VERSION_MINOR, &minor) == GHOSTTY_SUCCESS)
        try #require(
            (major, minor) >= (1, 1), "linked libghostty-vt \(major).\(minor) is unsafe here")
    }

    @Test func alternateScreenResizeKeepsDenseGraphemes() throws {
        // The later cells sit left of the earlier ones: resize copies them in the other order.
        var output = "\(esc)[?1049h"
        for (firstColumn, cells, marks) in [(20, 28, 52), (1, 7, 48)] {
            for column in firstColumn..<(firstColumn + cells) {
                output += "\(esc)[1;\(column)Ha" + String(repeating: "\u{301}", count: marks)
            }
        }
        let frames = try replayCast(output, thenResizeTo: 300)

        #expect(frames.map(\.columns) == [80, 300])
        for frame in frames {
            let marks = frame.plainLines[0].unicodeScalars.count { $0 == "\u{301}" }
            #expect(marks == 28 * 52 + 7 * 48)
        }
    }

    @Test(arguments: ["", "\u{1B}[?1049h"], [50, 300])
    func resizeKeepsLinksAndEmoji(enterScreen: String, columns: Int) throws {
        var output = enterScreen
        var links: Set<String> = []
        for row in 1...24 {
            output += "\(esc)[\(row);1H"
            for item in 1...10 {
                let link = "https://example.com/\(row)/\(item)"
                links.insert(link)
                output += "\(esc)]8;;\(link)\u{07}👨‍👩‍👧‍👦\(esc)]8;;\u{07} "
            }
        }
        let frames = try replayCast(output, thenResizeTo: columns)

        #expect(frames.map(\.columns) == [80, columns])
        for frame in frames {
            #expect(Set(frame.runs.compactMap(\.style.hyperlink)) == links)
            #expect(frame.plainLines.joined().count { $0 == "👨‍👩‍👧‍👦" } == links.count)
        }
    }

    @Test(arguments: [
        ("\u{1B}[45;1H\u{1B}[M", 1),
        ("\u{1B}[40;1H\u{1B}[3M", 3),
        ("\u{1B}[45;200r\u{1B}[200;1H\n", 1),
    ])
    func rowShiftsSurviveAFullLinkTable(shift: String, removedRows: Int) {
        // Addressing column 1000 makes the inferred grid as wide as it can get.
        var stream = "\(esc)[2J\(esc)[2J\(esc)[1;1000H"
        for row in 0..<300 {
            stream += "\(esc)[\(row + 1);1H"
            for column in 0..<40 {
                stream += "\(esc)]8;;h:\(row * 40 + column)\(esc)\\x"
            }
            stream += "\(esc)]8;;\(esc)\\"
        }
        let runs = withMemoryLimit { TerminalScreen.runs(stream + shift) }

        #expect(runs.map(\.text).joined().count { $0 == "x" } == (300 - removedRows) * 40)
    }

    private func replayCast(
        _ output: String, thenResizeTo columns: Int
    ) throws -> [CastPlayback.Frame] {
        let events: [[Any]] = [[0, "o", output], [1, "r", "\(columns)x24"]]
        var lines = [#"{"version":2,"width":80,"height":24}"#]
        for event in events {
            let data = try JSONSerialization.data(withJSONObject: event)
            lines.append(String(decoding: data, as: UTF8.self))
        }
        let recording = try #require(
            AsciinemaCast.recording(from: lines.joined(separator: "\n")))
        return withMemoryLimit { CastPlayback.replay(recording).frames }
    }
}

/// Ends the test process when `body` grows it by 2 GB: a C call that loops while allocating
/// cannot be cancelled, and would exhaust the machine before any test time limit fires.
private func withMemoryLimit<T>(_ body: () throws -> T) rethrows -> T {
    let limit = footprintBytes() + 2_000_000_000
    let timer = DispatchSource.makeTimerSource(
        queue: DispatchQueue(label: "memory-limit", qos: .userInteractive))
    timer.schedule(deadline: .now(), repeating: .milliseconds(20))
    timer.setEventHandler {
        guard footprintBytes() > limit else { return }
        let reason = "error: terminal replay passed its memory limit\n"
        _ = reason.withCString { write(STDERR_FILENO, $0, strlen($0)) }
        _exit(99)
    }
    timer.resume()
    defer { timer.cancel() }
    return try body()
}

/// Unlike the resident size, the footprint keeps counting pages that macOS compressed.
private func footprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(task_self_trap(), task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return info.phys_footprint
}
