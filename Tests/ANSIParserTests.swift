import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

/// The ANSI terminal-output parser (Terminal/ANSI renderer): SGR styling, extended
/// colors, and the stripping of every non-styling control sequence.
@Suite("ANSI parser")
struct ANSIParserTests {
    private let esc = "\u{1B}"

    @Test func detectsTheEscapeByte() {
        #expect(ANSIParser.containsANSI("\(esc)[31mhi\(esc)[0m"))
        #expect(!ANSIParser.containsANSI("just plain text"))
        #expect(!ANSIParser.containsANSI("let x = 1  // [31m is not an escape"))
    }

    @Test func plainTextIsOneDefaultRun() {
        let runs = ANSIParser.parse("hello world")
        #expect(runs == [ANSIRun(text: "hello world", style: ANSIStyle())])
    }

    @Test func basicForegroundColor() {
        let runs = ANSIParser.parse("\(esc)[31mred\(esc)[0m")
        #expect(runs.count == 1)
        #expect(runs[0].text == "red")
        #expect(runs[0].style.foreground == .indexed(1))
    }

    @Test func resetReturnsToDefaultStyle() {
        let runs = ANSIParser.parse("\(esc)[31;1mred\(esc)[0mplain")
        #expect(runs.count == 2)
        #expect(runs[0].style.foreground == .indexed(1))
        #expect(runs[0].style.bold)
        #expect(runs[1].style == ANSIStyle())
        #expect(runs[1].text == "plain")
    }

    @Test func attributesAndTheirResets() {
        let runs = ANSIParser.parse("\(esc)[1;2;3;4;7;9mx\(esc)[22;23;24;27;29my")
        #expect(runs[0].style.bold && runs[0].style.dim && runs[0].style.italic)
        #expect(runs[0].style.underline && runs[0].style.inverse && runs[0].style.strikethrough)
        // 22 clears bold+dim, 23 italic, 24 underline, 27 inverse, 29 strikethrough.
        #expect(!runs[1].style.bold && !runs[1].style.dim && !runs[1].style.italic)
        #expect(!runs[1].style.underline && !runs[1].style.inverse && !runs[1].style.strikethrough)
    }

    @Test func brightForegroundAndBackground() {
        let runs = ANSIParser.parse("\(esc)[92;101mx")
        #expect(runs[0].style.foreground == .indexed(10))  // 92 → bright green (8 + 2)
        #expect(runs[0].style.background == .indexed(9))  // 101 → bright red bg (8 + 1)
    }

    @Test func defaultForegroundCode39() {
        let runs = ANSIParser.parse("\(esc)[31ma\(esc)[39mb")
        #expect(runs[0].style.foreground == .indexed(1))
        #expect(runs[1].style.foreground == .default)
    }

    @Test func indexed256Color() {
        let runs = ANSIParser.parse("\(esc)[38;5;208mx")
        #expect(runs[0].style.foreground == .indexed(208))
    }

    @Test func truecolor() {
        let runs = ANSIParser.parse("\(esc)[38;2;10;20;30;48;2;1;2;3mx")
        #expect(runs[0].style.foreground == .rgb(10, 20, 30))
        #expect(runs[0].style.background == .rgb(1, 2, 3))
    }

    @Test func emptyParamsAreAReset() {
        let runs = ANSIParser.parse("\(esc)[31ma\(esc)[mb")
        #expect(runs[0].style.foreground == .indexed(1))
        #expect(runs[1].style == ANSIStyle())
    }

    @Test func stripsNonSGRControlSequences() {
        // Cursor home + clear screen + cursor move — no text effect, removed entirely.
        let runs = ANSIParser.parse("\(esc)[2J\(esc)[1;1Hclean\(esc)[K")
        #expect(runs == [ANSIRun(text: "clean", style: ANSIStyle())])
    }

    @Test func stripsOSCWindowTitle() {
        let runs = ANSIParser.parse("\(esc)]0;my title\u{07}body")
        #expect(runs == [ANSIRun(text: "body", style: ANSIStyle())])
        // ST-terminated form too.
        let runs2 = ANSIParser.parse("\(esc)]0;t\(esc)\\body")
        #expect(runs2 == [ANSIRun(text: "body", style: ANSIStyle())])
    }

    @Test func charsetDesignationLeavesNoStrayByte() {
        // `tput sgr0` emits `ESC (B` before its SGR reset; the designation's final
        // byte must be consumed with the sequence, not leak into the text.
        let runs = ANSIParser.parse("\(esc)(Bplain")
        #expect(runs == [ANSIRun(text: "plain", style: ANSIStyle())])
    }

    @Test func colonSeparatedSGRParametersAreIgnoredNotAReset() {
        // The ITU colon form (`38:5:196`) is not interpreted yet, but it must never
        // be misread as SGR 0 — that would wipe accumulated attributes.
        let runs = ANSIParser.parse("\(esc)[1mbold\(esc)[38:5:196mstill")
        #expect(runs.count == 2)
        #expect(runs[1].style.bold, "an uninterpreted colon parameter must not reset bold")
    }

    @Test func c0ControlInsideCSIAbortsTheSequence() {
        // A C0 control inside a CSI body means the sequence was truncated or
        // interleaved; the control byte must survive (a terminal executes it), not
        // be swallowed into the parameter string.
        let runs = ANSIParser.parse("A\(esc)[31\nmB")
        #expect(runs.map(\.text).joined() == "A\nmB")
    }

    @Test func toleratesTruncatedEscapeAtEnd() {
        #expect(ANSIParser.parse("ok\(esc)[31") == [ANSIRun(text: "ok", style: ANSIStyle())])
        #expect(ANSIParser.parse("ok\(esc)") == [ANSIRun(text: "ok", style: ANSIStyle())])
    }

    @Test func textConcatenatesToInputWithoutEscapes() {
        let input = "\(esc)[32m$ git status\(esc)[0m\n\(esc)[31mmodified:\(esc)[0m file.swift\n"
        let stripped = ANSIParser.parse(input).map(\.text).joined()
        #expect(stripped == "$ git status\nmodified: file.swift\n")
    }

    @Test func multipleParamsInOneSGR() {
        let runs = ANSIParser.parse("\(esc)[1;4;33mx")
        #expect(runs[0].style.bold && runs[0].style.underline)
        #expect(runs[0].style.foreground == .indexed(3))
    }

    @Test func parsesOSC8Hyperlink() {
        // Open (`8;;URI`) … linked text … close (`8;;` empty URI).
        let runs = ANSIParser.parse(
            "\(esc)]8;;https://example.com\u{07}link\(esc)]8;;\u{07} after")
        #expect(runs.count == 2)
        #expect(runs[0].text == "link")
        #expect(runs[0].style.hyperlink == "https://example.com")
        #expect(runs[1].text == " after")
        #expect(runs[1].style.hyperlink == nil)
    }

    @Test func hyperlinkAcceptsTheSTTerminator() {
        let runs = ANSIParser.parse("\(esc)]8;;https://x\(esc)\\link\(esc)]8;;\(esc)\\")
        #expect(runs[0].text == "link")
        #expect(runs[0].style.hyperlink == "https://x")
    }

    @Test func hyperlinkSurvivesSGRReset() {
        // OSC 8 is independent of SGR: a color + full reset inside the link must not
        // drop it — only the closing OSC 8 does.
        let runs = ANSIParser.parse(
            "\(esc)]8;;https://x\u{07}\(esc)[31mred\(esc)[0mplain\(esc)]8;;\u{07}")
        #expect(runs.map(\.text).joined() == "redplain")
        #expect(runs.allSatisfy { $0.style.hyperlink == "https://x" })
    }

    @Test func hyperlinkURIKeepsParamsAndQuerySemicolons() {
        // The `id=…` params field is skipped; a URI carrying its own `;` survives.
        let runs = ANSIParser.parse(
            "\(esc)]8;id=42;https://e.com/a?x=1;y=2\u{07}t\(esc)]8;;\u{07}")
        #expect(runs[0].style.hyperlink == "https://e.com/a?x=1;y=2")
    }

    @Test func nonHyperlinkOSCLeavesNoLink() {
        // A window-title OSC (`0;…`) is still stripped and sets no hyperlink.
        let runs = ANSIParser.parse("\(esc)]0;my title\u{07}body")
        #expect(runs == [ANSIRun(text: "body", style: ANSIStyle())])
    }

    @Test func malformedOSC8DoesNotClearAnOpenLink() {
        // A truncated `8` body (no `;params;URI`) is not a valid OSC 8: it must neither
        // clear an open link nor split the run. Here a bogus `ESC]8 BEL` sits between two
        // linked spans — both stay linked and merge into one run.
        let runs = ANSIParser.parse(
            "\(esc)]8;;https://x\u{07}a\(esc)]8\u{07}b\(esc)]8;;\u{07}")
        #expect(runs.map(\.text).joined() == "ab")
        #expect(runs.allSatisfy { $0.style.hyperlink == "https://x" })
    }

    // MARK: - String sequences (DCS/SOS/PM/APC) are command data, never text

    /// Treated as two-byte escapes, only the introducer was dropped and the whole body
    /// leaked into the rendered image — a tmux passthrough or kitty graphics payload
    /// printed as literal text.
    @Test(arguments: ["P", "X", "^", "_"])
    func stringSequenceBodiesNeverLeakIntoText(_ introducer: String) {
        let stream = "before\(esc)\(introducer)command-payload;123\(esc)\\after"
        #expect(ANSIParser.parse(stream).map(\.text).joined() == "beforeafter")
        // And through the full line-mode pipeline (normalize + parse), which must
        // preserve the terminator its skip relies on.
        #expect(ANSIRenderer.plainText(stream) == "beforeafter")
    }

    /// Unlike OSC, a DCS/SOS/PM/APC body ends only at ST. These payloads are
    /// binary-ish command data and tmux passthrough wraps whole inner sequences, so a
    /// raw BEL byte inside one is ordinary content — treating it as a terminator would
    /// spill the rest of the payload into the image as text.
    @Test func aBelInsideAStringSequenceIsContentNotATerminator() {
        let stream = "keep\(esc)Psixel\u{07}still-payload\(esc)\\also kept"
        #expect(ANSIParser.parse(stream).map(\.text).joined() == "keepalso kept")
        #expect(ANSIRenderer.plainText(stream) == "keepalso kept")
    }

    @Test func passthroughCarryingABelTerminatedInnerOSCIsNotTruncated() {
        // tmux passthrough wraps a whole inner sequence; a BEL-terminated OSC inside
        // one must not end the outer DCS early.
        let stream = "before\(esc)Ptmux;\(esc)]0;inner title\u{07}\(esc)\\after"
        #expect(ANSIParser.parse(stream).map(\.text).joined() == "beforeafter")
        #expect(ANSIRenderer.plainText(stream) == "beforeafter")
    }

    @Test func oscStillAcceptsBelAsATerminator() {
        // The laxity stays where it belongs: OSC's BEL terminator is an xterm
        // extension the rest of the app relies on (window titles, OSC 8 links).
        #expect(ANSIParser.parse("\(esc)]0;title\u{07}body").map(\.text).joined() == "body")
    }

    @Test func unterminatedStringSequenceConsumesToEndOfInput() {
        // A truncated capture can cut a DCS mid-body. The remainder is command data,
        // not text: dropping it beats spilling half a payload into the image.
        let stream = "shown\(esc)_Gtruncated kitty payload with no terminator"
        #expect(ANSIParser.parse(stream).map(\.text).joined() == "shown")
    }

    @Test func stringSequenceBodiesAreNotTypedIntoTheGrid() {
        // The grid emulator shares the skip: a DCS body must not be written into cells.
        let stream = "\(esc)[2;1Hrow\(esc)Ptmux;wrapped-escape\(esc)\\ok"
        var screen = TerminalScreen(columns: 40)
        screen.feed(stream)
        #expect(screen.runs().map(\.text).joined() == "\nrowok")
    }

    /// Feeding a fixed-width screen is not enough: `TerminalScreen.runs` sizes the grid
    /// from the stream *first*. The dimension and routing scanners have their own ESC
    /// handling, and dropping only the introducer left a payload counting as visible
    /// text — a 400-byte body inflated the inferred width to its 1,000-column ceiling
    /// and rewrapped the real cells (reproduced: a 848 px canvas became 7,087 px).
    @Test func aStringPayloadDoesNotInflateTheInferredWidth() {
        let payload = "q" + String(repeating: "A", count: 400)
        let withPayload = "\(esc)[2;1Hrow one\(esc)P\(payload)\(esc)\\\(esc)[3;1Hrow two"
        let without = "\(esc)[2;1Hrow one\(esc)[3;1Hrow two"

        #expect(
            TerminalScreen.inferDimensions(withPayload).columns
                == TerminalScreen.inferDimensions(without).columns)
        // And the end-to-end path agrees: same reconstruction either way.
        #expect(ANSIRenderer.plainText(withPayload) == ANSIRenderer.plainText(without))
    }

    @Test func aStringPayloadDoesNotInflateTheInferredHeight() {
        // Row inference reads only CSI positioning, but a passthrough body carries
        // escaped sequences — a CUP shape inside one must not count.
        let smuggled = "\(esc)[2;1Hrow\(esc)P\(esc)[200;1H smuggled\(esc)\\"
        #expect(
            TerminalScreen.inferDimensions(smuggled).rows
                == TerminalScreen.inferDimensions("\(esc)[2;1Hrow").rows)
    }

    @Test func aStringPayloadDoesNotDecideTheRoute() {
        // tmux passthrough wraps real escape sequences; a payload's alternate-screen or
        // erase-display bytes must not route a scrolling transcript to the grid.
        let transcript = "line one\n\(esc)P\(esc)[?1049h\(esc)[2J\(esc)[2J\(esc)\\line two"
        #expect(!TerminalScreen.usesScreenAddressing(transcript))
        #expect(ANSIRenderer.plainText(transcript) == "line one\nline two")
    }

    // MARK: - Private-parameter CSI (`<`, `=`, `>`) is vendor data, never standard

    @Test func privateParameterSGRDoesNotGhostStyleThePen() {
        // xterm's modifyOtherKeys (`ESC[>4;1m`) shares SGR's final byte. The `>4` maps
        // to the ignored -1, but the trailing `1` used to execute as real SGR bold.
        let runs = ANSIParser.parse("\(esc)[31mred\(esc)[>4;1mstill plain red\(esc)[0m")
        #expect(runs.allSatisfy { !$0.style.bold })
        #expect(runs.map(\.text).joined() == "redstill plain red")
    }

    @Test func decPrivateSGRDoesNotGhostStyleThePenEither() {
        // `?` is a private marker too, and the SGR path has no DEC branch of its own —
        // so `ESC[?4;1m` reached applySGR, where `?4` mapped to the ignored -1 but the
        // trailing `1` applied real bold. Same defect as `>`, different marker.
        let runs = ANSIParser.parse("\(esc)[31mred\(esc)[?4;1mstill plain red\(esc)[0m")
        #expect(runs.allSatisfy { !$0.style.bold })
        #expect(runs.map(\.text).joined() == "redstill plain red")
    }

    @Test func decPrivateModesStillDriveTheAlternateScreen() {
        // Adding `?` to the predicate must not disturb DECSET: the grid and the router
        // both branch on `?` before consulting it, so alt-screen capture is untouched.
        let tui = "before\(esc)[?1049h\(esc)[2J\(esc)[1;1HTUI\(esc)[?1049lafter"
        #expect(TerminalScreen.usesScreenAddressing(tui))
        #expect(ANSIRenderer.plainText(tui) == "TUI")
    }

    @Test func privateParameterCursorFinalsDoNotMoveTheGridCursor() {
        // `ESC[>5A`-shaped vendor sequences share cursor final bytes; executed as
        // standard they walk the cursor mid-frame.
        var screen = TerminalScreen(columns: 20)
        screen.feed("\(esc)[3;1Hbase\(esc)[>2Aup")
        #expect(screen.runs().map(\.text).joined() == "\n\nbaseup")
    }

    @Test func privateParameterSequencesNeverSelectTheGridOrWidenInference() {
        // A `>`-marked sequence with an ED/CUP shape is a query, not screen addressing:
        // it must not route a scrolling capture to the grid, and its numbers must not
        // inflate the inferred width.
        #expect(!TerminalScreen.usesScreenAddressing("\(esc)[>2Jplain\ntranscript"))
        #expect(TerminalScreen.inferDimensions("\(esc)[>1;200Hshort").columns == 80)
    }
}
