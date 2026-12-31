import SwiftUI
import VitrineDomain
import VitrineRendering

/// A window's carousel choices, and the dividers they put in its code editor when asked for.
/// Window state only: nothing here reaches the document, its history or an export's text.
@Observable
final class CarouselSplitModel {
    var split = CarouselSplit()
    var showsDividers = false
    var size = CarouselSlideSize.linkedIn
    var output = CarouselOutput.pngSet
    var extras = CarouselExtras()
    /// The document the captions were written for; another one starts without them.
    private(set) var captionGeneration: Int?
    /// The revision moves with every settled split, even an equal one: the text view's copy
    /// has been shifted by edits since, and an edit undone can leave it missing a divider.
    private(set) var dividerLayout = SlideDividerLayout()

    /// The settled text dividers follow, or `nil` when the editor must show none: turned off,
    /// no longer unlocked, a capture the carousel refuses, or text from a replaced document.
    func dividerSource(
        style: SnapshotConfig, isUnlocked: Bool, thumbnails: PresetThumbnailModel,
        documentGeneration: Int
    ) -> String? {
        guard showsDividers, isUnlocked, !style.usesImageContent,
            EditorView.carouselAccepts(style), thumbnails.stagedGeneration == documentGeneration
        else { return nil }
        return thumbnails.stagedCode
    }

    func adoptDocument(generation: Int) {
        guard captionGeneration != generation else { return }
        extras.captions = [:]
        captionGeneration = generation
    }

    /// A refresh of the watched file is the same document, so its captions stay.
    func carryCaptions(from previous: Int, to generation: Int) {
        if captionGeneration == previous { captionGeneration = generation }
    }

    func refreshDividers(code: String?, pins: [Int] = []) async {
        guard let code else {
            if !dividerLayout.dividers.isEmpty {
                dividerLayout = SlideDividerLayout(revision: dividerLayout.revision + 1)
            }
            return
        }
        let dividers = await split.pinning(pins).dividers(in: code)
        guard !Task.isCancelled else { return }
        dividerLayout = SlideDividerLayout(
            revision: dividerLayout.revision + 1, source: code, dividers: dividers)
    }
}

/// The slide tiles shown before anything is written, each one the export's own config through
/// the export's own renderer at a smaller scale. Only tiles on screen render, one per frame,
/// after a quiet window, and any change cancels the pass.
@Observable
final class CarouselFilmstripModel {
    struct Input: Equatable {
        let base: SnapshotConfig
        let slides: [CarouselPaginator.Slide]
        let cues: CarouselPaginator.Cues
        var size: CarouselSlideSize = .linkedIn
        /// The carousel's fitted type size; no tile renders until it is known.
        var fontSize: Double?
        let profile: ColorProfile
        var extras = CarouselExtras()

        /// Tiles, an empty cover or closing card included.
        var tileCount: Int { extras.pageCount(slideCount: slides.count, tiles: true) }

        func tile(at index: Int) -> CarouselExtras.Page {
            extras.page(at: index, slideCount: slides.count, tiles: true)
        }
    }

    private struct Rendered: Equatable {
        let page: CarouselPage
        let size: CarouselSlideSize
        let profile: ColorProfile
    }

    /// Every size keeps this height, so the strip doesn't move when the size changes.
    static let tileSize = CGSize(width: 86, height: 107.5)

    static func tileSize(for size: CarouselSlideSize) -> CGSize {
        CGSize(
            width: (tileSize.height * size.pixels.width / size.pixels.height).rounded(),
            height: tileSize.height)
    }
    /// Lazy tiles leave the visible set on their own schedule; this holds regardless.
    static let maximumLiveTiles = 12

    var visible: Set<Int> = []
    /// The tile the arrow keys are on.
    var current = 0
    private(set) var images: [Int: CGImage] = [:]

    @ObservationIgnored private var rendered: [Int: Rendered] = [:]
    private let quietWindow: Duration
    private let frameGap: Duration
    private let render: (CarouselPage, CarouselSlideSize, ColorProfile) -> CGImage?

    init(
        quietWindow: Duration = .milliseconds(200), frameGap: Duration = .milliseconds(16),
        render: @escaping (CarouselPage, CarouselSlideSize, ColorProfile) -> CGImage? = {
            CarouselFilmstripModel.renderTile($0, size: $1, profile: $2)
        }
    ) {
        self.quietWindow = quietWindow
        self.frameGap = frameGap
        self.render = render
    }

    /// The export's frame, scale aside, so a tile lays out exactly as its slide will.
    static func renderTile(
        _ page: CarouselPage, size: CarouselSlideSize = .linkedIn, profile: ColorProfile
    ) -> CGImage? {
        try? ExportManager.renderCGImageChecked(
            page, scale: 2 * tileSize.height / size.pixels.height,
            fixedSize: size.pixels, profile: profile)
    }

    func moveCurrent(by step: Int, count: Int) {
        current = min(max(current + step, 0), max(count - 1, 0))
    }

    func refresh(_ input: Input) async {
        let live =
            input.fontSize == nil
            ? [] : visible.filter { $0 < input.tileCount }.sorted().prefix(Self.maximumLiveTiles)
        let banded = input.extras.hasCaptions(input.slides)
        var wanted: [Int: Rendered] = [:]
        for index in live {
            let page = CarouselPaginator.page(
                input.tile(at: index), input.base, slides: input.slides, cues: input.cues,
                fontSize: input.fontSize, extras: input.extras, banded: banded)
            wanted[index] = Rendered(page: page, size: input.size, profile: input.profile)
        }
        // A tile that no longer matches leaves now, so it can't show an old split or a row
        // hidden since. Tiles scrolled away go too, which is what bounds the images held.
        let stale = rendered.keys.filter { wanted[$0] != rendered[$0] }
        for index in stale {
            rendered[index] = nil
            images[index] = nil
        }

        try? await Task.sleep(for: quietWindow)
        for index in live where rendered[index] == nil {
            guard !Task.isCancelled, let tile = wanted[index] else { return }
            let canPreview =
                if case .slide(let slide) = input.tile(at: index) {
                    input.slides[slide].canPreview
                } else { true }
            if canPreview { images[index] = render(tile.page, tile.size, tile.profile) }
            rendered[index] = tile
            try? await Task.sleep(for: frameGap)
        }
    }
}

/// A fixed-height strip, so nothing moves as tiles arrive. One focusable container takes the
/// arrow keys, which also scroll tiles a keyboard could not reach otherwise.
struct CarouselFilmstrip: View {
    let input: CarouselFilmstripModel.Input
    let model: CarouselFilmstripModel
    /// Slides holding few lines next to the others.
    var shortSlides: [Int] = []
    /// One per pair of adjacent slides, in order.
    var breaks: [CarouselPaginator.SlideBreak] = []
    /// Moves a break to a line, which pins it there, or unpins it with `nil`.
    var moveBreak: (CarouselPaginator.SlideBreak, Int?) -> Void = { _, _ in }
    /// Follows the system's keyboard navigation, and a click never takes focus.
    var focusInteractions: FocusInteractions = .activate

    @FocusState private var isFocused: Bool

    /// Tiles, cover and closing card included; arrows and selection move over all of them.
    private var count: Int { input.tileCount }

    var body: some View {
        let captioned = input.extras.hasCaptions(input.slides)
        let missing = input.extras.missingTextCount(input.slides)
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(0..<count, id: \.self) { index in
                        let page = input.tile(at: index)
                        HStack(alignment: .top, spacing: 0) {
                            CarouselSlideTile(
                                page: page, slides: input.slides, index: index, count: count,
                                tileSize: CarouselFilmstripModel.tileSize(for: input.size),
                                isShort: page.slideIndex.map(shortSlides.contains) ?? false,
                                lacksText: input.extras.lacksText(page, slides: input.slides),
                                marksText: captioned || page == .cover || page == .outro,
                                isCurrent: index == model.current, model: model
                            )
                            .onTapGesture {
                                model.current = index
                                isFocused = true
                            }
                            .onScrollVisibilityChange(threshold: 0.01) { isVisible in
                                if isVisible {
                                    model.visible.insert(index)
                                } else {
                                    model.visible.remove(index)
                                }
                            }
                            if index < count - 1 { gap(after: page) }
                        }
                        .id(index)
                    }
                }
                .padding(2)
            }
            // Room below the tiles for a scroller that takes space, under a mouse.
            .frame(
                height: CarouselFilmstripModel.tileSize.height + 40 + 2 * SelectionMetrics.outset
            )
            .focusable(interactions: focusInteractions)
            .focused($isFocused)
            // Delete unpins the break ⌥← and ⌥→ would move.
            .onKeyPress(.delete) {
                guard let slideBreak = currentBreak, slideBreak.isPinned else { return .ignored }
                moveBreak(slideBreak, nil)
                return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
                let step = press.key == .leftArrow ? -1 : 1
                if press.modifiers.contains(.option) {
                    return nudgeBreak(by: step) ? .handled : .ignored
                }
                model.moveCurrent(by: step, count: count)
                proxy.scrollTo(model.current)
                return .handled
            }
            .onChange(of: count) {
                model.moveCurrent(by: 0, count: count)
                // A removed tile reports no visibility change of its own.
                model.visible = model.visible.filter { $0 < count }
            }
        }
        .task(id: RefreshID(input: input, visible: model.visible)) { await model.refresh(input) }
        .accessibilityElement(children: .contain)
        .accessibilityValue(missing > 0 ? Text("\(missing) without text") : Text(verbatim: ""))
        .accessibilityIdentifier("carousel-filmstrip")
    }

    /// A handle between two slides, and the strip's plain gap anywhere else.
    @ViewBuilder
    private func gap(after page: CarouselExtras.Page) -> some View {
        if case .slide(let index) = page, breaks.indices.contains(index) {
            CarouselBreakHandle(
                slideBreak: breaks[index], height: CarouselFilmstripModel.tileSize.height,
                move: { moveBreak(breaks[index], $0) })
        } else {
            Color.clear.frame(width: 10, height: 1)
        }
    }

    /// The break after the selected slide, or before the last one.
    private var currentBreak: CarouselPaginator.SlideBreak? {
        guard case .slide(let index) = input.tile(at: model.current), !breaks.isEmpty else {
            return nil
        }
        return breaks[min(index, breaks.count - 1)]
    }

    private func nudgeBreak(by step: Int) -> Bool {
        guard let slideBreak = currentBreak else { return false }
        let target = slideBreak.line + step
        guard slideBreak.range.contains(target) else { return false }
        moveBreak(slideBreak, target)
        return true
    }

    private struct RefreshID: Equatable {
        let input: CarouselFilmstripModel.Input
        let visible: Set<Int>
    }
}

/// Reads the images itself, so a finished render doesn't re-evaluate the strip.
private struct CarouselSlideTile: View {
    let page: CarouselExtras.Page
    let slides: [CarouselPaginator.Slide]
    let index: Int
    /// Tiles in the strip, which a card's position counts against.
    let count: Int
    let tileSize: CGSize
    let isShort: Bool
    let lacksText: Bool
    /// Slides show their caption state once captions are in use; cards always do.
    let marksText: Bool
    let isCurrent: Bool
    let model: CarouselFilmstripModel

    private var slide: (index: Int, slide: CarouselPaginator.Slide)? {
        guard case .slide(let index) = page else { return nil }
        return (index, slides[index])
    }

    private let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)

    var body: some View {
        VStack(spacing: 4) {
            Color.clear
                .frame(width: tileSize.width, height: tileSize.height)
                .background(VitrineTokens.Surface.inset)
                .overlay {
                    if let image = model.images[index] {
                        Image(decorative: image, scale: 2).resizable()
                    } else if let slide, !slide.slide.canPreview {
                        Image(systemName: "text.alignleft")
                            .foregroundStyle(VitrineTokens.Text.tertiary)
                            .help(noPreviewNote)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let slide { pill(Text(verbatim: "\(slide.index + 1)/\(slides.count)")) }
                }
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                )
                .selectionOutline(isCurrent, cornerRadius: 7)
            HStack(spacing: 4) {
                caption
                    .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
                    .foregroundStyle(
                        isShort ? VitrineTokens.Status.warning : VitrineTokens.Text.tertiary
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                // Filled when the page has its text, hollow while it is empty.
                if marksText {
                    Circle()
                        .fill(lacksText ? Color.clear : VitrineTokens.Text.primary)
                        .overlay {
                            Circle().strokeBorder(
                                lacksText ? VitrineTokens.Text.tertiary : Color.clear,
                                lineWidth: 1)
                        }
                        .frame(width: 6, height: 6)
                }
            }
            .frame(width: max(tileSize.width, CarouselFilmstripModel.tileSize.width))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(Text(verbatim: accessibilityNotes))
        .accessibilityAddTraits(isCurrent ? [.isSelected, .isButton] : [.isButton])
        .accessibilityAction { model.current = index }
        .accessibilityIdentifier(identifier)
    }

    private var caption: Text {
        switch page {
        case .cover: Text("Cover")
        case .outro: Text("Closing")
        case .slide(let index):
            isShort
                ? Text("short · \(slides[index].lineRange)")
                : Text(verbatim: slides[index].lineRange)
        }
    }

    private var identifier: String {
        switch page {
        case .cover: "carousel-cover-tile"
        case .outro: "carousel-outro-tile"
        case .slide(let index): "carousel-slide-tile-\(index)"
        }
    }

    private var accessibilityTitle: Text {
        switch page {
        case .cover: return Text("Cover, page \(index + 1) of \(count)")
        case .outro: return Text("Closing slide, page \(index + 1) of \(count)")
        case .slide: break
        }
        guard let (index, slide) = slide else { return caption }
        return slide.lineCount == 1
            ? Text("Slide \(index + 1) of \(slides.count), line \(slide.lineRange)")
            : Text("Slide \(index + 1) of \(slides.count), lines \(slide.lineRange)")
    }

    private var noPreviewNote: String {
        String(localized: "No preview: this slide is too long to draw here")
    }

    private var accessibilityNotes: String {
        var notes: [String] = []
        if isShort { notes.append(String(localized: "short")) }
        if marksText, lacksText { notes.append(String(localized: "No text")) }
        if let slide, !slide.slide.canPreview { notes.append(noPreviewNote) }
        return notes.joined(separator: ", ")
    }

    private func pill(_ label: Text) -> some View {
        label
            .font(.system(size: VitrineTokens.FontSize.caption, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.black.opacity(0.55), in: Capsule())
            .padding(4)
    }
}

/// A break between two slides. Dragging it sideways moves lines across, and where it is let
/// go it stays pinned; the pin unpins it.
struct CarouselBreakHandle: View {
    let slideBreak: CarouselPaginator.SlideBreak
    let height: CGFloat
    let move: (Int?) -> Void

    @State private var dragLine: Int?

    static let width: CGFloat = 44
    /// A slide's worth of lines is a few tiles' travel, so one line is a short step.
    static let pointsPerLine: CGFloat = 10

    private var line: Int { dragLine ?? slideBreak.line }

    private var label: String {
        dragLine.map {
            CarouselPaginator.SlideBreak.label(line: $0, lastLineBefore: $0 - 1)
        } ?? slideBreak.label
    }

    var body: some View {
        let isDragging = dragLine != nil
        VStack(spacing: 4) {
            Text(verbatim: label)
                .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(
                    isDragging || slideBreak.isPinned
                        ? VitrineTokens.Text.primary : VitrineTokens.Text.tertiary
                )
                .lineLimit(1)
                .fixedSize()
            DashedRule()
                .stroke(
                    isDragging ? VitrineTokens.Text.primary : VitrineTokens.Text.tertiary,
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )
                .frame(width: 1, height: (height * 0.34).rounded())
            if slideBreak.isPinned {
                Button {
                    move(nil)
                } label: {
                    Image(systemName: "pin")
                        .font(.system(size: 10, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The strip is one keyboard stop, where Delete unpins.
                .focusable(false)
                .pointerStyle(.default)
                .foregroundStyle(VitrineTokens.Text.tertiary)
                .help(String(localized: "Unpin this break"))
                .accessibilityLabel(String(localized: "Unpin this break"))
            } else {
                GripDots()
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .frame(width: 24, height: 24)
            }
        }
        .frame(minWidth: Self.width, minHeight: height, maxHeight: height, alignment: .top)
        .contentShape(Rectangle())
        .pointerStyle(.columnResize)
        .help(
            String(
                localized: "Drag to move lines between slides, or select a slide and press ⌥← or ⌥→"
            )
        )
        .sensoryFeedback(.alignment, trigger: dragLine) { _, line in line != nil }
        .contextMenu {
            if slideBreak.isPinned {
                Button("Unpin") { move(nil) }
            }
        }
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let steps = Int((drag.translation.width / Self.pointsPerLine).rounded())
                    dragLine = slideBreak.clamp(slideBreak.line + steps)
                }
                .onEnded { _ in
                    let target = line
                    dragLine = nil
                    if target != slideBreak.line { move(target) }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text("Break between slides \(slideBreak.index + 1) and \(slideBreak.index + 2)")
        )
        .accessibilityValue(
            slideBreak.isPinned
                ? Text("Before line \(slideBreak.line), pinned")
                : Text("Before line \(slideBreak.line)")
        )
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 1 : direction == .decrement ? -1 : 0
            let target = slideBreak.clamp(slideBreak.line + step)
            if target != slideBreak.line { move(target) }
        }
        .accessibilityActions {
            if slideBreak.isPinned {
                Button("Unpin") { move(nil) }
            }
        }
        .accessibilityIdentifier("carousel-break-\(slideBreak.index)")
    }
}

nonisolated private struct DashedRule: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

/// Two columns of three dots, the drag affordance drawn on the board.
private struct GripDots: View {
    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: 3.5) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                }
            }
        }
    }
}
