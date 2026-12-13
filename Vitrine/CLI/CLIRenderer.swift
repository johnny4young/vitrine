import AppKit
import Foundation
import OSLog
import VitrineDomain
import VitrineRendering

/// Drives a single `vitrine render` invocation: read the source file, build the
/// snapshot, render it through the **unchanged** app render path, and write the
/// image.
///
/// The render path is `ExportManager` over a `SnapshotCanvas` — byte-for-byte the
/// same pipeline the editor and quick capture use — so a CLI render is pixel-identical
/// to the app for the same options. This type reuses `SnapshotCanvas` and
/// `ExportManager` unchanged, adding only file I/O around that pipeline;
/// it never re-implements rendering.
///
/// It is `@MainActor` because `ImageRenderer` and Highlightr require AppKit on the
/// main actor. The executable hosts a minimal `NSApplication` (accessory policy, no
/// Dock/menu) so this code can run; nothing here needs the network, screen recording,
/// or Accessibility — code rendering is fully local.
enum CLIRenderer {
    /// Machine-readable success summary for a `render` invocation.
    private struct RenderSummary: Encodable, Equatable {
        var command = "render"
        var status: String
        var output: String?
        var format: String?
        var width: Int?
        var height: Int?
        var copied: Bool
        var sidecars: [String]
    }

    /// One artifact in the machine-readable `multi-size` result.
    private struct MultiSizeOutputSummary: Encodable, Equatable {
        var preset: String
        var output: String
        var width: Int
        var height: Int
        var sidecars: [String]
    }

    /// Machine-readable success summary for one-source destination-preset fanout.
    private struct MultiSizeSummary: Encodable, Equatable {
        var command = "multi-size"
        var status = "rendered"
        var outputDirectory: String
        var format: String
        var rendered: Int
        var outputs: [MultiSizeOutputSummary]
    }
    /// Runs the full pipeline for `options` and returns a human-readable success
    /// line (the path written and the pixel dimensions), or throws a `CLIError`.
    ///
    /// `fileLoader` is injected so tests can exercise the render-and-write half
    /// without touching the security-scoped file reader; it defaults to the real
    /// `FileInputLoader.load(from:)` used by the editor's drag-and-drop, so
    /// the CLI reuses the same text-only, language-inferring loader as the app.
    @discardableResult
    static func run(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil,
        pasteboard: NSPasteboard = .general
    ) throws -> String {
        let background = try CLIRenderResources.prepareBackground(options)
        defer { background.removeTemporaryFiles() }
        let watermarkLogo = try CLIRenderResources.prepareWatermarkLogo(options)

        switch options.inputKind {
        case .code:
            let (loaded, language) = try loadCode(
                options, fileLoader: fileLoader, pasteboard: pasteboard)
            var config = options.makeConfig(
                code: loaded.text, language: language,
                backgroundImageReference: background.reference,
                watermarkLogoData: watermarkLogo?.data)
            config.watermark?.logoImage = watermarkLogo?.image
            return try render(
                config, options: options, backgroundStore: background.store,
                foregroundStore: .foregroundContainer, pasteboard: pasteboard)
        case .image:
            return try renderImageInput(
                options, background: background, watermarkLogo: watermarkLogo,
                pasteboard: pasteboard)
        }
    }

    /// Renders one code/stdin source through each selected destination preset and
    /// writes the resulting files into one output directory. This is the CLI form of
    /// the app's multi-size export: the source is loaded once, every preset
    /// uses the shared `CLIOptions.makeConfig` precedence and `renderAndWrite` encoder,
    /// and filenames match the app's stable `vitrine-<preset id>.<ext>` convention.
    @discardableResult
    static func runMultiSize(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil
    ) throws -> String {
        let background = try CLIRenderResources.prepareBackground(options)
        defer { background.removeTemporaryFiles() }
        let watermarkLogo = try CLIRenderResources.prepareWatermarkLogo(options)
        let (loaded, language) = try loadCode(
            options, fileLoader: fileLoader, pasteboard: .general)

        let requestedIDs =
            options.multiSizePresetIDs.isEmpty
            ? ExportPreset.all.map(\.id) : options.multiSizePresetIDs
        let presets = requestedIDs.compactMap { ExportPreset.preset(withID: $0) }
        guard presets.count == requestedIDs.count else {
            let invalid = requestedIDs.first { ExportPreset.preset(withID: $0) == nil } ?? ""
            throw CLIError.invalidValue(flag: "--presets", value: invalid)
        }

        let outputDirectory = URL(fileURLWithPath: options.outputPath, isDirectory: true)
        let outputURLs = presets.map {
            outputDirectory.appendingPathComponent(
                "vitrine-\($0.id).\(options.format.fileExtension)", isDirectory: false)
        }

        // Preflight every target before creating the directory or rendering anything,
        // so --no-overwrite cannot leave a partially updated preset set.
        for outputURL in outputURLs {
            try CLIOutputWriter.guardOutputsDoNotOverwriteInputs(
                beside: outputURL, options: options, inputs: options.sourceFileURLs)
            try CLIOutputWriter.guardNoOverwriteTargetsAvailable(
                beside: outputURL, options: options)
        }
        do {
            try FileManager.default.createDirectory(
                at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            throw CLIError.writeFailed(path: options.outputPath)
        }

        var outputs: [MultiSizeOutputSummary] = []
        for (preset, outputURL) in zip(presets, outputURLs) {
            var presetOptions = options
            presetOptions.presetID = preset.id
            presetOptions.multiSizePresetIDs = []
            // The parser rejects these overrides. Clear them defensively as well so a
            // hand-built CLIOptions value cannot defeat destination-preset geometry.
            presetOptions.canvasSize = nil
            presetOptions.scale = nil

            var config = presetOptions.makeConfig(
                code: loaded.text, language: language,
                backgroundImageReference: background.reference,
                watermarkLogoData: watermarkLogo?.data)
            config.watermark?.logoImage = watermarkLogo?.image
            // Every preset carries the same source, so one warning covers them.
            if outputs.isEmpty { CLIPreflightNotice.report(config) }
            let dimensions: (width: Int, height: Int)
            do {
                dimensions = try CLIOutputWriter.renderAndWrite(
                    config, options: presetOptions, backgroundStore: background.store,
                    to: outputURL)
            } catch CLIError.renderTooLarge where options.gitDiffSource != nil {
                throw CLIError.gitDiffRenderTooLarge
            }
            outputs.append(
                MultiSizeOutputSummary(
                    preset: preset.id, output: outputURL.path,
                    width: dimensions.width, height: dimensions.height,
                    sidecars: CLIOutputWriter.sidecarURLs(presetOptions, beside: outputURL).map(
                        \.path)))
        }

        Log.export.notice(
            "CLI multi-size rendered \(outputs.count, privacy: .public) preset images")
        if options.jsonOutput {
            return CLIOutputWriter.encodedJSON(
                MultiSizeSummary(
                    outputDirectory: outputDirectory.path,
                    format: options.format.rawValue,
                    rendered: outputs.count,
                    outputs: outputs))
        }
        return
            "Rendered \(outputs.count) preset image\(outputs.count == 1 ? "" : "s") to \(outputDirectory.path)"
    }
    /// Imports one local image into an invocation-scoped store, renders it through the
    /// shared canvas, then removes the temporary copy. This keeps `--image` local and
    /// side-effect free: unlike the editor, the CLI never adds automation inputs to the
    /// user's persistent foreground-image library.
    private static func renderImageInput(
        _ options: CLIOptions, background: CLIRenderResources.PreparedBackground,
        watermarkLogo: CLIRenderResources.PreparedWatermarkLogo?,
        pasteboard: NSPasteboard
    ) throws -> String {
        let sourceURL = URL(fileURLWithPath: options.inputPath)
        let directory = CLIRenderResources.temporaryImageDirectory()
        let store = BackgroundImageStore(directory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }

        let reference: ImageReference
        do {
            reference = try store.importImage(from: sourceURL)
        } catch BackgroundImageStore.ImportError.copyFailed {
            throw CLIError.inputUnreadable(path: options.inputPath)
        } catch BackgroundImageStore.ImportError.tooLarge {
            throw CLIError.inputImageTooLarge(path: options.inputPath)
        } catch BackgroundImageStore.ImportError.notAnImage {
            throw CLIError.inputNotImage(path: options.inputPath)
        } catch {
            throw CLIError.renderFailed
        }

        var config = options.makeConfig(
            code: "", language: .swift, backgroundImageReference: background.reference,
            watermarkLogoData: watermarkLogo?.data)
        config.watermark?.logoImage = watermarkLogo?.image
        config.foregroundImage = reference
        return try render(
            config, options: options, backgroundStore: background.store, foregroundStore: store,
            pasteboard: pasteboard)
    }

    /// Performs the common copy/write/report path once code or image input has produced
    /// a render-ready config and the store that resolves any foreground image.
    ///
    /// With both `--copy` and `--out`, the file is written first and the clipboard receives
    /// that same raster (a PDF gets its own PNG render), so a failed write never replaces
    /// what the user had copied.
    private static func render(
        _ config: SnapshotConfig, options: CLIOptions,
        backgroundStore: BackgroundImageStore,
        foregroundStore: BackgroundImageStore,
        pasteboard: NSPasteboard
    ) throws -> String {
        try CLIOutputWriter.checkDiffHunks(config)
        CLIPreflightNotice.report(config)
        let optionalOutputURL =
            options.outputPath.isEmpty ? nil : URL(fileURLWithPath: options.outputPath)
        if let optionalOutputURL {
            try CLIOutputWriter.guardOutputsDoNotOverwriteInputs(
                beside: optionalOutputURL, options: options, inputs: options.sourceFileURLs)
            try CLIOutputWriter.guardNoOverwriteTargetsAvailable(
                beside: optionalOutputURL, options: options)
        }

        var artifact: CLIOutputWriter.WrittenArtifact?
        if let outputURL = optionalOutputURL {
            do {
                artifact = try CLIOutputWriter.renderAndWriteArtifact(
                    config, options: options, backgroundStore: backgroundStore,
                    foregroundStore: foregroundStore, to: outputURL)
            } catch CLIError.renderTooLarge where options.gitDiffSource != nil {
                throw CLIError.gitDiffRenderTooLarge
            }
        }

        // `--copy`: put the rendered image on the clipboard (the share-now flow). A
        // raster `--out` is reused; a PDF output still needs its own PNG render.
        // `--alt-text` is an explicit choice, so the copied PNG carries it too.
        if options.copyToClipboard {
            let copyOutcome: ExportManager.CopyOutcome
            let metadata = ImageFileMetadata(config)
            if let raster = artifact?.raster {
                copyOutcome = ExportManager.copyPNGToPasteboardOutcome(
                    raster, metadata: metadata, concealed: options.concealClipboard,
                    to: pasteboard)
            } else {
                copyOutcome = ExportManager.copyToPasteboardOutcome(
                    config, scale: options.effectiveScale, fixedSize: options.fixedSize,
                    profile: options.profile, metadata: metadata,
                    concealed: options.concealClipboard,
                    backgroundImageStore: backgroundStore,
                    foregroundImageStore: foregroundStore, pasteboard: pasteboard)
            }
            switch copyOutcome {
            case .copied:
                break
            case .failed:
                throw CLIError.renderFailed
            case .renderFailed(let error):
                if case .tooLarge = error, options.gitDiffSource != nil {
                    throw CLIError.gitDiffRenderTooLarge
                }
                throw CLIError.renderFailure(error)
            }
            Log.export.notice("CLI copied an image to the clipboard")
        }

        guard let outputURL = optionalOutputURL, let artifact else {
            guard options.copyToClipboard else {
                throw CLIError.missingRequired("--out output path")
            }
            if options.jsonOutput {
                return CLIOutputWriter.encodedJSON(
                    RenderSummary(
                        status: "copied", output: nil,
                        format: ExportFormat.png.rawValue, width: nil, height: nil,
                        copied: true, sidecars: []))
            }
            return "Copied the image to the clipboard"
        }

        Log.export.notice(
            "CLI rendered an image (\(options.format.rawValue, privacy: .public))")
        let sidecarNote = CLIOutputWriter.sidecarNote(options, beside: outputURL)
        if options.jsonOutput {
            return CLIOutputWriter.encodedJSON(
                RenderSummary(
                    status: options.copyToClipboard ? "copied_and_rendered" : "rendered",
                    output: outputURL.path,
                    format: options.format.rawValue,
                    width: artifact.width,
                    height: artifact.height,
                    copied: options.copyToClipboard,
                    sidecars: CLIOutputWriter.sidecarURLs(options, beside: outputURL).map(\.path)))
        }
        let dimensions = "(\(artifact.width)×\(artifact.height))\(sidecarNote)"
        if options.copyToClipboard {
            return "Copied the image to the clipboard and wrote \(outputURL.path) " + dimensions
        }
        return "Rendered \(outputURL.path) " + dimensions
    }

    /// Hands the loaded source to the running app's editor (`--edit`) instead of
    /// rendering: stages the text on the private handoff pasteboard and opens a
    /// `vitrine://edit` URL, which the app reads back into its editor (see
    /// `EditorHandoff`). No image is produced and the general clipboard is untouched.
    ///
    /// `open` is injected so a test can assert the staged URL and pasteboard without
    /// actually launching the app; it defaults to `NSWorkspace.open`, which also wakes
    /// Vitrine if it isn't already running. It returns whether the open succeeded — a
    /// `false` (no app registered for `vitrine://`, Launch Services failure) throws
    /// `CLIError.editorOpenFailed` so the CLI exits non-zero instead of falsely
    /// reporting success to a script.
    @discardableResult
    static func openInEditor(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil,
        pasteboard: NSPasteboard = .general,
        stage: (EditorHandoff.Payload) -> URL? = { EditorHandoff.stage($0) },
        open: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) throws -> String {
        let loaded = try loadInput(options, fileLoader: fileLoader, pasteboard: pasteboard)
        guard !loaded.text.isEmpty else { throw CLIError.editorHandoffEmpty }
        let payload = EditorHandoff.Payload(
            content: loaded.text, language: options.language ?? loaded.language,
            columns: options.terminalColumns,
            diffSource: options.gitDiffSource.flatMap {
                GitDiffInputLoader.provenance(
                    source: $0, paths: options.gitDiffPaths,
                    contextLines: options.gitDiffContextLines)
            },
            filename: options.metadataFilename,
            title: options.metadataTitle)
        guard let url = stage(payload) else {
            throw CLIError.editorHandoffFailed
        }
        guard open(url) else { throw CLIError.editorOpenFailed }
        Log.export.notice("CLI handed the source to the editor (--edit)")
        if options.jsonOutput {
            return CLIOutputWriter.encodedJSON(
                RenderSummary(
                    status: "opened_editor",
                    output: nil,
                    format: nil,
                    width: nil,
                    height: nil,
                    copied: false,
                    sidecars: []))
        }
        return "Opened the captured output in Vitrine's editor."
    }

    /// Runs a folder `batch`: renders every readable text file in the input directory
    /// to the output directory, one image per file.
    ///
    /// Non-text/unreadable files are skipped (not fatal), so a mixed folder still
    /// produces images for the code in it; the summary reports how many were skipped.
    /// `--recursive` walks nested folders and preserves their relative paths under the
    /// output directory. `--include-ext` / `--exclude-ext` filter regular files by
    /// extension before loading, which keeps known non-code assets out of skipped counts.
    /// `--dry-run` still scans and decodes inputs but skips image/sidecar writes, so a
    /// docs job can preflight a batch cheaply.
    /// `--manifest` writes the successful/planned output list as a JSON artifact with
    /// relative input/output paths and rendered dimensions when available.
    /// `--fail-on-empty` turns an empty discovery/preflight into a failing CLI exit.
    /// `--fail-on-skipped` preserves successful renders but converts any skipped file
    /// into a failing CLI exit for strict CI/docs pipelines.
    /// `--skipped-report` writes a local JSON report before any strict failure is
    /// thrown. Each file goes through the same render-and-write path as `vitrine
    /// render`, so a batched image is pixel-identical to rendering that file alone
    /// with the same options. `directoryLister` is injected so top-level discovery is
    /// unit-testable without a real directory tree. The implementation delegates to
    /// the batch operation while preserving the stable renderer facade used by the
    /// executable and tests.
    @discardableResult
    static func runBatch(
        _ options: CLIOptions,
        fileLoader: (URL) throws -> FileInputLoader.LoadedFile = {
            try FileInputLoader.load(from: $0)
        },
        directoryLister: (URL) throws -> [URL] = {
            try FileManager.default.contentsOfDirectory(
                at: $0, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles])
        }
    ) throws -> String {
        try CLIBatchRenderer.run(
            options, fileLoader: fileLoader, directoryLister: directoryLister)
    }
    /// Loads code input and applies `--lines`. An explicit `--language` overrides the
    /// inferred one; otherwise the loader's inference wins, exactly as the editor does.
    static func loadCode(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)?,
        pasteboard: NSPasteboard
    ) throws -> (FileInputLoader.LoadedFile, Language) {
        let loaded = try loadInput(options, fileLoader: fileLoader, pasteboard: pasteboard)
        let language = options.language ?? loaded.language
        if options.sourceLines != nil, language == .terminal {
            throw CLIError.incompatibleOptions("--lines does not apply to terminal output.")
        }
        let sliced = try CLISourceLines.slice(loaded, to: options.sourceLines)
        if !options.openInEditor,
            sliced.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            let sourcePath: String
            if options.readStdin {
                sourcePath = stdinPath
            } else if options.clipboardPath {
                sourcePath = loaded.filename.isEmpty ? clipboardPathLabel : loaded.filename
            } else if options.gitDiffSource != nil {
                sourcePath = loaded.filename.isEmpty ? "git diff" : loaded.filename
            } else {
                sourcePath = options.inputPath
            }
            throw CLIError.inputEmpty(path: sourcePath)
        }
        return (sliced, language)
    }

    /// Loads a generated Git diff, stdin, clipboard temp path, or an input file and
    /// translates every low-level failure into the matching stable `CLIError`.
    private static func loadInput(
        _ options: CLIOptions,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)?,
        pasteboard: NSPasteboard
    ) throws -> FileInputLoader.LoadedFile {
        let allowTerminalNULPadding = options.language == .terminal
        if let source = options.gitDiffSource {
            do {
                return try GitDiffInputLoader.load(
                    source: source, paths: options.gitDiffPaths,
                    contextLines: options.gitDiffContextLines)
            } catch GitDiffInputLoader.LoadError.emptyDiff {
                throw CLIError.gitDiffEmpty
            } catch GitDiffInputLoader.LoadError.tooLarge {
                throw CLIError.gitDiffTooLarge
            } catch GitDiffInputLoader.LoadError.invalidContextLines(let value) {
                throw CLIError.invalidValue(flag: "--git-context", value: String(value))
            } catch {
                throw CLIError.gitDiffFailed
            }
        }
        // `--stdin`: read the piped source (the shell integration feeds captured
        // terminal output here). A user-supplied stdin name is only a hint: it is
        // never read from disk, but it lets extension-based inference match file input.
        if options.readStdin {
            let data = try readBoundedStandardInput {
                try FileHandle.standardInput.read(upToCount: $0)
            }
            do {
                return try FileInputLoader.decode(
                    data: data, filename: options.stdinFilename ?? "",
                    allowTerminalNULPadding: allowTerminalNULPadding)
            } catch FileInputLoader.LoadError.binaryFile {
                throw CLIError.inputNotText(path: stdinPath)
            } catch FileInputLoader.LoadError.tooLarge {
                throw CLIError.inputTooLarge(path: stdinPath)
            } catch {
                throw CLIError.inputUnreadable(path: stdinPath)
            }
        }
        if options.clipboardPath {
            if let fileLoader {
                let inputURL = try CLIClipboardPath.resolve(pasteboard: pasteboard)
                do {
                    return try fileLoader(inputURL)
                } catch FileInputLoader.LoadError.binaryFile {
                    throw CLIError.inputNotText(path: inputURL.path)
                } catch FileInputLoader.LoadError.tooLarge {
                    throw CLIError.inputTooLarge(path: inputURL.path)
                } catch {
                    throw CLIError.inputUnreadable(path: inputURL.path)
                }
            }
            let (path, data) = try CLIClipboardPath.load(pasteboard: pasteboard)
            do {
                return try FileInputLoader.decode(
                    data: data,
                    filename: URL(fileURLWithPath: path).lastPathComponent,
                    allowTerminalNULPadding: allowTerminalNULPadding)
            } catch FileInputLoader.LoadError.binaryFile {
                throw CLIError.inputNotText(path: path)
            } catch FileInputLoader.LoadError.tooLarge {
                throw CLIError.inputTooLarge(path: path)
            } catch {
                throw CLIError.inputUnreadable(path: path)
            }
        }
        let inputURL = URL(fileURLWithPath: options.inputPath)
        do {
            if let fileLoader {
                return try fileLoader(inputURL)
            }
            return try FileInputLoader.load(
                from: inputURL, allowTerminalNULPadding: allowTerminalNULPadding)
        } catch FileInputLoader.LoadError.binaryFile {
            throw CLIError.inputNotText(path: options.inputPath)
        } catch FileInputLoader.LoadError.tooLarge {
            throw CLIError.inputTooLarge(path: options.inputPath)
        } catch {
            // `.unreadable` and any unexpected error surface as an unreadable input;
            // the CLI never leaks a raw error string.
            throw CLIError.inputUnreadable(path: options.inputPath)
        }
    }

    private static let stdinPath = "<stdin>"
    private static let clipboardPathLabel = "<clipboard-path>"

    /// Reads standard input in chunks and stops one byte past the shared source limit, so
    /// an endless pipe (`yes | vitrine render --stdin`) fails fast instead of exhausting
    /// memory. `read` returns at most the requested count, or nil/empty at end of input.
    static func readBoundedStandardInput(
        limit: Int = FileInputLoader.maximumByteCount,
        read: (Int) throws -> Data?
    ) throws -> Data {
        var data = Data()
        do {
            while data.count <= limit {
                guard let chunk = try read(min(64 * 1024, limit + 1 - data.count)),
                    !chunk.isEmpty
                else { break }
                data.append(chunk)
            }
        } catch {
            throw CLIError.inputUnreadable(path: stdinPath)
        }
        guard data.count <= limit else { throw CLIError.inputTooLarge(path: stdinPath) }
        return data
    }

}
