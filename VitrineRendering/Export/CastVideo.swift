import CoreGraphics
import Foundation
import SwiftUI
import VitrineDomain

public enum CastVideoError: Error, Equatable {
    case emptyRecording
    /// The style has marks or a crop, which fit one static screen and can't follow the output.
    case unavailable
    case render(RenderBudgetError)
}

/// Renders frames of an asciinema `.cast` recording through `SnapshotCanvas` using the
/// active theme, frame, and retroactive per-row secret redaction.
public struct CastVideoFrameRenderer {
    public let timeline: CastPlayback.Timeline
    public let frameSize: CGSize
    public let scale: CGFloat
    /// The widest frame's card width, which every frame uses.
    public let cardMinimumWidth: CGFloat
    private let config: SnapshotConfig
    private let profile: ColorProfile
    private let backgroundImageStore: BackgroundImageStore
    private let foregroundImageStore: BackgroundImageStore

    /// Maximum duration per output format so GIF stays within bounded memory while ImageIO
    /// buffers frames until finalization.
    public static func defaultMaximumDuration(for format: CodeStepVideoFormat) -> Double {
        switch format {
        case .mp4: 120
        case .gif: 30
        }
    }

    /// Whether `config` has nothing the video would drop: a hidden row would show again.
    public static func canRender(_ config: SnapshotConfig) -> Bool {
        config.redactedLineRanges.isEmpty && config.highlightedLineRanges.isEmpty
            && config.annotations.isEmpty && config.terminalCrop.isEmpty
    }

    /// Kinds of sensitive text in the header, which every frame shows unchanged.
    public static func headerFindingKinds(in config: SnapshotConfig) -> [String] {
        var header = config
        header.code = ""
        var kinds: [String] = []
        for finding in ExportPreflight(header, payload: .image).findings
        where finding.location == .label && !kinds.contains(finding.kind) {
            kinds.append(finding.kind)
        }
        return kinds
    }

    public init(
        config: SnapshotConfig,
        recording: AsciinemaCast.Recording,
        options: CastPlayback.Options = CastPlayback.Options(),
        fixedSize: CGSize? = nil,
        scale: (CGSize) -> CGFloat,
        profile: ColorProfile = .sRGB,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(CastVideoError) {
        guard Self.canRender(config) else { throw .unavailable }
        let timeline = CastPlayback.replay(recording, options: options)
        try self.init(
            config: config,
            timeline: timeline,
            fixedSize: fixedSize,
            scale: scale,
            profile: profile,
            backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
    }

    /// Initializes from an already-computed timeline so the editor sheet does not replay
    /// the recording twice.
    public init(
        config: SnapshotConfig,
        timeline: CastPlayback.Timeline,
        fixedSize: CGSize? = nil,
        scale: (CGSize) -> CGFloat,
        profile: ColorProfile = .sRGB,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(CastVideoError) {
        guard Self.canRender(config) else { throw .unavailable }
        guard !timeline.frames.isEmpty else { throw .emptyRecording }

        var base = config.unfocused
        base.language = .terminal
        base.codeSteps = []
        base.activeCodeStep = nil
        base.codeStepDurations = []
        base.redactedLineRanges = []
        base.highlightedLineRanges = []
        base.annotations = []
        base.terminalColumns = nil
        base.terminalCursor = .hidden
        base.terminalCrop = TerminalCrop()

        self.config = base
        self.timeline = timeline
        self.profile = profile
        self.backgroundImageStore = backgroundImageStore
        self.foregroundImageStore = foregroundImageStore

        let natural = Self.measureFrameSize(
            timeline: timeline,
            base: base,
            backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
        // What surrounds the card is the rest of the canvas once the card's width is known.
        let probeWidth: CGFloat = 10_000
        var blank = base
        blank.code = " "
        let surroundings =
            ExportManager.naturalCanvasSize(
                blank, backgroundImageStore: backgroundImageStore,
                foregroundImageStore: foregroundImageStore, cardMinimumWidth: probeWidth
            ).width - probeWidth
        self.cardMinimumWidth = max(360, natural.width - surroundings)
        self.frameSize = fixedSize ?? natural
        self.scale = scale(self.frameSize)
    }

    /// Even pixel dimensions matching `CodeStepVideoFormat.pixelSize`.
    public var pixelSize: (width: Int, height: Int) {
        CodeStepVideoFormat.pixelSize(for: frameSize, scale: scale)
    }

    /// Renders a single frame from `timeline.frames[index]`.
    public func image(at index: Int) throws(CastVideoError) -> CGImage {
        let frame = timeline.frames[index]
        var step = config
        let styled = ANSIRenderer.styledText(from: frame.runs)
        // A blank cleared screen must not fall back to the empty-editor placeholder.
        step.code = styled.isEmpty ? " " : styled
        step.redactedLineRanges = frame.redactedLineRanges
        var pinned = SnapshotCanvas(config: step, fixedSize: frameSize)
        pinned.cardMinimumWidth = cardMinimumWidth
        let canvas =
            pinned
            .environment(\.backgroundImageStore, backgroundImageStore)
            .environment(\.foregroundImageStore, foregroundImageStore)
        do {
            return try ExportManager.renderCGImageChecked(
                canvas, proposedSize: frameSize, scale: scale, profile: profile)
        } catch {
            throw .render(error)
        }
    }

    /// Computes one stable canvas size across all frames by measuring the tallest and
    /// widest (by cell column count) candidate frames plus the first and final frames.
    private static func measureFrameSize(
        timeline: CastPlayback.Timeline,
        base: SnapshotConfig,
        backgroundImageStore: BackgroundImageStore,
        foregroundImageStore: BackgroundImageStore
    ) -> CGSize {
        var tallestIndex = 0
        var tallestCount = -1
        var widestIndex = 0
        var widestColumns = -1
        var tallestRedactedIndex: Int?
        var tallestRedactedCount = -1

        for (index, frame) in timeline.frames.enumerated() {
            let lineCount = frame.plainLines.count
            if lineCount > tallestCount {
                tallestCount = lineCount
                tallestIndex = index
            }
            if !frame.redactedLineRanges.isEmpty, lineCount > tallestRedactedCount {
                tallestRedactedCount = lineCount
                tallestRedactedIndex = index
            }
            let columns = max(frame.maxLineColumns, frame.plainLines.map(\.count).max() ?? 0)
            if columns > widestColumns {
                widestColumns = columns
                widestIndex = index
            }
        }

        var candidates: Set<Int> = [0, tallestIndex, widestIndex, timeline.frames.count - 1]
        if let tallestRedactedIndex { candidates.insert(tallestRedactedIndex) }
        var largest = CGSize.zero
        for index in candidates {
            let frame = timeline.frames[index]
            var step = base
            let styled = ANSIRenderer.styledText(from: frame.runs)
            step.code = styled.isEmpty ? " " : styled
            step.redactedLineRanges = frame.redactedLineRanges
            let natural = ExportManager.naturalCanvasSize(
                step, backgroundImageStore: backgroundImageStore,
                foregroundImageStore: foregroundImageStore)
            largest = CGSize(
                width: max(largest.width, natural.width.rounded(.up)),
                height: max(largest.height, natural.height.rounded(.up)))
        }
        return largest
    }
}

/// Encodes a `.cast` recording timeline into MP4 or GIF through `CodeStepVideoEncoder`.
public enum CastVideoExporter {
    public static func write(
        _ renderer: CastVideoFrameRenderer,
        format: CodeStepVideoFormat,
        to url: URL,
        onProgress: (Double) -> Void = { _ in }
    ) async throws {
        let pixels = renderer.pixelSize
        let encoder = try CodeStepVideoEncoder(
            url: url, format: format, width: pixels.width, height: pixels.height)
        do {
            let runs = renderer.timeline.frameRuns(fps: format.framesPerSecond)
            for (index, run) in runs.enumerated() {
                try Task.checkCancellation()
                let image = try renderer.image(at: run.frameIndex)
                try await encoder.append(image, frameCount: run.frameCount)
                onProgress(Double(index + 1) / Double(runs.count))
            }
            try await encoder.finish()
        } catch {
            await encoder.cancel()
            throw error
        }
    }

    public static func data(
        _ renderer: CastVideoFrameRenderer,
        format: CodeStepVideoFormat,
        onProgress: (Double) -> Void = { _ in }
    ) async throws -> Data {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-cast-\(UUID().uuidString)")
            .appendingPathExtension(format.fileExtension)
        defer { try? FileManager.default.removeItem(at: staging) }
        try await write(renderer, format: format, to: staging, onProgress: onProgress)
        return try Data(contentsOf: staging)
    }
}
