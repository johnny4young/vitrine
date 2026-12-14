import Foundation
import VitrineDomain
import VitrineRendering

/// Mutable state for one CLI invocation. It owns token consumption and records
/// syntactically valid flag values; semantic compatibility is resolved separately.
struct CLIArgumentParser {
    var remaining: ArraySlice<String>
    let mode: CLIOptions.Command

    var inputPath: String?
    var imageInputPath: String?
    var outputPath: String?
    var quiet = false
    var jsonOutput = false
    var themeID: String?
    var languageID: String?
    var presetID: String?
    var multiSizePresetIDs: Set<String> = []
    var focalPoint: CGPoint?
    var presetFocalPoints: [String: CGPoint] = [:]
    var stylePresetID: String?
    var recipePath: String?
    var canvasSize: CGSize?
    var scale: Int?
    var fontName: String?
    var fontLigatures: Bool?
    var fontSize: Double?
    var padding: Double?
    var paddingMode: PaddingMode?
    var cornerRadius: Double?
    var shadowRadius: Double?
    var shadowMode: ShadowMode?
    var terminalColumns: Int?
    var terminalPalette: TerminalPaletteMode?
    var terminalCursor: TerminalCursorStyle?
    var terminalCropRows: ClosedRange<Int>?
    var terminalCropColumns: ClosedRange<Int>?
    var wrapColumns: Int?
    var formatCode = false
    var explicitFormat: ExportFormat?
    var profile: ColorProfile?
    var transparent = false
    var background: BackgroundStyle?
    var backgroundImagePath: String?
    var backgroundImageFit: BackgroundFit?
    var backgroundImageBlur: Double?
    var backgroundImageDimming: Double?
    var gradientBackgroundRequested = false
    var solidBackgroundRequested = false
    var customGradientColors: [RGBAColor]?
    var customGradientAngle: Double?
    var mesh: MeshBackground?
    var watermarkText: String?
    var watermarkLogoPath: String?
    var watermarkColor: RGBAColor?
    var watermarkPosition: CLIOptions.WatermarkPosition?
    var watermarkX: Double?
    var watermarkY: Double?
    var annotations = CLIAnnotationArguments()
    var imageFrame: CLIOptions.ImageFrameOption?
    var frameAppearance: CLIOptions.ImageFrameAppearance?
    var noOverwrite = false
    var windowTitle: String?
    var metadataFilename: String?
    var stdinFilename: String?
    var metadataTitle: String?
    var metadataCaption: String?
    var altText: SnapshotAltText?
    var showLanguageBadge: Bool?
    var showLineNumbers: Bool?
    var showChrome: Bool?
    var showShadow: Bool?
    var sourceLines: ClosedRange<Int>?
    var highlightedLineRanges: [ClosedRange<Int>]?
    var redactedLineRanges: [ClosedRange<Int>]?
    var redactSecrets = false
    var redactionCover: RedactionCover?
    var focusHighlightedLines: Bool?
    var otherLines: OtherLinesMode?
    var diffDecorations: Bool?
    var showDiffStats: Bool?
    var diffContextLines: Int?
    var diffView: DiffViewMode?
    var diffWordMarks: Bool?
    var diffHunks: [Int]?
    var diffLineNumbers: DiffLineNumbers?
    var recursiveBatch = false
    var failOnSkipped = false
    var failOnEmpty = false
    var skippedReportPath: String?
    var batchManifestPath: String?
    var dryRunBatch = false
    var batchIncludeExtensions: Set<String> = []
    var batchExcludeExtensions: Set<String> = []
    var readStdin = false
    var clipboardPath = false
    var gitDiffSource: GitDiffInputLoader.Source?
    var gitDiffPaths: [String] = []
    var gitDiffContextLines: Int?
    var copyToClipboard = false
    var concealClipboard = false
    var openInEditor = false
    var textSidecar = false
    var markdownSidecar = false
    var htmlSidecar = false
    var stepInputPaths: [String] = []
    var stepDurations: [Double] = []
    var stepTransition: CodeStepTransitionStyle?
    var castInputPath: String?
    var castIdleLimit: Double?
    var seenOptionIDs: Set<CLIOptionID> = []

    init(_ arguments: [String]) throws {
        let remaining = ArraySlice(arguments)

        guard let command = remaining.first else { throw CLIError.helpRequested }
        if command == "--help" || command == "-h" { throw CLIError.helpRequested }

        guard let mode = CLIArgumentSchema.command(named: command) else {
            throw CLIError.unknownCommand(command)
        }

        self.remaining = remaining.dropFirst()
        self.mode = mode
    }

    mutating func parse() throws -> CLIOptions {
        try parseTokens()
        return try resolvedOptions()
    }

    /// Pops the value that must follow a `--flag`, or throws if it is absent.
    mutating func value(for flag: String) throws -> String {
        guard let next = remaining.first else { throw CLIError.missingValue(flag: flag) }
        remaining = remaining.dropFirst()
        return next
    }

    mutating func parseTokens() throws {
        while let token = remaining.first {
            remaining = remaining.dropFirst()
            if token.hasPrefix("-") {
                guard let definition = CLIArgumentSchema.option(named: token) else {
                    throw CLIError.unknownFlag(token)
                }
                if mode == .terminalCapture, !definition.terminalCaptureAllowed {
                    throw CLIError.unknownFlag(token)
                }
                let rawValue = try parsedValue(for: definition, token: token)
                seenOptionIDs.insert(definition.id)
                try apply(definition.id, rawValue: rawValue, token: token)
            } else if mode == .steps {
                // Every positional is one step, in playing order.
                stepInputPaths.append(token)
                inputPath = inputPath ?? token
            } else {
                // The first non-flag token is the input path; a second positional is
                // unexpected and rejected so a stray argument is not silently ignored.
                guard inputPath == nil else { throw CLIError.unexpectedArgument(token) }
                inputPath = token
            }
        }
    }

    private mutating func parsedValue(
        for definition: CLIOptionDefinition,
        token: String
    ) throws -> String? {
        switch definition.arity {
        case .flag: nil
        case .value: try value(for: token)
        }
    }

    private mutating func apply(
        _ option: CLIOptionID,
        rawValue: String?,
        token: String
    ) throws {
        // Value arity is enforced before dispatch from the schema. Keeping the local
        // fallback non-optional makes each resolver call concise without introducing a
        // second list of which cases consume values.
        let value = rawValue ?? ""
        switch option {
        case .help:
            throw CLIError.helpRequested
        case .out:
            outputPath = value
        case .image:
            imageInputPath = value
        case .quiet:
            quiet = true
        case .json:
            jsonOutput = true
        case .theme:
            themeID = try resolveTheme(value)
        case .language:
            languageID = try resolveLanguage(value)
        case .preset:
            presetID = try resolvePreset(value)
        case .presets:
            multiSizePresetIDs.formUnion(try resolvePresetList(value, flag: token))
        case .focalPoint:
            let focal = try resolveFocalPoint(value, flag: token)
            if let presetID = focal.presetID {
                presetFocalPoints[presetID] = focal.point
            } else {
                focalPoint = focal.point
            }
        case .stylePreset:
            stylePresetID = try resolveStylePreset(value)
        case .recipe:
            recipePath = value
        case .canvasSize:
            canvasSize = try resolveCanvasSize(value, flag: token)
        case .scale:
            scale = try resolveScale(value, flag: token)
        case .font:
            fontName = try resolveFont(value)
        case .fontLigatures:
            fontLigatures = true
        case .noFontLigatures:
            fontLigatures = false
        case .fontSize:
            fontSize = try resolveFontSize(value, flag: token)
        case .padding:
            padding = try resolvePadding(value, flag: token)
        case .paddingMode:
            paddingMode = try resolvePaddingMode(value, flag: token)
        case .cornerRadius:
            cornerRadius = try resolveCornerRadius(value, flag: token)
        case .shadowRadius:
            shadowRadius = try resolveShadowRadius(value, flag: token)
        case .shadowMode:
            shadowMode = try resolveShadowMode(value, flag: token)
        case .otherLines:
            otherLines = try resolveOtherLines(value, flag: token)
        case .terminalWidth:
            terminalColumns = try resolveColumns(value, flag: token)
        case .terminalPalette:
            terminalPalette = try resolveTerminalPalette(value, flag: token)
        case .terminalCursor:
            terminalCursor = try resolveTerminalCursor(value, flag: token)
        case .terminalCropRows:
            terminalCropRows = try resolveCropRange(value, flag: token)
        case .terminalCropColumns:
            terminalCropColumns = try resolveCropRange(value, flag: token)
        case .wrapColumns:
            wrapColumns = try resolveWrapColumns(value, flag: token)
        case .formatCode:
            formatCode = true
        case .format:
            explicitFormat = try resolveFormat(value)
        case .profile:
            profile = try resolveProfile(value)
        case .transparent:
            transparent = true
        case .background:
            background = .gradient(try resolveBackground(value))
            gradientBackgroundRequested = true
        case .backgroundColor:
            background = .solid(try resolveBackgroundColor(value))
            solidBackgroundRequested = true
        case .backgroundGradient:
            customGradientColors = try resolveCustomGradientColors(value)
        case .backgroundAngle:
            customGradientAngle = try resolveBackgroundAngle(value)
        case .backgroundMesh:
            mesh = try resolveMesh(value)
        case .backgroundImage:
            backgroundImagePath = value
        case .backgroundFit:
            backgroundImageFit = try resolveBackgroundFit(value)
        case .backgroundBlur:
            backgroundImageBlur = try resolveBackgroundBlur(value, flag: token)
        case .backgroundDimming:
            backgroundImageDimming = try resolveBackgroundDimming(value, flag: token)
        case .watermark:
            watermarkText = try resolveWatermarkText(value)
        case .watermarkLogo:
            watermarkLogoPath = value
        case .watermarkColor:
            watermarkColor = try resolveWatermarkColor(value)
        case .watermarkPosition:
            watermarkPosition = try resolveWatermarkPosition(value)
        case .watermarkX:
            watermarkX = try resolveNormalizedCoordinate(value, flag: token)
        case .watermarkY:
            watermarkY = try resolveNormalizedCoordinate(value, flag: token)
        case .callout:
            annotations.calloutText = try resolveCalloutText(value)
        case .calloutX:
            annotations.callout.x = try resolveNormalizedCoordinate(value, flag: token)
        case .calloutY:
            annotations.callout.y = try resolveNormalizedCoordinate(value, flag: token)
        case .calloutColor:
            annotations.callout.color = try resolveCalloutColor(value)
        case .calloutSize:
            annotations.callout.size = try resolveCalloutSize(value)
        case .counter:
            annotations.counterNumber = try resolveCounterNumber(value)
        case .counterX:
            annotations.counter.x = try resolveNormalizedCoordinate(value, flag: token)
        case .counterY:
            annotations.counter.y = try resolveNormalizedCoordinate(value, flag: token)
        case .counterColor:
            annotations.counter.color = try resolveHexColor(value, flag: token)
        case .counterSize:
            annotations.counter.size = try resolveAnnotationSize(value, flag: token)
        case .counterLabel:
            annotations.counterLabel = try resolveCounterLabel(value, flag: token)
        case .arrow:
            annotations.arrows.points.append(try resolveNormalizedSegment(value, flag: token))
        case .arrowColor:
            annotations.arrows.color = try resolveHexColor(value, flag: token)
        case .arrowSize:
            annotations.arrows.size = try resolveAnnotationSize(value, flag: token)
        case .line:
            annotations.lines.points.append(try resolveNormalizedSegment(value, flag: token))
        case .lineColor:
            annotations.lines.color = try resolveHexColor(value, flag: token)
        case .lineSize:
            annotations.lines.size = try resolveAnnotationSize(value, flag: token)
        case .rectangle:
            annotations.rectangles.points.append(try resolveNormalizedRegion(value, flag: token))
        case .rectangleColor:
            annotations.rectangles.color = try resolveHexColor(value, flag: token)
        case .rectangleSize:
            annotations.rectangles.size = try resolveAnnotationSize(value, flag: token)
        case .highlighter:
            annotations.highlighters.points.append(try resolveNormalizedRegion(value, flag: token))
        case .highlighterColor:
            annotations.highlighters.color = try resolveHexColor(value, flag: token)
        case .blurBox:
            annotations.blurBoxes.points.append(try resolveNormalizedRegion(value, flag: token))
        case .frame:
            imageFrame = try resolveImageFrame(value)
        case .frameAppearance:
            frameAppearance = try resolveFrameAppearance(value)
        case .noOverwrite:
            noOverwrite = true
        case .windowTitle:
            windowTitle = value
        case .filename:
            metadataFilename = value
        case .stdinName:
            stdinFilename = value
        case .title:
            metadataTitle = value
        case .altText:
            do { altText = try SnapshotAltText.normalized(value) } catch {
                throw CLIError.invalidValue(
                    flag: token, value: "alternative text exceeds 1024 characters")
            }
        case .caption:
            metadataCaption = value
        case .languageBadge:
            showLanguageBadge = true
        case .noLanguageBadge:
            showLanguageBadge = false
        case .lineNumbers:
            showLineNumbers = true
        case .noLineNumbers:
            showLineNumbers = false
        case .chrome:
            showChrome = token == "--chrome"
        case .shadow:
            showShadow = token == "--shadow"
        case .lines:
            sourceLines = try resolveSourceLines(value, flag: token)
        case .highlightLines:
            highlightedLineRanges = try resolveLineRanges(value, flag: token)
        case .redactLines:
            redactedLineRanges = try resolveLineRanges(value, flag: token)
        case .redactSecrets:
            redactSecrets = true
        case .redactionCover:
            redactionCover = try resolveRedactionCover(value, flag: token)
        case .focusLines:
            focusHighlightedLines = token == "--focus-lines"
        case .diffBands:
            diffDecorations = token == "--diff-bands"
        case .diffStats:
            showDiffStats = token == "--diff-stats"
        case .diffContext:
            diffContextLines = try resolveDiffContextLines(value, flag: token)
        case .diffView:
            diffView = try resolveDiffView(value, flag: token)
        case .diffWordMarks:
            diffWordMarks = token == "--diff-word-marks"
        case .diffHunks:
            diffHunks = try resolveDiffHunks(value, flag: token)
        case .diffLineNumbers:
            diffLineNumbers = try resolveDiffLineNumbers(value, flag: token)
        case .recursive:
            recursiveBatch = true
        case .failOnSkipped:
            failOnSkipped = true
        case .failOnEmpty:
            failOnEmpty = true
        case .skippedReport:
            skippedReportPath = value
        case .manifest:
            batchManifestPath = value
        case .dryRun:
            dryRunBatch = true
        case .includeExt:
            batchIncludeExtensions.formUnion(try resolveExtensionList(value, flag: token))
        case .excludeExt:
            batchExcludeExtensions.formUnion(try resolveExtensionList(value, flag: token))
        case .stdin:
            readStdin = true
        case .gitDiff:
            if let gitDiffSource {
                let message =
                    if case .staged = gitDiffSource {
                        "Cannot combine --git-diff with --git-staged."
                    } else {
                        "--git-diff may be provided only once."
                    }
                throw CLIError.incompatibleOptions(message)
            }
            gitDiffSource = .revision(try resolveGitDiffRange(value, flag: token))
        case .gitStaged:
            if let gitDiffSource {
                let message =
                    if case .revision = gitDiffSource {
                        "Cannot combine --git-staged with --git-diff."
                    } else {
                        "--git-staged may be provided only once."
                    }
                throw CLIError.incompatibleOptions(message)
            }
            gitDiffSource = .staged
        case .gitPath:
            gitDiffPaths.append(try resolveGitPath(value, flag: token))
        case .gitContext:
            gitDiffContextLines = try resolveGitContextLines(value, flag: token)
        case .concealClipboard:
            concealClipboard = true
        case .clipboardPath:
            clipboardPath = true
        case .copy:
            copyToClipboard = true
        case .edit:
            openInEditor = true
        case .textSidecar:
            textSidecar = true
        case .markdownSidecar:
            markdownSidecar = true
        case .htmlSidecar:
            htmlSidecar = true
        case .stepDuration:
            stepDurations.append(try resolveStepDuration(value, flag: token))
        case .transition:
            guard let style = CodeStepTransitionStyle(rawValue: value.lowercased()) else {
                throw CLIError.invalidValue(flag: token, value: value)
            }
            stepTransition = style
        case .cast:
            guard !value.isEmpty else { throw CLIError.invalidValue(flag: token, value: value) }
            castInputPath = value
        case .idleLimit:
            castIdleLimit = try resolveCastIdleLimit(value, flag: token)
        case .sidecars:
            let sidecars = try resolveSidecars(value, flag: token)
            textSidecar = textSidecar || sidecars.text
            markdownSidecar = markdownSidecar || sidecars.markdown
            htmlSidecar = htmlSidecar || sidecars.html
        }
    }
}
