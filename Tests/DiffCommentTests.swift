import AppKit
import Foundation
import SwiftUI
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

@Suite("Comments pinned to diff lines")
struct DiffCommentTests {
    private static let patch = """
        @@ -10,3 +10,3 @@ struct Client {
         ten
        -let token = "first"
        +let token = "second"
         twelve
        @@ -40,2 +40,3 @@ extension Client {
         forty
        +let retries = 3
         forty-one
        """

    private func diffConfig() -> SnapshotConfig {
        var config = SnapshotConfig(code: Self.patch, language: .diff)
        config.diffDecorations = true
        config.showLineNumbers = true
        return config
    }

    private func comment(
        row: Int, side: DiffLineAnchor.Side = .new, text: String = "why"
    ) -> Annotation {
        Annotation(
            kind: .text, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.1, y: 0.1),
            text: text, thickness: 3, lineAnchor: DiffLineAnchor(row: row, side: side))
    }

    private final class Box {
        var positions: [UUID: CGPoint] = [:]
    }

    /// Where the canvas places each pinned comment, read from the preference it reports.
    private func positions(_ config: SnapshotConfig) async throws -> [UUID: CGPoint] {
        let box = Box()
        let host = NSHostingView(
            rootView: SnapshotCanvas(config: config)
                .onPreferenceChange(DiffCommentPositionsKey.self) { box.positions = $0 })
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<40 where box.positions.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
            host.layoutSubtreeIfNeeded()
        }
        return box.positions
    }

    private func render(_ config: SnapshotConfig) throws -> CGImage {
        try #require(ExportManager.renderCGImage(config, scale: 1))
    }

    private func differingPixels(
        _ first: () throws -> CGImage, _ second: () throws -> CGImage
    ) throws -> Int {
        var differing = 0
        for _ in 1...RenderSettling.strictRenderAttempts {
            differing = try FontLigatureTests.compareRenderedPixels(first(), second())
                .differingPixels
            if differing == 0 { break }
            RenderSettling.settleFontCaches()
        }
        return differing
    }

    // MARK: - Layout

    @Test(arguments: [DiffViewMode.unified, .split])
    func aCommentFollowsItsLineInEitherLayout(_ view: DiffViewMode) async throws {
        var config = diffConfig()
        config.diffView = view
        let removed = comment(row: 3, side: .old)
        let added = comment(row: 4)
        let later = comment(row: 8)
        config.annotations = [removed, added, later]
        #expect(config.usesLineRows)

        let placed = try await positions(config)
        let first = try #require(placed[removed.id])
        let second = try #require(placed[added.id])
        let third = try #require(placed[later.id])
        #expect(third.y > second.y)
        // Split pairs the removal with its replacement on one row, in its own column.
        if view == .split {
            #expect(abs(first.y - second.y) < 0.001)
            #expect(first.x < second.x)
        } else {
            #expect(second.y > first.y)
        }
        // The cached point is ignored: the row decides.
        #expect(first != removed.start)
    }

    @Test func aFoldedOrMissingLineHidesItsComment() async throws {
        var config = diffConfig()
        let shown = comment(row: 8)
        let folded = comment(row: 3, side: .old)
        let missing = comment(row: 400)
        let wrongSide = comment(row: 8, side: .old)
        config.annotations = [shown, folded, missing, wrongSide]
        config.diffView = .split
        config.diffHunks = [2]
        let placed = try await positions(config)
        #expect(placed[shown.id] != nil)
        #expect(placed[folded.id] == nil)
        #expect(placed[missing.id] == nil)
        #expect(placed[wrongSide.id] == nil)
    }

    @Test func aCommentDrawsAndADetachedOneDrawsNothing() throws {
        let arrow = Annotation(
            kind: .arrow, start: CGPoint(x: 0.1, y: 0.9), end: CGPoint(x: 0.3, y: 0.8))
        var base = diffConfig()
        base.annotations = [arrow]
        var pinned = base
        pinned.annotations.append(comment(row: 4))
        var detached = base
        var gone = comment(row: 4)
        gone.lineAnchor?.isDetached = true
        detached.annotations.append(gone)

        #expect(try differingPixels({ try render(detached) }, { try render(base) }) == 0)
        #expect(
            try FontLigatureTests.compareRenderedPixels(render(pinned), render(base))
                .differingPixels > 0)
        #expect(try differingPixels({ try render(pinned) }, { try render(pinned) }) == 0)
    }

    @Test func otherContentNeverPlacesComments() {
        var config = diffConfig()
        config.annotations = [comment(row: 2)]
        #expect(!config.diffCommentSlots.isEmpty)
        config.language = .swift
        #expect(config.diffCommentSlots.isEmpty)
        config.language = .diff
        config.code = ""
        #expect(config.diffCommentSlots.isEmpty)
    }

    private func placed(
        _ text: String, row: CGRect, textExtent: CGRect? = nil, line: Int? = 2
    ) throws -> DiffCommentLayout.Placement {
        let note = comment(row: 1, text: text)
        let pin = DiffCommentLayout.Pin(annotation: note, row: row, text: textExtent, line: line)
        return try #require(DiffCommentLayout.place([pin])[note.id])
    }

    private func textExtent(of row: CGRect, width: CGFloat) -> CGRect {
        CGRect(x: row.minX + 40, y: row.minY + 2, width: width, height: row.height - 4)
    }

    @Test func aCommentSitsAfterItsRowsText() throws {
        let row = CGRect(x: 20, y: 100, width: 600, height: 22)
        let text = textExtent(of: row, width: 180)
        let short = try placed("ok", row: row, textExtent: text)
        let long = try placed("a longer note", row: row, textExtent: text)
        #expect(short.center.y == row.midY)
        #expect(short.frame.minX == text.maxX + DiffCommentLayout.textGap)
        #expect(short.frame.minX == long.frame.minX)
        #expect(long.frame.width > short.frame.width)
        #expect(long.frame.maxX <= row.maxX - DiffCommentLayout.trailingInset)
    }

    @Test func aCommentGoesBelowWhenTheTextFillsItsRow() throws {
        let row = CGRect(x: 20, y: 100, width: 400, height: 22)
        let text = textExtent(of: row, width: 340)
        let below = try placed("Trim first", row: row, textExtent: text)
        #expect(below.frame.minY >= row.maxY)
        #expect(below.frame.maxX == row.maxX - DiffCommentLayout.trailingInset)
        #expect(!below.frame.intersects(text))
        // At the canvas bottom it goes above the row instead.
        let note = comment(row: 1, text: "Trim first")
        let pin = DiffCommentLayout.Pin(annotation: note, row: row, text: text, line: 2)
        let bounds = CGRect(x: 0, y: 0, width: 500, height: row.maxY + 10)
        let above = try #require(DiffCommentLayout.place([pin], in: bounds)[note.id])
        #expect(above.frame.maxY <= row.minY)
    }

    @Test func cardsFlippedAboveTheLastRowsStayOffTheirOwnText() {
        let rows = (0..<2).map { CGRect(x: 20, y: 100 + CGFloat($0) * 18, width: 400, height: 18) }
        let texts = rows.map { textExtent(of: $0, width: 340) }
        let notes = [comment(row: 7, text: "first note"), comment(row: 8, text: "second note")]
        let bounds = CGRect(x: 0, y: 0, width: 440, height: rows[1].maxY + 6)
        let placed = DiffCommentLayout.place(
            zip(notes, zip(rows, texts)).map { note, geometry in
                .init(annotation: note, row: geometry.0, text: geometry.1, line: 1)
            }, in: bounds)
        for (note, text) in zip(notes, texts) {
            #expect(placed[note.id].map { !$0.frame.intersects(text) } == true)
        }
    }

    @Test(arguments: [0, 60, 200, 330, 380, 400])
    func aCommentNeverCoversItsRowsText(_ textWidth: CGFloat) throws {
        let row = CGRect(x: 20, y: 100, width: 420, height: 22)
        let text = textExtent(of: row, width: textWidth)
        for note in [
            "ok", "Trim first", String(repeating: "a long comment that goes on ", count: 5),
        ] {
            let placement = try placed(note, row: row, textExtent: text)
            #expect(!placement.frame.intersects(text), "\(note) at text width \(textWidth)")
            #expect(placement.frame.minX >= row.minX)
        }
    }

    @Test func aRowWithoutATextExtentPutsItsCommentBelow() throws {
        let row = CGRect(x: 20, y: 100, width: 600, height: 22)
        #expect(try placed("ok", row: row).frame.minY >= row.maxY)
    }

    @Test func aLongCommentWrapsInsideItsRow() throws {
        let row = CGRect(x: 20, y: 100, width: 300, height: 22)
        let text = String(repeating: "a long comment that keeps going ", count: 6)
        let long = try placed(text, row: row)
        #expect(long.frame.minX >= row.minX)
        #expect(long.frame.maxX <= row.maxX)
        #expect(long.frame.height > row.height * 2)
        #expect(long.textWidth < long.frame.width)
        // A row narrower than any comment still starts it on the row.
        let narrow = CGRect(x: 20, y: 100, width: 30, height: 22)
        #expect(try placed("wide note", row: narrow).frame.minX == narrow.minX)
    }

    @Test func theMetaLineNamesTheLineAndAddsItsHeight() throws {
        let row = CGRect(x: 20, y: 100, width: 600, height: 22)
        let withLine = try placed("why", row: row, line: 12)
        let withoutLine = try placed("why", row: row, line: nil)
        #expect(withLine.frame.height > withoutLine.frame.height)
        #expect(CommentCardMetrics.meta(line: 12)?.contains("12") == true)
        #expect(CommentCardMetrics.meta(line: nil) == nil)
    }

    @Test func commentsOnNeighboringLinesDoNotOverlap() {
        let first = comment(row: 4, text: "first comment")
        let second = comment(row: 5, text: "second comment")
        let third = comment(row: 6, text: "third")
        let rows = (0..<3).map { CGRect(x: 20, y: 100 + CGFloat($0) * 18, width: 600, height: 18) }
        let texts = rows.map { textExtent(of: $0, width: 120) }
        let placed = DiffCommentLayout.place([
            .init(annotation: second, row: rows[1], text: texts[1], line: 5),
            .init(annotation: first, row: rows[0], text: texts[0], line: 4),
            .init(annotation: third, row: rows[2], text: texts[2], line: 6),
        ])
        let frames = [first, second, third].compactMap { placed[$0.id]?.frame }
        #expect(frames.count == 3)
        for (index, frame) in frames.enumerated() {
            #expect(frame.minX >= rows[index].minX)
            #expect(!frame.intersects(texts[index]))
            for other in frames[(index + 1)...] { #expect(!frame.intersects(other)) }
        }
        // The first on the card keeps its spot right after its text.
        #expect(frames[0].minX == texts[0].maxX + DiffCommentLayout.textGap)
    }

    private final class GeometryBox {
        var rows: [DiffLineSlot: (row: CGRect, text: CGRect)] = [:]
    }

    /// The drawn rows and text extents the canvas reports for its pinned comments.
    private func rowGeometry(
        _ config: SnapshotConfig
    ) async throws
        -> [DiffLineSlot: (row: CGRect, text: CGRect)]
    {
        let box = GeometryBox()
        let host = NSHostingView(
            rootView: SnapshotCanvas(config: config)
                .overlayPreferenceValue(DiffLineFrameKey.self) { anchors in
                    GeometryReader { proxy in
                        let resolved = anchors.compactMapValues { geometry in
                            geometry.row.flatMap { row in
                                geometry.text.map { (row: proxy[row], text: proxy[$0]) }
                            }
                        }
                        Color.clear.onAppear { box.rows = resolved }
                    }
                })
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<40 where box.rows.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
            host.layoutSubtreeIfNeeded()
        }
        return box.rows
    }

    @Test(arguments: [DiffViewMode.unified, .split])
    func drawnCommentsStayOffTheirRowsText(_ view: DiffViewMode) async throws {
        var config = diffConfig()
        config.diffView = view
        let notes = [
            comment(row: 3, side: .old, text: "rotated"),
            comment(row: 4, text: "the token now reads from the keychain"),
            comment(row: 8, text: "Trim first"),
        ]
        config.annotations = notes
        let geometry = try await rowGeometry(config)
        #expect(geometry.count == notes.count)
        let pins = notes.compactMap { note -> DiffCommentLayout.Pin? in
            guard let anchor = note.lineAnchor,
                let rows = geometry[DiffLineSlot(row: anchor.row, side: anchor.side)]
            else { return nil }
            #expect(rows.text.width > 0)
            #expect(rows.row.contains(CGPoint(x: rows.text.midX, y: rows.text.midY)))
            return .init(annotation: note, row: rows.row, text: rows.text)
        }
        let placed = DiffCommentLayout.place(pins)
        for pin in pins {
            let frame = try #require(placed[pin.annotation.id]?.frame)
            #expect(!frame.intersects(try #require(pin.text)))
        }
    }

    @Test func aLargeDiffMeasuresTabsAndWideCharactersAsTheFullRow() async throws {
        let body = (1...240).map { " context line \($0)" }.joined(separator: "\n")
        var config = SnapshotConfig(
            code: "@@ -1,242 +1,242 @@\n+\tindented\n+plain\n" + body, language: .diff)
        config.diffDecorations = true
        config.showLineNumbers = true
        let tabbed = comment(row: 2)
        let plain = comment(row: 3)
        config.annotations = [tabbed, plain]
        let geometry = try await rowGeometry(config)
        let tab = try #require(geometry[DiffLineSlot(row: 2, side: .new)])
        let ascii = try #require(geometry[DiffLineSlot(row: 3, side: .new)])
        #expect(ascii.text.maxX < ascii.row.maxX - 40)
        #expect(tab.text.maxX >= tab.row.maxX - 40)
    }

    @Test func theCommentNamesItsFileLine() {
        var config = diffConfig()
        config.annotations = [
            comment(row: 3, side: .old), comment(row: 4), comment(row: 2), comment(row: 1),
        ]
        let lines = config.diffCommentLines
        #expect(lines[DiffLineSlot(row: 3, side: .old)] == 11)
        #expect(lines[DiffLineSlot(row: 4, side: .new)] == 11)
        #expect(lines[DiffLineSlot(row: 2, side: .new)] == 10)
        // A hunk header names no line.
        #expect(lines[DiffLineSlot(row: 1, side: .new)] == nil)
    }

    // MARK: - Card

    @Test(arguments: [true, false])
    func theCardTextIsReadable(overDarkTheme: Bool) {
        let palette: CommentCardPalette = overDarkTheme ? .light : .dark
        #expect(Brand.Contrast.ratio(palette.text, on: palette.surface) >= Brand.Contrast.aaNormal)
        #expect(Brand.Contrast.ratio(palette.meta, on: palette.surface) >= Brand.Contrast.aaNormal)
    }

    /// The share of pixels near a pinned comment's center that match `surface`.
    private func cardCoverage(_ config: SnapshotConfig, surface: Color) async throws -> Double {
        let note = try #require(config.annotations.first)
        let center = try #require(try await positions(config)[note.id])
        let image = try render(config)
        let rep = NSBitmapImageRep(cgImage: image)
        let target = try #require(NSColor(surface).usingColorSpace(.sRGB))
        let cx = Int(center.x * CGFloat(image.width))
        let cy = Int(center.y * CGFloat(image.height))
        var matching = 0
        var total = 0
        for x in (cx - 12)...(cx + 12) {
            for y in (cy - 8)...(cy + 8) {
                total += 1
                // The render's components are sRGB values; converting its calibrated tag
                // would shift them.
                guard let pixel = rep.colorAt(x: x, y: y) else { continue }
                let distance =
                    abs(pixel.redComponent - target.redComponent)
                    + abs(pixel.greenComponent - target.greenComponent)
                    + abs(pixel.blueComponent - target.blueComponent)
                if distance < 0.06 { matching += 1 }
            }
        }
        return Double(matching) / Double(total)
    }

    @Test func theCardTakesTheOppositeLightnessOfTheTheme() async throws {
        var dark = diffConfig()
        dark.theme = .oneDark
        dark.annotations = [comment(row: 8, text: "why")]
        var light = dark
        light.theme = .github
        #expect(HighlightManager.shared.commentCardPalette(for: .oneDark) == .light)
        #expect(HighlightManager.shared.commentCardPalette(for: .github) == .dark)
        #expect(try await cardCoverage(dark, surface: CommentCardPalette.light.surface) > 0.3)
        #expect(try await cardCoverage(light, surface: CommentCardPalette.dark.surface) > 0.3)
    }

    @Test func onlyShownDiffRowsTakeComments() {
        var config = diffConfig()
        #expect(config.showsDiffRow(3))
        #expect(!config.showsDiffRow(0))
        #expect(!config.showsDiffRow(40))
        config.diffHunks = [2]
        #expect(!config.showsDiffRow(3))
        #expect(config.showsDiffRow(8))
        config.language = .swift
        #expect(!config.showsDiffRow(8))
    }

    @Test @MainActor func theOverlayHandlesOnlyDrawnCommentsAndKeepsThemInPlace() {
        let free = Annotation(kind: .text, start: .zero, end: .zero, text: "free")
        let pinned = comment(row: 4)
        let placed = [pinned.id: CGPoint(x: 0.7, y: 0.4)]
        #expect(AnnotationEditingOverlay.isDrawn(free, placed: [:]))
        #expect(!AnnotationEditingOverlay.isDrawn(pinned, placed: [:]))
        #expect(AnnotationEditingOverlay.isDrawn(pinned, placed: placed))

        let shown = AnnotationEditingOverlay.shown(pinned, placed: placed)
        #expect(shown.start == CGPoint(x: 0.7, y: 0.4))
        var dragged = shown
        dragged.start = CGPoint(x: 0.1, y: 0.9)
        dragged.text = "edited"
        let stored = AnnotationEditingOverlay.stored(dragged, over: pinned, placed: placed)
        #expect(stored.start == pinned.start)
        #expect(stored.text == "edited")
        #expect(AnnotationEditingOverlay.stored(dragged, over: free, placed: placed) == dragged)
    }

    @Test func aCommentOnARedactedLineShowsOnlyItsOwnText() throws {
        var config = diffConfig()
        config.redactedLineRanges = [3...3]
        config.annotations = [comment(row: 3, side: .old, text: "rotated")]
        var other = config
        other.code = Self.patch.replacingOccurrences(of: "\"first\"", with: "\"FIRST\"")
        #expect(try differingPixels({ try render(config) }, { try render(other) }) == 0)
    }

    // MARK: - Editing

    @Test @MainActor func editsMoveCommentsAndDetachTheEditedLine() {
        let settings = AppSettings(defaults: testDefaults())
        var config = diffConfig()
        let pinned = comment(row: 8)
        let edited = comment(row: 3, side: .old)
        config.annotations = [pinned, edited]
        settings.config = config

        settings.documentCode = " zero\n" + settings.documentCode
        #expect(settings.style.annotations.map { $0.lineAnchor?.row } == [9, 4])

        let typed = settings.documentCode
        settings.documentCode = typed.replacingOccurrences(of: "\"first\"", with: "\"FIRST\"")
        let anchors = settings.style.annotations.compactMap(\.lineAnchor)
        #expect(anchors.map(\.row) == [9, 4])
        #expect(anchors.map(\.isDetached) == [false, true])
        // Undoing the typo puts the line back, and the comment with it.
        settings.documentCode = typed
        #expect(settings.style.annotations.compactMap(\.lineAnchor?.isDetached) == [false, false])

        // A config write brings its own marks for its own text, as a new window's seed does.
        let seeded = AppSettings(defaults: testDefaults())
        var style = config
        style.code = ""
        seeded.config = style
        seeded.config = config
        #expect(seeded.style.annotations.compactMap(\.lineAnchor?.row) == [8, 3])
    }

    @Test @MainActor func annotationUndoFollowsEditsInsteadOfResetting() throws {
        let settings = AppSettings(defaults: testDefaults())
        var config = diffConfig()
        let pinned = comment(row: 8)
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.4, y: 0.3))
        config.annotations = [pinned, blur]
        settings.config = config
        var history = AnnotationHistory()
        settings.lineEditObserver = { history.follow($0) }

        // Delete the blur box, then add a line above the comment.
        history.beginEdit(settings.style.annotations)
        settings.style.annotations.removeMark(blur.id)
        history.endEdit(current: settings.style.annotations)
        settings.documentCode = " zero\n" + settings.documentCode

        let undone = history.undo(current: settings.style.annotations)
        let restored = try #require(undone)
        #expect(restored.contains { $0.id == blur.id })
        #expect(restored.first { $0.id == pinned.id }?.lineAnchor?.row == 9)
        #expect(settings.style.annotations.first?.lineAnchor?.row == 9)
        // Free marks alone never parse the text.
        var plain = AnnotationHistory()
        plain.record([blur])
        plain.follow {
            Issue.record("parsed an edit no comment needs")
            return .init(from: "", to: "")
        }
    }

    @Test func theCaretRowCountsLineFeeds() {
        let text = "one\ntwo\r\nthree"
        #expect(EditorView.caretRow(in: text, at: 0) == 1)
        #expect(EditorView.caretRow(in: text, at: 4) == 2)
        #expect(EditorView.caretRow(in: text, at: 9) == 3)
        #expect(EditorView.caretRow(in: text, at: 500) == 3)
        #expect(EditorView.caretRow(in: text, at: -2) == 1)
    }

    // MARK: - Command

    @Test @MainActor func theCommandIsShiftCommandMAndNeedsADiff() {
        let command = VitrineCommand.commentOnLine
        #expect(command.keyEquivalent == "m")
        #expect(command.modifiers == [.command, .shift])
        #expect(command.isEditorScoped)

        var config = diffConfig()
        #expect(
            EditorCommandResponder.canPerform(command, isEditorKey: true, config: config))
        #expect(
            !EditorCommandResponder.canPerform(command, isEditorKey: false, config: config))
        config.language = .swift
        #expect(
            !EditorCommandResponder.canPerform(command, isEditorKey: true, config: config))
        config.language = .diff
        config.code = ""
        #expect(
            !EditorCommandResponder.canPerform(command, isEditorKey: true, config: config))

        let edit = makeIsolatedAppMenu().make().items.compactMap(\.submenu).first {
            $0.title == "Edit"
        }
        let item = edit?.items.first { $0.accessibilityIdentifier() == "command-commentOnLine" }
        #expect(item?.keyEquivalent == "m")
        #expect(item?.keyEquivalentModifierMask == [.command, .shift])
    }

    // MARK: - Persistence

    @Test func commentsSurviveLinksAndWindowRestoration() throws {
        var config = diffConfig()
        config.annotations = [comment(row: 4)]
        let link = try SnapshotShareLink.snapshot(
            from: SnapshotShareLink.url(for: SharedSnapshot(capturing: config)))
        var target = SnapshotConfig()
        link.apply(to: &target)
        #expect(target.annotations.first?.lineAnchor == DiffLineAnchor(row: 4, side: .new))

        let restored = try #require(
            EditorWindowState.decoded(from: EditorWindowState(config: config).encoded()))
        #expect(
            restored.config().annotations.first?.lineAnchor == DiffLineAnchor(row: 4, side: .new))
    }
}
