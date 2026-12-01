import AppKit
import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Carousel pinned breaks")
@MainActor
struct CarouselPinnedBreaksTests {
    private func code(lines: Int, blankAt blanks: Set<Int> = []) -> String {
        (1...lines).map { blanks.contains($0) ? "" : "line \($0)" }.joined(separator: "\n")
    }

    private func slides(
        _ source: String, cap: Int, pins: [Int], blankBreaks: Bool = false
    ) -> [CarouselPaginator.Slide] {
        CarouselPaginator.slides(
            for: source, maxLinesPerSlide: cap, preferBlankLineBreaks: blankBreaks,
            pinnedBreaks: pins)
    }

    // MARK: - Paginator

    @Test func aPinOpensASlideAndEachSideBalancesOnItsOwn() {
        // 28 lines at 8 balance to 7 · 7 · 7 · 7; a pin at 17 splits 1–16 and 17–28.
        let split = slides(code(lines: 28), cap: 8, pins: [17])
        #expect(split.map(\.firstLine) == [1, 9, 17, 23])
        #expect(split.map(\.lineCount) == [8, 8, 6, 6])
        #expect(split[2].text.hasPrefix("line 17"))
    }

    @Test func aPinOnABlankRunMarksTheFirstSlideItKeeps() {
        // The pin's first slide is lines 9–16, all blank, so it is dropped; 17–24 opens on the pin.
        let split = slides(code(lines: 24, blankAt: Set(9...16)), cap: 8, pins: [9])
        #expect(split.map(\.firstLine) == [1, 17])
        #expect(split.map(\.opensOnPin) == [false, true])
    }

    @Test func pinsOutliveAnotherLinesPerSlide() {
        for cap in [4, 6, 12, 30] {
            let split = slides(code(lines: 28), cap: cap, pins: [11])
            #expect(split.contains { $0.firstLine == 11 }, "cap \(cap)")
            #expect(split.allSatisfy { $0.lineCount <= cap }, "cap \(cap)")
        }
    }

    @Test func pinsPastTheEndOrOnTheFirstLineChangeNothing() {
        let source = code(lines: 20)
        #expect(
            slides(source, cap: 8, pins: [1, 21, 400, -2])
                == CarouselPaginator.slides(for: source, maxLinesPerSlide: 8))
    }

    @Test func blankRowsAboveAPinStayOutOfBothSlides() {
        let source = code(lines: 20, blankAt: [9, 10])
        let split = slides(source, cap: 12, pins: [11], blankBreaks: true)
        #expect(split.first?.lineCount == 8)
        #expect(split.first?.text.hasSuffix("line 8") == true)
        #expect(split.map(\.firstLine).contains(11))
        // Without the preference, the rows stay where they are.
        #expect(slides(source, cap: 12, pins: [11]).first?.lineCount == 10)
    }

    @Test func theSplitCarriesTheDocumentsPins() {
        var document = SnapshotConfig()
        document.carouselBreaks = [5]
        let split = CarouselSplit(linesPerSlide: 8).pinning(document.carouselBreaks)
        #expect(split.pinnedBreaks == [5])
        #expect(split.slides(of: code(lines: 12)).map(\.firstLine) == [1, 5])
    }

    // MARK: - Breaks

    @Test func breaksNameTheLinesOnEachSideAndHowFarTheyMayMove() {
        let split = slides(code(lines: 28), cap: 8, pins: [17])
        let breaks = CarouselPaginator.breaks(of: split, linesPerSlide: 8)
        #expect(breaks.map(\.label) == ["8 | 9", "16 | 17", "22 | 23"])
        #expect(breaks.map(\.isPinned) == [false, true, false])
        // Slide 2 runs 9–16 and slide 3 runs 17–22: neither may pass 8 lines or empty out.
        #expect(breaks[1].range == 15...17)
        #expect(breaks[2].range == 21...25)
    }

    @Test func movingABreakPinsItAndMovesAnEarlierPinAlong() {
        let split = slides(code(lines: 28), cap: 8, pins: [17])
        let breaks = CarouselPaginator.breaks(of: split, linesPerSlide: 8)
        let source = code(lines: 28)
        let moved = CarouselPaginator.pins([17], moving: breaks[1], to: 15, in: source)
        #expect(moved == [15])
        let added = CarouselPaginator.pins(moved, moving: breaks[2], to: 22, in: source)
        #expect(added == [15, 22])
        // A drag past the range stops at its end.
        #expect(CarouselPaginator.pins([], moving: breaks[2], to: 99, in: source) == [25])
        #expect(CarouselPaginator.pins([17], moving: breaks[1], to: nil, in: source) == [])
    }

    @Test func pinsCountLinesAsTheSplitDoes() {
        for source in ["a\nb\n", "a\nb\n\n", "a", "", "\n", "a\r\nb"] {
            let lines = source.components(separatedBy: "\n")
            let split = lines.last == "" ? lines.count - 1 : lines.count
            #expect(PinnedBreaks.lineCount(of: source) == split, "\(source.debugDescription)")
        }
    }

    // MARK: - The document

    @Test func editsCarryPinsAndANewDocumentDropsThem() {
        var document = SnapshotConfig()
        document.carouselBreaks = [5, 9]
        #expect(document.hasContentMarks)
        document.shiftLineMarks(
            for: LineEdit(
                line: 2, removedBreaks: 0, insertedBreaks: 1, startsAtLineStart: true,
                endsAtLineEnd: false))
        #expect(document.carouselBreaks == [6, 10])
        #expect(document.replacingContent(with: "other").carouselBreaks.isEmpty)
    }

    @Test func movingABreakIsOneUndoableEdit() {
        let settings = AppSettings(defaults: testDefaults())
        settings.style.carouselBreaks = [5]
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        EditorView.setCarouselBreaks([9], in: settings, undoManager: undo)
        undo.endUndoGrouping()
        #expect(settings.style.carouselBreaks == [9])
        #expect(undo.undoActionName == String(localized: "Move Break"))
        undo.undo()
        #expect(settings.style.carouselBreaks == [5])
        undo.redo()
        #expect(settings.style.carouselBreaks == [9])
    }

    @Test func dividersMarkThePinnedOnes() async throws {
        let model = CarouselSplitModel()
        model.split.linesPerSlide = 8
        await model.refreshDividers(code: code(lines: 28), pins: [17])
        let dividers = model.dividerLayout.dividers
        #expect(dividers.map(\.isPinned) == [false, true, false])
        let pinned = try #require(dividers.dropFirst().first)
        var unpinned = pinned
        unpinned.isPinned = false
        let label = CodeTextView.slideDividerLabel(pinned)
        #expect(label.contains("17–22"))
        #expect(label != CodeTextView.slideDividerLabel(unpinned))
    }

    @Test func dividerLabelDrawsDirectlyViaCoreTextAcrossScripts() throws {
        let width = 260
        let height = 32
        let ruleY: CGFloat = 22
        let rightEdge = CGFloat(width - 8)
        let colorSpace = CGColorSpaceCreateDeviceRGB()

        func makeContext() throws -> CGContext {
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Mirror NSTextView's flipped coordinate system.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            return context
        }

        // Empty label: no ink drawn and textMatrix stays untouched.
        let emptyCtx = try makeContext()
        CodeTextView.drawSlideDividerLabel(
            "", rightEdge: rightEdge, ruleY: ruleY,
            color: NSColor.white.withAlphaComponent(0.75).cgColor, in: emptyCtx)
        #expect(emptyCtx.textMatrix == .identity)
        let emptyBytes = UnsafeBufferPointer(
            start: try #require(emptyCtx.data).assumingMemoryBound(to: UInt8.self),
            count: width * height * 4)
        #expect(!emptyBytes.contains { $0 > 0 })

        for sample in [
            "slide 2 · lines 5–8 · pinned",
            "diapositiva 2 · li\u{0301}neas 5–8 · fijada",
            "スライド 2 · 5–8",
            "slide 2 · 📌",
        ] {
            let context = try makeContext()
            CodeTextView.drawSlideDividerLabel(
                sample, rightEdge: rightEdge, ruleY: ruleY,
                color: NSColor.white.withAlphaComponent(0.75).cgColor, in: context)
            #expect(
                context.textMatrix == .identity,
                "Expected textMatrix restored after drawing \(sample)")
            let data = try #require(context.data)
            let bytes = UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
            var minRow = height
            var maxRow = -1
            var maxCol = -1
            for row in 0..<height {
                for col in 0..<width {
                    if bytes[(row * width + col) * 4 + 3] > 0 {
                        minRow = min(minRow, row)
                        maxRow = max(maxRow, row)
                        maxCol = max(maxCol, col)
                    }
                }
            }
            #expect(maxRow >= 0, "Expected visible pixels for \(sample)")
            #expect(maxRow <= Int(ruleY), "Expected ink above ruleY for \(sample)")
            #expect(minRow < Int(ruleY) - 4, "Expected upright glyph height for \(sample)")
            #expect(
                maxCol <= Int(rightEdge) + 2 && maxCol >= Int(rightEdge) - 10,
                "Expected right-aligned ink near rightEdge for \(sample) (maxCol=\(maxCol))")
        }
    }

    @Test func testHostReceivesSerialSwiftTestingWidth() {
        #expect(
            ProcessInfo.processInfo.environment[
                "SWT_EXPERIMENTAL_MAXIMUM_PARALLELIZATION_WIDTH"] == "1")
    }

    // MARK: - Share links

    @Test func aShareLinkCarriesThePins() throws {
        var config = SnapshotConfig()
        config.code = code(lines: 12)
        config.carouselBreaks = [7, 3]
        let decoded = try SnapshotShareLink.snapshot(
            from: SnapshotShareLink.url(for: SharedSnapshot(capturing: config)))
        var target = SnapshotConfig()
        target.carouselBreaks = [2]
        decoded.apply(to: &target)
        #expect(target.carouselBreaks == [3, 7])
    }

    @Test func aShareLinkDecodesOnlyPinsItsCodeHas() throws {
        var config = SnapshotConfig()
        config.code = code(lines: 4)
        let json = try JSONEncoder().encode(SharedSnapshot(capturing: config))
        #expect(!String(decoding: json, as: UTF8.self).contains("carouselBreaks"))
        var root = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        root["carouselBreaks"] = [1, 3, 3, 99]
        let decoded = try JSONDecoder().decode(
            SharedSnapshot.self, from: JSONSerialization.data(withJSONObject: root))
        var target = SnapshotConfig()
        decoded.apply(to: &target)
        #expect(target.carouselBreaks == [3])
    }

    // MARK: - The strip

    private struct Strip: View {
        let input: CarouselFilmstripModel.Input
        let model: CarouselFilmstripModel
        let breaks: [CarouselPaginator.SlideBreak]
        let moved: (CarouselPaginator.SlideBreak, Int?) -> Void
        var body: some View {
            CarouselFilmstrip(
                input: input, model: model, breaks: breaks,
                moveBreak: moved, focusInteractions: .edit)
        }
    }

    /// Hosts a focused strip over 20 lines at 8 per slide, presses `key`, and returns the moves
    /// it asked for.
    private func press(
        _ key: (characters: String, code: UInt16, flags: NSEvent.ModifierFlags), pins: [Int],
        model: CarouselFilmstripModel
    ) async throws -> (breaks: [CarouselPaginator.SlideBreak], moves: [(Int, Int?)]) {
        var base = SnapshotConfig()
        base.code = code(lines: 20)
        let split = slides(base.code, cap: 8, pins: pins)
        let breaks = CarouselPaginator.breaks(of: split, linesPerSlide: 8)
        var moves: [(Int, Int?)] = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: Strip(
                input: CarouselFilmstripModel.Input(
                    base: base, slides: split, cues: .none, fontSize: 20, profile: .sRGB),
                model: model, breaks: breaks, moved: { moves.append(($0.index, $1)) }))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(300))
        window.selectNextKeyView(nil)
        try await Task.sleep(for: .milliseconds(200))
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: type, location: .zero,
                        modifierFlags: key.flags,
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil,
                        characters: key.characters, charactersIgnoringModifiers: key.characters,
                        isARepeat: false, keyCode: key.code)))
        }
        try await Task.sleep(for: .milliseconds(100))
        return (breaks, moves)
    }

    @Test func optionArrowsMoveTheBreakAfterTheSelectedSlide() async throws {
        let model = CarouselFilmstripModel(quietWindow: .seconds(30))
        let arrow = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        let (breaks, moves) = try await press(
            (arrow, 124, [.numericPad, .function, .option]), pins: [], model: model)
        #expect(breaks.first?.range == 7...9)
        #expect(moves.count == 1)
        #expect(moves.first?.0 == 0)
        #expect(moves.first?.1 == breaks[0].line + 1)
        #expect(model.current == 0, "⌥→ moves a break, not the selection")
    }

    @Test func deleteUnpinsTheBreakAfterTheSelectedSlide() async throws {
        let model = CarouselFilmstripModel(quietWindow: .seconds(30))
        let delete = String(KeyEquivalent.delete.character)
        let (breaks, moves) = try await press((delete, 51, []), pins: [8], model: model)
        #expect(breaks.first?.isPinned == true)
        #expect(moves.count == 1)
        #expect(moves.first?.0 == 0)
        #expect(moves.first?.1 == nil)
    }
}
