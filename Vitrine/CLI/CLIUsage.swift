/// The `vitrine` usage text, shown for `--help` and on a usage error.
///
/// `nonisolated` and generated from ``CLIArgumentSchema`` so `CLIError.message` —
/// itself nonisolated — can compose it from any context without duplicating the option
/// catalog.
nonisolated enum CLIUsage {
    static let text = """
        vitrine — render code to an image from the command line.

        USAGE:
          vitrine run [--copy [--redact-secrets] [--filename <text>] [--title <text>] [--conceal-clipboard] | --edit] [--terminal-width <n>] [--no-context] [--title-from-command] [--] <command> [args…]
          vitrine terminal-capture (<capture-file> | --clipboard-path) (--copy [--conceal-clipboard] [--filename <text>] [--title <text>] [--redact-secrets] | --edit) [--terminal-width <n>]
          vitrine render <input-file> (--out <image> | --copy) [--lines <first-last>] [options]
          vitrine render --image <input-image> (--out <image> | --copy) [--recipe <path>] [options]
          vitrine render --stdin (--copy | --out <image>) [--stdin-name <name>] [options]
          vitrine render --git-diff <revision-range> [--git-path <path>]... (--out <image> | --copy) [options]
          vitrine render --git-staged [--git-path <path>]... (--out <image> | --copy) [options]
          vitrine render (<input-file> | --stdin | --git-diff <range> | --git-staged) --edit [options]
          vitrine multi-size (<input-file> | --stdin | --git-diff <range> | --git-staged) --out <output-folder> [--presets <ids>] [options]
          vitrine batch <input-folder> --out <output-folder> [options]
          vitrine steps <step-file> <step-file> [<step-file>…] --out <video.mp4|video.gif> [--step-duration <seconds>]... [--transition morph|fade] [options]
          vitrine steps --cast <recording.cast> --out <video.mp4|video.gif> [--idle-limit <seconds>] [options]
          vitrine recipe <validate|show> <path> [--json]
          vitrine list <all|themes|languages|presets|style-presets|fonts|backgrounds|background-fits|frames|frame-appearances|watermark-positions|formats|profiles> [--json]
          vitrine --version [--json]
          vitrine version [--json]
          vitrine shell-init [zsh|bash|fish|ghostty] [--with-vlast]   Print shell or Ghostty helpers.
          vitrine mcp                                                 Start the local stdio MCP server.

        ACCESS:
          `vgrab`, `vpane`, and `vitrine run` use the constrained terminal-capture command
          and are free. General render, multi-size, batch, and steps output require PRO.
          `render --edit` is a free editor handoff, with no output.

        OPTIONS:
        \(CLIArgumentSchema.helpText)

        Code rendering is fully local: it never needs the network, screen recording,
        or Accessibility permissions.
        """

    /// Focused `--help` output for a single render-family subcommand.
    static func text(for command: CLIOptions.Command) -> String {
        """
        vitrine \(command.rawValue) — \(summary(for: command))

        USAGE:
        \(usageLines(for: command))

        OPTIONS:
        \(CLIArgumentSchema.helpText(for: command))
        """
    }

    /// Two-line hint printed beneath a CLI usage error instead of the full 100+ line help wall.
    static func compactErrorHint(for commandName: String?) -> String {
        if let commandName, let command = CLIArgumentSchema.command(named: commandName) {
            return """
                Usage: \(primaryUsageLine(for: command))
                Run `vitrine \(command.rawValue) --help` for all options.
                """
        }
        if commandName == "run" {
            return """
                Usage: vitrine run [--copy | --edit] [--terminal-width <n>] [--no-context] [--] <command> [args…]
                Run `vitrine run --help` for all options.
                """
        }
        return """
            Usage: vitrine <run|render|multi-size|batch|steps|terminal-capture|recipe|list|shell-init|mcp|version> [options]
            Run `vitrine --help` for full usage.
            """
    }

    private static func summary(for command: CLIOptions.Command) -> String {
        switch command {
        case .render: "render code, terminal output, Git diffs, or images to a shareable image."
        case .multiSize: "render one source to multiple destination sizes into a folder."
        case .batch: "render every text source in a folder into an output folder."
        case .steps:
            "animate code step files or an asciinema .cast recording into an MP4 or GIF video."
        case .terminalCapture: "free terminal-output capture used by vgrab, vpane, and vitrine run."
        }
    }

    private static func primaryUsageLine(for command: CLIOptions.Command) -> String {
        switch command {
        case .render:
            "vitrine render (<input-file> | --stdin | --image <file> | --git-diff <range> | --git-staged) (--out <image> | --copy | --edit) [options]"
        case .multiSize:
            "vitrine multi-size (<input-file> | --stdin | --git-diff <range> | --git-staged) --out <output-folder> [--presets <ids>] [options]"
        case .batch:
            "vitrine batch <input-folder> --out <output-folder> [options]"
        case .steps:
            "vitrine steps <step-file> <step-file> [<step-file>…] --out <video.mp4|video.gif> [--step-duration <seconds>]... [--transition morph|fade] [options]"
        case .terminalCapture:
            "vitrine terminal-capture (<capture-file> | --clipboard-path) (--copy [--redact-secrets] | --edit) [--terminal-width <n>]"
        }
    }

    private static func usageLines(for command: CLIOptions.Command) -> String {
        switch command {
        case .render:
            """
              vitrine render <input-file> (--out <image> | --copy) [--lines <first-last>] [options]
              vitrine render --image <input-image> (--out <image> | --copy) [--recipe <path>] [options]
              vitrine render --stdin (--copy | --out <image>) [--stdin-name <name>] [options]
              vitrine render --git-diff <revision-range> [--git-path <path>]... (--out <image> | --copy) [options]
              vitrine render --git-staged [--git-path <path>]... (--out <image> | --copy) [options]
              vitrine render (<input-file> | --stdin | --git-diff <range> | --git-staged) --edit [options]
            """
        case .multiSize:
            "  " + primaryUsageLine(for: .multiSize)
        case .batch:
            "  " + primaryUsageLine(for: .batch)
        case .steps:
            """
              \(primaryUsageLine(for: .steps))
              vitrine steps --cast <recording.cast> --out <video.mp4|video.gif> [--idle-limit <seconds>] [options]
            """
        case .terminalCapture:
            "  vitrine terminal-capture (<capture-file> | --clipboard-path) (--copy [--conceal-clipboard] [--filename <text>] [--title <text>] [--redact-secrets] | --edit) [--terminal-width <n>]"
        }
    }
}
