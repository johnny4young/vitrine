import Foundation

/// How a diff is laid out: one column, or the old and new file side by side.
public enum DiffViewMode: String, CaseIterable, Codable, Sendable {
    case unified, split
}

public struct DiffLinePair: Equatable, Sendable {
    public var old: Int
    public var new: Int
}

/// One side of a split row: the 1-based source row it draws and that side's file line,
/// unknown when the hunk header that numbers it is redacted.
public struct DiffSplitCell: Equatable, Sendable {
    public var row: Int
    public var number: Int?
}

/// A row of the split layout: a header, note or fold across both sides, or an old/new pair.
public enum DiffSplitRow: Equatable, Sendable {
    case spanning(DiffDisplayRow)
    case pair(old: DiffSplitCell?, new: DiffSplitCell?)
}

extension DiffDocument {
    /// Lays `rows` out side by side. Context shows on both sides, each run of removals pairs
    /// with the additions after it, and headers, notes and folds span both sides. Line
    /// numbers come from the hunk headers; text without one counts from `firstLineNumber`.
    /// When `omitFileHeaders` is true for a single-file diff, unredacted `diff --git` /
    /// `index` / `---` / `+++` header rows are omitted because the stats header already names
    /// the file.
    public func splitRows(
        _ rows: [DiffDisplayRow], firstLineNumber: Int = 1,
        redacting redactions: [ClosedRange<Int>] = [],
        omitFileHeaders: Bool = false
    ) -> [DiffSplitRow] {
        let omittedHeaderRows: ClosedRange<Int>? =
            omitFileHeaders && files.count == 1 && hasHunks ? files[0].headerRows : nil
        let numbers = sideLineNumbers(firstLineNumber: firstLineNumber, redacting: redactions)
        var result: [DiffSplitRow] = []
        var removed: [DiffSplitCell] = []
        var added: [DiffSplitCell] = []
        var previous: DiffDocument.RowKind?
        func flush() {
            for index in 0..<max(removed.count, added.count) {
                result.append(
                    .pair(
                        old: removed.indices.contains(index) ? removed[index] : nil,
                        new: added.indices.contains(index) ? added[index] : nil))
            }
            (removed, added) = ([], [])
        }
        for row in rows {
            guard case .line(let line) = row, rowKinds.indices.contains(line - 1) else {
                flush()
                result.append(.spanning(row))
                previous = nil
                continue
            }
            let side = numbers[line - 1]
            let kind = rowKinds[line - 1]
            if kind == .outside, let omittedHeaderRows, omittedHeaderRows.contains(line),
                boilerplateHeaderRows.contains(line),
                !LineHighlight.contains(redactions, line: line)
            {
                continue
            }
            defer { previous = kind }
            switch kind {
            case .deletion:
                if !added.isEmpty { flush() }
                removed.append(DiffSplitCell(row: line, number: side?.old))
            case .addition:
                added.append(DiffSplitCell(row: line, number: side?.new))
            case .context:
                flush()
                result.append(
                    .pair(
                        old: DiffSplitCell(row: line, number: side?.old),
                        new: DiffSplitCell(row: line, number: side?.new)))
            // A note belongs to the line before it, so it stays on that line's side.
            case .note where previous == .deletion:
                removed.append(DiffSplitCell(row: line, number: nil))
            case .note where previous == .addition:
                added.append(DiffSplitCell(row: line, number: nil))
            case .outside, .hunkHeader, .note:
                flush()
                result.append(.spanning(row))
            }
        }
        flush()
        return result
    }

    /// The file line each anchor names: the old file's for a removal, the new file's for an
    /// addition, and the anchored side's for context. Rows with no line are left out.
    public func fileLines(
        of anchors: some Sequence<DiffLineAnchor>, firstLineNumber: Int = 1,
        redacting redactions: [ClosedRange<Int>] = []
    ) -> [DiffLineAnchor: Int] {
        let numbers = sideLineNumbers(firstLineNumber: firstLineNumber, redacting: redactions)
        var lines: [DiffLineAnchor: Int] = [:]
        for anchor in anchors where numbers.indices.contains(anchor.row - 1) {
            let sides = Self.sideNumbers(
                of: rowKinds[anchor.row - 1], at: numbers[anchor.row - 1])
            let preferred = anchor.side == .old ? sides.old : sides.new
            lines[anchor] = preferred ?? sides.old ?? sides.new
        }
        return lines
    }

    /// The numbers a row shows on each side: both for context, one for a change, none for a
    /// header, note or text outside a hunk.
    static func sideNumbers(of kind: RowKind, at pair: DiffLinePair?) -> (old: Int?, new: Int?) {
        guard let pair else { return (nil, nil) }
        switch kind {
        case .context: return (pair.old, pair.new)
        case .deletion: return (pair.old, nil)
        case .addition: return (nil, pair.new)
        case .outside, .hunkHeader, .note: return (nil, nil)
        }
    }

    /// Each row's line in the old and new file. A hunk whose header is redacted or names no
    /// lines stays unnumbered, so the image never shows the lines a redaction hid, and the
    /// masked header a shared link carries reads the same way.
    func sideLineNumbers(
        firstLineNumber: Int, redacting redactions: [ClosedRange<Int>]
    ) -> [DiffLinePair?] {
        var next: DiffLinePair? = DiffLinePair(old: firstLineNumber, new: firstLineNumber)
        var numbers: [DiffLinePair?] = []
        numbers.reserveCapacity(rowKinds.count)
        for (index, kind) in rowKinds.enumerated() {
            if kind == .hunkHeader {
                next =
                    LineHighlight.contains(redactions, line: index + 1)
                    ? nil : hunkStarts[index]
            }
            numbers.append(next)
            guard let pair = next else { continue }
            let old = pair.old.addingReportingOverflow(
                kind == .context || kind == .deletion ? 1 : 0)
            let new = pair.new.addingReportingOverflow(
                kind == .context || kind == .addition ? 1 : 0)
            next =
                old.overflow || new.overflow
                ? nil : DiffLinePair(old: old.partialValue, new: new.partialValue)
        }
        return numbers
    }
}
