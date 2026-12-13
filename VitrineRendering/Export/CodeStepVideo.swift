import CoreGraphics
import SwiftUI
import VitrineDomain

/// How a video of the steps moves from one step to the next.
public enum CodeStepTransitionStyle: String, CaseIterable, Sendable {
    /// Shared tokens glide, removed ones fade out and new ones fade in, as on the stage.
    case morph
    /// The whole frame cross-fades: what Reduce Motion plays.
    case fade
}

public enum CodeStepVideoError: Error, Equatable {
    case tooFewSteps
    /// Redactions, blur boxes, terminal output or an image: steps could show what they hide.
    case unavailable
    /// The 0-based step holding a detected secret.
    case secret(step: Int)
    case render(RenderBudgetError)
}

extension SnapshotConfig {
    /// Redactions and blur boxes cover one state of the code, so a step could show what
    /// they hide elsewhere. Captures that have them keep a single state.
    public var allowsCodeSteps: Bool {
        !usesImageContent && language != .terminal && redactedLineRanges.isEmpty
            && !annotations.contains { $0.kind == .blur }
    }

    /// The steps with the editor's text in place of the step it was loaded from, which a
    /// step change would save back into it.
    public var codeStepsWithDraft: [String] {
        var steps = codeSteps
        if let active = activeCodeStep, steps.indices.contains(active) { steps[active] = code }
        return steps
    }
}

/// Renders the frames of a video of the code steps: each step held still, and each change
/// between steps at any point of its transition. All frames share one logical size, the
/// destination's or else the largest step's, with the card centered on the background.
public struct CodeStepFrameRenderer {
    public let steps: [String]
    public let timeline: CodeStepTimeline
    public let frameSize: CGSize
    public let scale: CGFloat
    public let transition: CodeStepTransitionStyle
    private let config: SnapshotConfig
    private let profile: ColorProfile
    private let backgroundImageStore: BackgroundImageStore
    private let foregroundImageStore: BackgroundImageStore

    /// Refuses fewer than two steps, a style steps can't use, and any step with a detected
    /// secret: a video would carry it with no way to redact one frame.
    public static func validate(
        steps: [String], config: SnapshotConfig, refusingSecrets: Bool = true
    ) throws(CodeStepVideoError) {
        guard config.allowsCodeSteps else { throw .unavailable }
        guard steps.count >= 2 else { throw .tooFewSteps }
        if refusingSecrets, let index = secretStep(in: steps) { throw .secret(step: index) }
    }

    /// The first step holding a detected secret.
    public static func secretStep(in steps: [String]) -> Int? {
        steps.firstIndex { !SecretScanner.scan($0).isEmpty }
    }

    /// `scale` is a request; `scale(for:)` of the output format lowers it to what the
    /// format holds once the frame size is known. Only an on-screen preview, which never
    /// leaves the Mac, passes `refusingSecrets: false`.
    public init(
        config: SnapshotConfig, steps: [String], durations: [Double],
        transition: CodeStepTransitionStyle, fixedSize: CGSize?,
        scale: (CGSize) -> CGFloat, profile: ColorProfile = .sRGB,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer,
        refusingSecrets: Bool = true
    ) throws(CodeStepVideoError) {
        try Self.validate(steps: steps, config: config, refusingSecrets: refusingSecrets)
        var base = config.unfocused
        base.codeSteps = []
        base.activeCodeStep = nil
        base.codeStepDurations = []
        self.config = base
        self.steps = steps
        self.timeline = CodeStepTimeline(stepCount: steps.count, durations: durations)
        self.transition = transition
        self.profile = profile
        self.backgroundImageStore = backgroundImageStore
        self.foregroundImageStore = foregroundImageStore
        let size =
            fixedSize
            ?? steps.reduce(CGSize.zero) { largest, code in
                var step = base
                step.code = code
                let natural = ExportManager.naturalCanvasSize(
                    step, backgroundImageStore: backgroundImageStore,
                    foregroundImageStore: foregroundImageStore)
                return CGSize(
                    width: max(largest.width, natural.width.rounded(.up)),
                    height: max(largest.height, natural.height.rounded(.up)))
            }
        frameSize = size
        self.scale = scale(size)
    }

    /// The even pixel size every frame encodes at.
    public var pixelSize: (width: Int, height: Int) {
        CodeStepVideoFormat.pixelSize(for: frameSize, scale: scale)
    }

    /// Step `index` held still.
    public func still(_ index: Int) throws(CodeStepVideoError) -> CGImage {
        try render(code: steps[index], animation: nil)
    }

    /// What consecutive frames share: the held steps a transition joins, and the change
    /// between them, laid out once per transition.
    public struct FrameCache {
        fileprivate var stills: [Int: CGImage] = [:]
        fileprivate var morph: (from: Int, animation: CodeStepAnimation?)?

        public init() {}

        /// The held steps kept for the next frames.
        public var cachedSteps: [Int] { stills.keys.sorted() }
    }

    /// The frame `moment` shows.
    public func image(
        at moment: CodeStepTimeline.Moment, cache: inout FrameCache
    ) throws(CodeStepVideoError) -> CGImage {
        func cachedStill(_ index: Int) throws(CodeStepVideoError) -> CGImage {
            if let image = cache.stills[index] { return image }
            let image = try still(index)
            cache.stills = cache.stills.filter { $0.key >= index - 1 }
            cache.stills[index] = image
            return image
        }
        switch moment {
        case .hold(let step):
            return try cachedStill(step)
        case .transition(let from, let linear):
            let progress = CodeStepTimeline.easedProgress(linear)
            if cache.morph?.from != from {
                cache.morph = (from, transition == .morph ? morph(from: from) : nil)
            }
            if let animation = cache.morph?.animation {
                return try render(code: steps[from + 1], animation: animation.frozen(at: progress))
            }
            let outgoing = try cachedStill(from)
            let incoming = try cachedStill(from + 1)
            guard let blended = Self.blend(outgoing, incoming, progress: progress) else {
                throw .render(.allocationFailed)
            }
            return blended
        }
    }

    /// `nil` wherever the canvas can't draw a step change token by token, which then
    /// cross-fades like the stage does.
    private func morph(from index: Int) -> CodeStepAnimation? {
        guard !config.usesLineRows, config.wrapColumns == nil else { return nil }
        let font = CodeFont.resolved(
            family: config.fontName, size: config.fontSize, ligatures: config.fontLigatures)
        return CodeStepAnimation(
            id: index, from: steps[index], to: steps[index + 1], language: config.language,
            theme: config.theme, font: font)
    }

    private func render(
        code: String, animation: CodeStepAnimation?
    ) throws(CodeStepVideoError) -> CGImage {
        var step = config
        step.code = code
        let canvas = SnapshotCanvas(
            config: step, fixedSize: frameSize, codeStepAnimation: animation
        )
        .environment(\.backgroundImageStore, backgroundImageStore)
        .environment(\.foregroundImageStore, foregroundImageStore)
        do {
            return try ExportManager.renderCGImageChecked(
                canvas, proposedSize: frameSize, scale: scale, profile: profile)
        } catch {
            throw .render(error)
        }
    }

    /// `incoming` at `progress` opacity over an opaque `outgoing`, so the frame never dims.
    static func blend(_ outgoing: CGImage, _ incoming: CGImage, progress: Double) -> CGImage? {
        let rect = CGRect(x: 0, y: 0, width: outgoing.width, height: outgoing.height)
        guard
            let context = CGContext(
                data: nil, width: outgoing.width, height: outgoing.height, bitsPerComponent: 8,
                bytesPerRow: 0,
                space: outgoing.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(outgoing, in: rect)
        context.setAlpha(progress)
        context.draw(incoming, in: rect)
        return context.makeImage()
    }
}

/// Writes a video of the steps: frames render on the main actor one at a time and the
/// encoder takes them off it. The renderer keeps at most the two steps a transition joins;
/// a GIF keeps its downscaled frames until it finishes.
public enum CodeStepVideoExporter {
    /// Writes to `url`, which must not exist yet. Throws `CancellationError` when the task is
    /// cancelled, leaving nothing at `url`.
    public static func write(
        _ renderer: CodeStepFrameRenderer, format: CodeStepVideoFormat, to url: URL,
        onProgress: (Double) -> Void = { _ in }
    ) async throws {
        let pixels = renderer.pixelSize
        let encoder = try CodeStepVideoEncoder(
            url: url, format: format, width: pixels.width, height: pixels.height)
        do {
            let runs = renderer.timeline.frameRuns(fps: format.framesPerSecond)
            var cache = CodeStepFrameRenderer.FrameCache()
            for (index, run) in runs.enumerated() {
                try Task.checkCancellation()
                let image = try renderer.image(at: run.moment, cache: &cache)
                try await encoder.append(image, frameCount: run.frameCount)
                onProgress(Double(index + 1) / Double(runs.count))
            }
            try await encoder.finish()
        } catch {
            await encoder.cancel()
            throw error
        }
    }

    /// The finished file's bytes, encoded through a private temporary file that never
    /// outlives the call.
    public static func data(
        _ renderer: CodeStepFrameRenderer, format: CodeStepVideoFormat,
        onProgress: (Double) -> Void = { _ in }
    ) async throws -> Data {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-steps-\(UUID().uuidString)")
            .appendingPathExtension(format.fileExtension)
        defer { try? FileManager.default.removeItem(at: staging) }
        try await write(renderer, format: format, to: staging, onProgress: onProgress)
        return try Data(contentsOf: staging)
    }
}
