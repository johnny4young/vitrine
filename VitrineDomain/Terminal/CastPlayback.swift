import Foundation

/// Timed `.cast` playback with frame deduplication and retroactive per-row secret redaction.
///
/// Replays an `AsciinemaCast.Recording` through `GhosttyTerminalEngine`, snapshots each
/// changed screen up to `maxFramesPerSecond`, and covers every row that shows a secret or a
/// piece of one. ``CastSecretIndex`` finds the secrets in the whole recording first, so a row
/// is covered while the secret is typed, after its start scrolled away, and in any app.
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
        /// Kinds of secrets and personal data that stay readable, in order of appearance.
        public let visibleFindingKinds: [String]
        /// True when the recording exceeded `maximumDuration` and trailing events were cut.
        public let isTruncated: Bool

        public init(
            frames: [Frame], redactedFrameCount: Int, visibleFindingKinds: [String] = [],
            isTruncated: Bool = false
        ) {
            self.frames = frames
            self.redactedFrameCount = redactedFrameCount
            self.visibleFindingKinds = visibleFindingKinds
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

        let logicalLines = rawSnapshots.map(logicalLines(of:))
        var redactedRowsByFrame: [Set<Int>] = Array(repeating: [], count: rawSnapshots.count)
        if options.redactSecrets {
            var index = CastSecretIndex(stream: plainStream(of: recording))
            for (frame, snapshot) in rawSnapshots.enumerated() {
                let lines = logicalLines[frame]
                for line in index.addSecrets(in: lines.map(\.text)) {
                    redactedRowsByFrame[frame].formUnion(lines[line].rows)
                }
                for (row, cells) in snapshot.rows.enumerated()
                where index.addSecrets(inLinksOf: cells) {
                    redactedRowsByFrame[frame].insert(row)
                }
            }
            for snapshot in replay.overflow {
                _ = index.addSecrets(in: Self.logicalLines(of: snapshot).map(\.text))
            }
            for (frame, lines) in logicalLines.enumerated() {
                for line in lines where index.showsSecret(line.text) {
                    redactedRowsByFrame[frame].formUnion(line.rows)
                }
            }
        }

        var visibleFindingKinds: [String] = []
        var scannedLines = Set<String>()
        for (frame, lines) in logicalLines.enumerated() {
            for line in lines
            where redactedRowsByFrame[frame].isDisjoint(with: line.rows)
                && scannedLines.insert(line.text).inserted
            {
                for match in SecretScanner.scan(line.text, includingPersonalData: true)
                where !visibleFindingKinds.contains(match.kind) {
                    visibleFindingKinds.append(match.kind)
                }
            }
        }

        // Every frame fills the same rows, so the card never grows mid-video.
        let visibleRows = rawSnapshots.map { plainLines(of: $0.rows).count }.max() ?? 0

        var frames: [Frame] = []
        frames.reserveCapacity(rawSnapshots.count)
        for (index, snapshot) in rawSnapshots.enumerated() {
            let redactedRows = redactedRowsByFrame[index]
            let scrubbedRows = scrub(snapshot.rows, redacting: redactedRows)
            let paddedRows = pad(scrubbedRows, to: visibleRows)
            var screen = TerminalScreen(columns: snapshot.columns, rows: paddedRows.count)
            screen.apply(
                GhosttyTerminalEngine.Snapshot(
                    rows: paddedRows,
                    finalFrame: paddedRows,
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
            visibleFindingKinds: visibleFindingKinds,
            isTruncated: replay.isTruncated)
    }

    /// All output text in order, past the duration cap too, without escape sequences.
    private static func plainStream(of recording: AsciinemaCast.Recording) -> String {
        var output = ""
        for event in recording.events {
            if case .output(let chunk) = event.kind { output.append(chunk) }
        }
        return ANSIParser.parse(output).map(\.text).joined()
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// The screen's lines with soft-wrapped rows joined, so a token wider than the terminal is
    /// one string. A wrapped row keeps its trailing blanks: they separate words.
    private static func logicalLines(
        of snapshot: GhosttyTerminalEngine.TimedSnapshot
    ) -> [(text: String, rows: [Int])] {
        var lines: [(text: String, rows: [Int])] = []
        var continues = false
        for (row, cells) in snapshot.rows.enumerated() {
            var text = ""
            for cell in cells {
                if case .grapheme(let grapheme) = cell.content { text += grapheme }
            }
            let wraps = row < snapshot.rowWraps.count && snapshot.rowWraps[row]
            if wraps {
                text += String(repeating: " ", count: max(0, snapshot.columns - cells.count))
            }
            if continues {
                lines[lines.count - 1].text += text
                lines[lines.count - 1].rows.append(row)
            } else {
                lines.append((text, [row]))
            }
            continues = wraps
        }
        return lines
    }

    /// Extends the screen to `count` rows. The last one gets a no-break space, so the layout
    /// keeps the blank rows above it.
    private static func pad(_ rows: [[TerminalCell]], to count: Int) -> [[TerminalCell]] {
        guard count > 0 else { return rows }
        var padded = Array(rows.prefix(count))
        padded.append(contentsOf: Array(repeating: [], count: count - padded.count))
        if padded[count - 1].isEmpty {
            padded[count - 1] = [
                TerminalCell(content: .grapheme("\u{A0}"), style: ANSIStyle())
            ]
        }
        return padded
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
