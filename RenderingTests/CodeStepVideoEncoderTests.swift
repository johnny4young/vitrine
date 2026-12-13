import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import VitrineRendering

@Suite("Code step video encoder")
struct CodeStepVideoEncoderTests {
    // MARK: - Pixel limits

    @Test func formatsDeclareTheirContainerAndFrameRate() {
        #expect(CodeStepVideoFormat.mp4.fileExtension == "mp4")
        #expect(CodeStepVideoFormat.gif.fileExtension == "gif")
        #expect(CodeStepVideoFormat.mp4.contentType == .mpeg4Movie)
        #expect(CodeStepVideoFormat.gif.contentType == .gif)
        #expect(CodeStepVideoFormat.mp4.framesPerSecond == 30)
        #expect(CodeStepVideoFormat.gif.framesPerSecond == 15)
    }

    @Test func movieScaleStaysInsideTheH264FrameLimits() {
        let format = CodeStepVideoFormat.mp4

        let fits = CGSize(width: 1600, height: 900)
        #expect(format.scale(for: fits, requested: 2) == 2)
        #expect(format.scale(for: fits, requested: 3) == 2)
        #expect(format.scale(for: fits, requested: 1) == 1)
        #expect(pixels(fits, format, requested: 2) == [3200, 1800])

        #expect(pixels(CGSize(width: 3000, height: 1000), format, requested: 2) == [3840, 1280])
        // The short side binds first on a squarer frame, in either orientation.
        #expect(pixels(CGSize(width: 2000, height: 1500), format, requested: 2) == [2880, 2160])
        #expect(pixels(CGSize(width: 1500, height: 2000), format, requested: 2) == [2160, 2880])
    }

    @Test func gifScaleCapsTheLongSideAndNeverUpscales() {
        let format = CodeStepVideoFormat.gif
        #expect(format.scale(for: CGSize(width: 800, height: 450), requested: 2) == 1)
        #expect(pixels(CGSize(width: 1600, height: 900), format, requested: 2) == [960, 540])
        #expect(pixels(CGSize(width: 900, height: 1600), format, requested: 2) == [540, 960])
    }

    @Test func pixelSizeRoundsUpToEvenDimensions() {
        let odd = CodeStepVideoFormat.pixelSize(for: CGSize(width: 101, height: 33), scale: 1)
        #expect(odd.width == 102)
        #expect(odd.height == 34)

        let fractional = CodeStepVideoFormat.pixelSize(
            for: CGSize(width: 100.2, height: 50), scale: 1.5)
        #expect(fractional.width == 152)
        #expect(fractional.height == 76)
    }

    // MARK: - Round trips

    @Test func movieRoundTripKeepsDurationSizeAndFrameOrder() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.mp4")

        let encoder = try CodeStepVideoEncoder(url: url, format: .mp4, width: 64, height: 36)
        try await encoder.append(solid(red: 1, blue: 0), frameCount: 30)
        // A source at another pixel size is scaled to fill the frame.
        try await encoder.append(solid(red: 0, blue: 1, width: 128, height: 72), frameCount: 15)
        try await encoder.finish()

        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        #expect(abs(duration.seconds - 1.5) < 0.05)

        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        #expect(try await track.load(.naturalSize) == CGSize(width: 64, height: 36))
        #expect(abs(try await track.load(.nominalFrameRate) - 30) < 0.5)

        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let early = try await generator.image(at: CMTime(value: 2, timescale: 10)).image
        let late = try await generator.image(at: CMTime(value: 13, timescale: 10)).image
        let red = try centerColor(of: early)
        let blue = try centerColor(of: late)
        #expect(red.red > 180 && red.blue < 80)
        #expect(blue.blue > 180 && blue.red < 80)
    }

    @Test func gifRoundTripKeepsOneFramePerAppendWithItsDelay() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.gif")

        let encoder = try CodeStepVideoEncoder(url: url, format: .gif, width: 64, height: 36)
        try await encoder.append(solid(red: 1, blue: 0), frameCount: 15)
        try await encoder.append(solid(red: 0.5, blue: 0.5, width: 128, height: 72), frameCount: 1)
        try await encoder.append(solid(red: 0, blue: 1), frameCount: 15)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        try await encoder.finish()

        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 3)

        let file = try #require(gifProperties(CGImageSourceCopyProperties(source, nil)))
        #expect(file[kCGImagePropertyGIFLoopCount as String] as? Int == 0)

        var delays: [Double] = []
        for index in 0..<3 {
            let frame = try #require(
                gifProperties(CGImageSourceCopyPropertiesAtIndex(source, index, nil)))
            delays.append(
                try #require(frame[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double))
        }
        #expect(abs(delays[0] - 1) < 0.011)
        #expect(abs(delays[1] - 1.0 / 15) < 0.011)
        #expect(abs(delays.reduce(0, +) - 31.0 / 15) < 0.03)

        let first = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(first.width == 64)
        #expect(first.height == 36)
        #expect(try centerColor(of: first).red > 200)
    }

    // MARK: - Cancellation and failures

    @Test(arguments: CodeStepVideoFormat.allCases)
    func cancelDeletesThePartialFile(format: CodeStepVideoFormat) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.\(format.fileExtension)")

        let encoder = try CodeStepVideoEncoder(url: url, format: format, width: 64, height: 36)
        try await encoder.append(solid(red: 1, blue: 0), frameCount: 10)
        await encoder.cancel()
        await encoder.cancel()

        #expect(!FileManager.default.fileExists(atPath: url.path))
        await #expect(throws: CodeStepVideoEncoderError.appendFailed) {
            try await encoder.append(solid(red: 1, blue: 0), frameCount: 1)
        }
        await #expect(throws: CodeStepVideoEncoderError.finishFailed) {
            try await encoder.finish()
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: CodeStepVideoFormat.allCases)
    func appendFromACancelledTaskThrowsAndLeavesNoFile(
        format: CodeStepVideoFormat
    ) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.\(format.fileExtension)")

        let encoder = try CodeStepVideoEncoder(url: url, format: format, width: 64, height: 36)
        let image = solid(red: 1, blue: 0)
        try await encoder.append(image, frameCount: 5)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await encoder.append(image, frameCount: 5)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: CodeStepVideoFormat.allCases)
    func finishFromACancelledTaskThrowsAndLeavesNoFile(
        format: CodeStepVideoFormat
    ) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.\(format.fileExtension)")

        let encoder = try CodeStepVideoEncoder(url: url, format: format, width: 64, height: 36)
        try await encoder.append(solid(red: 1, blue: 0), frameCount: 5)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await encoder.finish()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: CodeStepVideoFormat.allCases)
    func cancelAfterFinishKeepsTheCompletedFile(format: CodeStepVideoFormat) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.\(format.fileExtension)")

        let encoder = try CodeStepVideoEncoder(url: url, format: format, width: 64, height: 36)
        try await encoder.append(solid(red: 1, blue: 0), frameCount: 5)
        try await encoder.finish()
        await encoder.cancel()

        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test(arguments: CodeStepVideoFormat.allCases)
    func finishWithoutFramesFailsAndLeavesNoFile(format: CodeStepVideoFormat) async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("steps.\(format.fileExtension)")

        let encoder = try CodeStepVideoEncoder(url: url, format: format, width: 64, height: 36)
        await #expect(throws: CodeStepVideoEncoderError.finishFailed) {
            try await encoder.finish()
        }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func creationFailsForAnEmptyFrameOrAnUnwritableLocation() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        #expect(throws: CodeStepVideoEncoderError.cannotCreate) {
            _ = try CodeStepVideoEncoder(
                url: directory.appendingPathComponent("empty.mp4"), format: .mp4, width: 0,
                height: 36)
        }
        #expect(throws: CodeStepVideoEncoderError.cannotCreate) {
            _ = try CodeStepVideoEncoder(
                url: directory.appendingPathComponent("missing/steps.mp4"), format: .mp4,
                width: 64, height: 36)
        }
    }

    // MARK: - Helpers

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("code-step-video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func pixels(
        _ logicalSize: CGSize, _ format: CodeStepVideoFormat, requested: CGFloat
    ) -> [Int] {
        let scale = format.scale(for: logicalSize, requested: requested)
        let size = CodeStepVideoFormat.pixelSize(for: logicalSize, scale: scale)
        return [size.width, size.height]
    }

    private func solid(
        red: CGFloat, blue: CGFloat, width: Int = 64, height: Int = 36
    ) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: red, green: 0, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func centerColor(of image: CGImage) throws -> (red: Int, blue: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = try #require(
            CGContext(
                data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Draw the image so its centre lands on the single pixel.
        context.draw(
            image,
            in: CGRect(
                x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                width: CGFloat(image.width), height: CGFloat(image.height)))
        return (Int(pixel[0]), Int(pixel[2]))
    }

    private func gifProperties(_ properties: CFDictionary?) -> [String: Any]? {
        (properties as? [String: Any])?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
    }
}
