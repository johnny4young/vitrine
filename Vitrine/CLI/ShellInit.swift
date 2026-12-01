import Foundation

/// The `vitrine shell-init` integration: a `vgrab` shell function that turns terminal
/// output into a Vitrine image with zero color flags.
///
/// The whole strategy is **lean on the OS**: `/usr/bin/script` allocates a real
/// pseudo-terminal so any command emits its colors automatically, the colored bytes
/// land in a temp file, and the already-tested `vitrine render` turns that file into
/// an image. No PTY code lives in Swift, and nothing runs in the background — the
/// snippet only *defines* a function; it never re-execs or instruments your shell.
///
/// - `vgrab <cmd>` runs a command under `script` and copies a terminal image of its
///   (colored) output to the clipboard. To capture a command you already ran, recall
///   it (↑ or `!!`) and prepend `vgrab` — e.g. `vgrab !!`.
/// - `vpane [pane]` copies a terminal image of a tmux pane's visible contents
///   (colors included, via `tmux capture-pane -ep`) — the "capture what is already
///   on screen" complement to `vgrab`, with nothing re-run.
enum ShellInit {
    /// The shells the integration can emit. All three define `vgrab` as a plain
    /// function — no hooks, no re-exec, nothing always-on; only the function syntax
    /// differs between zsh/bash and fish.
    enum Shell: String {
        case zsh
        case bash
        case fish
    }

    /// Resolves the requested shell name, defaulting to the current `$SHELL`'s base
    /// name, then to zsh.
    static func resolveShell(_ argument: String?) -> Shell? {
        if let argument {
            return Shell(rawValue: argument)
        }
        let shellPath = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        if shellPath.hasSuffix("/bash") { return .bash }
        if shellPath.hasSuffix("/fish") { return .fish }
        return .zsh
    }

    /// What the arguments after the `shell-init` subcommand resolve to.
    enum Invocation: Equatable {
        case help
        case snippet(Shell)
        case snippetWithVlast(Shell)
        case ghostty
        case unknownShell(String)
        case extraArguments([String])
    }

    /// Classifies the arguments that follow `shell-init`. `--help`/`-h` wins in any
    /// position; `--with-vlast` opts into the `vlast` helper for zsh/bash/fish;
    /// `ghostty` prints Ghostty keybinds; anything else is surfaced as an error.
    static func invocation(for arguments: [String]) -> Invocation {
        if arguments.contains("--help") || arguments.contains("-h") { return .help }
        var includeVlast = false
        var positional: [String] = []
        for arg in arguments {
            if arg == "--with-vlast" {
                includeVlast = true
            } else {
                positional.append(arg)
            }
        }
        if positional.count > 1 { return .extraArguments(Array(positional.dropFirst())) }
        if positional.first == "ghostty" {
            return includeVlast ? .extraArguments(["--with-vlast"]) : .ghostty
        }
        guard let shell = resolveShell(positional.first) else {
            return .unknownShell(positional.first ?? "")
        }
        return includeVlast ? .snippetWithVlast(shell) : .snippet(shell)
    }

    /// The snippet to `eval` from `~/.zshrc` (or `~/.bashrc` / `~/.config/fish/config.fish`).
    static func snippet(for shell: Shell, includeVlast: Bool = false) -> String {
        let base: String =
            switch shell {
            case .zsh: zsh
            case .bash: bash
            case .fish: fish
            }
        guard includeVlast else { return base }
        let marker = "# <<< vitrine shell integration (\(shell.rawValue)) <<<"
        let extra: String =
            switch shell {
            case .zsh: zshVlast
            case .bash: bashVlast
            case .fish: fishVlast
            }
        return base.replacingOccurrences(of: marker, with: "\(extra)\n\(marker)")
    }

    /// Ready-to-paste `~/.config/ghostty/config` bindings for native VT screen capture.
    static let ghosttySnippet = """
        # >>> vitrine Ghostty integration >>>
        # Add to ~/.config/ghostty/config (requires Ghostty 1.3+ for `,vt` format).
        # Captures the live terminal viewport or selection with full VT/ANSI fidelity
        # into a temporary screen.txt file and copies its path to the clipboard.
        # Works inside full-screen TUIs (htop, nvim, lazygit, k9s).
        keybind = super+shift+v=write_screen_file:copy,vt
        keybind = super+alt+shift+v=write_selection_file:copy,vt

        # Then render straight from the clipboard path (requires `vitrine shell-init`):
        #   vghostty        # copy PNG to clipboard (vitrine terminal-capture --clipboard-path --copy)
        #   vghostty -e     # open in Vitrine's editor (vitrine terminal-capture --clipboard-path --edit)
        # Or open directly in the Vitrine app without the CLI:
        #   open -a Vitrine "$(pbpaste)"
        # <<< vitrine Ghostty integration <<<
        """

    /// Usage shown for `vitrine shell-init --help`.
    static let usage = """
        vitrine shell-init [zsh|bash|fish|ghostty] [--with-vlast] — print shell or Ghostty integration.

        Add to your shell startup file (defaults to your $SHELL):

          # ~/.zshrc
          eval "$(vitrine shell-init zsh)"

        Optional retroactive helper (re-runs the previous command under vgrab):
          eval "$(vitrine shell-init zsh --with-vlast)"

        Native Ghostty keybinds (~/.config/ghostty/config):
          vitrine shell-init ghostty

        Then, in a new shell:
          vgrab <command>       free: run a command and copy a contextual terminal image
          vgrab --no-context …  omit the project and command header
          vpane [pane]          free: copy a terminal image of a tmux pane's visible contents
          vghostty [-e] [-w cols] [--redact-secrets]
                                free: render a Ghostty write_screen_file:copy,vt path from clipboard
          vlast [vgrab-flags]   opt-in (--with-vlast): re-run your previous command under vgrab

        To capture a command you already ran, recall it (↑ or !!) and prepend
        vgrab — e.g. `vgrab !!`. Inside tmux, `vpane` captures what is already on
        screen without re-running anything (pass a tmux target pane to capture
        another pane, e.g. `vpane %1`).
        """

    private static let zsh = """
        # >>> vitrine shell integration (zsh) >>>
        # Turn terminal output into a Vitrine image. Docs: vitrine shell-init --help

        # vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <cmd…>
        # Delegates to `vitrine run`, keeping colors under a pseudo-terminal, deriving project
        # and branch natively, masking credential-shaped arguments, and returning the command's
        # own exit status.
        vgrab() {
          emulate -L zsh
          local -a _vargs
          while [[ "$1" == -* ]]; do
            case "$1" in
              -w|--width)
                if (( $# < 2 )) || [[ "$2" != <-> ]] || (( $2 < 1 || $2 > 1000 )); then
                  print -ru2 -- "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]"
                  print -ru2 -- "vgrab: -w/--width needs a numeric column count (1-1000)"
                  return 2
                fi
                _vargs+=(--terminal-width "$2"); shift 2 ;;
              -e|--edit) _vargs+=(--edit); shift ;;
              --no-context) _vargs+=(--no-context); shift ;;
              --title-from-command) _vargs+=(--title-from-command); shift ;;
              --redact-secrets) _vargs+=(--redact-secrets); shift ;;
              --) shift; break ;;
              *) break ;;
            esac
          done
          if (( $# == 0 )); then
            print -ru2 -- "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]"
            return 2
          fi
          command vitrine run "${_vargs[@]}" -- "$@"
        }

        # vpane [-e] [target-pane] — free: copy a terminal image of a tmux pane's visible
        # contents (colors included, via `tmux capture-pane -ep`). Captures what is
        # already on screen without re-running anything: the current pane by default,
        # or any tmux target (e.g. `vpane %1`, `vpane mysession:1.2`). -e/--edit opens
        # the capture in Vitrine's editor instead of copying the image.
        vpane() {
          emulate -L zsh
          local _vshare="--copy"
          if [[ "$1" == "-e" || "$1" == "--edit" ]]; then _vshare="--edit"; shift; fi
          if ! command -v tmux >/dev/null 2>&1; then
            print -ru2 -- "vpane: tmux is not installed"
            return 2
          fi
          if [[ -z "${TMUX:-}" && $# -eq 0 ]]; then
            print -ru2 -- "vpane: not inside tmux — pass a target pane (e.g. vpane mysession:1.2)"
            return 2
          fi
          local _vf
          _vf="$(mktemp -t vitrine-pane)" || return 1
          if (( $# > 0 )); then
            tmux capture-pane -ep -t "$1" > "$_vf" || { rm -f -- "$_vf"; return 1; }
          else
            tmux capture-pane -ep > "$_vf" || { rm -f -- "$_vf"; return 1; }
          fi
          command vitrine terminal-capture "$_vf" "$_vshare"
          local _vc=$?
          rm -f -- "$_vf"
          return $_vc
        }

        # vghostty [-e] [-w cols] [--redact-secrets] — free: render a temporary VT capture
        # path placed on the clipboard by Ghostty (`write_screen_file:copy,vt`).
        vghostty() {
          emulate -L zsh
          local _vshare="--copy"
          local -a _vargs
          while (( $# > 0 )); do
            case "$1" in
              -e|--edit) _vshare="--edit"; shift ;;
              -w|--width)
                if (( $# < 2 )) || [[ "$2" != <-> ]] || (( ${#2} > 4 )) || (( $2 < 1 || $2 > 1000 )); then
                  print -ru2 -- "usage: vghostty [-e] [-w cols] [--redact-secrets]"
                  print -ru2 -- "vghostty: -w/--width needs a numeric column count (1-1000)"
                  return 2
                fi
                _vargs+=(--terminal-width "$2"); shift 2 ;;
              --redact-secrets) _vargs+=(--redact-secrets); shift ;;
              *)
                print -ru2 -- "usage: vghostty [-e] [-w cols] [--redact-secrets]"
                return 2 ;;
            esac
          done
          command vitrine terminal-capture --clipboard-path "${_vargs[@]}" "$_vshare"
        }
        # <<< vitrine shell integration (zsh) <<<
        """

    private static let bash = """
        # >>> vitrine shell integration (bash) >>>
        # Turn terminal output into a Vitrine image. Docs: vitrine shell-init --help

        # vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <cmd…>
        # Delegates to `vitrine run`, keeping colors under a pseudo-terminal, deriving project
        # and branch natively, masking credential-shaped arguments, and returning the command's
        # own exit status.
        vgrab() {
          local _vargs=()
          while [ "$#" -gt 0 ] && [ "${1:0:1}" = "-" ]; do
            case "$1" in
              -w|--width)
                if [ "$#" -lt 2 ] || ! [[ "$2" =~ ^[0-9]+$ ]] || [ "$2" -lt 1 ] || [ "$2" -gt 1000 ]; then
                  printf 'usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]\\n' >&2
                  printf 'vgrab: -w/--width needs a numeric column count (1-1000)\\n' >&2
                  return 2
                fi
                _vargs+=(--terminal-width "$2"); shift 2 ;;
              -e|--edit) _vargs+=(--edit); shift ;;
              --no-context) _vargs+=(--no-context); shift ;;
              --title-from-command) _vargs+=(--title-from-command); shift ;;
              --redact-secrets) _vargs+=(--redact-secrets); shift ;;
              --) shift; break ;;
              *) break ;;
            esac
          done
          if [ "$#" -eq 0 ]; then
            printf 'usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]\\n' >&2
            return 2
          fi
          if [ "${#_vargs[@]}" -gt 0 ]; then
            command vitrine run "${_vargs[@]}" -- "$@"
          else
            command vitrine run -- "$@"
          fi
        }

        # vpane [-e] [target-pane] — free: copy a terminal image of a tmux pane's visible
        # contents (colors included, via `tmux capture-pane -ep`). Captures what is
        # already on screen without re-running anything: the current pane by default,
        # or any tmux target (e.g. `vpane %1`, `vpane mysession:1.2`). -e/--edit opens
        # the capture in Vitrine's editor instead of copying the image.
        vpane() {
          local _vshare="--copy"
          if [ "$#" -gt 0 ] && { [ "$1" = "-e" ] || [ "$1" = "--edit" ]; }; then _vshare="--edit"; shift; fi
          if ! command -v tmux >/dev/null 2>&1; then
            printf 'vpane: tmux is not installed\\n' >&2
            return 2
          fi
          if [ -z "${TMUX:-}" ] && [ "$#" -eq 0 ]; then
            printf 'vpane: not inside tmux — pass a target pane (e.g. vpane mysession:1.2)\\n' >&2
            return 2
          fi
          local _vf
          _vf="$(mktemp -t vitrine-pane)" || return 1
          if [ "$#" -gt 0 ]; then
            tmux capture-pane -ep -t "$1" > "$_vf" || { rm -f -- "$_vf"; return 1; }
          else
            tmux capture-pane -ep > "$_vf" || { rm -f -- "$_vf"; return 1; }
          fi
          command vitrine terminal-capture "$_vf" "$_vshare"
          local _vc=$?
          rm -f -- "$_vf"
          return $_vc
        }

        # vghostty [-e] [-w cols] [--redact-secrets] — free: render a temporary VT capture
        # path placed on the clipboard by Ghostty (`write_screen_file:copy,vt`).
        vghostty() {
          local _vshare="--copy"
          local _vargs=()
          while [ "$#" -gt 0 ]; do
            case "$1" in
              -e|--edit) _vshare="--edit"; shift ;;
              -w|--width)
                if [ "$#" -lt 2 ] || ! [[ "$2" =~ ^[0-9]+$ ]] || [ "${#2}" -gt 4 ] || [ "$2" -lt 1 ] || [ "$2" -gt 1000 ]; then
                  printf 'usage: vghostty [-e] [-w cols] [--redact-secrets]\\n' >&2
                  printf 'vghostty: -w/--width needs a numeric column count (1-1000)\\n' >&2
                  return 2
                fi
                _vargs+=(--terminal-width "$2"); shift 2 ;;
              --redact-secrets) _vargs+=(--redact-secrets); shift ;;
              *)
                printf 'usage: vghostty [-e] [-w cols] [--redact-secrets]\\n' >&2
                return 2 ;;
            esac
          done
          if [ "${#_vargs[@]}" -gt 0 ]; then
            command vitrine terminal-capture --clipboard-path "${_vargs[@]}" "$_vshare"
          else
            command vitrine terminal-capture --clipboard-path "$_vshare"
          fi
        }
        # <<< vitrine shell integration (bash) <<<
        """

    private static let fish = """
        # >>> vitrine shell integration (fish) >>>
        # Turn terminal output into a Vitrine image. Docs: vitrine shell-init --help

        # vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <cmd…>
        # Delegates to `vitrine run`, keeping colors under a pseudo-terminal, deriving project
        # and branch natively, masking credential-shaped arguments, and returning the command's
        # own exit status.
        function vgrab --description 'run a command and copy a terminal image of its output'
            set -l _vargs
            while set -q argv[1]; and string match -qr -- '^-' $argv[1]
                switch $argv[1]
                    case -w --width
                        if test (count $argv) -lt 2
                            echo "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]" >&2
                            echo "vgrab: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        else if not string match -qr '^[0-9]+$' -- $argv[2]
                            echo "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]" >&2
                            echo "vgrab: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        else if test $argv[2] -lt 1; or test $argv[2] -gt 1000
                            echo "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]" >&2
                            echo "vgrab: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        end
                        set -a _vargs --terminal-width $argv[2]
                        set -e argv[1 2]
                    case -e --edit
                        set -a _vargs --edit
                        set -e argv[1]
                    case --no-context
                        set -a _vargs --no-context
                        set -e argv[1]
                    case --title-from-command
                        set -a _vargs --title-from-command
                        set -e argv[1]
                    case --redact-secrets
                        set -a _vargs --redact-secrets
                        set -e argv[1]
                    case --
                        set -e argv[1]
                        break
                    case '*'
                        break
                end
            end
            if test (count $argv) -eq 0
                echo "usage: vgrab [-w cols] [-e] [--no-context] [--title-from-command] [--redact-secrets] <command> [args…]" >&2
                return 2
            end
            command vitrine run $_vargs -- $argv
        end

        # vpane [-e] [target-pane] — free: copy a terminal image of a tmux pane's visible
        # contents (colors included, via `tmux capture-pane -ep`). Captures what is
        # already on screen without re-running anything: the current pane by default,
        # or any tmux target (e.g. `vpane %1`). -e/--edit opens the capture in
        # Vitrine's editor instead of copying the image.
        function vpane --description 'copy a terminal image of a tmux pane'
            set -l _vshare '--copy'
            if set -q argv[1]; and contains -- $argv[1] -e --edit
                set _vshare '--edit'
                set -e argv[1]
            end
            if not command -q tmux
                echo "vpane: tmux is not installed" >&2
                return 2
            end
            if not set -q TMUX; and test (count $argv) -eq 0
                echo "vpane: not inside tmux — pass a target pane (e.g. vpane mysession:1.2)" >&2
                return 2
            end
            set -l _vf (mktemp -t vitrine-pane); or return 1
            if test (count $argv) -gt 0
                tmux capture-pane -ep -t $argv[1] > $_vf
            else
                tmux capture-pane -ep > $_vf
            end
            if test $status -ne 0
                rm -f -- $_vf
                return 1
            end
            command vitrine terminal-capture $_vf $_vshare
            set -l _vc $status
            rm -f -- $_vf
            return $_vc
        end

        # vghostty [-e] [-w cols] [--redact-secrets] — free: render a temporary VT capture
        # path placed on the clipboard by Ghostty (`write_screen_file:copy,vt`).
        function vghostty --description 'render a Ghostty capture path from the clipboard'
            set -l _vshare '--copy'
            set -l _vargs
            while set -q argv[1]
                switch $argv[1]
                    case -e --edit
                        set _vshare '--edit'
                        set -e argv[1]
                    case -w --width
                        if test (count $argv) -lt 2
                            echo "usage: vghostty [-e] [-w cols] [--redact-secrets]" >&2
                            echo "vghostty: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        else if not string match -qr '^[0-9]+$' -- $argv[2]
                            echo "usage: vghostty [-e] [-w cols] [--redact-secrets]" >&2
                            echo "vghostty: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        else if test (string length -- $argv[2]) -gt 4; or test $argv[2] -lt 1; or test $argv[2] -gt 1000
                            echo "usage: vghostty [-e] [-w cols] [--redact-secrets]" >&2
                            echo "vghostty: -w/--width needs a numeric column count (1-1000)" >&2
                            return 2
                        end
                        set -a _vargs --terminal-width $argv[2]
                        set -e argv[1 2]
                    case --redact-secrets
                        set -a _vargs --redact-secrets
                        set -e argv[1]
                    case '*'
                        echo "usage: vghostty [-e] [-w cols] [--redact-secrets]" >&2
                        return 2
                end
            end
            command vitrine terminal-capture --clipboard-path $_vargs $_vshare
        end
        # <<< vitrine shell integration (fish) <<<
        """

    private static let zshVlast = """

        # vlast [vgrab-flags] — opt-in helper that re-runs the previous interactive command via vgrab.
        vlast() {
          emulate -L zsh
          zmodload -F zsh/parameter p:history 2>/dev/null
          local _vcmd="${history[$((HISTCMD - 1))]}"
          _vcmd="${_vcmd#"${_vcmd%%[![:space:]]*}"}"
          if [[ -z "$_vcmd" || "$_vcmd" =~ '^(vlast|vgrab)([[:space:]]|$)' ]]; then
            print -ru2 -- "vlast: no previous command to capture"
            return 2
          fi
          vgrab "$@" -- zsh -c "$_vcmd"
        }
        """

    private static let bashVlast = """

        # vlast [vgrab-flags] — opt-in helper that re-runs the previous interactive command via vgrab.
        vlast() {
          local _vcmd
          _vcmd="$(fc -ln -2 -2 2>/dev/null)"
          _vcmd="${_vcmd#"${_vcmd%%[![:space:]]*}"}"
          if [ -z "$_vcmd" ] || [[ "$_vcmd" =~ ^(vlast|vgrab)([[:space:]]|$) ]]; then
            printf 'vlast: no previous command to capture\\n' >&2
            return 2
          fi
          vgrab "$@" -- "${BASH:-/bin/bash}" -c "$_vcmd"
        }
        """

    private static let fishVlast = """

        # vlast [vgrab-flags] — opt-in helper that re-runs the previous command under vgrab.
        function vlast --description 're-run the previous command under vgrab'
            set -l _vcmd (string trim -- "$history[1]" | string collect)
            if test -z "$_vcmd"; or string match -qr '^(vlast|vgrab)(\\s|$)' -- "$_vcmd"
                echo "vlast: no previous command to capture" >&2
                return 2
            end
            vgrab $argv -- fish -c "$_vcmd"
        end
        """
}
