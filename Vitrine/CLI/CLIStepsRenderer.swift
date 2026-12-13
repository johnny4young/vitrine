import AppKit
import Foundation
import OSLog
import VitrineDomain
import VitrineRendering

extension CLIRenderer {
    /// Machine-readable success summary for a `steps` invocation.
    private struct StepsSummary: Encodable, Equatable {
        var command = "steps"
        var status = "rendered"
        var output: String
        var format: String
        var width: Int
        var height: Int
        var durationSeconds: Double
        var framesPerSecond: Int
        var steps: Int
    }

    /// Renders the step files as one MP4 or GIF through the frame renderer and encoder
    /// the editor's video export uses, so both play the same frames.
    ///
    /// The video is encoded into a private temporary file and published only once it is
    /// complete, so a failed or cancelled run leaves nothing at `--out`.
    @discardableResult
    static func runSteps(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil,
        warn: @MainActor (String) -> Void = CLIPreflightNotice.write
    ) async throws -> String {
        let background = try CLIRenderResources.prepareBackground(options)
        defer { background.removeTemporaryFiles() }
        let watermarkLogo = try CLIRenderResources.prepareWatermarkLogo(options)

        let loaded = try options.stepInputPaths.map { path in
            var step = options
            step.inputPath = path
            return try loadCode(step, fileLoader: fileLoader, pasteboard: .general)
        }
        // One language for every step, so tokens that carry over keep their colors.
        let language = loaded.first?.1 ?? .plaintext
        guard language != .terminal else {
            throw CLIError.incompatibleOptions("steps does not animate terminal output.")
        }
        let steps = loaded.map { file, _ in
            options.formatCode ? CodeFormatter.tidy(file.text, language: language) : file.text
        }

        var config = options.makeConfig(
            code: steps.first ?? "", language: language,
            backgroundImageReference: background.reference,
            watermarkLogoData: watermarkLogo?.data)
        config.watermark?.logoImage = watermarkLogo?.image

        let outputURL = URL(fileURLWithPath: options.outputPath)
        try CLIOutputWriter.guardOutputsDoNotOverwriteInputs(
            beside: outputURL, options: options, inputs: options.sourceFileURLs)
        try CLIOutputWriter.guardNoOverwriteTargetsAvailable(beside: outputURL, options: options)

        let format = options.stepVideoFormat
        let renderer: CodeStepFrameRenderer
        do {
            renderer = try CodeStepFrameRenderer(
                config: config, steps: steps, durations: options.stepDurations,
                transition: options.stepTransition, fixedSize: options.fixedSize,
                scale: { format.scale(for: $0, requested: options.effectiveScale) },
                profile: options.profile, backgroundImageStore: background.store)
        } catch {
            throw stepsFailure(error, options: options)
        }
        // No step holds a credential by now, but each may hold personal data.
        CLIPreflightNotice.messages(
            forSteps: steps, at: options.stepInputPaths, of: config
        ).forEach(warn)

        let video: Data
        do {
            video = try await CodeStepVideoExporter.data(renderer, format: format)
        } catch let error as CodeStepVideoError {
            throw stepsFailure(error, options: options)
        } catch is CancellationError {
            throw CLIError.renderCancelled
        } catch {
            throw CLIError.videoEncodingFailed
        }
        try CLIOutputWriter.write(video, to: outputURL, noOverwrite: options.noOverwrite)

        let pixels = renderer.pixelSize
        let duration = renderer.timeline.totalDuration
        Log.export.notice(
            "CLI rendered a steps video (\(format.rawValue, privacy: .public))")
        if options.jsonOutput {
            return CLIOutputWriter.encodedJSON(
                StepsSummary(
                    output: outputURL.path, format: format.rawValue, width: pixels.width,
                    height: pixels.height, durationSeconds: duration,
                    framesPerSecond: format.framesPerSecond, steps: steps.count))
        }
        let seconds = duration.formatted(
            .number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US_POSIX")))
        return "Rendered \(outputURL.path) "
            + "(\(pixels.width)×\(pixels.height), \(steps.count) steps, \(seconds) s)"
    }

    private static func stepsFailure(_ error: CodeStepVideoError, options: CLIOptions) -> CLIError {
        switch error {
        case .tooFewSteps:
            .incompatibleOptions("steps needs at least two step files, one per step in order.")
        case .unavailable:
            .incompatibleOptions(
                "steps cannot animate a style with redacted lines or blur boxes, terminal output, or an image."
            )
        case .secret(let step):
            .stepHasSecret(
                step: step + 1,
                path: options.stepInputPaths.indices.contains(step)
                    ? options.stepInputPaths[step] : "")
        case .render(let failure):
            .renderFailure(failure)
        }
    }
}
