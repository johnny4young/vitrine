import SwiftUI
import VitrineDomain

/// Geometry for the line-number gutter, derived from the code's own `NSFont`.
///
/// Alignment is the whole game here: the gutter must sit on the same baseline as
/// the code for every bundled font and the default line height, with no per-row
/// drift. `SnapshotCanvas` builds the code font from `SnapshotConfig.fontName`/
/// `fontSize`; passing that exact `NSFont` in lets the column width track the
/// real digit advance (monospaced fonts differ in width across families/sizes)
/// instead of guessing from an opaque SwiftUI `Font`.
struct GutterMetrics {
    /// The advance width of one monospaced digit in the code font.
    let digitWidth: CGFloat
    /// The number of digit columns to reserve (sized to the highest line number,
    /// with a two-digit floor so a short snippet's gutter is not cramped).
    let digitColumns: Int

    /// Trailing space between the gutter number and the code, in points. Applied
    /// as padding after the number so the gap sits between the number and the
    /// code, never to the left of the number.
    static let trailingGap: CGFloat = 14

    init(font: NSFont, lineCount: Int) {
        digitWidth = CodeFont.advance(of: "0", in: font)
        digitColumns = max(2, String(max(lineCount, 1)).count)
    }

    init(font: NSFont, digitColumns: Int) {
        digitWidth = CodeFont.advance(of: "0", in: font)
        self.digitColumns = digitColumns
    }

    /// The number column width: just the reserved digit columns. Right-aligning
    /// the number to exactly this width keeps every line number's units digit in
    /// the same place; the trailing gap before the code is applied separately.
    var numberWidth: CGFloat { CGFloat(digitColumns) * digitWidth }
}

/// The code body, rendered row-by-row so an optional line-number gutter and
/// selected-line highlight bands align exactly with each code line.
///
/// The plain export path keeps drawing the code as a single `Text` (see
/// `SnapshotCanvas`); this per-row layout is used only when the gutter or a
/// highlight is enabled. Each row pairs an optional right-aligned line number
/// with one syntax-highlighted code line, sitting on a highlight band when that
/// line is selected. Vertical rhythm matches the single-`Text` path: the rows use
/// the same inter-line spacing the canvas applies as `lineSpacing`, so toggling
/// the gutter does not reflow the code.
struct CodeLinesView: View {
    /// The already syntax-highlighted code, pre-split into one `AttributedString` per
    /// line (each keeping its colors) and cached by `HighlightManager`, so the
    /// character-by-character split does not rebuild on every `body` pass.
    let rows: [AttributedString]
    /// The rows to draw when a diff folds some away; `nil` draws every row.
    var displayRows: [DiffDisplayRow]?
    /// Whether to draw the leading line-number gutter.
    let showLineNumbers: Bool
    /// The number drawn on the first row. Highlight and redaction ranges stay row-based.
    var firstLineNumber = 1
    /// Normalized 1-based inclusive ranges to highlight.
    let highlightedRanges: [ClosedRange<Int>]
    /// Normalized 1-based inclusive ranges to redact: the code on these lines is covered
    /// so a shared snapshot never exposes a secret. The gutter number stays sharp so it's
    /// clear which line was hidden.
    var redactedRanges: [ClosedRange<Int>] = []
    /// How a redacted row is covered, and the background a colored cover takes its color from.
    var redactionCover: RedactionCover = .default
    var coverBackdrop: VitrineDomain.BackgroundStyle?
    /// The resolved code font, used for gutter sizing and the number glyphs.
    let font: NSFont
    /// The per-line vertical gap, matching the canvas's `lineSpacing` so the
    /// row layout and the single-`Text` layout have identical rhythm.
    let lineSpacing: CGFloat
    /// The optional soft-wrap width for the code column only. The gutter is outside
    /// this width so enabling line numbers never steals columns from wrapped code.
    var codeColumnWidth: CGFloat?
    /// The code's foreground color, dimmed for gutter numbers.
    let textColor: Color
    /// The band color drawn behind a highlighted row.
    let highlightColor: Color
    /// How the rows that are not highlighted are drawn, so the highlighted ones read as the
    /// subject. The caller passes `normal` when nothing is highlighted.
    var otherLines: OtherLinesMode = .normal
    /// Band added (`+`) lines green and removed (`-`) lines red, GitHub-style. When
    /// on, the diff band takes precedence over the plain highlight band.
    var diffDecorations: Bool = false
    /// Changed character spans inside paired diff lines, keyed by 1-based row and computed
    /// once per render by `DiffDocument.wordMarks`.
    var wordMarks: [Int: [Range<Int>]] = [:]
    /// One gutter label per row in place of its number, and the digit columns they need.
    var gutterLabels: [String]?
    var gutterColumns: Int?
    /// The rows pinned comments are placed against.
    var commentSlots: Set<DiffLineSlot> = []
    /// Rows of hunks the pick leaves out, drawn faded while the editor keeps them in view.
    var fadedRows = IndexSet()
    /// Hunk positions by their header's 1-based row, reported for the editor's checkboxes.
    var hunkHeaders: [Int: Int] = [:]
    /// Pre-joined text for the compact large-document path (`rows.count > compactRowThreshold`).
    var joinedText: AttributedString? = nil

    static let compactRowThreshold = 200
    /// How strongly a left-out hunk shows in the editor.
    static let fadedRowOpacity = 0.35

    /// The leading rows the single-`Text` layout leaves out when it applies, or `nil` when
    /// the rows are laid out one by one.
    private var compactLayoutSkippedRows: Int? {
        guard rows.count > Self.compactRowThreshold,
            let joinedText,
            let skipped = Self.leadingSkippedRows(displayRows, rowCount: rows.count),
            fadedRows.isEmpty,
            codeColumnWidth == nil,
            gutterLabels == nil,
            redactedRanges.isEmpty,
            otherLines == .normal,
            wordMarks.isEmpty
        else { return nil }
        let scalars = joinedText.characters
        var newlineCount = 0
        for character in scalars {
            if character == "\n" {
                newlineCount += 1
            } else if character == "\r" || character == "\r\n" || character == "\u{2028}"
                || character == "\u{2029}"
            {
                return nil
            }
        }
        return newlineCount + 1 == rows.count ? skipped : nil
    }

    /// How many leading rows the single-`Text` layout skips: 0 without display rows, the file
    /// headers a stats header replaces when every later row follows in order, else `nil`.
    static func leadingSkippedRows(_ displayRows: [DiffDisplayRow]?, rowCount: Int) -> Int? {
        guard let displayRows else { return 0 }
        guard case .line(let first) = displayRows.first,
            displayRows.count == rowCount - first + 1
        else { return nil }
        for (offset, row) in displayRows.enumerated() where row != .line(first + offset) {
            return nil
        }
        return first - 1
    }

    var body: some View {
        let metrics =
            gutterColumns.map { GutterMetrics(font: font, digitColumns: $0) }
            ?? GutterMetrics(font: font, lineCount: rows.count + firstLineNumber - 1)
        if let skipped = compactLayoutSkippedRows, let joinedText {
            compactLargeBody(joinedText: joinedText, metrics: metrics, skipping: skipped)
        } else {
            VStack(alignment: .leading, spacing: lineSpacing) {
                let shown = displayRows ?? rows.indices.map { .line($0 + 1) }
                ForEach(Array(shown.enumerated()), id: \.offset) { _, shownRow in
                    switch shownRow {
                    case .line(let number) where rows.indices.contains(number - 1):
                        // A header's number gives way to the editor's include checkbox.
                        row(
                            rows[number - 1], lineNumber: number, metrics: metrics,
                            gutterLabel: hunkHeaders[number] != nil
                                ? ""
                                : gutterLabels.flatMap {
                                    $0.indices.contains(number - 1) ? $0[number - 1] : nil
                                })
                    case .line:
                        EmptyView()
                    case .fold:
                        foldMarker(metrics: metrics)
                    case .hunk(let additions, let deletions):
                        foldedHunk(additions: additions, deletions: deletions, metrics: metrics)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Renders multi-hundred-line unwrapped documents with one `Text` + one `Canvas` band layer
    /// instead of thousands of per-row SwiftUI `HStack`s, keeping keystroke layout passes fast.
    private func compactLargeBody(
        joinedText: AttributedString, metrics: GutterMetrics, skipping skipped: Int
    ) -> some View {
        let rowCount = rows.count - skipped
        let bands = compactRowBands(skipping: skipped)
        let textLeading = Brand.Spacing.xs + gutterWidth(metrics)
        let activeComments = commentSlots.filter { $0.row > skipped && $0.row <= rows.count }
            .sorted { lhs, rhs in
                lhs.row != rhs.row ? lhs.row < rhs.row : lhs.side.rawValue < rhs.side.rawValue
            }
        return HStack(alignment: .top, spacing: 0) {
            if showLineNumbers {
                Text(verbatim: compactGutterText(skipping: skipped))
                    .font(Font(font))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .lineSpacing(lineSpacing * 2)
                    .foregroundStyle(textColor.opacity(0.4))
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(width: metrics.numberWidth, alignment: .trailing)
                    .padding(.trailing, GutterMetrics.trailingGap)
                    .accessibilityHidden(true)
            }
            Text(compactDisplayText(joinedText, skipping: skipped))
                .font(Font(font))
                .foregroundStyle(textColor)
                .multilineTextAlignment(.leading)
                .lineSpacing(lineSpacing * 2)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Brand.Spacing.xs)
        .padding(.vertical, lineSpacing / 2)
        .background {
            if !bands.isEmpty {
                Canvas { context, size in
                    guard rowCount > 0 else { return }
                    let step = (size.height + lineSpacing) / CGFloat(rowCount)
                    let bandHeight = max(0, step - lineSpacing)
                    for band in bands {
                        let rect = CGRect(
                            x: 0, y: CGFloat(band.index) * step,
                            width: size.width, height: bandHeight)
                        context.fill(Path(rect), with: .color(band.color))
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if !activeComments.isEmpty || !hunkHeaders.isEmpty {
                GeometryReader { proxy in
                    let step =
                        rowCount > 0
                        ? (proxy.size.height + lineSpacing) / CGFloat(rowCount) : 0
                    let bandHeight = max(0, step - lineSpacing)
                    ZStack(alignment: .topLeading) {
                        ForEach(activeComments, id: \.self) { slot in
                            Color.clear
                                .frame(
                                    width: compactTextWidth(
                                        row: slot.row,
                                        available: proxy.size.width - textLeading),
                                    height: bandHeight
                                )
                                .reportingDiffLine(
                                    \.text, row: slot.row, sides: [slot.side],
                                    wanted: commentSlots
                                )
                                .padding(.leading, textLeading)
                                .frame(width: proxy.size.width, alignment: .leading)
                                .reportingDiffLine(
                                    row: slot.row, sides: [slot.side], wanted: commentSlots
                                )
                                .offset(y: CGFloat(slot.row - 1 - skipped) * step)
                        }
                        ForEach(compactHunkHeaderRows(skipping: skipped), id: \.self) { row in
                            Color.clear
                                .frame(
                                    width: compactTextWidth(
                                        row: row, available: proxy.size.width - textLeading),
                                    height: bandHeight
                                )
                                .reportingHunkHeader(\.text, row: row, headers: hunkHeaders)
                                .padding(.leading, textLeading)
                                .frame(width: proxy.size.width, alignment: .leading)
                                .reportingHunkHeader(row: row, headers: hunkHeaders)
                                .offset(y: CGFloat(row - 1 - skipped) * step)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, -Brand.Spacing.xs)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// The space the line numbers and their gap take before the code.
    func gutterWidth(_ metrics: GutterMetrics) -> CGFloat {
        showLineNumbers ? metrics.numberWidth + GutterMetrics.trailingGap : 0
    }

    /// The width of one row's text in the single-`Text` layout, from the cell advance (no text
    /// layout); a proportional font, or a tab or non-ASCII character whose cell width is not
    /// one advance, reports the full row so its comment goes below it.
    private func compactTextWidth(row: Int, available: CGFloat) -> CGFloat {
        guard font.isFixedPitch, rows.indices.contains(row - 1) else { return available }
        let characters = rows[row - 1].characters
        guard characters.allSatisfy({ $0.isASCII && $0 != "\t" }) else { return available }
        return ceil(CGFloat(characters.count) * CodeFont.advance(of: "0", in: font))
    }

    private func compactHunkHeaderRows(skipping skipped: Int) -> [Int] {
        hunkHeaders.keys.filter { $0 > skipped && $0 <= rows.count }.sorted()
    }

    /// Drops the `skipped` leading rows and keeps a trailing empty line from collapsing, so
    /// `size.height` matches the rows drawn.
    private func compactDisplayText(
        _ joinedText: AttributedString, skipping skipped: Int
    ) -> AttributedString {
        var text = joinedText
        if skipped > 0 {
            var newlines = 0
            var start = text.startIndex
            for index in text.characters.indices where text.characters[index] == "\n" {
                newlines += 1
                if newlines == skipped {
                    start = text.characters.index(after: index)
                    break
                }
            }
            text = AttributedString(text[start...])
        }
        guard rows.last?.characters.isEmpty == true else { return text }
        var padded = text
        var placeholder = AttributedString("\u{200B}")
        placeholder.font = Font(font)
        padded.append(placeholder)
        return padded
    }

    private func compactGutterText(skipping skipped: Int) -> String {
        // A header's number gives way to the editor's include checkbox, as in the row layout.
        (skipped..<rows.count).map { index in
            hunkHeaders[index + 1] != nil ? " " : "\(index + firstLineNumber)"
        }.joined(separator: "\n")
    }

    private func compactRowBands(skipping skipped: Int) -> [(index: Int, color: Color)] {
        var result: [(Int, Color)] = []
        for (index, line) in rows.enumerated().dropFirst(skipped) {
            let lineNumber = index + 1
            if diffDecorations, let diff = Self.diffBand(firstCharacter: line.characters.first) {
                result.append((index - skipped, diff))
            } else if LineHighlight.contains(highlightedRanges, line: lineNumber) {
                result.append((index - skipped, highlightColor))
            }
        }
        return result
    }

    /// Stands in for folded lines, aligned with the code column. A glyph rather than
    /// copy, so the exported image does not depend on the locale.
    func foldMarker(metrics: GutterMetrics) -> some View {
        Text(verbatim: "⋯")
            .font(Font(font))
            .foregroundStyle(textColor.opacity(0.4))
            .padding(
                .leading,
                gutterWidth(metrics)
            )
            .padding(.vertical, lineSpacing / 2)
            .accessibilityHidden(true)
    }

    /// A hunk left out of the image, as its counts only, so none of its text shows.
    func foldedHunk(additions: Int, deletions: Int, metrics: GutterMetrics) -> some View {
        HStack(spacing: Brand.Spacing.xs) {
            Text(verbatim: "⋯").foregroundStyle(textColor.opacity(0.4))
            Text(verbatim: "+\(additions)").foregroundStyle(DiffColor.added)
            Text(verbatim: "−\(deletions)").foregroundStyle(DiffColor.removed)
        }
        .font(Font(font))
        .monospacedDigit()
        .padding(.leading, gutterWidth(metrics))
        .padding(.vertical, lineSpacing / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "Added: \(additions), removed: \(deletions)"))
    }

    /// `gutterLabel` replaces the drawn number; the split layout numbers each side itself.
    /// `fillsHeight` stretches the band to a row the other side made taller.
    @ViewBuilder
    func row(
        _ line: AttributedString, lineNumber: Int, metrics: GutterMetrics,
        gutterLabel: String? = nil, fillsHeight: Bool = false, showsGutter: Bool = true,
        sides: [DiffLineAnchor.Side] = [.old, .new], stripDiffPrefix: Bool = false
    )
        -> some View
    {
        let isHighlighted = LineHighlight.contains(highlightedRanges, line: lineNumber)
        let isRedacted = LineHighlight.contains(redactedRanges, line: lineNumber)
        let markedLine = isRedacted ? line : Self.marking(line, spans: wordMarks[lineNumber])
        let displayLine =
            stripDiffPrefix && !isRedacted ? Self.strippingDiffPrefix(markedLine) : markedLine
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if showLineNumbers, showsGutter {
                // Verbatim: a line number is a locale-neutral numeral, not catalog
                // copy — and this also keeps Xcode's extractor from emitting a bare
                // "%@" key into the String Catalog.
                Text(verbatim: gutterLabel ?? "\(lineNumber + firstLineNumber - 1)")
                    .font(Font(font))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(isHighlighted ? 0.85 : 0.4))
                    .frame(width: metrics.numberWidth, alignment: .trailing)
                    .padding(.trailing, GutterMetrics.trailingGap)
                    .accessibilityHidden(true)
            }
            // Redacted rows hide only the code, leaving the gutter number sharp. The
            // rendered text is a neutral placeholder — not the original source blurred —
            // so accessibility, text selection, and rich clipboard paths cannot recover
            // the secret the image is meant to hide.
            lineText(displayLine, isRedacted: isRedacted, row: lineNumber, sides: sides)
            Spacer(minLength: 0)
        }
        // A full-bleed band so the highlight reads as a selected row across the
        // whole card width, behind both the gutter number and the code.
        .padding(.horizontal, Brand.Spacing.xs)
        .padding(.vertical, lineSpacing / 2)
        .fillingHeight(fillsHeight)
        .background(rowBackground(line: line, isHighlighted: isHighlighted))
        // Negative inset cancels the horizontal padding so highlighted and plain
        // rows share the same left edge; the band simply extends past the text.
        .padding(.horizontal, -Brand.Spacing.xs)
        .modifier(
            OtherLineTreatment(
                mode: isHighlighted ? .normal : otherLines, pointSize: font.pointSize)
        )
        .opacity(fadedRows.contains(lineNumber) ? Self.fadedRowOpacity : 1)
        .reportingDiffLine(row: lineNumber, sides: sides, wanted: commentSlots)
        .reportingHunkHeader(row: lineNumber, headers: hunkHeaders)
    }

    /// One code line as text, preserving its syntax colors. An empty line still
    /// occupies a full row (a zero-width space placeholder) so blank lines keep
    /// the gutter numbering and vertical rhythm intact rather than collapsing.
    @ViewBuilder
    private func lineText(
        _ line: AttributedString, isRedacted: Bool, row: Int, sides: [DiffLineAnchor.Side]
    ) -> some View {
        Group {
            if isRedacted {
                RedactionMask(
                    text: redactedText(for: line), cover: redactionCover, font: font,
                    textColor: textColor, backdrop: coverBackdrop
                )
                .textSelection(.disabled)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Redacted line"))
            } else {
                textForLine(line)
            }
        }
        // Before the column frame, so a pinned comment sees where the text ends.
        .reportingDiffLine(\.text, row: row, sides: sides, wanted: commentSlots)
        .reportingHunkHeader(\.text, row: row, headers: hunkHeaders)
        .frame(width: codeColumnWidth, alignment: .leading)
    }

    /// The actual text for one row, before any optional soft-wrap frame is applied.
    private func textForLine(_ line: AttributedString) -> Text {
        // Verbatim: the zero-width space is a layout placeholder, not user copy, so
        // it must not become a String Catalog key.
        if line.characters.isEmpty { return Text(verbatim: "\u{200B}").font(Font(font)) }
        return Text(line)
    }

    /// A same-length neutral mask for a redacted row. It keeps the row's approximate
    /// width without retaining the source text in the SwiftUI accessibility/selection
    /// tree.
    private func redactedText(for line: AttributedString) -> Text {
        let characterCount = max(8, line.characters.count)
        return Text(verbatim: String(repeating: "█", count: characterCount)).font(Font(font))
    }

    /// The band drawn behind a row: a diff add/remove band when diff decorations are
    /// on and the line is a change, otherwise the plain highlight band (or nothing).
    private func rowBackground(line: AttributedString, isHighlighted: Bool) -> Color {
        if diffDecorations, let diff = Self.diffBand(firstCharacter: line.characters.first) {
            return diff
        }
        return isHighlighted ? highlightColor : Color.clear
    }

    /// Drops the unified-diff prefix (`+`, `-`, or ` `) once word marks and row bands have
    /// been computed, since split columns already distinguish old and new sides visually.
    static func strippingDiffPrefix(_ line: AttributedString) -> AttributedString {
        guard let first = line.characters.first, first == "+" || first == "-" || first == " "
        else { return line }
        let next = line.characters.index(after: line.startIndex)
        return AttributedString(line[next...])
    }

    /// `line` with a stronger tint behind each changed span. A text attribute, so the tint
    /// follows the glyphs onto wrapped rows.
    static func marking(_ line: AttributedString, spans: [Range<Int>]?) -> AttributedString {
        guard let spans, !spans.isEmpty else { return line }
        let color: Color
        switch line.characters.first {
        case "+": color = DiffColor.added.opacity(0.4)
        case "-": color = DiffColor.removed.opacity(0.4)
        default: return line
        }
        var marked = line
        let count = marked.characters.count
        for span in spans where !span.isEmpty && span.lowerBound >= 0 && span.upperBound <= count {
            let start = marked.characters.index(marked.startIndex, offsetBy: span.lowerBound)
            let end = marked.characters.index(start, offsetBy: span.count)
            marked[start..<end][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] =
                color
        }
        return marked
    }

    /// A green band for an added (`+`) line, red for a removed (`-`) line, `nil`
    /// otherwise — the GitHub-style diff coloring (the first glyph is the diff marker).
    static func diffBand(firstCharacter: Character?) -> Color? {
        switch firstCharacter {
        case "+": DiffColor.added.opacity(0.18)
        case "-": DiffColor.removed.opacity(0.18)
        default: nil
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func fillingHeight(_ fills: Bool) -> some View {
        if fills { frame(maxHeight: .infinity, alignment: .top) } else { self }
    }
}

/// The added and removed hues shared by diff bands and the stats header.
enum DiffColor {
    static let added = Color(hex: "#2EA043")
    static let removed = Color(hex: "#F85149")
}

/// Splits text and attributed text into lines on `\n`, preserving empty interior
/// and trailing lines so line numbering matches an editor's.
///
/// Swift's `String.split` drops empty subsequences by default, which would
/// misnumber blank lines; this splitter keeps every line, including a trailing
/// empty one, so "line N" always means the same row the user sees.
public enum LineSplitter {
    /// `"\r\n"` is a single `Character`, so a CRLF line ending must match explicitly
    /// to keep rows aligned with `lineCount(of:)` and the line-based redactions.
    static func isLineFeed(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n"
    }

    /// The number of rows `text` renders as: one per line, with empty interior
    /// and trailing lines counted. Empty text counts as a single (empty) row. Count
    /// line-feed bytes directly so status updates for large documents do not allocate
    /// an array of every line merely to read its count.
    public nonisolated static func lineCount(of text: String) -> Int {
        var count = 1
        for byte in text.utf8 where byte == 0x0A { count += 1 }
        return count
    }

    /// The attributed lines, including empty ones, each keeping its run colors.
    ///
    /// The split walks the `AttributedString` directly on its own character view
    /// and indices — never through `description`, which renders attribute runs as
    /// bracketed annotations rather than plain text — so each returned line keeps
    /// exactly the syntax colors it was highlighted with.
    static func attributedLines(of attributed: AttributedString) -> [AttributedString] {
        var result: [AttributedString] = []
        var lineStart = attributed.startIndex
        var cursor = attributed.startIndex
        let characters = attributed.characters

        while cursor < attributed.endIndex {
            if isLineFeed(characters[cursor]) {
                result.append(AttributedString(attributed[lineStart..<cursor]))
                cursor = attributed.index(afterCharacter: cursor)
                lineStart = cursor
            } else {
                cursor = attributed.index(afterCharacter: cursor)
            }
        }
        result.append(AttributedString(attributed[lineStart..<attributed.endIndex]))
        return result
    }
}

/// Tones down a row outside the highlight. Redacted rows keep their own, stronger blur.
private struct OtherLineTreatment: ViewModifier {
    let mode: OtherLinesMode
    let pointSize: CGFloat

    func body(content: Content) -> some View {
        switch mode {
        case .normal: content
        case .dim: content.opacity(0.34)
        // Scaled with the type, so every size reads equally out of focus.
        case .blur: content.blur(radius: max(1.5, pointSize * 0.14)).opacity(0.7)
        case .grey: content.grayscale(1).opacity(0.55)
        }
    }
}
