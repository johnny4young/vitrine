import Foundation

/// Timed `.cast` playback with frame deduplication and retroactive per-row secret redaction.
///
/// Replays an `AsciinemaCast.Recording` through `GhosttyTerminalEngine`, snapshots each
/// changed screen up to `maxFramesPerSecond`, scans logical (soft-wrap-joined) lines, cell
/// hyperlinks, and full-stream private-key blocks with `SecretScanner`, and tracks flagged
/// rows by `libghostty-vt` row identity so secrets stay redacted both backward (while typed
/// character by character) and as they scroll.
public enum CastPlayback {
    public struct Options: Equatable, Sendable {
        /// Optional maximum gap in seconds between consecutive events. `nil` preserves raw
        /// timing (subject to `maximumDuration`).
        public var idleLimit: Double?
        public var maxFramesPerSecond: Int
        public var maximumDuration: Double
        public var finalHold: Double
        public var cursor: TerminalCursorStyle
        public var redactSecrets: Bool

        public init(
            idleLimit: Double? = nil,
            maxFramesPerSecond: Int = 30,
            maximumDuration: Double = 120,
            finalHold: Double = 0.5,
            cursor: TerminalCursorStyle = .hidden,
            redactSecrets: Bool = true
        ) {
            self.idleLimit = idleLimit
            self.maxFramesPerSecond = maxFramesPerSecond
            self.maximumDuration = maximumDuration
            self.finalHold = finalHold
            self.cursor = cursor
            self.redactSecrets = redactSecrets
        }
    }

    public struct Frame: Equatable, Sendable {
        /// Styled terminal runs for this frame. Any row in `redactedLineRanges` has its
        /// non-whitespace characters and hyperlinks scrubbed so secret bytes never leave the
        /// domain layer.
        public let runs: [ANSIRun]
        /// Visible plain-text rows after redaction scrubbing (used by tests and inspection).
        public let plainLines: [String]
        /// Maximum rendered cell column count across all visible rows (accounts for wide CJK/emoji).
        public let maxLineColumns: Int
        /// Duration this frame remains on screen, in seconds.
        public var duration: Double
        public let columns: Int
        public let screenRows: Int
        /// 1-based normalized line ranges to cover with the canvas's redaction bar.
        public let redactedLineRanges: [ClosedRange<Int>]

        public init(
            runs: [ANSIRun],
            plainLines: [String],
            maxLineColumns: Int = 0,
            duration: Double,
            columns: Int,
            screenRows: Int,
            redactedLineRanges: [ClosedRange<Int>]
        ) {
            self.runs = runs
            self.plainLines = plainLines
            self.maxLineColumns = maxLineColumns
            self.duration = duration
            self.columns = columns
            self.screenRows = screenRows
            self.redactedLineRanges = redactedLineRanges
        }
    }

    public struct FrameRun: Equatable, Sendable {
        public let frameIndex: Int
        public let frameCount: Int

        public init(frameIndex: Int, frameCount: Int) {
            self.frameIndex = frameIndex
            self.frameCount = frameCount
        }
    }

    public struct Timeline: Equatable, Sendable {
        public let frames: [Frame]
        /// Number of frames that have at least one secret-redacted row.
        public let redactedFrameCount: Int
        /// True when the recording exceeded `maximumDuration` and trailing events were cut.
        public let isTruncated: Bool

        public init(frames: [Frame], redactedFrameCount: Int, isTruncated: Bool = false) {
            self.frames = frames
            self.redactedFrameCount = redactedFrameCount
            self.isTruncated = isTruncated
        }

        public var totalDuration: Double {
            frames.reduce(0) { $0 + $1.duration }
        }

        /// Quantizes each frame's duration to whole video frames at `fps`, carrying
        /// fractional error forward so total duration stays accurate across short bursts.
        public func frameRuns(fps: Int) -> [FrameRun] {
            guard !frames.isEmpty else { return [] }
            let rate = Double(max(1, fps))
            var runs: [FrameRun] = []
            runs.reserveCapacity(frames.count)
            var elapsed = 0.0
            var emittedFrames = 0
            for (index, frame) in frames.enumerated() {
                elapsed += max(0, frame.duration)
                let targetFrames = max(emittedFrames + 1, Int((elapsed * rate).rounded()))
                let count = targetFrames - emittedFrames
                emittedFrames = targetFrames
                runs.append(FrameRun(frameIndex: index, frameCount: count))
            }
            return runs
        }
    }

    /// Replays `recording` into a redacted (or unredacted when `options.redactSecrets == false`)
    /// video timeline ready for rasterization and encoding.
    public static func replay(
        _ recording: AsciinemaCast.Recording,
        options: Options = Options()
    ) -> Timeline {
        let replay = GhosttyTerminalEngine.replayTimed(
            recording,
            idleLimit: options.idleLimit,
            maxFramesPerSecond: options.maxFramesPerSecond,
            maximumDuration: options.maximumDuration,
            finalHold: options.finalHold)
        let rawSnapshots = replay.snapshots
        guard !rawSnapshots.isEmpty else {
            return Timeline(frames: [], redactedFrameCount: 0, isTruncated: replay.isTruncated)
        }

        let unredactedPlainLines: [[String]] = rawSnapshots.map { plainLines(of: $0.rows) }
        var redactedRowsByFrame: [Set<Int>] = Array(repeating: [], count: rawSnapshots.count)

        if options.redactSecrets {
            // 1. Scan the full concatenated output stream so PEM/PGP private-key bodies remain
            //    covered even if `-----BEGIN … PRIVATE KEY-----` scrolled off the viewport before
            //    a frame was captured.
            let fullStreamKeyLines = streamPrivateKeyLines(of: recording)

            var flaggedRowIDs = Set<GhosttyTerminalEngine.RowIdentity>()
            var fallbackDetected: [(frameIndex: Int, row: Int)] = []

            for (frameIndex, snapshot) in rawSnapshots.enumerated() {
                let lines = unredactedPlainLines[frameIndex]
                guard !lines.isEmpty else { continue }

                // Join soft-wrapped screen rows into logical lines before SecretScanner so
                // tokens wider than the terminal width (such as JWTs) cannot slip through.
                var logicalLines: [(text: String, rowIndices: [Int])] = []
                var currentText = ""
                var currentRows: [Int] = []
                for rowIndex in lines.indices {
                    if currentRows.isEmpty {
                        currentText = lines[rowIndex]
                        currentRows = [rowIndex]
                    } else {
                        currentText += lines[rowIndex]
                        currentRows.append(rowIndex)
                    }
                    let wrapsToNext =
                        rowIndex < snapshot.rowWraps.count && snapshot.rowWraps[rowIndex]
                        && rowIndex + 1 < lines.count
                    if !wrapsToNext {
                        logicalLines.append((currentText, currentRows))
                        currentText = ""
                        currentRows = []
                    }
                }
                if !currentRows.isEmpty {
                    logicalLines.append((currentText, currentRows))
                }

                let joined = logicalLines.map(\.text).joined(separator: "\n")
                let secretLogicalLines = SecretScanner.secretLines(
                    in: joined, includingPersonalData: false)

                var flaggedInFrame = Set<Int>()
                for oneBased in secretLogicalLines {
                    let logicalIndex = oneBased - 1
                    guard logicalLines.indices.contains(logicalIndex) else { continue }
                    for rowIndex in logicalLines[logicalIndex].rowIndices {
                        flaggedInFrame.insert(rowIndex)
                    }
                }

                // Also flag any row matching a streamed PEM/PGP private-key line or carrying a
                // secret inside an OSC 8 hyperlink target.
                for rowIndex in lines.indices {
                    let trimmed = lines[rowIndex].trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty, fullStreamKeyLines.contains(trimmed) {
                        flaggedInFrame.insert(rowIndex)
                        continue
                    }
                    if rowIndex < snapshot.rows.count,
                        rowHasSecretHyperlink(snapshot.rows[rowIndex])
                    {
                        flaggedInFrame.insert(rowIndex)
                    }
                }

                for rowIndex in flaggedInFrame {
                    redactedRowsByFrame[frameIndex].insert(rowIndex)
                    if rowIndex < snapshot.rowIDs.count, snapshot.rowIDs[rowIndex].isValid {
                        flaggedRowIDs.insert(snapshot.rowIDs[rowIndex])
                    } else {
                        fallbackDetected.append((frameIndex, rowIndex))
                    }
                }
            }

            // 2. Apply flagged row IDs across the whole timeline in O(frames × rows) time:
            //    this redacts both earlier typing frames (including bottom-row Enter scroll!)
            //    and every later frame while that line stays on screen, without blacking out
            //    unrelated lines after a clear.
            if !flaggedRowIDs.isEmpty {
                for (frameIndex, snapshot) in rawSnapshots.enumerated() {
                    let visibleCount = unredactedPlainLines[frameIndex].count
                    for rowIndex in 0..<min(visibleCount, snapshot.rowIDs.count)
                    where flaggedRowIDs.contains(snapshot.rowIDs[rowIndex]) {
                        redactedRowsByFrame[frameIndex].insert(rowIndex)
                    }
                }
            }

            // 3. Fallback backward/forward propagation for any row lacking a valid identity.
            for (frameIndex, row) in fallbackDetected {
                for forward in frameIndex..<rawSnapshots.count
                where row < unredactedPlainLines[forward].count {
                    redactedRowsByFrame[forward].insert(row)
                }
                var backward = frameIndex - 1
                while backward >= 0, row < unredactedPlainLines[backward].count,
                    !unredactedPlainLines[backward][row]
                        .trimmingCharacters(in: .whitespaces).isEmpty
                {
                    redactedRowsByFrame[backward].insert(row)
                    backward -= 1
                }
            }
        }

        var frames: [Frame] = []
        frames.reserveCapacity(rawSnapshots.count)
        for (index, snapshot) in rawSnapshots.enumerated() {
            let redactedRows = redactedRowsByFrame[index]
            let scrubbedRows = scrub(snapshot.rows, redacting: redactedRows)
            var screen = TerminalScreen(columns: snapshot.columns, rows: snapshot.screenRows)
            screen.apply(
                GhosttyTerminalEngine.Snapshot(
                    rows: scrubbedRows,
                    finalFrame: scrubbedRows,
                    cursorRow: snapshot.cursorRow,
                    cursorCol: snapshot.cursorCol,
                    cursorVisible: snapshot.cursorVisible
                        && !redactedRows.contains(snapshot.cursorRow),
                    inAltScreen: false,
                    hasCapturedAltFrame: false))
            let runs = screen.runs(cursor: options.cursor)
            let visibleLines = plainLines(of: scrubbedRows)
            let maxColumns = scrubbedRows.prefix(visibleLines.count).map(\.count).max() ?? 0
            let ranges = LineHighlight.normalize(redactedRows.map { ($0 + 1)...($0 + 1) })
            let frame = Frame(
                runs: runs,
                plainLines: visibleLines,
                maxLineColumns: maxColumns,
                duration: snapshot.duration,
                columns: snapshot.columns,
                screenRows: snapshot.screenRows,
                redactedLineRanges: ranges)
            if let last = frames.last,
                last.runs == frame.runs,
                last.redactedLineRanges == frame.redactedLineRanges,
                last.columns == frame.columns,
                last.screenRows == frame.screenRows
            {
                frames[frames.count - 1].duration += frame.duration
            } else {
                frames.append(frame)
            }
        }

        let redactedCount = frames.reduce(into: 0) { count, frame in
            if !frame.redactedLineRanges.isEmpty { count += 1 }
        }
        return Timeline(
            frames: frames,
            redactedFrameCount: redactedCount,
            isTruncated: replay.isTruncated)
    }

    /// Scans the full stripped output stream for multi-line PEM/PGP private-key blocks so
    /// key body lines remain covered even after the `-----BEGIN` banner scrolls off screen.
    private static func streamPrivateKeyLines(of recording: AsciinemaCast.Recording) -> Set<String>
    {
        var rawOutput = ""
        for event in recording.events {
            if case .output(let chunk) = event.kind { rawOutput.append(chunk) }
        }
        guard !rawOutput.isEmpty else { return [] }
        let stripped = ANSIParser.parse(rawOutput).map(\.text).joined()
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = stripped.components(separatedBy: "\n")
        let matches = SecretScanner.scan(stripped, includingPersonalData: false)
        var keyLines = Set<String>()
        for match in matches where match.kind == "private-key" {
            let index = match.line - 1
            guard lines.indices.contains(index) else { continue }
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { keyLines.insert(trimmed) }
        }
        return keyLines
    }

    private static func rowHasSecretHyperlink(_ row: [TerminalCell]) -> Bool {
        var seen = Set<String>()
        for cell in row {
            guard let link = cell.style.hyperlink, seen.insert(link).inserted else { continue }
            if !SecretScanner.scan(link, includingPersonalData: false).isEmpty {
                return true
            }
        }
        return false
    }

    /// Plain text lines of `rows`, trimming trailing all-blank rows and trailing blanks per row
    /// to match `TerminalScreen.runs()`.
    private static func plainLines(of rows: [[TerminalCell]]) -> [String] {
        var lastRow = rows.count - 1
        while lastRow >= 0, !rows[lastRow].contains(where: { !$0.isBlank }) { lastRow -= 1 }
        guard lastRow >= 0 else { return [] }
        var lines: [String] = []
        lines.reserveCapacity(lastRow + 1)
        for rowIndex in 0...lastRow {
            let row = rows[rowIndex]
            var lastCol = row.count - 1
            while lastCol >= 0, row[lastCol].isBlank { lastCol -= 1 }
            if lastCol < 0 {
                lines.append("")
                continue
            }
            var text = ""
            for col in 0...lastCol {
                guard case .grapheme(let grapheme) = row[col].content else { continue }
                text += grapheme
            }
            lines.append(text)
        }
        return lines
    }

    /// Replaces non-whitespace graphemes and wide continuation placeholders on redacted rows
    /// with placeholder characters and clears OSC 8 hyperlinks so secret bytes never leave the
    /// domain layer while preserving exact cell column width for the redaction cover.
    private static func scrub(
        _ rows: [[TerminalCell]], redacting redactedRows: Set<Int>
    ) -> [[TerminalCell]] {
        guard !redactedRows.isEmpty else { return rows }
        var copy = rows
        for rowIndex in redactedRows where copy.indices.contains(rowIndex) {
            for col in copy[rowIndex].indices {
                copy[rowIndex][col].style.hyperlink = nil
                switch copy[rowIndex][col].content {
                case .continuation:
                    copy[rowIndex][col].content = .grapheme("x")
                case .grapheme(let grapheme):
                    if !grapheme.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        copy[rowIndex][col].content = .grapheme("x")
                    }
                }
            }
        }
        return copy
    }
}
