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
        if let castPath = options.castInputPath {
            return try await runCastSteps(
                options, castPath: castPath, fileLoader: fileLoader, warn: warn)
        }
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

    /// Renders an asciinema `.cast` recording as an MP4 or GIF with per-frame secret
    /// redaction through `CastVideoFrameRenderer` and `CodeStepVideoEncoder`.
    private static func runCastSteps(
        _ options: CLIOptions,
        castPath: String,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)?,
        warn: @MainActor (String) -> Void
    ) async throws -> String {
        let background = try CLIRenderResources.prepareBackground(options)
        defer { background.removeTemporaryFiles() }
        let watermarkLogo = try CLIRenderResources.prepareWatermarkLogo(options)

        var castOptions = options
        castOptions.inputPath = castPath
        let (loaded, _) = try loadCode(castOptions, fileLoader: fileLoader, pasteboard: .general)
        guard
            let recording = loaded.castRecording ?? AsciinemaCast.recording(from: loaded.text)
        else {
            throw CLIError.incompatibleOptions(
                "steps --cast requires a valid asciinema v2 or v3 .cast recording.")
        }

        let outputURL = URL(fileURLWithPath: options.outputPath)
        try CLIOutputWriter.guardOutputsDoNotOverwriteInputs(
            beside: outputURL, options: options, inputs: options.sourceFileURLs)
        try CLIOutputWriter.guardNoOverwriteTargetsAvailable(beside: outputURL, options: options)

        var config = options.makeConfig(
            code: loaded.text, language: .terminal,
            backgroundImageReference: background.reference,
            watermarkLogoData: watermarkLogo?.data)
        config.watermark?.logoImage = watermarkLogo?.image

        let format = options.stepVideoFormat
        let playbackOptions = CastPlayback.Options(
            idleLimit: options.castIdleLimit ?? recording.idleTimeLimit,
            maxFramesPerSecond: format.framesPerSecond,
            maximumDuration: CastVideoFrameRenderer.defaultMaximumDuration(for: format),
            cursor: config.terminalCursor == .bar ? .block : config.terminalCursor,
            redactSecrets: true)

        let renderer: CastVideoFrameRenderer
        do {
            renderer = try CastVideoFrameRenderer(
                config: config,
                recording: recording,
                options: playbackOptions,
                fixedSize: options.fixedSize,
                scale: { format.scale(for: $0, requested: options.effectiveScale) },
                profile: options.profile,
                backgroundImageStore: background.store)
        } catch {
            throw castFailure(error)
        }

        if renderer.timeline.isTruncated {
            warn(
                "vitrine: warning: recording exceeded maximum duration and was trimmed to "
                    + "\(Int(playbackOptions.maximumDuration))s\n")
        }

        // Deduplicate personal-data / metadata findings across frames so a persistent email
        // or IP emits one warning instead of one per frame.
        var remainingKinds: [String] = []
        var seenKinds = Set<String>()
        for frame in renderer.timeline.frames {
            let text = frame.plainLines.joined(separator: "\n")
            for match in SecretScanner.scan(text, includingPersonalData: true)
            where seenKinds.insert(match.kind).inserted {
                remainingKinds.append(match.kind)
            }
        }
        if !remainingKinds.isEmpty {
            warn(
                "vitrine: warning: \(castPath): possible secrets or personal data "
                    + "(\(remainingKinds.joined(separator: ", "))); output unchanged\n")
        }
        let headerKinds = ExportPreflight(config, payload: .image).findings
            .filter { $0.location == .label }
            .map(\.kind)
        let uniqueHeaderKinds = Array(NSOrderedSet(array: headerKinds)) as? [String] ?? []
        if !uniqueHeaderKinds.isEmpty {
            warn(
                "vitrine: warning: possible secrets at header or annotation text "
                    + "(\(uniqueHeaderKinds.joined(separator: ", "))); output unchanged\n")
        }

        let video: Data
        do {
            video = try await CastVideoExporter.data(renderer, format: format)
        } catch let error as CastVideoError {
            throw castFailure(error)
        } catch is CancellationError {
            throw CLIError.renderCancelled
        } catch {
            throw CLIError.videoEncodingFailed
        }
        try CLIOutputWriter.write(video, to: outputURL, noOverwrite: options.noOverwrite)

        let pixels = renderer.pixelSize
        let duration = renderer.timeline.totalDuration
        Log.export.notice(
            "CLI rendered a cast video (\(format.rawValue, privacy: .public))")
        if options.jsonOutput {
            return CLIOutputWriter.encodedJSON(
                StepsSummary(
                    output: outputURL.path, format: format.rawValue, width: pixels.width,
                    height: pixels.height, durationSeconds: duration,
                    framesPerSecond: format.framesPerSecond,
                    steps: renderer.timeline.frames.count))
        }
        let seconds = duration.formatted(
            .number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US_POSIX")))
        return "Rendered \(outputURL.path) "
            + "(\(pixels.width)×\(pixels.height), \(renderer.timeline.frames.count) frames, \(seconds) s)"
    }

    private static func castFailure(_ error: CastVideoError) -> CLIError {
        switch error {
        case .emptyRecording:
            .incompatibleOptions("steps --cast requires a recording with at least one event.")
        case .unavailable:
            .incompatibleOptions(
                "steps --cast cannot render a style with manual redacted lines or blur boxes.")
        case .render(let failure):
            .renderFailure(failure)
        }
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
