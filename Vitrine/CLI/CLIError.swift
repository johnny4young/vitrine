import Foundation
import VitrineRendering

/// A problem the CLI reports to the user, mapped to a clear message and a process
/// exit code. Every failure mode the `render` command can hit has a case
/// here so the executable never prints a raw Swift error or crashes.
///
/// `nonisolated` so it is a plain `Sendable & Equatable` error: the executable throws
/// and catches it across isolation boundaries, and the test suite can assert on it
/// with Swift Testing's `#expect(throws:)` (which requires a `Sendable` error). Its
/// `message` composes the equally `nonisolated` `CLIUsage.text`.
nonisolated enum CLIError: Error, Equatable {
    /// `--help`/`-h` was requested: not an error, but it short-circuits parsing so
    /// the caller prints usage and exits successfully.
    case helpRequested
    /// No subcommand, or an unrecognized one, was given.
    case unknownCommand(String)
    /// A flag the parser does not recognize.
    case unknownFlag(String)
    /// A positional argument after the one input path the command reads.
    case unexpectedArgument(String)
    /// A flag that needs a value was the last token (its value is missing).
    case missingValue(flag: String)
    /// A required positional/option was not supplied (e.g. the input file or `--out`).
    case missingRequired(String)
    /// A value was supplied but is not valid for its flag (bad number, unknown id…).
    case invalidValue(flag: String, value: String)
    /// Two otherwise-valid options were combined in a way that would be ambiguous.
    case incompatibleOptions(String)
    /// A planned output would replace an input, an image resource, or another output of
    /// the same run. Found against the filesystem rather than in the command line, so it
    /// exits 1 like other runtime failures and does not print the usage text.
    case outputConflict(String)
    /// The input source file could not be read.
    case inputUnreadable(path: String)
    /// The input source file or stdin exceeds the shared 5 MB source limit.
    case inputTooLarge(path: String)
    /// The explicitly named workspace recipe could not be read as a regular file.
    case recipeUnreadable(path: String)
    /// The recipe document was readable but failed schema or value validation.
    case invalidRecipe(String)
    /// The input file decoded but is not text (likely a binary file).
    case inputNotText(path: String)
    /// The input source is empty or whitespace-only, leaving nothing to render.
    case inputEmpty(path: String)
    /// `--clipboard-path` found no text on the clipboard.
    case clipboardPathEmpty
    /// `--clipboard-path` clipboard text is not a single absolute file path.
    case clipboardPathInvalid
    /// `--clipboard-path` resolved outside the system temporary directory.
    case clipboardPathOutsideTemporaryDirectory
    /// The requested local Git diff could not be generated without exposing raw Git output.
    case gitDiffFailed
    /// Git completed successfully but the selected revision/pathspecs produced no diff.
    case gitDiffEmpty
    /// The generated diff exceeded the shared bounded source-input limit.
    case gitDiffTooLarge
    /// A local Git diff decoded within the source limit but exceeded the raster render budget.
    case gitDiffRenderTooLarge
    /// A local image input exceeds the shared encoded-byte or decoded-pixel budget.
    case inputImageTooLarge(path: String)
    /// `--image` input decoded as bytes but is not an image supported by ImageIO/AppKit.
    case inputNotImage(path: String)
    /// Rendering produced no image (an internal renderer failure).
    case renderFailed
    /// The resolved canvas exceeds Vitrine's safe raster allocation budget.
    case renderTooLarge
    /// The system could not allocate the bounded render buffer.
    case renderAllocationFailed
    /// ImageIO could not encode the completed raster in the selected format.
    case renderEncodingFailed
    /// Rendering was cancelled before an artifact was produced.
    case renderCancelled
    /// The requested format is valid, but this macOS ImageIO stack has no writer for it.
    case unsupportedOutputFormat(String)
    /// An output path already exists and `--no-overwrite` requested a safe run.
    case outputExists(path: String)
    /// Encoding or writing the output file failed.
    case writeFailed(path: String)
    /// A batch found no renderable inputs and `--fail-on-empty` requested a failing exit.
    case batchEmpty(skipped: Int)
    /// A batch completed at least some work, but `--fail-on-skipped` requested a
    /// failing exit when unreadable/non-text files were skipped.
    case batchSkipped(rendered: Int, skipped: Int)
    /// `--edit` could not open Vitrine to receive the handoff (no app registered for the
    /// `vitrine://` scheme, or a Launch Services failure). Surfaced so a script sees a
    /// non-zero exit instead of a false success.
    case editorOpenFailed
    /// The private pasteboard payload could not be paired with a valid local handoff URL.
    case editorHandoffFailed
    /// `--edit` read an empty source; the editor would discard it, so report it instead.
    case editorHandoffEmpty
    /// A `steps` file (1-based `step`) holds a likely secret, which a video cannot redact.
    case stepHasSecret(step: Int, path: String)
    /// The frames rendered but the movie or GIF writer failed.
    case videoEncodingFailed
    /// `--lines` starts after the source's last line.
    case sourceLinesOutOfRange(first: Int, lineCount: Int)
    /// `vitrine run` found no executable by that name, so nothing ran.
    case commandNotFound(String)
    /// The PRO tier is required for an advanced command-line automation capability but
    /// is not active. Reported before any file work; basic `vgrab` capture stays free.
    case proRequired

    /// A short, human-readable explanation suitable for stderr.
    var message: String {
        switch self {
        case .helpRequested:
            CLIUsage.text
        case .unknownCommand(let command):
            "Unknown command \"\(command)\". The commands are \"run\", \"terminal-capture\", \"render\", \"multi-size\", \"batch\", \"steps\", \"recipe\", \"list\", \"shell-init\", \"mcp\", and \"version\"."
        case .unknownFlag(let flag):
            "Unknown option \"\(flag)\"."
        case .unexpectedArgument(let argument):
            "Unexpected argument \"\(argument)\". Pass one input path per command."
        case .missingValue(let flag):
            "Option \"\(flag)\" needs a value."
        case .missingRequired(let what):
            "Missing required \(what)."
        case .invalidValue(let flag, let value):
            "\"\(value)\" is not a valid value for \"\(flag)\"."
        case .incompatibleOptions(let message):
            message
        case .outputConflict(let message):
            message
        case .inputUnreadable(let path):
            "Could not read the input file at \"\(path)\"."
        case .inputTooLarge(let path):
            "The input at \"\(path)\" is too large to render (maximum 5 MB)."
        case .recipeUnreadable(let path):
            "Could not read the workspace recipe at \"\(path)\"."
        case .invalidRecipe(let message):
            message
        case .inputNotText(let path):
            "The input file at \"\(path)\" is not text."
        case .inputEmpty(let path):
            "The input source at \"\(path)\" is empty, so there is nothing to render."
        case .clipboardPathEmpty:
            "The clipboard is empty. Copy a temporary capture file path (for example with Ghostty write_screen_file:copy,vt) and retry."
        case .clipboardPathInvalid:
            "The clipboard does not contain a valid capture file path."
        case .clipboardPathOutsideTemporaryDirectory:
            "Refused to read clipboard path outside the temporary capture directory."
        case .gitDiffFailed:
            "Could not generate the local Git diff. Check the revision and repository."
        case .gitDiffEmpty:
            "The selected Git revision and paths produced an empty diff."
        case .gitDiffTooLarge:
            "The generated Git diff is too large to render (maximum 5 MB). Narrow it with --git-path <path>, --git-context <n>, or a smaller revision range."
        case .gitDiffRenderTooLarge:
            "The Git diff is too large to render as one image. Narrow it with --git-path <path>, --diff-hunks 1-2, or --diff-context 1."
        case .inputImageTooLarge(let path):
            "The image at \"\(path)\" is too large (maximum 25 MB and 64 total megapixels)."
        case .inputNotImage(let path):
            "The input file at \"\(path)\" is not a supported image."
        case .renderFailed:
            "Rendering failed to produce an image."
        case .renderTooLarge:
            "The requested image is too large to render safely. Reduce the canvas size, scale, or source length."
        case .renderAllocationFailed:
            "Vitrine could not allocate the image buffer. Reduce the canvas size or scale and try again."
        case .renderEncodingFailed:
            "Vitrine rendered the image but could not encode the selected output format."
        case .renderCancelled:
            "Rendering was cancelled before an output was produced."
        case .unsupportedOutputFormat(let format):
            "This Mac's ImageIO stack cannot encode \(format). Choose PNG, PDF, or HEIC instead."
        case .outputExists(let path):
            "The output already exists at \"\(path)\". Remove it or omit --no-overwrite."
        case .writeFailed(let path):
            "Could not write the output to \"\(path)\"."
        case .batchEmpty(let skipped):
            "Batch found no renderable input files"
                + (skipped > 0 ? " (skipped \(skipped) file\(skipped == 1 ? "" : "s"))" : "")
                + "."
        case .batchSkipped(let rendered, let skipped):
            "Batch rendered \(rendered) image\(rendered == 1 ? "" : "s") but skipped "
                + "\(skipped) file\(skipped == 1 ? "" : "s")."
        case .editorOpenFailed:
            "Could not open Vitrine to receive the output. Is Vitrine installed?"
        case .editorHandoffFailed:
            "Could not prepare the local Vitrine editor handoff."
        case .editorHandoffEmpty:
            "The source is empty, so there is nothing to open in the editor."
        case .stepHasSecret(let step, let path):
            "Step \(step) (\"\(path)\") contains a likely secret, and a video cannot redact it. Remove it from the step file; no video was written."
        case .videoEncodingFailed:
            "Vitrine rendered the steps but could not encode the video."
        case .sourceLinesOutOfRange(let first, let lineCount):
            "--lines starts at line \(first), but the source has \(lineCount) line\(lineCount == 1 ? "" : "s")."
        case .commandNotFound(let command):
            "Command not found: \(command). vitrine run starts programs directly, not shell aliases or functions."
        case .proRequired:
            "Vitrine PRO is required for advanced command-line automation. "
                + "vgrab, vpane, vitrine run, and render --edit are free; activate PRO in the Vitrine app "
                + "to unlock image-output automation with render, multi-size, batch, and steps."
        }
    }

    /// The process exit code this failure maps to: `0` for the help request, `2` for a
    /// command-line usage error (matching `list`, `recipe`, `version`, and `shell-init`),
    /// and `1` for every runtime failure.
    var exitCode: Int32 {
        switch self {
        case .helpRequested: 0
        case .commandNotFound: 127
        default: isUsageError ? 2 : 1
        }
    }

    /// Whether the invocation itself was malformed, so the usage text helps; runtime
    /// failures print only their message to keep CI and agent logs readable.
    var isUsageError: Bool {
        switch self {
        case .unknownCommand, .unknownFlag, .unexpectedArgument, .missingValue,
            .missingRequired, .invalidValue, .incompatibleOptions:
            true
        default:
            false
        }
    }

    /// Preserves the shared renderer's public failure category without exposing
    /// allocation details or system errors on stderr.
    static func renderFailure(_ error: RenderBudgetError) -> CLIError {
        switch error {
        case .tooLarge: .renderTooLarge
        case .allocationFailed: .renderAllocationFailed
        case .encodingFailed: .renderEncodingFailed
        case .cancelled: .renderCancelled
        }
    }
}
