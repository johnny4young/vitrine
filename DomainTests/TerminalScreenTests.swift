import Testing

@testable import VitrineDomain

/// The cell-buffer VT emulator (`TerminalScreen`) that reconstructs the final screen of
/// a cursor-addressed terminal stream — the grid path for full-screen TUIs (htop/vim),
/// as opposed to the line-oriented `ANSIRenderer.normalize`.
@Suite("Terminal grid emulation")
struct TerminalGridTests {
    private let esc = "\u{1B}"

    /// Convenience: replay `text` at `columns` and read back the final screen as text.
    private func plain(_ text: String, columns: Int = 80) -> String {
        var screen = TerminalScreen(columns: columns)
        screen.feed(text)
        return screen.plainText()
    }

    // MARK: - Plain text passes through

    @Test func plainTextWithoutEscapesRoundTrips() {
        #expect(plain("hello world") == "hello world")
        #expect(plain("line one\nline two") == "line one\nline two")
    }

    // MARK: - Cursor positioning overwrites in place

    @Test func absoluteCursorPositionPlacesText() {
        // CUP to row 2, col 3 (1-based) then draw — two blank rows-worth before it.
        #expect(plain("\(esc)[2;3HX") == "\n  X")
    }

    @Test func columnAddressOverwritesEarlierCells() {
        // Draw ABC, jump to column 1 (CHA), overwrite the A.
        #expect(plain("ABC\(esc)[1GX") == "XBC")
    }

    @Test func cursorBackThenOverwrite() {
        #expect(plain("ABCDEF\(esc)[3Dxyz") == "ABCxyz")
    }

    @Test func cursorForwardSkipsCellsAsBlanks() {
        // CUF leaves the skipped cells blank (default-styled spaces).
        #expect(plain("A\(esc)[3CB") == "A   B")
    }

    // MARK: - Erase

    @Test func eraseToEndOfLineClearsTail() {
        #expect(plain("ABCDEF\(esc)[3D\(esc)[K") == "ABC")
    }

    @Test func eraseWholeLineClearsIt() {
        // EL 2 blanks the line; the cursor stays, so a redraw lands cleanly.
        #expect(plain("ABCDEF\(esc)[2K\(esc)[1GNEW") == "NEW")
    }

    @Test func eraseDisplayClearsEverythingBeforeRedraw() {
        // The htop pattern: clear the screen, home the cursor, paint a fresh frame.
        #expect(plain("old stuff\(esc)[2J\(esc)[1;1Hnew frame") == "new frame")
    }

    // MARK: - SGR per cell

    @Test func styleIsCarriedPerCell() {
        var screen = TerminalScreen(columns: 80)
        screen.feed("\(esc)[31mR\(esc)[0mX")
        let runs = screen.runs()
        #expect(runs.count == 2)
        #expect(runs[0].text == "R" && runs[0].style.foreground == .indexed(1))
        #expect(runs[1].text == "X" && runs[1].style.foreground == .default)
    }

    @Test func overwrittenCellTakesTheNewStyle() {
        // Draw a red A, then overwrite the same cell with a default-styled B.
        var screen = TerminalScreen(columns: 80)
        screen.feed("\(esc)[31mA\(esc)[0m\(esc)[1GB")
        let runs = screen.runs()
        #expect(runs.count == 1)
        #expect(runs[0].text == "B" && runs[0].style.foreground == .default)
    }

    // MARK: - Autowrap

    @Test func textAutowrapsAtTheColumnWidth() {
        #expect(plain("ABCDEFG", columns: 4) == "ABCD\nEFG")
    }

    @Test func newlineAfterFullWidthLineDoesNotDoubleAdvance() {
        #expect(plain("ABCD\nEFG", columns: 4) == "ABCD\nEFG")
        #expect(plain("ABCD\r\nEFG", columns: 4) == "ABCD\nEFG")
    }

    // MARK: - Vertical movement

    @Test func cursorUpOverwritesAnEarlierRow() {
        // Draw two rows, move up one, overwrite the start of the first.
        #expect(plain("row1\nrow2\(esc)[A\(esc)[1GR") == "Row1\nrow2")
    }

    // MARK: - Trailing blanks are trimmed

    @Test func trailingBlankRowsAreTrimmed() {
        #expect(plain("A\n\n\n") == "A")
    }

    @Test func trailingBlankCellsAreTrimmed() {
        // CUF past the text then nothing — the skipped cells must not pad the line.
        #expect(plain("hi\(esc)[20C") == "hi")
    }

    // MARK: - Alternate screen (the htop / vim capture)

    @Test func alternateScreenFrameIsCapturedOnExit() {
        // A TUI: switch to the alt screen, paint a frame, leave — the trailing shell
        // prompt on the restored primary screen must not hide the captured frame.
        let stream =
            "shell prompt $ htop\n"
            + "\(esc)[?1049h\(esc)[2J\(esc)[1;1HTUI FRAME\(esc)[?1049l"
            + "shell prompt $ "
        #expect(plain(stream) == "TUI FRAME")
    }

    @Test func alternateScreenClearedBeforeExitStillCaptures() {
        // nvim/lazygit erase the whole screen *before* leaving the alt buffer on exit;
        // the pre-clear snapshot must still recover the frame the user saw.
        let stream = "\(esc)[?1049h\(esc)[1;1HEDITOR\(esc)[2J\(esc)[?1049lshell$ "
        #expect(plain(stream) == "EDITOR")
    }

    @Test func homeThenEraseBelowBeforeExitStillCaptures() {
        // lazygit clears with ESC[H ESC[J (erase below from the origin) before exiting.
        let stream = "\(esc)[?1049h\(esc)[1;1HPANES\(esc)[H\(esc)[J\(esc)[?1049lshell$ "
        #expect(plain(stream) == "PANES")
    }

    @Test func erasingBelowAMidScreenCursorKeepsNoSnapshot() {
        let stream = "\(esc)[?1049h\(esc)[1;1HTOP\(esc)[2;1HGONE\(esc)[2;1H\(esc)[J\(esc)[?1049l"
        #expect(plain(stream) == "TOP")
    }

    @Test func altSnapshotDoesNotLeakAcrossAltSessions() {
        // A first alt session leaves a pre-clear snapshot; a second session that is
        // entered, cleared while still empty, then exited must NOT reuse that stale frame.
        let stream =
            "\(esc)[?1049h\(esc)[1;1HFIRST\(esc)[2J\(esc)[?1049l"  // draw, clear, leave
            + "PRIMARY"  // primary-screen content
            + "\(esc)[?1049h\(esc)[2J\(esc)[?1049l"  // enter, clear-while-empty, leave
        let result = plain(stream)
        #expect(!result.contains("FIRST"))  // no stale frame leaked from the first session
        #expect(result.contains("PRIMARY"))  // the real last screen
    }

    @Test func stillOnAlternateScreenReturnsItsContent() {
        // The program never left the alt screen (capture taken mid-run) — its buffer is
        // the screen to report, not the stashed primary.
        let stream = "primary\(esc)[?1049h\(esc)[1;1HALT BUFFER"
        #expect(plain(stream) == "ALT BUFFER")
    }

    // MARK: - Cursor save / restore

    @Test func saveAndRestoreCursorReturnsToTheMark() {
        // Save at col 2, wander right and draw, restore, draw at the mark.
        #expect(plain("AB\(esc)[s\(esc)[5GZ\(esc)[uC") == "ABC Z")
    }

    // MARK: - Charset designation must not leak its final byte

    @Test func charsetDesignationIsConsumedNotPrinted() {
        // `ESC (B` (designate ASCII into G0) is three bytes; htop and friends emit it
        // constantly. The final `B` must be swallowed, not printed as stray text.
        #expect(plain("A\(esc)(BC") == "AC")
        #expect(plain("\(esc)(0x\(esc)(By") == "xy")  // line-drawing in, ASCII back out
    }

    // MARK: - OSC 8 hyperlinks survive into the grid

    @Test func hyperlinkRidesOnTheCell() {
        var screen = TerminalScreen(columns: 80)
        screen.feed("\(esc)]8;;https://example.com\u{07}link\(esc)]8;;\u{07}")
        let runs = screen.runs()
        #expect(runs.count == 1)
        #expect(runs[0].text == "link")
        #expect(runs[0].style.hyperlink == "https://example.com")
    }

    // MARK: - A small realistic frame

    @Test func reconstructsAMiniBoxedFrame() {
        // Cursor-addressed lines with a box-drawing border and a colored title — the
        // shape a TUI paints. Each line is positioned absolutely, out of order.
        let frame =
            "\(esc)[2J"
            + "\(esc)[1;1H┌────────┐"
            + "\(esc)[3;1H└────────┘"
            + "\(esc)[2;1H│\(esc)[32m hello  \(esc)[0m│"
        #expect(plain(frame) == "┌────────┐\n│ hello  │\n└────────┘")
    }

    // MARK: - Static convenience

    @Test func staticRunsConvenienceMatchesInstance() {
        let viaStatic = TerminalScreen.runs("\(esc)[2;1HX", columns: 80).map(\.text).joined()
        #expect(viaStatic == "\nX")
    }

    // MARK: - Scrolling (bounded screen)

    @Test func lineFeedAtBottomScrollsTheScreen() {
        // A 3-row screen: writing a 4th line scrolls the first off the top — the bounded
        // behavior pagers (less/man) rely on, instead of growing the buffer unbounded.
        var screen = TerminalScreen(columns: 10, rows: 3)
        screen.feed("L1\nL2\nL3\nL4")
        #expect(screen.plainText() == "L2\nL3\nL4")
    }

    @Test func scrollRegionConfinesScrolling() {
        // DECSTBM keeps a header fixed while the body below it scrolls.
        var screen = TerminalScreen(columns: 12, rows: 5)
        screen.feed("\(esc)[1;1HHEADER\(esc)[2;5r\(esc)[2;1Ha\nb\nc\nd\ne")
        #expect(screen.plainText() == "HEADER\nb\nc\nd\ne")  // 'a' scrolled off, header kept
    }

    @Test func deleteLinesPullsContentUp() {
        var screen = TerminalScreen(columns: 6, rows: 4)
        screen.feed("\(esc)[1;1Hone\ntwo\nthree\nfour\(esc)[2;1H\(esc)[M")  // DL at line 2
        #expect(screen.plainText() == "one\nthree\nfour")
    }

    @Test func insertLinesPushesContentDown() {
        var screen = TerminalScreen(columns: 6, rows: 4)
        screen.feed("\(esc)[1;1Hone\ntwo\nthree\nfour\(esc)[2;1H\(esc)[L")  // IL at line 2
        #expect(screen.plainText() == "one\n\ntwo\nthree")  // 'four' pushed off the bottom
    }

    // MARK: - Character insert / delete / erase (ICH / DCH / ECH)

    @Test func insertCharsShiftsTheRowRight() {
        // ICH opens blank space at the cursor, pushing the rest right.
        #expect(plain("ABCDEF\(esc)[3D\(esc)[2@") == "ABC  DEF")
    }

    @Test func insertCharsPushedPastWidthFallOff() {
        // ICH at the line start on a narrow screen drops the cells pushed past the margin.
        #expect(plain("ABCD\(esc)[1G\(esc)[2@", columns: 4) == "  AB")
    }

    @Test func deleteCharsPullsTheRowLeft() {
        // DCH removes cells at the cursor; the tail slides left (backfilled blanks trim off).
        #expect(plain("ABCDEF\(esc)[3D\(esc)[2P") == "ABCF")
    }

    @Test func eraseCharsBlanksInPlaceWithoutShifting() {
        // ECH blanks a bounded count from the cursor but leaves the rest where it is.
        #expect(plain("ABCDEF\(esc)[3D\(esc)[2X") == "ABC  F")
    }

    @Test func characterEditCountDefaultsToOne() {
        // An omitted count means 1, the CSI convention.
        #expect(plain("ABC\(esc)[1G\(esc)[P") == "BC")  // DCH deletes the A
        #expect(plain("ABC\(esc)[1G\(esc)[@") == " ABC")  // ICH opens one blank at the start
    }

    @Test func characterEditsDoNotSplitWideCells() {
        // Targeting the right half of a wide cell must not leave a visible glyph whose
        // continuation was deleted, blanked, or shifted away.
        #expect(plain("你Z\(esc)[2G\(esc)[P") == " Z")  // DCH at the continuation
        #expect(plain("你Z\(esc)[2G\(esc)[X") == "  Z")  // ECH at the continuation
        #expect(plain("你Z\(esc)[2G\(esc)[@") == "   Z")  // ICH inside the wide cell
    }

    // MARK: - Background color erase

    private func runs(_ text: String, columns: Int) -> [ANSIRun] {
        var screen = TerminalScreen(columns: columns, rows: 4)
        screen.feed(text)
        return screen.runs()
    }

    @Test func eraseToEndOfLineFillsTheMarginWithThePenBackground() {
        let green = ANSIStyle(background: .indexed(2))
        #expect(
            runs("\(esc)[42mAB\(esc)[K\(esc)[0m", columns: 10)
                == [ANSIRun(text: "AB        ", style: green)])
    }

    @Test func eraseWholeLineAndDisplayUseThePenBackground() {
        let blue = ANSIStyle(background: .indexed(4))
        #expect(
            runs("x\(esc)[44m\(esc)[2K\(esc)[0m", columns: 4) == [
                ANSIRun(text: "    ", style: blue)
            ])
        let screen = runs("\(esc)[44m\(esc)[2J\(esc)[0m", columns: 3)
        #expect(screen.filter { $0.style == blue }.map(\.text) == ["   ", "   ", "   ", "   "])
    }

    @Test func eraseCharsAndInsertedCellsUseThePenBackground() {
        let red = ANSIStyle(background: .indexed(1))
        #expect(
            runs("ABCD\(esc)[1G\(esc)[41m\(esc)[2X\(esc)[0m", columns: 6)
                == [ANSIRun(text: "  ", style: red), ANSIRun(text: "CD", style: ANSIStyle())])
        #expect(
            runs("AB\(esc)[1G\(esc)[41m\(esc)[@\(esc)[0m", columns: 4)
                == [ANSIRun(text: " ", style: red), ANSIRun(text: "AB", style: ANSIStyle())])
    }

    @Test func defaultBackgroundEraseStillTrims() {
        #expect(
            runs("ABCDEF\(esc)[3D\(esc)[K", columns: 10) == [
                ANSIRun(text: "ABC", style: ANSIStyle())
            ])
    }

    @Test func coloredClearOnExitKeepsThePreClearFrame() {
        let stream = "\(esc)[?1049hframe\(esc)[44m\(esc)[2J\(esc)[0m\(esc)[?1049l$ "
        #expect(plain(stream) == "frame")
    }

    // MARK: - Wide (double-width) characters & combining marks

    @Test func wideCharacterAdvancesTwoColumns() {
        // A CJK char occupies two cells, so a following char lands two columns on — no
        // overwrite of its right half.
        #expect(plain("AB你CD") == "AB你CD")
        // Proof via absolute positioning: 你 fills columns 1-2, so column 3 is just after.
        #expect(plain("你\(esc)[3GX") == "你X")
    }

    @Test func wideCharacterAutowrapsInsteadOfSplitting() {
        // With a single column left, a wide char wraps to the next line rather than
        // straddling the right edge.
        #expect(plain("AB你", columns: 3) == "AB\n你")
    }

    @Test func wideCharacterOnAOneColumnGridStaysInsideTheMargin() {
        // The degenerate `--terminal-width 1` grid: a wide char cannot fit its
        // continuation cell, so it collapses to its head instead of writing past
        // column 0 (and must not burn a blank row on a phantom wrap).
        #expect(plain("你", columns: 1) == "你")
        #expect(plain("你你", columns: 1) == "你\n你")
        #expect(plain("🚀X", columns: 1) == "🚀\nX")
    }

    @Test func emojiCountsAsWide() {
        #expect(plain("🚀X") == "🚀X")
        #expect(plain("A🚀", columns: 2) == "A\n🚀")  // wraps, not split
    }

    @Test func combiningMarkRidesTheBaseWithoutAdvancing() {
        // e + U+0301 (combining acute) share one cell, so on a 2-column screen "éXY" still
        // wraps after the X — the mark consumed no column of its own.
        let acute = "\u{0301}"
        #expect(plain("e\(acute)XY", columns: 2) == "e\(acute)X\nY")
    }

    @Test func overwritingAWideCharClearsItsOrphanedHalf() {
        // Redraw over a wide char: the orphaned half must not survive as a stray glyph.
        #expect(plain("你\(esc)[1GX") == "X")  // overwrite the head → continuation cleared
        #expect(plain("你\(esc)[2GY") == " Y")  // overwrite the tail → headless half cleared
    }

    @Test func erasingFromWideContinuationClearsTheWholeCell() {
        // EL starts at the cursor. If that cursor is on a wide char's continuation, the head
        // to its left must be removed too; otherwise the final text shows an impossible
        // half-erased wide glyph.
        #expect(plain("A你Z\(esc)[3G\(esc)[K") == "A")
    }

    @Test func cjkLineRoundTripsThroughTheGrid() {
        // A full CJK line in an addressed (grid-mode) frame reconstructs intact.
        #expect(plain("\(esc)[2J\(esc)[1;1H日本語 test") == "日本語 test")
    }

    @Test func inferRowsFromBottomAddressing() {
        // Addressed bottom row, no addressing default (40), and minimum floor (24).
        #expect(TerminalScreen.inferDimensions("\(esc)[34;1Hstatus").rows == 34)
        #expect(TerminalScreen.inferDimensions("plain \(esc)[31mtext\(esc)[0m").rows == 40)
        #expect(TerminalScreen.inferDimensions("\(esc)[2;1Hx").rows == 24)
    }

    // MARK: - Detection: line vs grid routing

    @Test func plainColoredOutputStaysLineMode() {
        #expect(!TerminalScreen.usesScreenAddressing("\(esc)[31mred\(esc)[0m plain"))
        // A progress bar (CR + erase-line) is the line-mode idiom, not a full screen.
        #expect(!TerminalScreen.usesScreenAddressing("10%\r20%\r\(esc)[Kdone"))
        // Bare cursor-home alone isn't enough to call it a TUI.
        #expect(!TerminalScreen.usesScreenAddressing("\(esc)[Hhi"))
    }

    @Test func cursorAddressedOutputUsesGrid() {
        // The alt screen, absolute CUP, VPA, and *repeated* erase-display each mark a
        // TUI. A single ED is deliberately absent here: alone it is the `clear` idiom
        // and stays in line mode (covered below).
        #expect(TerminalScreen.usesScreenAddressing("\(esc)[?1049hframe\(esc)[?1049l"))
        #expect(TerminalScreen.usesScreenAddressing("\(esc)[2Jone\(esc)[2Jtwo"))
        #expect(TerminalScreen.usesScreenAddressing("\(esc)[5;10Hx"))
        #expect(TerminalScreen.usesScreenAddressing("\(esc)[3dx"))
    }

    @Test func anInterruptedCSIDoesNotEndTheRoutingScan() {
        // A C0 byte aborts the first CSI; the alt-screen and CUP after it still count.
        #expect(
            TerminalScreen.usesScreenAddressing("\(esc)[\n\(esc)[?1049h\(esc)[5;5Hx\(esc)[?1049l"))
    }

    @Test func inferColumnsFloorsAt80AndWidensForContent() {
        #expect(TerminalScreen.inferDimensions("short").columns == 80)
        #expect(TerminalScreen.inferDimensions(String(repeating: "x", count: 120)).columns == 120)
        // CUP jumps to column 200 and "edge" advances three further columns (200..203).
        #expect(TerminalScreen.inferDimensions("\(esc)[1;200Hedge").columns == 203)
    }

    @Test func inferColumnsCountsWideCharactersAsTwoColumns() {
        // 50 CJK chars span 100 terminal columns; scalar-counting would under-measure to
        // the 80 floor and wrap the line early.
        #expect(TerminalScreen.inferDimensions(String(repeating: "你", count: 50)).columns == 100)
    }

    @Test func inferColumnsIgnoresEscapeBodies() {
        let longURI = "https://example.com/" + String(repeating: "x", count: 200)
        #expect(
            TerminalScreen.inferDimensions("\(esc)]8;;\(longURI)\u{07}link\(esc)]8;;\u{07}")
                .columns == 80)
        #expect(TerminalScreen.inferDimensions("A\(esc)(BC").columns == 80)
    }

    // MARK: - Hostile parameter magnitudes

    /// Cursor motion adds the CSI parameter to the current position *before* clamping, so
    /// an unbounded parameter used to overflow `Int` and trap the process (SIGTRAP, exit
    /// 133) instead of saturating. A terminal capture is whatever a program printed, and
    /// `vgrab` pipes it straight in, so this was reachable from ordinary use.
    ///
    /// The cursor must be off column/row zero first: `0 + Int.max` is representable, and
    /// only a nonzero starting position actually overflows.
    @Test(arguments: ["B", "C", "E", "X", "S", "T", "L", "M", "@", "P"])
    func hugeCSIParameterSaturatesInsteadOfTrapping(_ finalByte: String) {
        let huge = String(Int.max)
        let stream = "\(esc)[2J\(esc)[5;10Hx\(esc)[\(huge)\(finalByte)done"
        // Reaching this line at all is the assertion: an overflow traps rather than throws.
        #expect(!plain(stream).isEmpty)
    }

    @Test func hugeCursorMotionLandsAtTheScreenEdgeNotBeyondIt() {
        // Saturation must still respect the screen bounds, so the clamp — not the raw
        // parameter — decides the final position.
        let huge = String(Int.max)
        let forward = plain("\(esc)[2J\(esc)[1;5Hx\(esc)[\(huge)CY", columns: 20)
        #expect(forward.contains("Y"))
        #expect(forward.split(separator: "\n").allSatisfy { $0.count <= 20 })
    }

    @Test func hugeScrollRegionParametersDoNotTrap() {
        // DECSTBM subtracts 1 from each bound before clamping, a second overflow shape.
        let huge = String(Int.max)
        #expect(!plain("\(esc)[2J\(esc)[\(huge);\(huge)r\(esc)[1;1Hx").isEmpty)
    }
}

extension TerminalScreen {
    /// The final screen with styling dropped.
    func plainText() -> String { runs().map(\.text).joined() }
}
