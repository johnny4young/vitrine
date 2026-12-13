import SwiftUI
import VitrineDomain
import VitrineRendering

/// The per-window thumbnails of the current capture under each style preset.
///
/// Rendering is main-actor work, so it never runs on a keystroke: it reads the preview's
/// debounced code, waits for a further quiet window, renders one tile per frame, stops when
/// the input changes, and skips any tile whose image inputs are unchanged. Tiles show a
/// preset's style on an excerpt, not the exact composition an export would have.
@Observable
final class PresetThumbnailModel {
    struct Tile: Equatable, Identifiable {
        let preset: StylePreset
        let theme: Theme
        /// Set when this tile is the folder's recipe rather than a preset.
        var recipe: FolderRecipe? = nil
        var id: String { preset.id }
    }

    /// The recipe of the open document's folder, shown beside the saved presets as a look
    /// that selection, the summary and the stage preview treat like a preset.
    struct FolderRecipe: Equatable {
        let folder: String
        let recipe: WorkspaceRecipe
        let preset: StylePreset

        init(associationID: UUID, folder: String, recipe: WorkspaceRecipe) {
            self.folder = folder
            self.recipe = recipe
            preset = StylePreset(
                id: Self.presetID(associationID), name: recipe.name, style: recipe.style)
        }

        /// The recipe as a look to match the current style against, under the theme id a
        /// click leaves behind when its embedded theme was adopted as a copy.
        func look(resolvingWith themes: CustomThemeStore) -> StylePreset {
            guard let embedded = recipe.customTheme, embedded.id == preset.style.themeID,
                let adopted = themes.adoptedTheme(embedded), adopted.id != embedded.id
            else { return preset }
            var look = preset
            look.style.themeID = adopted.id
            return look
        }

        static func presetID(_ associationID: UUID) -> String {
            "recipe.\(associationID.uuidString)"
        }

        var tile: Tile {
            Tile(preset: preset, theme: recipe.theme(withID: recipe.style.themeID), recipe: self)
        }
    }

    /// Each row holds four tiles; the saved row ends with Save current. The toolbar menu
    /// still lists every preset.
    static let columns = 4
    static let tileAspect: CGFloat = 1.6
    static let pixelSize = CGSize(width: 240, height: 240 / tileAspect)
    /// Undotted, because `@AppStorage` observes through KVO, which reads dots as a key path.
    static let expandedStorageKey = "editorPresetThumbnailsExpanded"
    private static let maximumLines = 6
    private static let maximumColumns = 48
    private static let maximumCharacters = 2_048

    /// Set by the preview synchronizer, so this model sees text only after its debounce.
    var stagedCode: String?
    /// The document generation `stagedCode` was handed off in.
    var stagedGeneration = 0
    /// Counts handoffs, because the text can settle back to what it already was.
    private(set) var stagedHandoffs = 0
    var selectedPresetIDs: Set<String> = []
    private(set) var images: [String: CGImage] = [:]
    private(set) var folderRecipe: FolderRecipe?
    /// Bumped by the Save current tile; the editor window answers with its name prompt.
    private(set) var saveRequests = 0

    @ObservationIgnored private var renderedConfigs: [String: SnapshotConfig] = [:]
    @ObservationIgnored private var shownRedactions: [ClosedRange<Int>] = []
    @ObservationIgnored private var shownMasked = false
    @ObservationIgnored private var shownCrop = TerminalCrop()
    @ObservationIgnored var quietWindow: Duration
    private let frameGap: Duration
    private let render: (SnapshotConfig) -> CGImage?

    init(
        quietWindow: Duration = .milliseconds(300), frameGap: Duration = .milliseconds(16),
        render: @escaping (SnapshotConfig) -> CGImage? = {
            ExportManager.renderThumbnail($0, pixels: PresetThumbnailModel.pixelSize)
        }
    ) {
        self.quietWindow = quietWindow
        self.frameGap = frameGap
        self.render = render
    }

    func stage(_ code: String, generation: Int) {
        stagedCode = code
        stagedGeneration = generation
        stagedHandoffs += 1
    }

    /// The source for the current style, or `nil` while the staged code still belongs to a
    /// document that was replaced: new marks must never pair with the old text.
    func settledSource(style: SnapshotConfig, documentGeneration: Int) -> SnapshotConfig? {
        guard let stagedCode, stagedGeneration == documentGeneration else { return nil }
        return Self.source(style: style, code: stagedCode)
    }

    /// The fields a preset leaves alone. Equal sources make identical thumbnails, so a slider
    /// tick or a moved arrow doesn't restart anything.
    static func source(style: SnapshotConfig, code: String) -> SnapshotConfig {
        var source = SnapshotConfig()
        source.code = code
        source.language = style.language
        source.terminalColumns = style.terminalColumns
        source.terminalCrop = style.terminalCrop
        source.highlightedLineRanges = style.highlightedLineRanges
        source.redactedLineRanges = style.redactedLineRanges
        source.redactionCover = style.redactionCover
        source.otherLines = style.otherLines
        source.diffDecorations = style.diffDecorations
        source.foregroundImage = style.foregroundImage
        source.imageFrame = style.imageFrame
        source.imageFrameAppearance = style.imageFrameAppearance
        // A sticker can cover part of an image. On code it masks nothing, so it isn't kept.
        source.annotations = style.annotations.filter {
            $0.kind == .blur || ($0.kind == .sticker && style.usesImageContent)
        }
        return source
    }

    /// A bounded excerpt that can't show what the capture hides. Redacted rows lose their text
    /// here as well as in the canvas. A cover's position depends on layout, which a preset
    /// changes, so any kept annotation masks every row. An empty document shows the sample.
    static func excerpt(of source: SnapshotConfig) -> SnapshotConfig {
        var excerpt = source
        excerpt.annotations = []
        let isTerminal = source.language == .terminal
        if !source.annotations.isEmpty
            || (isTerminal && source.code.utf8.count > HighlightPolicy.maximumCacheableByteCount)
        {
            excerpt.foregroundImage = nil
            excerpt.language = .plaintext
            excerpt.terminalColumns = nil
            excerpt.highlightedLineRanges = []
            excerpt.otherLines = .normal
            excerpt.diffDecorations = false
            excerpt.redactedLineRanges = [1...3]
            excerpt.code = Array(repeating: SnapshotConfig.redactedLinePlaceholder, count: 3)
                .joined(separator: "\n")
            return excerpt
        }
        if source.usesImageContent {
            excerpt.code = ""
            excerpt.highlightedLineRanges = []
            excerpt.redactedLineRanges = []
            return excerpt
        }
        var bounded = EditorPreview.configForPreview(source)
        if !isTerminal { bounded.code = String(bounded.code.prefix(maximumCharacters)) }
        let rows = bounded.sidecarText.components(separatedBy: "\n").prefix(maximumLines)
            .map { $0.replacingOccurrences(of: "\r", with: "").prefix(maximumColumns) }
        func clip(_ ranges: [ClosedRange<Int>]) -> [ClosedRange<Int>] {
            ranges.filter { $0.overlaps(1...rows.count) }.map { $0.clamped(to: 1...rows.count) }
        }
        // The rows are already cropped, so marks are renumbered to them.
        let crop = source.activeTerminalCrop
        excerpt.code = rows.joined(separator: "\n")
        excerpt.terminalCrop = TerminalCrop()
        excerpt.firstLineNumber = source.firstLineNumber + crop.rowOffset
        excerpt.highlightedLineRanges = clip(crop.localRanges(source.highlightedLineRanges))
        excerpt.redactedLineRanges = clip(
            crop.localRanges(LineHighlight.normalize(source.redactedLineRanges)))
        return excerpt
    }

    func refresh(source: SnapshotConfig, tiles: [Tile]) async {
        // A row just hidden or cropped out must leave the tiles now, not after the quiet window.
        let crop = source.activeTerminalCrop
        let redactions = crop.localRanges(LineHighlight.normalize(source.redactedLineRanges))
            .filter { $0.lowerBound <= Self.maximumLines }
        let isMasked = !source.annotations.isEmpty
        if shownRedactions != redactions || shownMasked != isMasked || shownCrop != crop {
            releaseImages()
            shownCrop = crop
            shownRedactions = redactions
            shownMasked = isMasked
        }
        let live = Set(tiles.map(\.id))
        if images.keys.contains(where: { !live.contains($0) }) {
            images = images.filter { live.contains($0.key) }
        }
        renderedConfigs = renderedConfigs.filter { live.contains($0.key) }

        // The excerpt can parse a whole terminal capture, so it waits for quiet too.
        try? await Task.sleep(for: quietWindow)
        guard !Task.isCancelled else { return }
        let excerpt = Self.excerpt(of: source)
        for tile in tiles {
            var config = excerpt
            tile.preset.style.apply(to: &config) { _ in tile.theme }
            guard renderedConfigs[tile.id] != config else { continue }
            guard !Task.isCancelled else { return }
            images[tile.id] = render(config)
            renderedConfigs[tile.id] = config
            try? await Task.sleep(for: frameGap)
        }
    }

    /// Drops every image, so reopening the section can't show one from before a later redaction.
    func releaseImages() {
        if !images.isEmpty { images = [:] }
        renderedConfigs = [:]
    }

    func currentPreset(in presets: [StylePreset]) -> StylePreset? {
        presets.first { selectedPresetIDs.contains($0.id) }
    }

    func requestSave() { saveRequests += 1 }

    /// Every look the strip can show: built-ins, saved presets, then the folder recipe.
    func looks(_ presets: PresetStore, themes: CustomThemeStore) -> [StylePreset] {
        presets.allPresets + (folderRecipe.map { [$0.look(resolvingWith: themes)] } ?? [])
    }

    /// Reads the folder's recipe off the main actor, without writing back to the store.
    /// A missing or invalid file shows no tile.
    func loadFolderRecipe(_ entry: RecipeGalleryModel.Entry?) async {
        // Another folder's recipe must not stay clickable while this one loads.
        if folderRecipe?.preset.id != entry.map({ FolderRecipe.presetID($0.id) }) {
            folderRecipe = nil
        }
        guard let entry else { return }
        let card = await RecipeGalleryModel.load([entry]).first
        guard !Task.isCancelled else { return }
        let loaded = card.flatMap { card in
            card.recipe.map {
                FolderRecipe(associationID: card.id, folder: card.workspaceName, recipe: $0)
            }
        }
        if loaded != folderRecipe { folderRecipe = loaded }
    }

    /// The presets whose style is the current one.
    static func selection(style: SnapshotConfig, presets: [StylePreset]) -> Set<String> {
        let current = StyleSnapshot(capturing: style)
        // Capturing swaps an image background for a gradient, which a preset could then match.
        let selected = presets.filter {
            $0.style.matches(current) && $0.style.background == style.background
        }
        return Set(selected.map(\.id))
    }

    /// The matching saved preset, then the newest ones, in what the saved row leaves after
    /// the folder recipe and Save current.
    static func savedPresets(
        _ saved: [StylePreset], selected: Set<String>, hasFolderRecipe: Bool
    ) -> [StylePreset] {
        let room = columns - 1 - (hasFolderRecipe ? 1 : 0)
        let newestFirst = Array(saved.reversed())
        let matching = newestFirst.first { selected.contains($0.id) }
        let others = newestFirst.filter { $0.id != matching?.id }
        return Array(((matching.map { [$0] } ?? []) + others).prefix(room))
    }
}

/// The collapsed-by-default Presets row. The grid and its rendering exist only while open.
struct PresetThumbnailSection: View {
    let settings: AppSettings
    let themes: CustomThemeStore
    let presets: PresetStore
    let model: PresetThumbnailModel
    /// The association whose recipe styled the open document, if any.
    var folderRecipe: RecipeGalleryModel.Entry? = nil
    @Binding var isExpanded: Bool

    private var currentPresetName: String? {
        model.currentPreset(in: model.looks(presets, themes: themes))?.name
    }

    var body: some View {
        InspectorDisclosure(
            label: Text("Presets"), summary: currentPresetName,
            identifier: "inspector-disclosure-presets", isExpanded: $isExpanded
        ) {
            PresetThumbnailGrid(settings: settings, themes: themes, presets: presets, model: model)
        }
        .background {
            PresetSelectionTracker(
                settings: settings, themes: themes, presets: presets, model: model)
        }
        .task(id: folderRecipe) { await model.loadFolderRecipe(folderRecipe) }
    }
}

/// Childless, so style ticks that re-evaluate it cost almost nothing.
private struct PresetSelectionTracker: View {
    let settings: AppSettings
    let themes: CustomThemeStore
    let presets: PresetStore
    let model: PresetThumbnailModel

    var body: some View {
        let selection = PresetThumbnailModel.selection(
            style: settings.style, presets: model.looks(presets, themes: themes))
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: selection, initial: true) { model.selectedPresetIDs = selection }
            .accessibilityHidden(true)
    }
}

/// Built-ins on one row; saved presets, the folder's recipe and Save current on the next. Every tile is
/// a fixed size, so nothing moves as images arrive.
private struct PresetThumbnailGrid: View {
    let settings: AppSettings
    let themes: CustomThemeStore
    let presets: PresetStore
    let model: PresetThumbnailModel

    private func tile(_ preset: StylePreset) -> PresetThumbnailModel.Tile {
        PresetThumbnailModel.Tile(preset: preset, theme: themes.theme(withID: preset.style.themeID))
    }

    private var savedTiles: [PresetThumbnailModel.Tile] {
        let saved = PresetThumbnailModel.savedPresets(
            presets.userPresets, selected: model.selectedPresetIDs,
            hasFolderRecipe: model.folderRecipe != nil
        ).map(tile)
        return saved + (model.folderRecipe.map { [$0.tile] } ?? [])
    }

    private static var columns: [GridItem] {
        Array(
            // The tiles' selection outset already keeps them apart.
            repeating: GridItem(.flexible(), spacing: 0, alignment: .top),
            count: PresetThumbnailModel.columns)
    }

    var body: some View {
        let builtIns = StylePreset.builtIns.map(tile)
        let saved = savedTiles
        VStack(alignment: .leading, spacing: 4) {
            groupLabel(Text("Built-in"))
            row(builtIns)
            groupLabel(
                model.folderRecipe == nil
                    ? Text("Saved") : Text("Saved, and the recipe for this folder")
            )
            .padding(.top, 4)
            row(saved, endsWithSave: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inspector-preset-thumbnails")
        .background {
            PresetThumbnailRefresher(settings: settings, model: model, tiles: builtIns + saved)
        }
        .onDisappear { model.releaseImages() }
    }

    private func groupLabel(_ title: Text) -> some View {
        TokenGroupLabel(title: title)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ tiles: [PresetThumbnailModel.Tile], endsWithSave: Bool = false) -> some View
    {
        LazyVGrid(columns: Self.columns, spacing: 0) {
            ForEach(tiles) { tile in
                PresetThumbnailTile(
                    name: tile.preset.name, folder: tile.recipe?.folder,
                    image: model.images[tile.id],
                    isSelected: model.selectedPresetIDs.contains(tile.id)
                ) {
                    apply(tile)
                }
                .previewsOnStage {
                    StagePreviewLook(
                        change: .preset(tile.preset, theme: tile.theme),
                        keeping: model.currentPreset(in: model.looks(presets, themes: themes))?.name
                    )
                }
                .accessibilityIdentifier(
                    tile.recipe == nil ? "preset-thumbnail-\(tile.id)" : "preset-folder-recipe")
            }
            if endsWithSave {
                SaveCurrentStyleTile(action: model.requestSave)
            }
        }
    }

    private func apply(_ tile: PresetThumbnailModel.Tile) {
        if let recipe = tile.recipe?.recipe {
            settings.applyRecipeStyle(recipe, themes: themes)
        } else {
            settings.applyStylePreset(tile.preset, themes: themes)
        }
    }
}

/// Childless, so style ticks that re-evaluate it cost almost nothing.
private struct PresetThumbnailRefresher: View {
    let settings: AppSettings
    let model: PresetThumbnailModel
    let tiles: [PresetThumbnailModel.Tile]

    private struct Input: Equatable {
        let source: SnapshotConfig?
        let tiles: [PresetThumbnailModel.Tile]
    }

    var body: some View {
        let source = model.settledSource(
            style: settings.style, documentGeneration: settings.documentGeneration)
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: Input(source: source, tiles: tiles)) {
                guard let source else { return }
                await model.refresh(source: source, tiles: tiles)
            }
            .accessibilityHidden(true)
    }
}

private enum PresetTile {
    static let radius: CGFloat = 8
    static let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
}

/// The button shape every tile in the strip shares: a box at the tile's ratio, its
/// selection outline, and the name under it.
private struct PresetTileButton<Box: View>: View {
    let label: Text
    var isSelected = false
    let action: () -> Void
    @ViewBuilder let box: Box

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Color.clear
                    .aspectRatio(PresetThumbnailModel.tileAspect, contentMode: .fit)
                    .overlay { box }
                    .selectionOutline(isSelected, cornerRadius: PresetTile.radius)
                    // Outside the selection outline, so Full Keyboard Access shows both.
                    .overlay(
                        SelectionMetrics.outlineShape(cornerRadius: PresetTile.radius)
                            .inset(by: -1)
                            .stroke(isFocused ? VitrineTokens.Line.focusHalo : .clear, lineWidth: 2)
                    )
                label
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(
                        isSelected ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
                    )
                    .lineLimit(1)
                    // Four to a row, so a long name tightens before it truncates.
                    .allowsTightening(true)
                    .truncationMode(.tail)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

private struct PresetThumbnailTile: View {
    let name: String
    let folder: String?
    let image: CGImage?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        PresetTileButton(label: Text(verbatim: name), isSelected: isSelected, action: action) {
            VitrineTokens.Surface.inset
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 2)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    }
                }
                .clipShape(PresetTile.shape)
                .overlay(
                    PresetTile.shape.strokeBorder(
                        VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                )
                .overlay(alignment: .topLeading) {
                    if folder != nil { folderBadge }
                }
        }
        .help(label)
        .accessibilityLabel(label)
    }

    /// Names the folder too, since the badge alone doesn't say whose recipe it is.
    private var label: Text {
        folder.map { Text("\(name), recipe for \($0)") } ?? Text(verbatim: name)
    }

    /// Marks the folder's recipe; drawn over the thumbnail, so it keeps its own dark plate.
    private var folderBadge: some View {
        Image(systemName: "folder")
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(.white)
            .padding(2)
            .background(
                .black.opacity(0.6), in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .padding(3)
            .accessibilityHidden(true)
    }
}

/// Opens the same name prompt as the toolbar's Save Current Style.
private struct SaveCurrentStyleTile: View {
    let action: () -> Void

    var body: some View {
        PresetTileButton(label: Text("Save current"), action: action) {
            PresetTile.shape
                .strokeBorder(
                    VitrineTokens.Line.border, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5])
                )
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 15))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                }
        }
        .help(Text("Save Current Style…"))
        .accessibilityLabel(Text("Save current"))
        .accessibilityInputLabels([Text("Save current"), Text("Save Current Style…")])
        .accessibilityIdentifier("preset-save-current")
    }
}
