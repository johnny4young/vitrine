import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// Every destination as a miniature of the capture at that destination's true shape, and
/// Custom at the content's own size. Clicking one applies it, as the destination pickers
/// elsewhere do.
///
/// Renders run on the main actor, so they start only once the staged preview config has
/// settled, and a tile is redrawn only when its inputs change. See ``EverySizeBoardModel``.
struct StageDestinationRow: View {
    let settings: AppSettings
    let config: SnapshotConfig
    /// The card's measured size: the Custom shape until the fitted tile is drawn.
    let cardSize: CGSize
    let width: CGFloat

    @State private var board = EverySizeBoardModel(
        debounce: .milliseconds(400),
        renderer: .sized(longestSide: StageDestinationLayout.renderedPixels))
    @FocusState private var isFocused: Bool
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        let destinations = StageDestination.all(customShape: customShape)
        let selected = settings.selectedPreset?.id ?? EverySizeBoardModel.fittedContentID
        let fitted = StageDestinationLayout.fittedTileHeight(for: destinations, in: width)
        Group {
            if let fitted {
                HStack(alignment: .bottom, spacing: 0) {
                    tiles(destinations, selected: selected, tileHeight: fitted, fills: true)
                }
                .padding(.vertical, 2)
            } else {
                ChipScroll(
                    name: "editor-destinations", topPadding: 2, bottomPadding: 2,
                    spacing: StageDestinationLayout.spacing, alignment: .bottom
                ) {
                    tiles(
                        destinations, selected: selected,
                        tileHeight: StageDestinationLayout.minimumTileHeight, fills: false)
                }
            }
        }
        .motionSensitiveAnimation(.easeOut(duration: 0.15), value: selected)
        // Contained before the focus modifiers, as in `TokenSegmentedPicker`.
        .accessibilityElement(children: .contain)
        // One key-view stop, like a segmented control: the arrow keys move the selection,
        // and a click never takes focus from the editor.
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($isFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            let forward = (press.key == .rightArrow) == (layoutDirection == .leftToRight)
            return step(forward ? 1 : -1, in: destinations, from: selected)
        }
        .accessibilityLabel("Size")
        .accessibilityIdentifier("editor-caption-destinations")
        .task(id: config) {
            await board.render(ExportPreset.all, fittingContent: true, for: config)
        }
    }

    /// The content's own shape once drawn; before that, the card's when nothing pins it.
    private var customShape: CGSize? {
        board.tiles[EverySizeBoardModel.fittedContentID]?.geometry.frame
            ?? (settings.selectedPreset == nil ? cardSize : nil)
    }

    private func tiles(
        _ destinations: [StageDestination], selected: String, tileHeight: CGFloat, fills: Bool
    ) -> some View {
        ForEach(Array(destinations.enumerated()), id: \.element.id) { index, destination in
            if fills && index > 0 {
                Spacer(minLength: StageDestinationLayout.spacing)
            }
            StageDestinationTile(
                destination: destination, image: board.tiles[destination.id]?.image,
                isSelected: destination.id == selected,
                isFocused: isFocused && destination.id == selected,
                tileSize: destination.tileSize(height: tileHeight)
            ) { select(destination) }
            .chipScrollItem(id: destination.id, isSelected: destination.id == selected)
        }
    }

    private func select(_ destination: StageDestination) {
        settings.destinationSelection.wrappedValue = destination.preset?.id
    }

    /// Moves the selection along the row.
    private func step(
        _ offset: Int, in destinations: [StageDestination], from id: String
    )
        -> KeyPress.Result
    {
        guard let index = destinations.firstIndex(where: { $0.id == id }) else { return .ignored }
        let next = index + offset
        guard destinations.indices.contains(next) else { return .handled }
        select(destinations[next])
        return .handled
    }
}

/// One destination the size row offers: a preset, or Custom (`preset == nil`).
struct StageDestination: Identifiable {
    let id: String
    let preset: ExportPreset?
    let name: String
    let detail: String
    let spokenDetail: String
    /// Width over height; `nil` while Custom's shape is unknown.
    let aspectRatio: CGFloat?

    /// Every preset in picker order, then Custom.
    static func all(customShape: CGSize?, bundle: Bundle = .main) -> [StageDestination] {
        ExportPreset.all.compactMap { preset in
            guard let size = preset.sizing.fixedSize else { return nil }
            return StageDestination(
                id: preset.id, preset: preset, name: preset.localizedShortName(bundle: bundle),
                detail: ExportOutputLabel.dimensions(size),
                spokenDetail: ExportOutputLabel.spokenDimensions(size, bundle: bundle),
                aspectRatio: size.width / size.height)
        } + [custom(shape: customShape, bundle: bundle)]
    }

    static func custom(shape: CGSize?, bundle: Bundle = .main) -> StageDestination {
        let name = String(localized: "Custom", bundle: bundle)
        let detail = String(
            localized: "fits content", bundle: bundle,
            comment: "Size row: the Custom destination's image hugs its content.")
        let ratio = shape.flatMap { $0.width > 0 && $0.height > 0 ? $0.width / $0.height : nil }
        return StageDestination(
            id: EverySizeBoardModel.fittedContentID, preset: nil, name: name, detail: detail,
            spokenDetail: detail, aspectRatio: ratio)
    }

    /// The miniature for a row of `height`, its shape clamped to
    /// ``StageDestinationLayout/aspectRatios``. A portrait shape stands a fifth taller, so
    /// it reads as upright.
    func tileSize(height: CGFloat) -> CGSize {
        let range = StageDestinationLayout.aspectRatios
        let ratio = min(
            max(aspectRatio ?? StageDestinationLayout.unknownAspectRatio, range.lowerBound),
            range.upperBound)
        let height = ratio < 1 ? (height * 1.2).rounded() : height
        return CGSize(width: (height * ratio).rounded(), height: height)
    }
}

/// How tall the miniatures can be so the whole row fits the caption's width.
enum StageDestinationLayout {
    static let maximumTileHeight: CGFloat = 72
    static let minimumTileHeight: CGFloat = 36
    /// Added to the room each tile keeps for its outline and focus halo.
    static let spacing: CGFloat = 2
    static let unknownAspectRatio: CGFloat = 1.6
    /// The shapes a miniature can take, width over height.
    static let aspectRatios: ClosedRange<CGFloat> = 0.5...2.4
    /// The longest tile side in pixels: the widest miniature on a Retina display.
    static let renderedPixels: CGFloat = 2 * aspectRatios.upperBound * maximumTileHeight
    static let nameSize = VitrineTokens.FontSize.subhead
    static let detailSize: CGFloat = 10
    /// Keeps neighbouring labels apart where they are wider than their tiles.
    static let labelGap: CGFloat = 10

    /// The tallest height up to ``maximumTileHeight`` whose row fits `width`, or `nil`
    /// when even ``minimumTileHeight`` does not.
    static func fittedTileHeight(
        for destinations: [StageDestination], in width: CGFloat
    )
        -> CGFloat?
    {
        let labels = destinations.map(labelWidth)
        func rowWidth(_ height: CGFloat) -> CGFloat {
            Self.rowWidth(destinations, labels: labels, tileHeight: height)
        }
        guard rowWidth(minimumTileHeight) <= width else { return nil }
        guard rowWidth(maximumTileHeight) > width else { return maximumTileHeight }
        var (low, high) = (minimumTileHeight, maximumTileHeight)
        while high - low > 0.5 {
            let mid = (low + high) / 2
            if rowWidth(mid) <= width { low = mid } else { high = mid }
        }
        return low.rounded(.down)
    }

    /// The narrowest row that shows every destination without scrolling, whatever shape
    /// Custom takes once its tile is drawn.
    static func minimumRowWidth(bundle: Bundle = .main) -> CGFloat {
        let widestCustom = CGSize(width: aspectRatios.upperBound, height: 1)
        let destinations = StageDestination.all(customShape: widestCustom, bundle: bundle)
        return rowWidth(
            destinations, labels: destinations.map(labelWidth), tileHeight: minimumTileHeight)
    }

    private static func rowWidth(
        _ destinations: [StageDestination], labels: [CGFloat], tileHeight: CGFloat
    ) -> CGFloat {
        zip(destinations, labels).reduce(spacing * CGFloat(destinations.count - 1)) {
            let tile = $1.0.tileSize(height: tileHeight).width + 2 * MiniatureTileMetrics.margin
            return $0 + max(tile, $1.1 + labelGap)
        }
    }

    /// The wider of the two lines under a miniature, in the fonts the tile draws them in.
    static func labelWidth(_ destination: StageDestination) -> CGFloat {
        max(
            textWidth(destination.name, font: .systemFont(ofSize: nameSize, weight: .medium)),
            textWidth(
                destination.detail,
                font: VitrineTokens.Typography.measureFont(size: detailSize)))
    }

    /// Labels are a handful of fixed strings, so each is measured once.
    private static var textWidths: [String: CGFloat] = [:]

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        let key = "\(font.fontName) \(font.pointSize) \(text)"
        if let width = textWidths[key] { return width }
        let width = (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        textWidths[key] = width
        return width
    }
}

/// A destination's miniature with its name and size under it.
private struct StageDestinationTile: View {
    let destination: StageDestination
    let image: CGImage?
    let isSelected: Bool
    let isFocused: Bool
    let tileSize: CGSize
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                MiniatureTileChrome(
                    isSelected: isSelected, isHovered: isHovered, isFocused: isFocused,
                    size: tileSize
                ) {
                    miniature
                }
                .padding(.bottom, 3)
                Text(verbatim: destination.name)
                    .font(.system(size: StageDestinationLayout.nameSize, weight: .medium))
                    .foregroundStyle(
                        isSelected ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary)
                MeasureText(
                    text: Text(verbatim: destination.detail),
                    size: StageDestinationLayout.detailSize,
                    color: isSelected ? VitrineTokens.Text.secondary : VitrineTokens.Text.tertiary)
            }
            .lineLimit(1)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The row is the one key-view stop.
        .focusable(false)
        .onHover { isHovered = $0 }
        .help(ExportPreset.localizedHelp(for: destination.preset))
        .accessibilityLabel(Text(verbatim: destination.name))
        .accessibilityValue(Text(verbatim: destination.spokenDetail))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("editor-destination-\(destination.id)")
    }

    /// The capture dimmed until chosen or pointed at, so the chosen size reads first.
    @ViewBuilder private var miniature: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .opacity(isSelected || isHovered || contrast == .increased ? 1 : 0.6)
        } else {
            Rectangle().fill(VitrineTokens.Line.separator)
        }
    }
}
