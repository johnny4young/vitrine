import Foundation
import VitrineDomain
import VitrineRendering

extension CLIArgumentParser {
    /// Validates option combinations and materializes the immutable command contract.
    mutating func resolvedOptions() throws -> CLIOptions {
        let recipe = try recipePath.map(CLIRecipeLoader.load(path:))
        try validateOptionCombinations(recipe: recipe)
        return try materializeOptions(recipe: recipe)
    }

    /// Keeps the compatibility matrix separate from immutable option construction.
    /// Besides making each responsibility reviewable, this bounds the stack frame
    /// the Swift backend must instrument in sanitizer builds.
    private mutating func validateOptionCombinations(recipe: WorkspaceRecipe?) throws {
        if mode == .terminalCapture, !copyToClipboard, !openInEditor {
            throw CLIError.missingRequired("--copy or --edit")
        }
        try CLIArgumentSchema.validateAvailability(
            command: mode, seen: seenOptionIDs, group: .terminalCaptureOnly)
        try CLIArgumentSchema.validateAvailability(
            command: mode, seen: seenOptionIDs, group: .stepsOnly)
        if mode == .steps { try validateSteps() }
        if clipboardPath, let inputPath {
            throw CLIError.incompatibleOptions(
                "Cannot combine --clipboard-path with input file \"\(inputPath)\".")
        }
        if clipboardPath, readStdin || gitDiffSource != nil || imageInputPath != nil {
            throw CLIError.incompatibleOptions(
                "Cannot combine --clipboard-path with another input source.")
        }

        // Alternate source controls, image-input controls, `--copy`, and `--edit` are
        // render/multi-size-only (a batch needs a real input folder).
        if mode == .batch,
            readStdin || gitDiffSource != nil || !gitDiffPaths.isEmpty
                || gitDiffContextLines != nil || imageInputPath != nil
                || stdinFilename != nil || copyToClipboard
                || openInEditor || imageFrame != nil || frameAppearance != nil
        {
            let flag: String
            if readStdin {
                flag = "--stdin"
            } else if let gitDiffSource {
                flag = if case .staged = gitDiffSource { "--git-staged" } else { "--git-diff" }
            } else if !gitDiffPaths.isEmpty {
                flag = "--git-path"
            } else if gitDiffContextLines != nil {
                flag = "--git-context"
            } else if imageInputPath != nil {
                flag = "--image"
            } else if stdinFilename != nil {
                flag = "--stdin-name"
            } else if copyToClipboard {
                flag = "--copy"
            } else if openInEditor {
                flag = "--edit"
            } else if imageFrame != nil {
                flag = "--frame"
            } else {
                flag = "--frame-appearance"
            }
            throw CLIError.unknownFlag(flag)
        }
        if stdinFilename != nil, !readStdin {
            throw CLIError.incompatibleOptions("--stdin-name requires --stdin.")
        }
        if !gitDiffPaths.isEmpty, gitDiffSource == nil {
            throw CLIError.incompatibleOptions("--git-path requires --git-diff or --git-staged.")
        }
        if gitDiffContextLines != nil, gitDiffSource == nil {
            throw CLIError.incompatibleOptions(
                "--git-context requires --git-diff or --git-staged.")
        }
        try CLIArgumentSchema.validateAvailability(
            command: mode, seen: seenOptionIDs, group: .multiSizeOnly)
        if mode == .multiSize {
            if presetID != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine multi-size with --preset; use --presets.")
            }
            if recipe?.output.destinationPresetID != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot use a recipe destination preset with multi-size; use --presets."
                )
            }
            if canvasSize != nil || scale != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine multi-size with --canvas-size or --scale; destination presets pin their dimensions."
                )
            }
            if recipe?.output.canvasSize != nil || recipe?.output.scale != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot use recipe canvas-size or scale defaults with multi-size; destination presets pin their dimensions."
                )
            }
            if imageInputPath != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine multi-size with --image; use a code or stdin source.")
            }
            if copyToClipboard || openInEditor {
                throw CLIError.incompatibleOptions(
                    "Cannot combine multi-size with --copy or --edit.")
            }
        }
        if concealClipboard, !copyToClipboard {
            throw CLIError.incompatibleOptions("--conceal-clipboard requires --copy.")
        }
        // The clipboard always receives a PNG; another format only applies to a file.
        if copyToClipboard, outputPath == nil, let explicitFormat, explicitFormat != .png {
            throw CLIError.incompatibleOptions(
                "--copy always copies a PNG; --format \(explicitFormat.rawValue) requires --out.")
        }
        if quiet, jsonOutput {
            throw CLIError.incompatibleOptions("Cannot combine --quiet with --json.")
        }
        if gradientBackgroundRequested, solidBackgroundRequested {
            throw CLIError.incompatibleOptions(
                "Cannot combine --background with --background-color.")
        }
        if customGradientColors != nil, gradientBackgroundRequested || solidBackgroundRequested {
            throw CLIError.incompatibleOptions(
                "Cannot combine --background-gradient with --background or --background-color.")
        }
        if transparent, background != nil {
            throw CLIError.incompatibleOptions(
                "Cannot combine --transparent with --background or --background-color.")
        }
        if transparent, customGradientColors != nil {
            throw CLIError.incompatibleOptions(
                "Cannot combine --transparent with --background-gradient.")
        }
        if customGradientColors == nil, customGradientAngle != nil {
            throw CLIError.incompatibleOptions(
                "--background-angle requires --background-gradient.")
        }
        if backgroundImagePath != nil,
            transparent || background != nil || customGradientColors != nil
        {
            throw CLIError.incompatibleOptions(
                "Cannot combine --background-image with another background option.")
        }
        if backgroundImagePath == nil {
            if backgroundImageFit != nil {
                throw CLIError.incompatibleOptions("--background-fit requires --background-image.")
            }
            if backgroundImageBlur != nil {
                throw CLIError.incompatibleOptions("--background-blur requires --background-image.")
            }
            if backgroundImageDimming != nil {
                throw CLIError.incompatibleOptions(
                    "--background-dimming requires --background-image.")
            }
        }
        if mesh != nil,
            transparent || background != nil || customGradientColors != nil
                || backgroundImagePath != nil
        {
            throw CLIError.incompatibleOptions(
                "Cannot combine --background-mesh with another background option.")
        }
        if let mesh { background = .mesh(mesh) }
        if let customGradientColors {
            background = .customGradient(
                makeCustomGradient(colors: customGradientColors, angle: customGradientAngle))
        }
        let watermarkContentRequested = watermarkText != nil || watermarkLogoPath != nil
        if watermarkText == nil, watermarkColor != nil {
            throw CLIError.incompatibleOptions(
                "--watermark-color requires --watermark text.")
        }
        if !watermarkContentRequested, watermarkPosition != nil {
            throw CLIError.incompatibleOptions(
                "--watermark-position requires --watermark or --watermark-logo.")
        }
        if !watermarkContentRequested, watermarkX != nil || watermarkY != nil {
            throw CLIError.incompatibleOptions(
                "--watermark-x and --watermark-y require --watermark or --watermark-logo.")
        }
        if (watermarkX == nil) != (watermarkY == nil) {
            throw CLIError.incompatibleOptions(
                "--watermark-x and --watermark-y must be provided together.")
        }
        if watermarkPosition == .free, watermarkX == nil {
            throw CLIError.incompatibleOptions(
                "--watermark-position free requires --watermark-x and --watermark-y.")
        }
        if watermarkX != nil, watermarkPosition != .free {
            throw CLIError.incompatibleOptions(
                "--watermark-x and --watermark-y require --watermark-position free.")
        }
        try annotations.validate()
        if imageInputPath == nil, imageFrame != nil || frameAppearance != nil {
            throw CLIError.incompatibleOptions(
                "--frame and --frame-appearance require --image.")
        }
        if readStdin, let inputPath {
            throw CLIError.incompatibleOptions(
                "Cannot combine --stdin with input file \"\(inputPath)\".")
        }
        if imageInputPath != nil, let inputPath {
            throw CLIError.incompatibleOptions(
                "Cannot combine --image with input file \"\(inputPath)\".")
        }
        if imageInputPath != nil, readStdin {
            throw CLIError.incompatibleOptions("Cannot combine --image with --stdin.")
        }
        if gitDiffSource != nil, let inputPath {
            throw CLIError.incompatibleOptions(
                "Cannot combine a Git diff source with input file \"\(inputPath)\".")
        }
        if gitDiffSource != nil, readStdin {
            throw CLIError.incompatibleOptions("Cannot combine a Git diff source with --stdin.")
        }
        if gitDiffSource != nil, imageInputPath != nil {
            throw CLIError.incompatibleOptions("Cannot combine a Git diff source with --image.")
        }
        if sourceLines != nil {
            if mode == .batch || gitDiffSource != nil || openInEditor {
                throw CLIError.incompatibleOptions(
                    "--lines needs one source file or --stdin, and an image output.")
            }
            if languageID == Language.terminal.rawValue {
                throw CLIError.incompatibleOptions("--lines does not apply to terminal output.")
            }
            // Tidying moves lines, so the gutter and redacted rows would no longer match the file.
            if formatCode {
                throw CLIError.incompatibleOptions("Cannot combine --lines with --format-code.")
            }
            if let span = sourceLines,
                let outside = redactedLineRanges?.first(where: { !$0.overlaps(span) })
            {
                throw CLIError.incompatibleOptions(
                    "--redact-lines \(outside.lowerBound)-\(outside.upperBound) is outside --lines "
                        + "\(span.lowerBound)-\(span.upperBound); use file line numbers.")
            }
        }
        if gitDiffSource != nil, !openInEditor, diffDecorations == nil {
            diffDecorations = true
        }
        try CLIArgumentSchema.validateAvailability(
            command: mode, seen: seenOptionIDs, group: .batchOnly)
        let recipeHeaderRequested =
            recipe?.metadata.windowTitle != nil || recipe?.metadata.header.isEmpty == false
        let metadataHeaderRequested =
            recipeHeaderRequested || windowTitle != nil || metadataFilename != nil
            || metadataTitle != nil || metadataCaption != nil || showLanguageBadge != nil
        let styleOptionsRequested =
            recipe != nil || stylePresetID != nil || canvasSize != nil || background != nil
            || backgroundImagePath != nil || transparent || fontName != nil
            || fontLigatures != nil
            || fontSize != nil || padding != nil || paddingMode != nil
            || cornerRadius != nil || shadowRadius != nil || wrapColumns != nil
            || formatCode
            || watermarkContentRequested
            || annotations.hasContent
            || showLineNumbers != nil || showChrome != nil || showShadow != nil
            || shadowMode != nil
            || highlightedLineRanges != nil || redactedLineRanges != nil
            || redactSecrets || redactionCover != nil || focusHighlightedLines != nil
            || otherLines != nil
            || diffDecorations != nil
            || showDiffStats != nil || diffContextLines != nil || diffView != nil
            || diffWordMarks != nil || diffHunks != nil || diffLineNumbers != nil

        // A blur box is placed on the whole canvas, so a crop would slide content out from under it.
        if terminalCrop != nil, !annotations.blurBoxes.points.isEmpty {
            throw CLIError.incompatibleOptions(
                "Cannot combine --blur-box with --terminal-crop-rows or --terminal-crop-columns.")
        }

        if imageInputPath != nil {
            if openInEditor {
                throw CLIError.incompatibleOptions("Cannot combine --image with --edit.")
            }
            let codeOnlyOptionsRequested =
                themeID != nil || languageID != nil || fontName != nil || fontLigatures != nil
                || fontSize != nil || terminalColumns != nil || wrapColumns != nil || formatCode
                || terminalPalette != nil || terminalCursor != nil || terminalCrop != nil
                || metadataFilename != nil || metadataTitle != nil
                || metadataCaption != nil || showLanguageBadge != nil || showLineNumbers != nil
                || showChrome != nil || highlightedLineRanges != nil || redactedLineRanges != nil
                || redactSecrets || redactionCover != nil || focusHighlightedLines != nil
                || otherLines != nil
                || diffDecorations != nil
                || showDiffStats != nil || diffContextLines != nil || diffView != nil
                || diffWordMarks != nil || diffHunks != nil || diffLineNumbers != nil
                || textSidecar || markdownSidecar || htmlSidecar || sourceLines != nil
            if codeOnlyOptionsRequested {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --image with code-only or sidecar options.")
            }
            if frameAppearance != nil,
                imageFrame == nil || imageFrame == CLIOptions.ImageFrameOption.none
            {
                throw CLIError.incompatibleOptions(
                    "--frame-appearance requires --frame with a framed image.")
            }
            if windowTitle != nil, imageFrame?.supportsWindowTitle != true {
                throw CLIError.incompatibleOptions(
                    "--window-title with --image requires --frame macos-window or browser.")
            }
        }

        if openInEditor, seenOptionIDs.contains(.altText) {
            throw CLIError.incompatibleOptions(
                "Cannot combine --edit with --alt-text; editor handoff carries text and language only."
            )
        }
        // `--edit` hands the source to the running editor instead of rendering, so it
        // produces no image: pairing it with `--copy` or `--out` would be ambiguous.
        if openInEditor {
            if copyToClipboard {
                throw CLIError.incompatibleOptions("Cannot combine --edit with --copy.")
            }
            if outputPath != nil {
                throw CLIError.incompatibleOptions("Cannot combine --edit with --out.")
            }
            if textSidecar {
                throw CLIError.incompatibleOptions("Cannot combine --edit with --text-sidecar.")
            }
            if markdownSidecar {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --markdown-sidecar.")
            }
            if htmlSidecar {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --html-sidecar.")
            }
            if metadataHeaderRequested {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with metadata header options.")
            }
            if wrapColumns != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --wrap-columns.")
            }
            if terminalPalette != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --terminal-palette.")
            }
            if terminalCursor != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --terminal-cursor.")
            }
            if terminalCrop != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with --terminal-crop-rows or --terminal-crop-columns.")
            }
            if styleOptionsRequested || themeID != nil {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with render-only style options.")
            }
            // The handoff carries text, language, and terminal width only.
            if presetID != nil || scale != nil || explicitFormat != nil || profile != nil
                || noOverwrite
            {
                throw CLIError.incompatibleOptions(
                    "Cannot combine --edit with render-only output options.")
            }
        }
        // A sidecar sits next to a written image, so it needs an `--out` path —
        // a clipboard-only copy (`--copy` with no `--out`) has no file to accompany.
        if textSidecar, outputPath == nil {
            throw CLIError.incompatibleOptions(
                "--text-sidecar needs an --out path to write beside.")
        }
        if markdownSidecar, outputPath == nil {
            throw CLIError.incompatibleOptions(
                "--markdown-sidecar needs an --out path to write beside.")
        }
        if htmlSidecar, outputPath == nil {
            throw CLIError.incompatibleOptions(
                "--html-sidecar needs an --out path to write beside.")
        }
    }

    /// `steps` takes two or more code files and writes one video, so every other source,
    /// output and one-state cover is refused before any file is read.
    private mutating func validateSteps() throws {
        try CLIArgumentSchema.validateStepsOptions(seen: seenOptionIDs)
        if let outputPath, stepVideoFormat(forOutput: outputPath) == nil {
            throw CLIError.incompatibleOptions(
                "steps writes a video: --out must end in .mp4 or .gif.")
        }
        if castInputPath != nil {
            guard stepInputPaths.isEmpty else {
                throw CLIError.incompatibleOptions("Cannot combine --cast with step input files.")
            }
            if !stepDurations.isEmpty {
                throw CLIError.incompatibleOptions("Cannot combine --cast with --step-duration.")
            }
            if stepTransition != nil {
                throw CLIError.incompatibleOptions("Cannot combine --cast with --transition.")
            }
            if let languageID, languageID != Language.terminal.rawValue {
                throw CLIError.incompatibleOptions("Cannot combine --cast with --language.")
            }
            if formatCode {
                throw CLIError.incompatibleOptions("Cannot combine --cast with --format-code.")
            }
            return
        }
        if castIdleLimit != nil {
            throw CLIError.incompatibleOptions("--idle-limit requires --cast.")
        }
        let limit = CodeStepTimeline.stepLimit
        guard stepInputPaths.count >= 2 else {
            throw CLIError.incompatibleOptions(
                "steps needs at least two step files, one per step in order.")
        }
        guard stepInputPaths.count <= limit else {
            throw CLIError.incompatibleOptions(
                "steps takes at most \(limit) step files; got \(stepInputPaths.count).")
        }
        if languageID == Language.terminal.rawValue {
            throw CLIError.incompatibleOptions("steps does not animate terminal output.")
        }
        // One value holds every step alike; otherwise each step needs its own.
        if stepDurations.count == 1 {
            stepDurations = Array(repeating: stepDurations[0], count: stepInputPaths.count)
        } else if !stepDurations.isEmpty, stepDurations.count != stepInputPaths.count {
            throw CLIError.incompatibleOptions(
                "--step-duration was given \(stepDurations.count) times for "
                    + "\(stepInputPaths.count) steps; give it once, or once per step.")
        }
    }

    private func stepVideoFormat(forOutput path: String) -> CodeStepVideoFormat? {
        CodeStepVideoFormat(rawValue: URL(fileURLWithPath: path).pathExtension.lowercased())
    }

    /// Resolves recipe fallbacks and constructs the value returned to the renderer.
    /// All invalid combinations have already been rejected by the validation pass.
    private func materializeOptions(recipe: WorkspaceRecipe?) throws -> CLIOptions {
        let resolvedPresetID = presetID ?? recipe?.output.destinationPresetID
        let resolvedCanvasSize = canvasSize ?? recipe?.output.canvasSize?.cgSize
        let resolvedScale = scale ?? recipe?.output.scale
        let resolvedProfile = profile ?? recipe?.output.colorProfile ?? .fallback
        let resolvedLanguageBadge =
            showLanguageBadge ?? recipe?.metadata.header.showLanguageBadge ?? false

        // Input is a code file, local image, stdin, or a generated local Git diff;
        // output is required unless copying or handing the source to the editor.
        let resolvedInput: String
        if let imageInputPath {
            resolvedInput = imageInputPath
        } else if let castInputPath {
            resolvedInput = castInputPath
        } else if readStdin || clipboardPath || gitDiffSource != nil {
            resolvedInput = ""
        } else {
            guard let inputPath else {
                throw CLIError.missingRequired(mode == .batch ? "input folder" : "input file")
            }
            resolvedInput = inputPath
        }
        let resolvedOutput: String
        if copyToClipboard || openInEditor {
            resolvedOutput = outputPath ?? ""
        } else {
            guard let outputPath else {
                throw CLIError.missingRequired(
                    mode == .render || mode == .steps
                        ? "--out output path" : "--out output folder")
            }
            resolvedOutput = outputPath
        }

        if otherLines != nil, focusHighlightedLines != nil {
            throw CLIError.incompatibleOptions(
                "Cannot combine --other-lines with --focus-lines or --no-focus-lines.")
        }
        if shadowMode != nil, showShadow != nil {
            throw CLIError.incompatibleOptions(
                "Cannot combine --shadow-mode with --shadow or --no-shadow.")
        }
        if paddingMode == .balanced, !annotations.blurBoxes.points.isEmpty {
            throw CLIError.incompatibleOptions(
                "Cannot combine --padding-mode balanced with --blur-box.")
        }

        let resolvedFormat = try resolveFormat(
            explicitFormat, fallback: recipe?.output.format, command: mode,
            outputPath: resolvedOutput)
        // Raster files and copies carry it as their description; a PDF needs a sidecar, and a
        // batch keeps it in sidecars so unrelated files don't share one description.
        if seenOptionIDs.contains(.altText), !markdownSidecar, !htmlSidecar {
            if mode == .batch {
                throw CLIError.incompatibleOptions(
                    "--alt-text with batch requires --markdown-sidecar or --html-sidecar; one description cannot describe every file."
                )
            }
            if resolvedFormat == .pdf, !copyToClipboard {
                throw CLIError.incompatibleOptions(
                    mode == .render
                        ? "--alt-text with PDF output requires --copy, --markdown-sidecar or --html-sidecar; it is not drawn on the image."
                        : "--alt-text with PDF output requires --markdown-sidecar or --html-sidecar; it is not drawn on the image."
                )
            }
        }
        let watermarkFreePosition: CGPoint? =
            if let watermarkX, let watermarkY {
                CGPoint(x: watermarkX, y: watermarkY)
            } else {
                nil
            }
        let resolvedMultiSizePresetIDs =
            mode == .multiSize
            ? ExportPreset.all.filter {
                multiSizePresetIDs.isEmpty || multiSizePresetIDs.contains($0.id)
            }.map(\.id)
            : []
        if let unexported = presetFocalPoints.keys.sorted().first(where: {
            !resolvedMultiSizePresetIDs.contains($0)
        }) {
            throw CLIError.invalidValue(flag: "--focal-point", value: unexported)
        }
        // PDF pages are drawn centered and marks sit at fixed canvas positions, so neither crops.
        if focalPoint != nil || !presetFocalPoints.isEmpty {
            if resolvedFormat == .pdf {
                throw CLIError.incompatibleOptions("Cannot combine PDF output with --focal-point.")
            }
            if annotations.hasContent {
                throw CLIError.incompatibleOptions("Cannot combine annotations with --focal-point.")
            }
        }

        return CLIOptions(
            command: mode,
            quiet: quiet,
            jsonOutput: jsonOutput,
            inputKind: imageInputPath == nil ? .code : .image,
            inputPath: resolvedInput,
            outputPath: resolvedOutput,
            themeID: themeID,
            language:
                mode == .terminalCapture
                ? .terminal : languageID.flatMap(Language.init(rawValue:)),
            presetID: resolvedPresetID,
            multiSizePresetIDs: resolvedMultiSizePresetIDs,
            focalPoint: focalPoint,
            presetFocalPoints: presetFocalPoints,
            stylePresetID: stylePresetID,
            recipe: recipe,
            canvasSize: resolvedCanvasSize,
            scale: resolvedScale,
            fontName: fontName,
            fontLigatures: fontLigatures,
            fontSize: fontSize,
            padding: padding,
            paddingMode: paddingMode,
            cornerRadius: cornerRadius,
            shadowRadius: shadowRadius,
            terminalColumns: terminalColumns,
            terminalPalette: terminalPalette,
            terminalCursor: terminalCursor,
            terminalCrop: terminalCrop,
            wrapColumns: wrapColumns,
            formatCode: formatCode,
            format: resolvedFormat,
            profile: resolvedProfile,
            transparent: transparent,
            background: background,
            backgroundImagePath: backgroundImagePath,
            backgroundImageFit: backgroundImageFit,
            backgroundImageBlur: backgroundImageBlur,
            backgroundImageDimming: backgroundImageDimming,
            watermarkText: watermarkText,
            watermarkLogoPath: watermarkLogoPath,
            recipePath: recipePath,
            watermarkColor: watermarkColor,
            watermarkPosition: watermarkPosition,
            watermarkFreePosition: watermarkFreePosition,
            calloutText: annotations.calloutText,
            calloutPosition: annotations.callout.position,
            calloutColor: annotations.callout.color,
            calloutSize: annotations.callout.size,
            counterNumber: annotations.counterNumber,
            counterPosition: annotations.counter.position,
            counterColor: annotations.counter.color,
            counterSize: annotations.counter.size,
            counterLabel: annotations.counterLabel,
            arrows: annotations.arrows.materialized,
            lines: annotations.lines.materialized,
            rectangles: annotations.rectangles.materialized,
            highlighters: annotations.highlighters.materialized,
            blurBoxes: annotations.blurBoxes.materialized,
            imageFrame: imageFrame,
            frameAppearance: frameAppearance,
            noOverwrite: noOverwrite,
            windowTitle: windowTitle,
            metadataFilename: metadataFilename,
            stdinFilename: stdinFilename,
            metadataTitle: metadataTitle,
            metadataCaption: metadataCaption,
            altText: altText,
            showLanguageBadge: resolvedLanguageBadge,
            showLineNumbers: showLineNumbers,
            sourceLines: sourceLines,
            sourceTitle: sourceLines != nil && !readStdin
                ? inputPath.map(CLISourceOrigin.windowTitle(forFile:)) : nil,
            showChrome: showChrome,
            showShadow: showShadow,
            shadowMode: shadowMode,
            highlightedLineRanges: highlightedLineRanges,
            redactedLineRanges: redactedLineRanges,
            redactSecrets: redactSecrets,
            redactionCover: redactionCover,
            otherLines: otherLines
                ?? focusHighlightedLines.map(OtherLinesMode.init(focusesHighlighted:)),
            diffDecorations: diffDecorations,
            showDiffStats: showDiffStats,
            diffContextLines: diffContextLines,
            diffView: diffView,
            diffWordMarks: diffWordMarks,
            diffHunks: diffHunks,
            diffLineNumbers: diffLineNumbers,
            recursiveBatch: recursiveBatch,
            failOnSkipped: failOnSkipped,
            failOnEmpty: failOnEmpty,
            skippedReportPath: skippedReportPath,
            batchManifestPath: batchManifestPath,
            dryRunBatch: dryRunBatch,
            batchIncludeExtensions: batchIncludeExtensions,
            batchExcludeExtensions: batchExcludeExtensions,
            gitDiffSource: gitDiffSource,
            gitDiffPaths: gitDiffPaths,
            gitDiffContextLines: gitDiffContextLines ?? GitDiffInputLoader.defaultContextLines,
            readStdin: readStdin,
            clipboardPath: clipboardPath,
            copyToClipboard: copyToClipboard,
            concealClipboard: concealClipboard,
            openInEditor: openInEditor,
            textSidecar: textSidecar,
            markdownSidecar: markdownSidecar,
            htmlSidecar: htmlSidecar,
            stepInputPaths: stepInputPaths,
            stepDurations: stepDurations,
            stepTransition: stepTransition ?? .morph,
            stepVideoFormat: stepVideoFormat(forOutput: resolvedOutput) ?? .mp4,
            castInputPath: castInputPath,
            castIdleLimit: castIdleLimit
        )
    }
}
