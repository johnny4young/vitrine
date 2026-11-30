import CoreGraphics
import Observation
import VitrineDomain
import VitrineRendering

/// Each preset rendered as its export would be, for the multi-size sheet and the editor's
/// size row.
/// Renders run on the main actor like the export, one preset per turn after a quiet window,
/// and stop at the next preset once their task is cancelled. A tile is redrawn only when its
/// content or its crop changes, so moving the focal point skips every size it doesn't reframe.
@Observable
final class EverySizeBoardModel {
    struct Tile: Equatable {
        var image: CGImage
        var geometry: FocalTileGeometry
    }

    struct Renderer {
        /// The content with its padding at its ideal size.
        var measure: (SnapshotConfig) -> CGSize
        /// Draws a config into a frame, through the crop when there is one.
        var draw: (SnapshotConfig, CGSize, FocalCrop?) -> CGImage?
    }

    /// Past this size a tile render stalls the sheet on every release of a drag.
    static let maximumRenderedBytes = 2 * 1024
    static let tilePixels: CGFloat = 320
    /// The tile of the content at its own size, which no preset pins.
    static let fittedContentID = "fits-content"

    private(set) var tiles: [String: Tile] = [:]

    private struct Key: Equatable {
        var content: SnapshotConfig
        var crop: FocalCrop?
    }

    @ObservationIgnored private var naturals: [String: (content: SnapshotConfig, size: CGSize)] =
        [:]
    @ObservationIgnored private var renderedKeys: [String: Key] = [:]
    @ObservationIgnored private var currentRun = 0
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let renderer: Renderer

    init(debounce: Duration = .milliseconds(150), renderer: Renderer = .live) {
        self.debounce = debounce
        self.renderer = renderer
    }

    /// Renders each preset, then the content at its own size when `fittingContent` is set.
    func render(
        _ presets: [ExportPreset], fittingContent: Bool = false, for config: SnapshotConfig
    ) async {
        currentRun += 1
        let run = currentRun
        guard config.code.utf8.count <= Self.maximumRenderedBytes else {
            tiles = [:]
            renderedKeys = [:]
            return
        }
        try? await Task.sleep(for: debounce)
        for preset in presets {
            guard !Task.isCancelled, run == currentRun else { return }
            var content = config
            content.focalPoint = nil
            preset.apply(to: &content)
            // A preset without a fixed size has no frame of its own to show.
            guard let frame = preset.sizing.fixedSize, frame.width > 0, frame.height > 0 else {
                continue
            }
            let natural = naturalSize(of: content, id: preset.id)
            var focused = content
            focused.focalPoint = config.focalPoint
            let crop = ExportManager.focalCrop(focused, fixedSize: frame, natural: natural)
            draw(focused, key: Key(content: content, crop: crop), id: preset.id) {
                FocalTileGeometry(
                    frame: frame, natural: natural, crop: crop,
                    wrapsToWidth: !content.usesImageContent, topShare: content.canvasTopShare)
            }
            await Task.yield()
        }
        guard fittingContent, !Task.isCancelled, run == currentRun else { return }
        var content = config
        content.focalPoint = nil
        let natural = naturalSize(of: content, id: Self.fittedContentID)
        guard natural.width > 0, natural.height > 0 else { return }
        draw(content, key: Key(content: content, crop: nil), id: Self.fittedContentID) {
            FocalTileGeometry(frame: natural, natural: natural)
        }
    }

    private func naturalSize(of content: SnapshotConfig, id: String) -> CGSize {
        if let cached = naturals[id], cached.content == content { return cached.size }
        let natural = renderer.measure(content)
        naturals[id] = (content, natural)
        return natural
    }

    /// Draws a tile unless its inputs are the ones it was last drawn from.
    private func draw(
        _ config: SnapshotConfig, key: Key, id: String, geometry: () -> FocalTileGeometry
    ) {
        guard renderedKeys[id] != key else { return }
        let geometry = geometry()
        if let image = renderer.draw(config, geometry.frame, geometry.crop) {
            tiles[id] = Tile(image: image, geometry: geometry)
            renderedKeys[id] = key
        } else {
            tiles[id] = nil
            renderedKeys[id] = nil
        }
    }

    func stop() {
        currentRun += 1
    }
}

extension EverySizeBoardModel.Renderer {
    static let live = sized(longestSide: EverySizeBoardModel.tilePixels)

    /// Renders tiles whose longest side is `longestSide` pixels.
    static func sized(longestSide: CGFloat) -> Self {
        Self(
            measure: { ExportManager.naturalCanvasSize($0) },
            draw: { config, frame, crop in
                try? ExportManager.renderCGImageChecked(
                    config, scale: longestSide / max(frame.width, frame.height),
                    fixedSize: frame, crop: crop, budget: .preview)
            })
    }
}

/// Maps between a tile's frame and the focal point, normalized over the content and its
/// padding, using the crop the tile was rendered through.
struct FocalTileGeometry: Equatable {
    var frame: CGSize
    var natural: CGSize
    var crop: FocalCrop?
    var wrapsToWidth = true
    var topShare: CGFloat = 0.5

    /// Code wider than its frame wraps, so the tile doesn't show the layout the point maps to.
    var acceptsFocalPoint: Bool {
        crop != nil || !wrapsToWidth || natural.width.rounded(.up) <= frame.width
    }

    private var contentOrigin: CGPoint {
        let canvas = crop?.canvasSize ?? frame
        let origin = crop?.origin ?? .zero
        return CGPoint(
            x: (canvas.width - natural.width) / 2 - origin.x,
            y: (canvas.height - natural.height) * topShare - origin.y)
    }

    func point(for focal: CGPoint) -> CGPoint {
        CGPoint(
            x: contentOrigin.x + focal.x * natural.width,
            y: contentOrigin.y + focal.y * natural.height)
    }

    func focal(at point: CGPoint) -> CGPoint {
        func unit(_ value: CGFloat, _ length: CGFloat) -> CGFloat {
            length > 0 ? min(max(value / length, 0), 1) : 0.5
        }
        return CGPoint(
            x: unit(point.x - contentOrigin.x, natural.width),
            y: unit(point.y - contentOrigin.y, natural.height))
    }
}
