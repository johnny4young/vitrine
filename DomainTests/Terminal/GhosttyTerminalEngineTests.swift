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
}
