import Foundation
import GhosttyVt

/// Replays a terminal VT byte stream through `libghostty-vt` into `TerminalCell` rows,
/// preserving Vitrine's symbolic `ANSIColor` palette indices, OSC 8 hyperlinks, cursor
/// visibility/position, and pre-clear alternate-screen snapshots (`htop`, `nvim`, `lazygit`).
enum GhosttyTerminalEngine {
    struct Snapshot: Sendable {
        var rows: [[TerminalCell]]
        var finalFrame: [[TerminalCell]]
        var cursorRow: Int
        var cursorCol: Int
        var cursorVisible: Bool
        var inAltScreen: Bool
        var hasCapturedAltFrame: Bool
    }

    private struct TerminalHandles {
        let terminal: GhosttyTerminal
        let renderState: GhosttyRenderState
        let rowIterator: GhosttyRenderStateRowIterator
        let rowCells: GhosttyRenderStateRowCells
    }

    /// Allocates and frees the four `libghostty-vt` handles together so `replay` and
    /// `replayTimed` share one lifecycle boundary.
    private static func withTerminalHandles<Result>(
        columns: UInt16,
        rows: UInt16,
        enableLineFeedNewline: Bool,
        body: (TerminalHandles) -> Result
    ) -> Result? {
        var terminal: GhosttyTerminal?
        guard ghostty_terminal_new(nil, &terminal, columns, rows) == GHOSTTY_SUCCESS,
            let terminal
        else { return nil }
        defer { ghostty_terminal_free(terminal) }

        configure(terminal, enableLineFeedNewline: enableLineFeedNewline)

        var renderState: GhosttyRenderState?
        guard ghostty_render_state_new(nil, &renderState) == GHOSTTY_SUCCESS, let renderState
        else { return nil }
        defer { ghostty_render_state_free(renderState) }

        var rowIterator: GhosttyRenderStateRowIterator?
        guard
            ghostty_render_state_row_iterator_new(nil, &rowIterator) == GHOSTTY_SUCCESS,
            let rowIterator
        else { return nil }
        defer { ghostty_render_state_row_iterator_free(rowIterator) }

        var rowCells: GhosttyRenderStateRowCells?
        guard
            ghostty_render_state_row_cells_new(nil, &rowCells) == GHOSTTY_SUCCESS,
            let rowCells
        else { return nil }
        defer { ghostty_render_state_row_cells_free(rowCells) }

        return body(
            TerminalHandles(
                terminal: terminal,
                renderState: renderState,
                rowIterator: rowIterator,
                rowCells: rowCells))
    }

    /// Replays `text` on a fresh `GhosttyTerminal` sized to `columns` × `screenRows`.
    /// Each call owns its terminal handle locally so it stays safe from any actor or task.
    static func replay(_ text: String, columns: Int, rows screenRows: Int) -> Snapshot {
        let clampedCols = UInt16(clamping: max(1, min(columns, 1000)))
        let clampedRows = UInt16(clamping: max(1, min(screenRows, 1000)))
        let rowCount = Int(clampedRows)
        let hasCR = text.contains("\r")

        return withTerminalHandles(
            columns: clampedCols, rows: clampedRows, enableLineFeedNewline: !hasCR
        ) { handles in
            let terminal = handles.terminal
            let renderState = handles.renderState
            let rowIterator = handles.rowIterator
            let rowCells = handles.rowCells

            var capturedAltFrame: [[TerminalCell]]?
            var altSnapshot: [[TerminalCell]]?
            var dirtySinceSnapshot = false
            var graphemeBuf = [UInt8](repeating: 0, count: 64)

            func snapshotCurrentFrame() -> [[TerminalCell]] {
                dirtySinceSnapshot = false
                return readFrame(
                    terminal: terminal,
                    renderState: renderState,
                    rowIterator: rowIterator,
                    rowCells: rowCells,
                    rowCount: rowCount,
                    graphemeBuf: &graphemeBuf)
            }

            // Split writes only at alt-screen enter/leave and in-alt full clears so TUI
            // captures preserve the last painted frame before the app wipes or exits alt screen.
            var copy = text
            copy.withUTF8 { buffer in
                let count = buffer.count
                guard let base = buffer.baseAddress, count > 0 else { return }

                var chunkStart = 0
                var index = 0
                while index < count {
                    guard buffer[index] == 0x1B, index + 1 < count else {
                        index += 1
                        continue
                    }
                    let next = buffer[index + 1]
                    if next == 0x1B {
                        index += 1
                        continue
                    }
                    if next == 0x5D {  // OSC
                        index = skipOSC(buffer, from: index + 2)
                        continue
                    }
                    if isStringIntroducer(next) {  // DCS / SOS / PM / APC
                        index = skipStringSequence(buffer, from: index + 2)
                        continue
                    }
                    guard next == 0x5B else {  // CSI
                        if (0x20...0x2F).contains(next) {
                            var cursor = index + 1
                            while cursor < count, (0x20...0x2F).contains(buffer[cursor]) {
                                cursor += 1
                            }
                            if cursor < count, (0x30...0x7E).contains(buffer[cursor]) {
                                index = cursor + 1
                            } else {
                                index = cursor
                            }
                        } else {
                            index += 2
                        }
                        continue
                    }

                    let (paramStart, paramEnd, hasIntermediates, finalByte, seqEnd) = scanCSI(
                        buffer, from: index + 2)
                    guard let finalByte, !hasIntermediates else {
                        index = seqEnd
                        continue
                    }
                    guard
                        let boundary = classifyBoundary(
                            buffer: buffer, paramStart: paramStart, paramEnd: paramEnd,
                            finalByte: finalByte)
                    else {
                        index = seqEnd
                        continue
                    }

                    if index > chunkStart {
                        ghostty_terminal_vt_write(
                            terminal, base.advanced(by: chunkStart), index - chunkStart)
                        dirtySinceSnapshot = true
                    }

                    let onAlt = activeScreen(of: terminal) == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
                    switch boundary {
                    case .enterAlt:
                        if !onAlt {
                            altSnapshot = nil
                            capturedAltFrame = nil
                            dirtySinceSnapshot = false
                            // Full-screen TUIs use bare LF as vertical cursor-down (cud1), not CRLF.
                            setLineFeedNewline(terminal, enabled: false)
                        }
                    case .leaveAlt:
                        if onAlt {
                            let live = dirtySinceSnapshot ? snapshotCurrentFrame() : nil
                            if let live, isPopulated(live) {
                                capturedAltFrame = live
                            } else if let fallback = altSnapshot, isPopulated(fallback) {
                                capturedAltFrame = fallback
                            } else {
                                capturedAltFrame = nil
                            }
                            altSnapshot = nil
                        }
                    case .eraseDisplayAll:
                        if onAlt, dirtySinceSnapshot {
                            let live = snapshotCurrentFrame()
                            if isPopulated(live) { altSnapshot = live }
                        }
                    case .eraseDisplayBelow:
                        if onAlt, dirtySinceSnapshot, cursorPosition(of: terminal) == (0, 0) {
                            let live = snapshotCurrentFrame()
                            if isPopulated(live) { altSnapshot = live }
                        }
                    }

                    ghostty_terminal_vt_write(terminal, base.advanced(by: index), seqEnd - index)
                    if boundary == .leaveAlt, onAlt, !hasCR {
                        setLineFeedNewline(terminal, enabled: true)
                    }
                    chunkStart = seqEnd
                    index = seqEnd
                }

                if chunkStart < count {
                    ghostty_terminal_vt_write(
                        terminal, base.advanced(by: chunkStart), count - chunkStart)
                }
            }

            let liveRows = snapshotCurrentFrame()
            let onAlt = activeScreen(of: terminal) == GHOSTTY_TERMINAL_SCREEN_ALTERNATE
            let (cursorRow, cursorCol) = cursorPosition(of: terminal)
            var visible = true
            _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, &visible)

            let finalFrame: [[TerminalCell]]
            let hasCapturedAlt: Bool
            if onAlt {
                finalFrame = isPopulated(liveRows) ? liveRows : (altSnapshot ?? liveRows)
                hasCapturedAlt = false
            } else if let alt = capturedAltFrame, isPopulated(alt) {
                finalFrame = alt
                hasCapturedAlt = true
            } else {
                finalFrame = liveRows
                hasCapturedAlt = false
            }

            return Snapshot(
                rows: liveRows,
                finalFrame: finalFrame,
                cursorRow: cursorRow,
                cursorCol: cursorCol,
                cursorVisible: visible,
                inAltScreen: onAlt,
                hasCapturedAltFrame: hasCapturedAlt)
        } ?? emptySnapshot(rows: rowCount)
    }

    /// A single timed frame captured while replaying a `.cast` recording through `libghostty-vt`.
    struct TimedSnapshot: Equatable, Sendable {
        var rows: [[TerminalCell]]
        /// How many columns row `i` fills before its line goes on in row `i + 1`, or 0 where the
        /// line ends. A wrap that a prompt mark ended still counts: redaction needs the line.
        var wrapColumns: [Int]
        var cursorRow: Int
        var cursorCol: Int
        var cursorVisible: Bool
        var columns: Int
        var screenRows: Int
        var duration: Double
    }

    struct TimedReplayResult: Equatable, Sendable {
        var snapshots: [TimedSnapshot]
        /// Screens just past the duration cap. They are never shown, only scanned, so a secret
        /// still being typed at the cap is recognized.
        var overflow: [TimedSnapshot] = []
        var isTruncated: Bool
    }

    /// How far past the cap the replay continues for `overflow`.
    private static let overflowSeconds = 30.0

    /// Replays `recording` chronologically through one `GhosttyTerminal`, handling `"o"`
    /// output bytes and `"r"` resizes, capping idle gaps (`idleLimit`), coalescing bursts
    /// to `maxFramesPerSecond`, capping total duration (`maximumDuration`), and deduplicating
    /// identical consecutive frames.
    static func replayTimed(
        _ recording: AsciinemaCast.Recording,
        idleLimit: Double?,
        maxFramesPerSecond: Int,
        maximumDuration: Double,
        finalHold: Double
    ) -> TimedReplayResult {
        guard !recording.events.isEmpty else {
            return TimedReplayResult(snapshots: [], isTruncated: false)
        }

        var currentCols = max(1, min(recording.width, 1000))
        var currentRows = max(1, min(recording.height, 1000))
        let hasCR = recording.events.contains { event in
            if case .output(let text) = event.kind { return text.contains("\r") }
            return false
        }

        return withTerminalHandles(
            columns: UInt16(currentCols),
            rows: UInt16(currentRows),
            enableLineFeedNewline: !hasCR
        ) { handles in
            let terminal = handles.terminal
            let renderState = handles.renderState
            let rowIterator = handles.rowIterator
            let rowCells = handles.rowCells

            var graphemeBuf = [UInt8](repeating: 0, count: 64)
            let cappedDuration = max(0.1, maximumDuration)
            let effectiveFinalHold = max(0.1, finalHold)
            let minStep = 1.0 / Double(max(1, maxFramesPerSecond))

            // Normalize every event onto the capped timeline first so burst coalescing and
            // duration math share one source of truth.
            struct AdjustedEvent {
                let time: Double
                let kind: AsciinemaCast.Event.Kind
            }
            var adjusted: [AdjustedEvent] = []
            adjusted.reserveCapacity(recording.events.count)
            var previousRaw = recording.events[0].time
            var timelineTime = 0.0
            var isTruncated = false
            for event in recording.events {
                let rawGap = max(0, event.time - previousRaw)
                previousRaw = event.time
                let gap =
                    if let idleLimit, idleLimit > 0 { min(rawGap, idleLimit) } else { rawGap }
                timelineTime += gap
                if timelineTime > cappedDuration { isTruncated = true }
                if timelineTime > cappedDuration + overflowSeconds { break }
                adjusted.append(AdjustedEvent(time: timelineTime, kind: event.kind))
            }
            guard !adjusted.isEmpty else {
                return TimedReplayResult(snapshots: [], isTruncated: isTruncated)
            }

            var endedWraps = EndedWraps()
            defer { endedWraps.free() }
            var markScanner = PromptMarkScanner()

            func applyEvent(_ kind: AsciinemaCast.Event.Kind) {
                switch kind {
                case .output(let chunk):
                    var copy = chunk
                    copy.withUTF8 { buffer in
                        guard let base = buffer.baseAddress else { return }
                        var start = 0
                        while let end = markScanner.nextMark(in: buffer, from: start) {
                            // The mark has no effect before its terminator, so the wrap is intact.
                            ghostty_terminal_vt_write(terminal, base + start, end - start)
                            start = end
                            endedWraps.recordWrap(atCursorOf: terminal, columns: currentCols)
                        }
                        if start < buffer.count {
                            ghostty_terminal_vt_write(terminal, base + start, buffer.count - start)
                        }
                    }
                case .resize(let columns, let rows):
                    // A reference to an erased cell would change how the library reflows its row.
                    _ = endedWraps.columnsByRow(in: terminal)
                    let nextCols = max(1, min(columns, 1000))
                    let nextRows = max(1, min(rows, 1000))
                    if ghostty_terminal_resize(
                        terminal, UInt16(nextCols), UInt16(nextRows), 0, 0) == GHOSTTY_SUCCESS
                    {
                        currentCols = nextCols
                        currentRows = nextRows
                    }
                }
            }

            func capture(duration: Double) -> TimedSnapshot {
                var (rows, wraps) = readTimedFrame(
                    terminal: terminal,
                    renderState: renderState,
                    rowIterator: rowIterator,
                    rowCells: rowCells,
                    rowCount: currentRows,
                    columns: currentCols,
                    graphemeBuf: &graphemeBuf)
                for (row, columns) in endedWraps.columnsByRow(in: terminal) where row < wraps.count
                {
                    wraps[row] = max(wraps[row], columns)
                }
                let (cursorRow, cursorCol) = cursorPosition(of: terminal)
                var visible = true
                _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, &visible)
                return TimedSnapshot(
                    rows: rows,
                    wrapColumns: wraps,
                    cursorRow: cursorRow,
                    cursorCol: cursorCol,
                    cursorVisible: visible,
                    columns: currentCols,
                    screenRows: currentRows,
                    duration: duration)
            }

            var frames: [TimedSnapshot] = []
            var overflow: [TimedSnapshot] = []
            var previousRows: [[TerminalCell]] = []
            var previousRowIndex: [[TerminalCell]: [TerminalCell]] = [:]
            var index = 0
            while index < adjusted.count {
                guard !Task.isCancelled else { break }
                let bucketStart = adjusted[index].time
                let isVisible = bucketStart <= cappedDuration
                applyEvent(adjusted[index].kind)
                index += 1
                // Coalesce rapid bursts inside one frame interval so high-throughput dumps do
                // not create thousands of redundant snapshots.
                while index < adjusted.count, adjusted[index].time - bucketStart < minStep,
                    (adjusted[index].time <= cappedDuration) == isVisible
                {
                    applyEvent(adjusted[index].kind)
                    index += 1
                }

                let duration: Double
                if index < adjusted.count, adjusted[index].time <= cappedDuration {
                    duration = max(minStep, adjusted[index].time - bucketStart)
                } else {
                    let remaining = max(0.0, cappedDuration - bucketStart)
                    duration = min(effectiveFinalHold, max(minStep, remaining))
                }

                var snapshot = capture(duration: duration)
                // Rows that stayed or scrolled share storage, so a long recording of a busy
                // screen does not keep a full grid per frame.
                var nextRowIndex: [[TerminalCell]: [TerminalCell]] = [:]
                nextRowIndex.reserveCapacity(snapshot.rows.count)
                for row in snapshot.rows.indices where !snapshot.rows[row].isEmpty {
                    let cells = snapshot.rows[row]
                    if row < previousRows.count, previousRows[row] == cells {
                        snapshot.rows[row] = previousRows[row]
                    } else if let shared = previousRowIndex[cells] {
                        snapshot.rows[row] = shared
                    }
                    nextRowIndex[snapshot.rows[row]] = snapshot.rows[row]
                }
                previousRows = snapshot.rows
                previousRowIndex = nextRowIndex
                guard isVisible else {
                    overflow.append(snapshot)
                    continue
                }
                if let last = frames.last,
                    last.rows == snapshot.rows,
                    last.wrapColumns == snapshot.wrapColumns,
                    last.cursorRow == snapshot.cursorRow,
                    last.cursorCol == snapshot.cursorCol,
                    last.cursorVisible == snapshot.cursorVisible,
                    last.columns == snapshot.columns,
                    last.screenRows == snapshot.screenRows
                {
                    frames[frames.count - 1].duration += duration
                } else {
                    frames.append(snapshot)
                }
            }

            return TimedReplayResult(
                snapshots: frames, overflow: overflow, isTruncated: isTruncated)
        } ?? TimedReplayResult(snapshots: [], isTruncated: false)
    }

    /// Finds the prompt marks that can end a wrap (`OSC 133;A` and `133;N`), also when one is
    /// split across events.
    private struct PromptMarkScanner {
        private static let prefix = Array("\u{1B}]133;".utf8)
        private var matched = 0

        /// The index after the letter of the next mark, which is before its terminator.
        mutating func nextMark(in bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int? {
            for index in start..<bytes.count {
                let byte = bytes[index]
                if byte == 0x1B {
                    matched = 1
                } else if matched == 0 || byte < 0x20 {
                    continue  // The library ignores control characters inside a sequence.
                } else if matched == Self.prefix.count {
                    matched = 0
                    if byte == UInt8(ascii: "A") || byte == UInt8(ascii: "N") { return index + 1 }
                } else {
                    matched = byte == Self.prefix[matched] ? matched + 1 : 0
                }
            }
            return nil
        }
    }

    /// The rows whose wrap a prompt mark ended, each known by a library reference to its last
    /// cell. It moves with the text when output scrolls or the screen resizes, but not when rows
    /// are pushed down.
    private struct EndedWraps {
        /// Each reference slows down every scroll, so past this many the oldest are forgotten.
        private static let limit = 64
        private var wraps: [(lastCell: GhosttyTrackedGridRef, screen: GhosttyTerminalScreen)] = []

        /// Records the wrap, if any, that a prompt mark at the cursor is about to end.
        mutating func recordWrap(atCursorOf terminal: GhosttyTerminal, columns: Int) {
            let cursor = cursorPosition(of: terminal)
            // Past column 0 the mark first moves to the next row.
            let row = cursor.col == 0 ? cursor.row - 1 : cursor.row
            guard row >= 0 else { return }
            var point = GhosttyPoint(
                tag: GHOSTTY_POINT_TAG_ACTIVE,
                value: GhosttyPointValue(
                    coordinate: GhosttyPointCoordinate(x: UInt16(columns - 1), y: UInt32(row))))
            var cell = GhosttyGridRef()
            var rawRow: GhosttyRow = 0
            var isWrapped = false
            var lastCell: GhosttyTrackedGridRef?
            guard ghostty_terminal_grid_ref(terminal, point, &cell) == GHOSTTY_SUCCESS else {
                return
            }
            // A wide character that did not fit leaves the last column empty.
            if columns > 1, !Self.hasText(cell) { point.value.coordinate.x -= 1 }
            guard ghostty_grid_ref_row(&cell, &rawRow) == GHOSTTY_SUCCESS,
                ghostty_row_get(rawRow, GHOSTTY_ROW_DATA_WRAP, &isWrapped) == GHOSTTY_SUCCESS,
                isWrapped,
                ghostty_terminal_grid_ref_track(terminal, point, &lastCell) == GHOSTTY_SUCCESS,
                let lastCell
            else { return }
            wraps.append((lastCell, activeScreen(of: terminal)))

            guard wraps.count >= 2 * Self.limit else { return }
            _ = columnsByRow(in: terminal)
            let excess = max(0, wraps.count - Self.limit)
            for wrap in wraps.prefix(excess) { ghostty_tracked_grid_ref_free(wrap.lastCell) }
            wraps.removeFirst(excess)
        }

        /// How many columns the text of each recorded row fills on the active screen. Forgets the
        /// rows that were erased, scrolled off or recorded twice.
        mutating func columnsByRow(in terminal: GhosttyTerminal) -> [Int: Int] {
            guard !wraps.isEmpty else { return [:] }
            var columns: [GhosttyTerminalScreen.RawValue: [Int: Int]] = [:]
            wraps.removeAll { lastCell, screen in
                if let point = Self.textPosition(of: lastCell),
                    columns[screen.rawValue]?[Int(point.y)] == nil
                {
                    columns[screen.rawValue, default: [:]][Int(point.y)] = Int(point.x) + 1
                    return false
                }
                ghostty_tracked_grid_ref_free(lastCell)
                return true
            }
            return columns[activeScreen(of: terminal).rawValue] ?? [:]
        }

        func free() {
            for wrap in wraps { ghostty_tracked_grid_ref_free(wrap.lastCell) }
        }

        /// Where the referenced cell is on its screen, or `nil` if its text is gone.
        private static func textPosition(
            of reference: GhosttyTrackedGridRef
        ) -> GhosttyPointCoordinate? {
            var cell = GhosttyGridRef()
            var point = GhosttyPointCoordinate()
            guard ghostty_tracked_grid_ref_snapshot(reference, &cell) == GHOSTTY_SUCCESS,
                hasText(cell),
                ghostty_tracked_grid_ref_point(reference, GHOSTTY_POINT_TAG_ACTIVE, &point)
                    == GHOSTTY_SUCCESS
            else { return nil }
            return point
        }

        private static func hasText(_ reference: GhosttyGridRef) -> Bool {
            var reference = reference
            var cell: GhosttyCell = 0
            var hasText = false
            _ = ghostty_grid_ref_cell(&reference, &cell)
            _ = ghostty_cell_get(cell, GHOSTTY_CELL_DATA_HAS_TEXT, &hasText)
            return hasText
        }
    }

    private static func readTimedFrame(
        terminal: GhosttyTerminal,
        renderState: GhosttyRenderState,
        rowIterator: GhosttyRenderStateRowIterator,
        rowCells: GhosttyRenderStateRowCells,
        rowCount: Int,
        columns: Int,
        graphemeBuf: inout [UInt8]
    ) -> (rows: [[TerminalCell]], wraps: [Int]) {
        guard ghostty_render_state_update(renderState, terminal) == GHOSTTY_SUCCESS else {
            return (
                Array(repeating: [], count: rowCount),
                Array(repeating: 0, count: rowCount)
            )
        }
        var iteratorRef: GhosttyRenderStateRowIterator? = rowIterator
        guard
            ghostty_render_state_get(
                renderState, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iteratorRef)
                == GHOSTTY_SUCCESS
        else {
            return (
                Array(repeating: [], count: rowCount),
                Array(repeating: 0, count: rowCount)
            )
        }

        var rows: [[TerminalCell]] = []
        var wraps: [Int] = []
        rows.reserveCapacity(rowCount)
        wraps.reserveCapacity(rowCount)
        var rowIndex: UInt32 = 0

        while ghostty_render_state_row_iterator_next(rowIterator) {
            var wrapped = false
            var rawRow: GhosttyRow = 0
            if ghostty_render_state_row_get(
                rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_RAW, &rawRow) == GHOSTTY_SUCCESS
            {
                _ = ghostty_row_get(rawRow, GHOSTTY_ROW_DATA_WRAP, &wrapped)
            }

            var cellsRef: GhosttyRenderStateRowCells? = rowCells
            guard
                ghostty_render_state_row_get(
                    rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellsRef) == GHOSTTY_SUCCESS
            else {
                rows.append([])
                wraps.append(wrapped ? columns : 0)
                rowIndex += 1
                continue
            }

            var row: [TerminalCell] = []
            var colIndex: UInt16 = 0
            while ghostty_render_state_row_cells_next(rowCells) {
                var rawCell: GhosttyCell = 0
                _ = ghostty_render_state_row_cells_get(
                    rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell)

                var wide = GHOSTTY_CELL_WIDE_NARROW
                _ = ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide)

                let style = readStyle(
                    terminal: terminal,
                    rowCells: rowCells,
                    rawCell: rawCell,
                    rowIndex: rowIndex,
                    colIndex: colIndex)

                switch wide {
                case GHOSTTY_CELL_WIDE_SPACER_TAIL:
                    row.append(TerminalCell(content: .continuation, style: style))
                case GHOSTTY_CELL_WIDE_SPACER_HEAD:
                    row.append(TerminalCell(content: .grapheme(" "), style: style))
                default:
                    let text = readGrapheme(rowCells: rowCells, buffer: &graphemeBuf)
                    row.append(TerminalCell(content: .grapheme(text), style: style))
                }
                colIndex &+= 1
            }

            while let last = row.last, last.isBlank { row.removeLast() }
            rows.append(row)
            wraps.append(wrapped ? columns : 0)
            rowIndex += 1
        }

        while rows.count < rowCount {
            rows.append([])
            wraps.append(0)
        }
        return (rows, wraps)
    }

    /// Replays `text` and flattens the final frame into styled runs using the same
    /// trimming and cursor-overlay policy as ``TerminalScreen``.
    static func runs(
        _ text: String, columns: Int, rows screenRows: Int, cursor style: TerminalCursorStyle
    ) -> [ANSIRun] {
        let snapshot = replay(text, columns: columns, rows: screenRows)
        var screen = TerminalScreen(columns: columns, rows: screenRows)
        screen.apply(snapshot)
        return screen.runs(cursor: style)
    }

    // MARK: - Terminal setup

    private static func configure(_ terminal: GhosttyTerminal, enableLineFeedNewline: Bool) {
        // Bounded screen without scrollback matches TUI viewport replay and caps RAM.
        var maxScrollback: Int = 0
        _ = ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &maxScrollback)
        // Untrusted captures must not allocate Kitty graphics buffers.
        var imageLimit: UInt64 = 0
        _ = ghostty_terminal_set(
            terminal, GHOSTTY_TERMINAL_OPT_KITTY_IMAGE_STORAGE_LIMIT, &imageLimit)

        var graphemeConfig = GhosttyTerminalModeConfig(
            mode: ghostty_mode_new(2027, false), value: true)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &graphemeConfig)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE, &graphemeConfig)

        if enableLineFeedNewline {
            setLineFeedNewline(terminal, enabled: true)
        }
    }

    private static func setLineFeedNewline(_ terminal: GhosttyTerminal, enabled: Bool) {
        var config = GhosttyTerminalModeConfig(mode: ghostty_mode_new(20, true), value: enabled)
        _ = ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE, &config)
    }

    private static func activeScreen(of terminal: GhosttyTerminal) -> GhosttyTerminalScreen {
        var screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen)
        return screen
    }

    private static func cursorPosition(of terminal: GhosttyTerminal) -> (row: Int, col: Int) {
        var x: UInt16 = 0
        var y: UInt16 = 0
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &x)
        _ = ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &y)
        return (Int(y), Int(x))
    }

    // MARK: - Reading RenderState into TerminalCell rows

    private static func readFrame(
        terminal: GhosttyTerminal,
        renderState: GhosttyRenderState,
        rowIterator: GhosttyRenderStateRowIterator,
        rowCells: GhosttyRenderStateRowCells,
        rowCount: Int,
        graphemeBuf: inout [UInt8]
    ) -> [[TerminalCell]] {
        guard ghostty_render_state_update(renderState, terminal) == GHOSTTY_SUCCESS else {
            return Array(repeating: [], count: rowCount)
        }
        var iteratorRef: GhosttyRenderStateRowIterator? = rowIterator
        guard
            ghostty_render_state_get(
                renderState, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iteratorRef)
                == GHOSTTY_SUCCESS
        else {
            return Array(repeating: [], count: rowCount)
        }

        var rows: [[TerminalCell]] = []
        rows.reserveCapacity(rowCount)
        var rowIndex: UInt32 = 0

        while ghostty_render_state_row_iterator_next(rowIterator) {
            var cellsRef: GhosttyRenderStateRowCells? = rowCells
            guard
                ghostty_render_state_row_get(
                    rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellsRef) == GHOSTTY_SUCCESS
            else {
                rows.append([])
                rowIndex += 1
                continue
            }

            var row: [TerminalCell] = []
            var colIndex: UInt16 = 0
            while ghostty_render_state_row_cells_next(rowCells) {
                var rawCell: GhosttyCell = 0
                _ = ghostty_render_state_row_cells_get(
                    rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell)

                var wide = GHOSTTY_CELL_WIDE_NARROW
                _ = ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wide)

                let style = readStyle(
                    terminal: terminal,
                    rowCells: rowCells,
                    rawCell: rawCell,
                    rowIndex: rowIndex,
                    colIndex: colIndex)

                switch wide {
                case GHOSTTY_CELL_WIDE_SPACER_TAIL:
                    row.append(TerminalCell(content: .continuation, style: style))
                case GHOSTTY_CELL_WIDE_SPACER_HEAD:
                    row.append(TerminalCell(content: .grapheme(" "), style: style))
                default:
                    let text = readGrapheme(rowCells: rowCells, buffer: &graphemeBuf)
                    row.append(TerminalCell(content: .grapheme(text), style: style))
                }
                colIndex &+= 1
            }

            // Trim trailing unstyled blank cells so each row stops at its last drawn column.
            while let last = row.last, last.isBlank { row.removeLast() }
            rows.append(row)
            rowIndex += 1
        }

        while rows.count < rowCount { rows.append([]) }
        return rows
    }

    private static func readStyle(
        terminal: GhosttyTerminal,
        rowCells: GhosttyRenderStateRowCells,
        rawCell: GhosttyCell,
        rowIndex: UInt32,
        colIndex: UInt16
    ) -> ANSIStyle {
        var contentTag = GHOSTTY_CELL_CONTENT_CODEPOINT
        _ = ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_CONTENT_TAG, &contentTag)

        var style = ANSIStyle()
        switch contentTag {
        case GHOSTTY_CELL_CONTENT_BG_COLOR_PALETTE:
            var idx: GhosttyColorPaletteIndex = 0
            if ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_COLOR_PALETTE, &idx) == GHOSTTY_SUCCESS {
                style.background = .indexed(Int(idx))
            }
        case GHOSTTY_CELL_CONTENT_BG_COLOR_RGB:
            var rgb = GhosttyColorRgb(r: 0, g: 0, b: 0)
            if ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_COLOR_RGB, &rgb) == GHOSTTY_SUCCESS {
                style.background = .rgb(rgb.r, rgb.g, rgb.b)
            }
        default:
            var hasStyling = false
            _ = ghostty_render_state_row_cells_get(
                rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &hasStyling)
            if hasStyling {
                var ghosttyStyle = GhosttyStyle()
                if ghostty_render_state_row_cells_get(
                    rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &ghosttyStyle)
                    == GHOSTTY_SUCCESS
                {
                    style = mapStyle(ghosttyStyle)
                }
            }
        }

        var hasHyperlink = false
        _ = ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_HAS_HYPERLINK, &hasHyperlink)
        if hasHyperlink {
            style.hyperlink = readHyperlinkURI(terminal: terminal, row: rowIndex, col: colIndex)
        }
        return style
    }

    private static func mapStyle(_ raw: GhosttyStyle) -> ANSIStyle {
        var style = ANSIStyle()
        style.foreground = mapColor(raw.fg_color)
        style.background = mapColor(raw.bg_color)
        let flags = raw.flags
        // Bit layout frozen by libghostty-vt style.h (GhosttyStyleFlags):
        // 0=bold, 1=italic, 2=faint, 4=inverse, 6=strikethrough, 8..10=underline.
        style.bold = (flags & (1 << 0)) != 0
        style.italic = (flags & (1 << 1)) != 0
        style.dim = (flags & (1 << 2)) != 0
        style.inverse = (flags & (1 << 4)) != 0
        style.strikethrough = (flags & (1 << 6)) != 0
        style.underline = ((flags >> 8) & 0x7) != 0
        return style
    }

    private static func mapColor(_ raw: GhosttyStyleColor) -> ANSIColor {
        switch UInt32(raw.tag) {
        case GHOSTTY_STYLE_COLOR_PALETTE.rawValue:
            return .indexed(Int(raw.value.palette))
        case GHOSTTY_STYLE_COLOR_RGB.rawValue:
            let rgb = raw.value.rgb
            return .rgb(rgb.r, rgb.g, rgb.b)
        default:
            return .default
        }
    }

    private static func readGrapheme(
        rowCells: GhosttyRenderStateRowCells, buffer: inout [UInt8]
    ) -> String {
        var result: GhosttyResult = GHOSTTY_SUCCESS
        var written = 0
        buffer.withUnsafeMutableBufferPointer { ptr in
            var buf = GhosttyBuffer(ptr: ptr.baseAddress, cap: ptr.count, len: 0)
            result = ghostty_render_state_row_cells_get(
                rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf)
            written = buf.len
        }
        if result == GHOSTTY_OUT_OF_SPACE, written > buffer.count, written <= 4096 {
            buffer = [UInt8](repeating: 0, count: written)
            buffer.withUnsafeMutableBufferPointer { ptr in
                var buf = GhosttyBuffer(ptr: ptr.baseAddress, cap: ptr.count, len: 0)
                result = ghostty_render_state_row_cells_get(
                    rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf)
                written = buf.len
            }
        }
        guard result == GHOSTTY_SUCCESS, written > 0 else { return " " }
        return String(decoding: buffer[..<written], as: UTF8.self)
    }

    private static func readHyperlinkURI(
        terminal: GhosttyTerminal, row: UInt32, col: UInt16
    ) -> String? {
        let point = GhosttyPoint(
            tag: GHOSTTY_POINT_TAG_ACTIVE,
            value: GhosttyPointValue(coordinate: GhosttyPointCoordinate(x: col, y: row)))
        var ref = GhosttyGridRef()
        guard ghostty_terminal_grid_ref(terminal, point, &ref) == GHOSTTY_SUCCESS else {
            return nil
        }
        var needed = 0
        let probe = ghostty_grid_ref_hyperlink_uri(&ref, nil, 0, &needed)
        guard probe == GHOSTTY_OUT_OF_SPACE, needed > 0, needed <= 8192 else { return nil }
        var bytes = [UInt8](repeating: 0, count: needed)
        var written = 0
        let readResult = bytes.withUnsafeMutableBufferPointer { ptr in
            ghostty_grid_ref_hyperlink_uri(&ref, ptr.baseAddress, ptr.count, &written)
        }
        guard readResult == GHOSTTY_SUCCESS, written > 0 else { return nil }
        return String(decoding: bytes[..<written], as: UTF8.self)
    }

    private static func emptySnapshot(rows: Int) -> Snapshot {
        Snapshot(
            rows: Array(repeating: [], count: rows),
            finalFrame: Array(repeating: [], count: rows),
            cursorRow: 0, cursorCol: 0, cursorVisible: true,
            inAltScreen: false, hasCapturedAltFrame: false)
    }

    private static func isPopulated(_ frame: [[TerminalCell]]) -> Bool {
        frame.contains { row in row.contains { !$0.isErased } }
    }

    // MARK: - Single-pass UTF-8 alt-screen boundary scanner

    private enum Boundary {
        case enterAlt
        case leaveAlt
        case eraseDisplayAll
        case eraseDisplayBelow
    }

    private static func isStringIntroducer(_ byte: UInt8) -> Bool {
        byte == 0x50 || byte == 0x58 || byte == 0x5E || byte == 0x5F  // P, X, ^, _
    }

    private static func skipOSC(_ buffer: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var i = start
        while i < buffer.count {
            let b = buffer[i]
            if b == 0x07 || b == 0x18 || b == 0x1A { return i + 1 }
            if b == 0x1B {
                return (i + 1 < buffer.count && buffer[i + 1] == 0x5C) ? i + 2 : i
            }
            i += 1
        }
        return i
    }

    private static func skipStringSequence(
        _ buffer: UnsafeBufferPointer<UInt8>, from start: Int
    ) -> Int {
        var i = start
        while i < buffer.count {
            let b = buffer[i]
            if b == 0x18 || b == 0x1A { return i + 1 }
            if b == 0x1B {
                return (i + 1 < buffer.count && buffer[i + 1] == 0x5C) ? i + 2 : i
            }
            i += 1
        }
        return i
    }

    private static func scanCSI(
        _ buffer: UnsafeBufferPointer<UInt8>, from start: Int
    ) -> (paramStart: Int, paramEnd: Int, hasIntermediates: Bool, finalByte: UInt8?, end: Int) {
        var i = start
        while i < buffer.count, (0x30...0x3F).contains(buffer[i]) { i += 1 }
        let paramEnd = i
        let intermediateStart = i
        while i < buffer.count, (0x20...0x2F).contains(buffer[i]) { i += 1 }
        let hasIntermediates = i > intermediateStart
        if i < buffer.count, (0x40...0x7E).contains(buffer[i]) {
            return (start, paramEnd, hasIntermediates, buffer[i], i + 1)
        }
        return (start, paramEnd, hasIntermediates, nil, i)
    }

    private static func classifyBoundary(
        buffer: UnsafeBufferPointer<UInt8>, paramStart: Int, paramEnd: Int, finalByte: UInt8
    ) -> Boundary? {
        let paramLen = paramEnd - paramStart
        if finalByte == 0x4A {  // 'J' (ED)
            if paramLen == 0 { return .eraseDisplayBelow }
            var value = 0
            for i in paramStart..<paramEnd {
                let b = buffer[i]
                guard b >= 0x30, b <= 0x39 else { return nil }
                value = min(value * 10 + Int(b - 0x30), 100)
            }
            if value == 2 { return .eraseDisplayAll }
            if value == 0 { return .eraseDisplayBelow }
            return nil
        }
        guard finalByte == 0x68 || finalByte == 0x6C, paramLen > 1, buffer[paramStart] == 0x3F
        else { return nil }
        // Validate the full DEC private mode parameter list before accepting a boundary.
        var mode = 0
        var hasDigits = false
        var matchedAlt = false
        for i in (paramStart + 1)...paramEnd {
            if i == paramEnd || buffer[i] == 0x3B {
                if hasDigits, mode == 1049 || mode == 47 || mode == 1047 {
                    matchedAlt = true
                }
                mode = 0
                hasDigits = false
            } else if buffer[i] >= 0x30, buffer[i] <= 0x39 {
                mode = min(mode * 10 + Int(buffer[i] - 0x30), 100_000)
                hasDigits = true
            } else {
                return nil
            }
        }
        guard matchedAlt else { return nil }
        return finalByte == 0x68 ? .enterAlt : .leaveAlt
    }
}
