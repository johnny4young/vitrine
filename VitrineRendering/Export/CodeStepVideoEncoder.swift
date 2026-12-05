import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A container a code-steps animation can be exported to.
public nonisolated enum CodeStepVideoFormat: String, CaseIterable, Sendable {
    case mp4, gif

    public var fileExtension: String { rawValue }

    public var contentType: UTType {
        switch self {
        case .mp4: .mpeg4Movie
        case .gif: .gif
        }
    }

    public var framesPerSecond: Int {
        switch self {
        case .mp4: 30
        case .gif: 15
        }
    }

    /// The largest rasterization scale ≤ `requested` that keeps `logicalSize` inside this
    /// format's pixel limits.
    public func scale(for logicalSize: CGSize, requested: CGFloat) -> CGFloat {
        let longSide = max(logicalSize.width, logicalSize.height)
        let shortSide = min(logicalSize.width, logicalSize.height)
        let capped = max(0, min(requested, maximumScale))
        guard shortSide > 0 else { return capped }
        return min(capped, longSideLimit / longSide, shortSideLimit / shortSide)
    }

    /// Even pixel dimensions (H.264 needs them), rounding up `logicalSize * scale`.
    public static func pixelSize(
        for logicalSize: CGSize, scale: CGFloat
    ) -> (width: Int, height: Int) {
        (evenPixels(logicalSize.width * scale), evenPixels(logicalSize.height * scale))
    }

    private var maximumScale: CGFloat {
        switch self {
        case .mp4: 2
        case .gif: 1
        }
    }

    // H.264 level 5.1 tops out at 3840×2160; ImageIO holds every GIF
    // frame until it finalizes, so the GIF stays small and slow enough to stay in memory.
    private var longSideLimit: CGFloat {
        switch self {
        case .mp4: 3840
        case .gif: 960
        }
    }

    private var shortSideLimit: CGFloat {
        switch self {
        case .mp4: 2160
        case .gif: 960
        }
    }

    private static func evenPixels(_ value: CGFloat) -> Int {
        guard value.isFinite, value > 0 else { return 2 }
        // The slack keeps floating-point noise on an exact limit from adding a pixel pair.
        let whole = Int((value - 0.001).rounded(.up))
        return max(2, whole + whole % 2)
    }
}

public nonisolated enum CodeStepVideoEncoderError: Error, Equatable, Sendable {
    /// The writer or image destination could not be created.
    case cannotCreate
    /// A frame could not be written.
    case appendFailed
    case finishFailed
}

/// Writes frames to `url`, which must not exist yet; pass a fresh temporary file URL.
///
/// Calls are expected one at a time from a single task. A failed or cancelled `append` or
/// `finish` deletes whatever was written, and the encoder accepts nothing afterwards.
public actor CodeStepVideoEncoder {
    private nonisolated enum Phase { case writing, finishing, finished, discarded }

    private nonisolated final class Movie {
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputPixelBufferAdaptor

        init(
            writer: AVAssetWriter, input: AVAssetWriterInput,
            adaptor: AVAssetWriterInputPixelBufferAdaptor
        ) {
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
        }
    }

    private nonisolated struct GIFFrame {
        let image: CGImage
        let delay: Double
    }

    private let url: URL
    private let format: CodeStepVideoFormat
    private let width: Int
    private let height: Int
    private var phase = Phase.writing
    private var movie: Movie?
    private var movieFrameCount = 0
    private var gifFrames: [GIFFrame] = []

    public init(
        url: URL, format: CodeStepVideoFormat, width: Int, height: Int
    ) throws(CodeStepVideoEncoderError) {
        guard width > 0, height > 0 else { throw .cannotCreate }
        self.url = url
        self.format = format
        self.width = width
        self.height = height
        if format == .mp4 {
            movie = try Self.makeMovie(url: url, width: width, height: height)
        }
    }

    /// Appends `image` shown for `frameCount` consecutive frames at the format's frame rate.
    ///
    /// The image is scaled to fill the video frame and composited over black.
    public func append(_ image: CGImage, frameCount: Int) async throws {
        guard phase == .writing else { throw CodeStepVideoEncoderError.appendFailed }
        guard frameCount > 0 else { return }
        do {
            try Task.checkCancellation()
            if let movie {
                try await append(image, frameCount: frameCount, to: movie)
            } else {
                gifFrames.append(try makeGIFFrame(image, frameCount: frameCount))
            }
        } catch {
            discard()
            throw Self.publicError(error, fallback: .appendFailed)
        }
    }

    /// Finalizes the file. After this the file at `url` is complete.
    public func finish() async throws {
        guard phase == .writing else { throw CodeStepVideoEncoderError.finishFailed }
        do {
            try Task.checkCancellation()
            phase = .finishing
            if let movie {
                try await finish(movie)
            } else {
                try writeGIF()
            }
            // Finalizing can take seconds; a cancel meanwhile still leaves nothing behind.
            try Task.checkCancellation()
            phase = .finished
            movie = nil
            gifFrames = []
        } catch {
            discard()
            throw Self.publicError(error, fallback: .finishFailed)
        }
    }

    /// Abandons the file and deletes whatever was written. Safe to call any time, multiple
    /// times; a file that `finish()` already completed is left alone.
    public func cancel() async {
        discard()
    }

    private func discard() {
        guard phase != .finished else { return }
        phase = .discarded
        if let movie, movie.writer.status == .writing {
            movie.writer.cancelWriting()
        }
        movie = nil
        gifFrames = []
        try? FileManager.default.removeItem(at: url)
    }

    private nonisolated static func publicError(
        _ error: any Error, fallback: CodeStepVideoEncoderError
    ) -> any Error {
        if error is CancellationError { return error }
        return error as? CodeStepVideoEncoderError ?? fallback
    }

    // MARK: - MP4

    private nonisolated static func makeMovie(
        url: URL, width: Int, height: Int
    ) throws(CodeStepVideoEncoderError) -> Movie {
        let frameRate = CodeStepVideoFormat.mp4.framesPerSecond
        // Flat code frames compress well; the floor keeps tiny videos from starving.
        let bitRate = max(400_000, Int(0.08 * Double(width * height * frameRate)))
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: frameRate,
                AVVideoMaxKeyFrameIntervalKey: frameRate * 2,
            ],
        ]
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4),
            writer.canApply(outputSettings: settings, forMediaType: .video)
        else { throw .cannotCreate }

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ])
        guard writer.canAdd(input) else { throw .cannotCreate }
        writer.add(input)
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: url)
            throw .cannotCreate
        }
        writer.startSession(atSourceTime: .zero)
        return Movie(writer: writer, input: input, adaptor: adaptor)
    }

    private func append(_ image: CGImage, frameCount: Int, to movie: Movie) async throws {
        let buffer = try Self.makePixelBuffer(image, pool: movie.adaptor.pixelBufferPool)
        let timescale = CMTimeScale(CodeStepVideoFormat.mp4.framesPerSecond)
        // A hold repeats the buffer at every frame time: players that assume a constant
        // frame rate stay in sync, and identical frames cost almost nothing.
        for _ in 0..<frameCount {
            while !movie.input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
                // `cancel()` can run while this call is suspended.
                guard phase == .writing else { throw CancellationError() }
                guard movie.writer.status == .writing else {
                    throw CodeStepVideoEncoderError.appendFailed
                }
            }
            let time = CMTime(value: CMTimeValue(movieFrameCount), timescale: timescale)
            guard movie.adaptor.append(buffer, withPresentationTime: time) else {
                throw CodeStepVideoEncoderError.appendFailed
            }
            movieFrameCount += 1
        }
    }

    private func finish(_ movie: Movie) async throws {
        guard movieFrameCount > 0 else { throw CodeStepVideoEncoderError.finishFailed }
        let timescale = CMTimeScale(CodeStepVideoFormat.mp4.framesPerSecond)
        movie.input.markAsFinished()
        movie.writer.endSession(
            atSourceTime: CMTime(value: CMTimeValue(movieFrameCount), timescale: timescale))
        await movie.writer.finishWriting()
        guard phase == .finishing else { throw CancellationError() }
        guard movie.writer.status == .completed else {
            throw CodeStepVideoEncoderError.finishFailed
        }
    }

    private nonisolated static func makePixelBuffer(
        _ image: CGImage, pool: CVPixelBufferPool?
    ) throws(CodeStepVideoEncoderError) -> CVPixelBuffer {
        var created: CVPixelBuffer?
        guard let pool,
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess,
            let buffer = created,
            CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
        else { throw .appendFailed }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let bitmapInfo =
            CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: CVPixelBufferGetWidth(buffer),
                height: CVPixelBufferGetHeight(buffer),
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: bitmapInfo)
        else { throw .appendFailed }
        draw(image, in: context)
        return buffer
    }

    // MARK: - GIF

    /// Downscales now so the frames kept until `finish()` are never larger than the GIF.
    private func makeGIFFrame(
        _ image: CGImage, frameCount: Int
    ) throws(CodeStepVideoEncoderError) -> GIFFrame {
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw .appendFailed }
        Self.draw(image, in: context)
        guard let frame = context.makeImage() else { throw .appendFailed }
        return GIFFrame(image: frame, delay: Double(frameCount) / Double(format.framesPerSecond))
    }

    // ImageIO wants the frame count up front, so the file is written in one pass here.
    private func writeGIF() throws {
        guard !gifFrames.isEmpty else { throw CodeStepVideoEncoderError.finishFailed }
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.gif.identifier as CFString, gifFrames.count, nil)
        else { throw CodeStepVideoEncoderError.cannotCreate }
        let fileProperties = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for frame in gifFrames {
            try Task.checkCancellation()
            let properties = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: frame.delay,
                    kCGImagePropertyGIFUnclampedDelayTime: frame.delay,
                ]
            ]
            CGImageDestinationAddImage(destination, frame.image, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw CodeStepVideoEncoderError.finishFailed
        }
    }

    // MARK: - Drawing

    private nonisolated static func draw(_ image: CGImage, in context: CGContext) {
        let frame = CGRect(x: 0, y: 0, width: context.width, height: context.height)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(frame)
        context.interpolationQuality = .high
        context.draw(image, in: frame)
    }
}
