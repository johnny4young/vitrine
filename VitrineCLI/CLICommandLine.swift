import AppKit
import Foundation

/// `vitrine` — the command-line renderer entry point.
///
/// ## Hosting strategy
///
/// `ImageRenderer` and Highlightr require AppKit on the **main actor**, so a plain
/// SwiftPM executable that never starts AppKit is not sufficient. Rather than driving
/// a separate headless helper, this tool *is* a minimal AppKit host: it creates the
/// shared `NSApplication`, sets the **accessory** activation policy (no Dock icon, no
/// app-switcher entry, no menu bar), registers the bundled fonts, renders on the main
/// actor through the unchanged `CLIRenderer`/`ExportManager` path, and exits. It never
/// presents a window and never calls `app.run()`, so there is no UI and no event loop
/// to get stuck in — the process does its work synchronously and terminates with a
/// conventional exit code. `steps` alone awaits its video encoder, turning the main run
/// loop until the task exits.
///
/// This keeps CLI output pixel-identical to the GUI (same render pipeline, same
/// fonts) while needing no network, screen recording, or Accessibility permissions —
/// code rendering is fully local.
///
/// This lives in VitrineCLICore rather than in `main.swift`, so the executable is a single
/// call and everything it runs is compiled once, into the library the tests link too. The
/// module's MainActor-default isolation puts `run()` on the main actor, where the
/// `@MainActor` renderer is called directly.
public enum CLICommandLine {
    /// Runs the invocation in `CommandLine.arguments` and exits with its status.
    public static func run() -> Never {
        // `--version` and `shell-init` are pure metadata/text commands — no rendering, so
        // they need neither AppKit nor the PRO gate. Handle them before anything else and exit.
        let rawArguments = Array(CommandLine.arguments.dropFirst())
        if let versionInvocation = CLIVersion.invocation(for: rawArguments) {
            switch versionInvocation {
            case .help:
                print(CLIVersion.usage)
                exit(0)
            case .version(let format):
                print(CLIVersion.output(format: format), terminator: "")
                exit(0)
            case .unknownFlag(let flag):
                printError("error: unknown version option \"\(flag)\".\n\n" + CLIVersion.usage)
                exit(2)
            case .extraArguments(let extras):
                printError(
                    "error: unexpected argument(s) \"\(extras.joined(separator: " "))\" after version.\n\n"
                        + CLIVersion.usage)
                exit(2)
            }
        }

        if rawArguments.first == "shell-init" {
            switch ShellInit.invocation(for: Array(rawArguments.dropFirst())) {
            case .help:
                print(ShellInit.usage)
                exit(0)
            case .snippet(let shell):
                print(ShellInit.snippet(for: shell))
                exit(0)
            case .snippetWithVlast(let shell):
                print(ShellInit.snippet(for: shell, includeVlast: true))
                exit(0)
            case .ghostty:
                print(ShellInit.ghosttySnippet)
                exit(0)
            case .unknownShell(let name):
                FileHandle.standardError.write(
                    Data(
                        "error: unknown shell \"\(name)\". Use zsh, bash, fish, or ghostty.\n"
                            .utf8))
                exit(2)
            case .extraArguments(let extras):
                FileHandle.standardError.write(
                    Data(
                        """
                        error: unexpected argument(s) "\(extras.joined(separator: " "))" after shell-init. \
                        Usage: vitrine shell-init [zsh|bash|fish|ghostty] [--with-vlast]

                        """.utf8))
                exit(2)
            }
        }

        if rawArguments.first == "mcp" {
            switch CLIMCPCommand.invocation(for: Array(rawArguments.dropFirst())) {
            case .help:
                print(CLIMCPCommand.usage)
                exit(0)
            case .serve:
                CLIMCPCommand.serve(
                    authorize: { try CLIEntitlement.authorize($0) },
                    render: render)
                exit(0)
            case .unexpectedArguments(let extras):
                printError(
                    "error: unexpected argument(s) \"\(extras.joined(separator: " "))\" after mcp.\n\n"
                        + CLIMCPCommand.usage)
                exit(2)
            }
        }

        // Catalog listing is also pure metadata: it prints the local ids accepted by the
        // renderer options, so it should not initialize AppKit or require the PRO render gate.
        if rawArguments.first == "list" {
            switch CLICatalog.invocation(for: Array(rawArguments.dropFirst())) {
            case .help:
                print(CLICatalog.usage)
                exit(0)
            case .listing(let catalog, let format):
                print(CLICatalog.output(for: catalog, format: format), terminator: "")
                exit(0)
            case .unknownCatalog(let name):
                printError("error: unknown catalog \"\(name)\".\n\n" + CLICatalog.usage)
                exit(2)
            case .unknownFlag(let flag):
                printError("error: unknown list option \"\(flag)\".\n\n" + CLICatalog.usage)
                exit(2)
            case .extraArguments(let extras):
                printError(
                    "error: unexpected argument(s) \"\(extras.joined(separator: " "))\" after list.\n\n"
                        + CLICatalog.usage)
                exit(2)
            }
        }

        // Recipe inspection is also local metadata work. Keep it outside AppKit and the
        // render entitlement gate so scripts can validate configuration during setup.
        if let outcome = recipeOutcome(for: rawArguments) {
            print(outcome.output, terminator: "")
            if let error = outcome.error { printError(error) }
            exit(outcome.status)
        }

        do {
            // `run` validates its options before the user's command starts, then renders the
            // capture through the same free terminal-capture contract `vgrab` uses.
            if rawArguments.first == "run" {
                guard
                    let invocation = try CLIRunCommand.invocation(
                        for: Array(rawArguments.dropFirst()))
                else {
                    print(CLIRunCommand.usage)
                    exit(0)
                }
                try CLIEntitlement.authorize(invocation.options)
                let outcome = try CLIRunCommand.perform(invocation, render: render)
                if let renderError = outcome.renderError {
                    printError("error: " + renderError)
                } else {
                    print(outcome.summary)
                }
                exit(outcome.status)
            }

            let options = try CLIArguments.parse(Array(CommandLine.arguments.dropFirst()))
            // Entitlement stays at the earliest process boundary. Authorization is lazy:
            // terminal-capture and render --edit never read a PRO token,
            // while locked automation exits before AppKit, fonts, or source files are touched.
            try CLIEntitlement.authorize(options)
            if options.command == .steps { runSteps(options, rawArguments: rawArguments) }
            let summary = try render(options)
            if !options.quiet { print(summary) }
            exit(0)
        } catch {
            fail(error, rawArguments: rawArguments)
        }
    }

    /// Reports a failed run and exits with its status; `--help` prints usage and exits 0.
    private static func fail(_ error: any Error, rawArguments: [String]) -> Never {
        guard let error = error as? CLIError else {
            printError("error: \(error)")
            exit(1)
        }
        // `--help` is not a failure: print subcommand-scoped or global usage and exit 0.
        if case .helpRequested = error {
            if let command = rawArguments.first.flatMap(CLIArgumentSchema.command(named:)) {
                print(CLIUsage.text(for: command))
            } else {
                print(error.message)
            }
            exit(0)
        }
        printError("error: " + error.message)
        if error.isUsageError {
            printError(CLIUsage.compactErrorHint(for: rawArguments.first))
        }
        exit(error.exitCode)
    }

    private static var isRenderingPrepared = false

    /// Brings AppKit up so ImageRenderer and Highlightr work without a Dock icon,
    /// app-switcher entry, or menu bar. Idempotent so repeated `vitrine mcp` render calls
    /// do not re-enumerate and re-register bundled fonts.
    private static func prepareRendering() {
        guard !isRenderingPrepared else { return }
        isRenderingPrepared = true

        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)

        // Register the bundled monospaced fonts that ship next to the executable so the
        // default font (JetBrains Mono) and every other bundled family render exactly as
        // in the GUI. Fonts live beside the development binary or in the app Resources.
        CLIFontRegistration.registerBundledFonts(in: CLIEnvironment.bundledFontsDirectory)
    }

    /// The one command that awaits: the video encoder takes frames off the main actor.
    /// The task renders on the main actor while the main run loop turns here, and it ends
    /// the process itself.
    private static func runSteps(_ options: CLIOptions, rawArguments: [String]) -> Never {
        prepareRendering()
        Task {
            do {
                let summary = try await CLIRenderer.runSteps(options)
                if !options.quiet { print(summary) }
                exit(0)
            } catch {
                fail(error, rawArguments: rawArguments)
            }
        }
        // Not `dispatchMain()`: it retires this thread, and SwiftUI renders only on it.
        while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
    }

    /// Renders authorized options, bringing AppKit up only now.
    private static func render(_ options: CLIOptions) throws -> String {
        prepareRendering()

        switch options.command {
        case .terminalCapture, .render:
            // `--edit` hands the source to the running editor (no render); otherwise the
            // normal render-and-write/copy path produces the image.
            return options.openInEditor
                ? try CLIRenderer.openInEditor(options) : try CLIRenderer.run(options)
        case .multiSize: return try CLIRenderer.runMultiSize(options)
        case .batch: return try CLIRenderer.runBatch(options)
        // `run()` dispatches `steps` itself; nothing else builds its options.
        case .steps:
            throw CLIError.incompatibleOptions("steps runs only as its own command.")
        }
    }

    struct RecipeOutcome: Equatable {
        var output = ""
        var error: String?
        var status: Int32 = 0
    }

    /// Runs `vitrine recipe …`, or returns `nil` for any other command. It takes no
    /// entitlement input, which is what keeps recipe inspection free.
    static func recipeOutcome(for rawArguments: [String]) -> RecipeOutcome? {
        guard rawArguments.first == "recipe" else { return nil }
        let usage = CLIRecipeCommand.usage
        switch CLIRecipeCommand.invocation(for: Array(rawArguments.dropFirst())) {
        case .help:
            return RecipeOutcome(output: usage + "\n")
        case .run(let action, let path, let format):
            do {
                return RecipeOutcome(
                    output: try CLIRecipeCommand.output(action: action, path: path, format: format))
            } catch let error as CLIError {
                return RecipeOutcome(error: "error: " + error.message, status: error.exitCode)
            } catch {
                return RecipeOutcome(error: "error: \(error)", status: 1)
            }
        case .unknownAction(let action):
            return RecipeOutcome(
                error: "error: unknown recipe action \"\(action)\".\n\n" + usage, status: 2)
        case .unknownFlag(let flag):
            return RecipeOutcome(
                error: "error: unknown recipe option \"\(flag)\".\n\n" + usage, status: 2)
        case .extraArguments(let extras):
            return RecipeOutcome(
                error:
                    "error: unexpected argument(s) \"\(extras.joined(separator: " "))\" after recipe path.\n\n"
                    + usage,
                status: 2)
        }
    }

    /// Writes a line to standard error without buffering surprises.
    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}
