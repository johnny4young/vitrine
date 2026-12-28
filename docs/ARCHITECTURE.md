# Vitrine — Architecture

This document mirrors the shipping module layout in [`VitrineDomain/`](../VitrineDomain),
[`VitrineRendering/`](../VitrineRendering), [`Vitrine/`](../Vitrine), and
[`VitrineCLI/`](../VitrineCLI), plus the runtime boundaries enforced by the test suite.

## Shared code ownership

The app and `VitrineCLICore` link the same `VitrineDomain` and `VitrineRendering`
implementations. The CLI target does not compile app adapters as an allowlist.

| Responsibility | Owner | Effects and boundaries |
| --- | --- | --- |
| Signed license payload, codec, signing and verification | `VitrineDomain/Licensing/LicenseToken.swift` | Pure byte/value transformations using CryptoKit; callers supply keys. No Keychain, provider, purchase, environment or file access. |
| License storage, injected signing key and activation | `Vitrine/Pro/` | App-owned Keychain/provider and bundle configuration adapters. CLI reads its existing bounded token file and calls the shared verifier; it never activates a license. |
| Image rendering, safe rich representations and clipboard delivery | `VitrineRendering/Export/` | AppKit effects stay outside Domain. Payload construction is separate from clipboard mutation. App and CLI link one implementation, including sanitization, size limits and cooperative privacy markers. |
| Logging | Each process/module | App, CLI and rendering own their loggers; `LogCategory` in Domain owns the subsystem/category vocabulary. No app lifecycle code compiles into CLI. |
| Editor handoff | `Vitrine/CLI/EditorHandoff.swift` | Deliberately source-shared local pasteboard/URL adapter for two processes, not a render or Domain dependency. The app consumes; the CLI stages. |
| Shell integration | `Vitrine/CLI/ShellInit.swift` | Deliberately source-shared shell selection/snippet contract. Settings installs the same snippet the CLI prints. No extra module is justified for these two small integration boundaries. |
| Reproduction command | `Vitrine/CLI/CLIReproductionCommand.swift` | Deliberately source-shared pure mapping. The editor copies the line; hostless CLI tests run it through a real shell and the real parser. |
| Recipes card commands | `Vitrine/CLI/CLICookbookEntry.swift` | Deliberately source-shared sample lines. Settings copies them; hostless CLI tests parse them and pin their access tier against the real gate. |

The Domain import guard permits CryptoKit only for pure signed-token operations, not
Security or StoreKit. Hostless token tests pin the wire format and rejection behavior;
app/CLI entitlement tests continue to exercise each consumer. The source-ownership guard
checks the CLI source roots, while compilation proves it links the shared public APIs.

## CLI annotation boundary

`CLIArgumentSchema` remains the source of public flag identity, aliases, availability,
and help. `CLIArgumentParser` consumes tokens in argv order and resolves syntax using
its existing value validators. `CLIAnnotationArguments` owns only invocation-local
annotation state, modifier compatibility, and projection into `CLIOptions`.

Point annotations share position/style rules; geometric groups keep their own points
and final per-kind style. Repeated marks retain order within each kind, while a later
style flag applies to every mark of that kind, including earlier marks. The render
model keeps its existing canonical order: callout, counter, arrows, lines, rectangles,
highlighters, then blur boxes. Blur remains visual only and does not sanitize sidecars.

Annotation semantic validation runs at the same position in the broader compatibility
pass and in the same kind order, so multiple invalid options keep their established
first diagnostic. Token syntax errors still occur before that pass. No CLI flag, default,
output type, recipe precedence, entitlement boundary, or supported API changes.

## Product and distribution boundaries

Vitrine has one open-core product contract, not separate demo and paid render engines.
There is **no expiring trial**: the indefinitely usable free core is the evaluation
surface, while PRO gates only additive output and automation at UI/CLI/system edges.
The render core never reads entitlement state, and the app never manufactures a temporary
PRO entitlement or a trial clock. This removes an entire expiry/offline/recovery state
machine and keeps free and PRO pixels on the same deterministic path.

Homebrew and the signed, notarized DMG are the canonical distribution channels. They
share the direct-download build, Sparkle updater, offline signed-license provider, and
embedded CLI; Homebrew additionally places the CLI on `PATH`. The optional App Store
build is a secondary GUI-only variant selected at build boundaries: it removes Sparkle,
network-backed features, and the CLI, and resolves PRO through StoreKit. Channel-specific
capabilities are compiled and entitlement-gated explicitly rather than discovered at
runtime.

The public binary floor is macOS 15 Sequoia on Apple silicon: every target builds for
`arm64` only, macOS 26-only capabilities (`FoundationModels` alt-text drafting and ImageIO
AVIF encoding, with heuristic alt-text and PNG/PDF/HEIC export on macOS 15) and macOS
15.4+ pasteboard inspection are availability-gated with clean fallbacks, and required
runtime qualification covers Tahoe. A separate scheduled Xcode 27 preview lane compiles and unit-tests
the same source on GitHub's `xcode-27` preview image, and each run's job summary records the
host macOS; it is an early toolchain warning, not a claim of macOS 27 runtime support. A future runtime becomes supported only after its runner is GA
and the complete build, UI, visual, performance, and clean-Mac gates are promoted to the
required matrix.

## Experience: menu-bar status item + panel

The app lives behind an AppKit `NSStatusItem`. Clicking the icon opens an
application-defined `NSPopover` whose SwiftUI content provides the capture action,
recent captures, theme shortcuts, and explicit command rows:

```
<>  [menu-bar icon: code glyph inside viewfinder corners]
├── 📋 New Capture from Clipboard            (optional global shortcut)
├── 🖼️  Render Clipboard As…                 ▸
├── 🕘 Recents                               View history →
├── 🎨 Theme shortcuts
├── ───────────────
├── ✏️  Open Editor                           ⌘E
├── 🌐 New Web Snapshot
├── 🪪 New Social Card
├── ⚙️  Settings…                             ⌘,
├── ❓ Vitrine Help                           ⌘?
├── ℹ️  About Vitrine
└── ⏻  Quit Vitrine                          ⌘Q
```

- **Primary action — "New Capture from Clipboard"** (quick mode): reads `NSPasteboard`,
  detects code vs URL, detects the language for code, renders code with **your saved
  settings**, and leaves the result on the clipboard (**auto-copy configurable**) or
  saves it — **without opening any UI**. When the user turns on URL screenshots in
  Settings ▸ Input (off by default), URL input opens Web Snapshot prefilled with the URL;
  the direct-download build then renders it locally with `WKWebView` after the first-use
  privacy disclosure.
- **"Open Editor"** opens the window with live preview and controls (theme, padding,
  font, background) to tweak before exporting.
- **Recent rows** reopen or re-copy the latest captures; the history link opens the full
  gallery.
- **Theme chips** change the saved default theme without opening the editor.

**Technical decision:** production uses a minimal `VitrineMenuBarHelper` child process
as the painted `NSStatusItem` owner. Control Center can retain every item associated with
the main process in an unpainted state even while AppKit reports it visible; a fresh
process identity avoids that host state. The helper inherits the app sandbox, contains no
product model, and reads no clipboard, settings, recents, or rendered content. A click
sends only both process identifiers, a per-launch token, and the pointer location over a
distributed notification. The main process validates all of them and
`StatusItemController` anchors its existing model-backed SwiftUI popover at that point.
The helper remains a raw executable in `Contents/MacOS`, but Xcode embeds its generated
Info.plist in the Mach-O `__TEXT,__info_plist` section. That gives the sandbox initializer
the stable `com.johnny4young.vitrine.menubar-helper` identity Tahoe requires before
Swift reaches `main`, without turning the paint-only child into a login item or a second
application bundle.

Before spawning it, the launcher reads both code signatures through Security.framework
and requires the same non-empty team identifier. Developer ID, App Store, and properly
signed development builds satisfy that inheritance boundary. Ad-hoc source builds do
not; they keep the in-process status item instead of repeatedly launching a child that
Tahoe would terminate in `libsecinit` before `main`.

The helper watches the exact containing app process via event-driven process exit sources
(`DispatchSource.makeProcessSource` and `NSWorkspace` notifications) plus KVO status-item
visibility observation — zero idle polling timers — and exits with it. The main app
monitors the helper and relaunches it if needed, retaining a stable in-process
`NSStatusItem` only as a launch fallback and for UI automation. This keeps one source of
truth for every command and prevents a second menu implementation from drifting.
Argument parsing, exact PID/bundle owner matching, watchdog decisions, and historical
status-item visibility repair live in a pure contract shared by both targets. Unit tests
therefore exercise the helper's lifecycle policy without launching a second process or
painting an item into the developer's real menu bar.
Fallback-item teardown does not own the shared panel lifecycle. The external positioning
window also remains visible while the main app is inactive because the initiating click
belongs to the helper process. Vitrine therefore owns popover dismissal and monitors
pointer events plus workspace activation explicitly: events from the main app and its
helper stay inside the same interaction surface, while another process closes the panel.
The panel remains open while idle, then follows native menu behavior after an outside
interaction, focus change, Escape key, icon toggle, or explicit command action. SwiftUI
handles the cancel command, backed by a local AppKit key monitor when no control owns
focus. All close paths converge on the popover delegate lifecycle so monitor and anchor
cleanup cannot drift between input mechanisms. The large editor remains a separate
AppKit-hosted window. The global hotkey triggers quick mode or the editor depending on
the user's preference. New installations have no global shortcut until the user records
one in Welcome, Help, or Settings → General. Clearing the recorder disables it. A
machine-local, idempotent migration runs in `AppEnvironment` before the style schema
is stamped: existing assignments and explicit disabled values are preserved; legacy
installs with no saved value retain their former ⇧⌘S behavior. Resetting or importing
appearance settings does not reset this policy. The focused app’s local File-menu
⇧⌘S command remains independent of global registration. Development and UI-automation
runs can open that same popover at a validated current-screen anchor through an explicit
launch hook. Panel behavior tests
and screenshot tours therefore exercise the production content and dismissal lifecycle
without depending on whether the status item has usable accessibility geometry.

`StatusItemController` is also the menu-bar composition boundary. It retains one
`AppEnvironment` and supplies that graph, plus the explicitly owned feedback presenter
and window-navigation operations, to `MenuBarContent`. Every quick-capture entry from the
panel resolves settings, recents, Brand Kit watermark eligibility, and recovery actions
from that same graph. Panel rows route through the injected navigation value; only its
live adapter reaches the reusable AppKit window owners or terminates the process. Image
and source-copy outcomes enter the lifecycle-owned feedback presenter, which updates the
transient HUD and the status retained by the open panel together. The global hotkey and
application-menu command enter the same capture operation with the app-wide environment.
This keeps the render, history write, and any later recovery render aligned without
making the UI lifecycle presenter part of the data-store graph. The feedback presenter
likewise receives HUD display and recovery navigation as operation values, so neither
coordinator needs to construct UI during tests.

## Capture-history retention

Quick capture resolves `CaptureRetentionPolicy` before constructing a history record or
thumbnail. Explicit redactions use the shared sanitized representation. A heuristic match
requires a one-capture decision; absent consent means no write. The export already requested
by the user is not changed by that history decision. `RecentsStore.record` is the production
boundary and the legacy-shaped `add` API enforces the same policy rather than bypassing it.
A generation check invalidates older consent when history is cleared, disabled, or replaced
by a newer capture. Consent is never persisted.

`HistoryArchiveRecovery` reads valid records from partially damaged arrays without altering
original stored bytes or pruning cached previews. Mutations remain blocked until explicit
recovery or purge. The observable store owns the global history toggle, shared by Settings
and all gallery windows; disabling retention does not delete data. `RecentsStore.storage`
reports the capture count and the bytes of the archive and cached previews; it is refreshed
from the writes and cache scans each mutation already does, so reading it never touches the
disk. A damaged archive counts its original bytes until recovery. Previews render at the
capture's natural canvas size, 640 px wide and cropped from the top-leading corner past 1:2
or 4:1, so the gallery's `MasonryLayout` hangs each capture at its own shape; previews cached
at an earlier format are pruned as orphans, and the gallery renders any missing preview when it opens. A launch over an isolated
defaults suite keeps its previews in a temporary directory, so it never prunes the real cache.
See [HISTORY.md](HISTORY.md) for the user-visible contract and limitations.

## Clipboard integration

- **Input:** on trigger (hotkey or menu) it auto-reads
  `NSPasteboard.general.string(forType: .string)` → the code is already loaded, no
  manual paste.
- **Output:** `Copy` writes the `NSImage` PNG to `NSPasteboard` → paste straight into
  Notion, Slack, X, Keynote.
- **Language detection** on paste (heuristic + manual override via the picker).
- **Permission:** a clear `NSPasteboardUsageDescription`; content **never leaves the
  Mac** (no network by default).
- **Panel summary:** opening the menu-bar panel lists pasteboard types and runs the silent
  URL pattern check, which also matches code containing a URL, so it only hides the line
  when URL capture is on. Under `accessBehavior == .alwaysAllow` it also reads the text
  on a serial queue and keeps its language and line count. Text up to 16 KB is also kept,
  with terminal RTF upgraded to ANSI as a capture reads it, only while the panel is open:
  the panel renders it small as a preview of the next capture through the capture's own
  interpretation and geometry, and drops the text when it closes. Text is not read when
  marked concealed, transient or remote at the time of the read.

## Color management

PNG export is **sRGB by default**, and the exporter tags every image deliberately
rather than trusting `ImageRenderer`'s default: each render is redrawn through a
Core Graphics context in the chosen ICC space, so the embedded profile travels
with the file. sRGB is the safe choice because browsers, Slack, X, Keynote, and
non–color-managed viewers all assume it, so a screenshot looks the same
everywhere; **Display P3** is offered only as an explicit advanced option in
*Settings → Export → Advanced* — it keeps the wider gamut of a P3 display, but a
viewer that ignores the embedded profile renders P3 values as if they were sRGB,
which oversaturates the image, so it is opt-in rather than the default. Both
profiles preserve a real alpha channel: a transparent background exports with
true transparency (its empty pixels stay fully clear, `(0,0,0,0)`) and is never
composited over an opaque matte, so the result drops cleanly onto any slide or
page background.

## Raster resource budgets and failure contract

Every raster render/export path preflights `RenderBudget` after layout resolves the logical
canvas but before `ImageRenderer`, Core Graphics, or WebKit creates the potentially large
bitmap. Small fixed-size sampling/thumbnail operations derive from an already bounded image
and retain their own hard caps. The value-only render policy accounts for logical
dimensions, render scale, total pixels, and estimated simultaneously live buffers using
overflow-safe integer arithmetic. Preview and export use separate ceilings: preview
remains responsive, while export permits larger intentional output without granting an
unbounded allocation.
Full-page Web Snapshot height is clamped from the same axis, pixel, and estimated-byte
constraints before `WKWebView.takeSnapshot` is called, and the returned image is checked
again before board composition.

`RenderBudgetError` is the shared typed failure boundary: `tooLarge`, `allocationFailed`,
`encodingFailed`, and `cancelled`. The app, CLI, App Intents, batch exporters, social cards,
comparison boards, Web responsive boards, pasteboard, and file writers preserve those
categories instead of turning them into a blank image, partial success, or process-level
allocation failure.
User-facing adapters own concise recovery copy; the core error never exposes a file path or
platform allocation detail.

## Vector export

The supported scalable format is **PDF**, not SVG. This is a deliberate decision,
not a partially implemented export feature.

**Finding — there is no faithful full-canvas SVG path.** SwiftUI, `ImageRenderer`,
and AppKit expose no API that emits the rendered code canvas as vector SVG. A code
snapshot's text is laid out and rasterized by the text system (per-glyph kerning,
ligatures, sub-pixel positioning, theme attributes), and `ImageRenderer` can hand
back only a `cgImage`, an `nsImage`, or a `CGContext` it draws into — which is how
`ExportManager.pdfData` produces a real, color-managed vector PDF. There is no
public path that re-emits that glyph layout as SVG `<text>`/`<path>` vectors. So:

- **PDF is the vector format** offered in the export menu (`ExportFormat.pdf`,
  `isVector == true`); PNG, HEIC, and AVIF are the raster options. The picker labels this honestly
  (`ExportFormat.summary`).
- **No fake SVG is shipped.** Vitrine never writes a `.svg` that is merely a raster
  PNG wrapped in an `<image>` element — that would be a raster file with a vector
  extension. PDF preserves a transparent background (real alpha, no matte), the
  same guarantee as the PNG path.

## Code steps as video

A capture's code steps export as an MP4, a GIF or one PNG per step, from the editor and from
`vitrine steps`. Both share one path in `VitrineRendering/Export/`:

- `CodeStepTimeline` (Domain) holds each step's length, the fixed 0.6 s transition the stage
  also plays, the stage's easing curve, and folds the frames of a hold into one run.
- `CodeStepFrameRenderer` renders on the main actor through `ImageRenderer`, like every
  export. Frames share one logical size (the destination's, or the largest step's), so the
  card sits centered on the background. A transition is the stage's token morph frozen at the
  frame's eased progress; under Reduce Motion, with line rows or wrapping, or where tokens
  can't pair, the two held steps cross-fade.
- `CodeStepVideoEncoder` is an actor: AVAssetWriter H.264 at 30 fps (up to 3840 × 2160), or an
  ImageIO GIF at 15 fps (up to 960 px), whose holds are single frames with long delays.
  `CodeStepVideoExporter` hands it one frame at a time, so the renderer keeps at most the two
  steps a transition joins (a GIF keeps its downscaled frames until it finalizes); cancelling
  deletes the partial file.
- A step with a detected secret, fewer than two steps, or a capture that steps refuse
  (redactions, blur boxes, terminal output, images) is refused before any frame renders.
  `ExportPreflight(steps:of:payload:)` checks everything else, personal data in any step and
  secrets in the header or annotation text: the editor asks before the sheet opens, without
  offering a redaction, and the CLI warns once per flagged step and once for the shared text.

## Syntax-highlighting memory and responsiveness

`HighlightManager` owns one long-lived Highlight.js context, but its derived output is
disposable. Five deterministic `CostLimitedLRUCache` instances cover the native attributed
string, SwiftUI bridge, row split, terminal bridge, and terminal row split. Each cache is
bounded by both count and a conservative four-MiB estimated-cost budget (at most 20 MiB across
all five estimates); a theme key contains
the built-in stylesheet name or the complete custom palette rather than a mutable display id.
This prevents stale custom-theme colors and replaces the former FIFO behavior, where a hot
document could be evicted by a one-off inspector/render combination.

The accepted source-file ceiling and the interactive-highlighting ceiling are deliberately
different contracts. A source can still be loaded up to the shared five-MiB safety limit, but:

- syntax sources up to 32 KiB may enter the derived caches;
- Plain Text sources that are mostly diff hunks use the diff grammar. Others over 8 KiB pick
  their grammar from samples of the start, middle, and end that add up to 8 KiB, then are
  highlighted whole in it, because auto-detection runs every bundled grammar;
- 32–128 KiB sources are highlighted without caching and use a 250 ms trailing editor debounce;
- sources over 128 KiB remain editable and renderable as theme-legible plain text, with an
  explicit editor notice instead of a silent visual change.

The ordinary editor and preview debounces remain 100 ms and 90 ms respectively. Entering the
large-document fallback clears existing token colors once; later keystrokes inherit plain typing
attributes rather than recoloring the whole document. Terminal captures keep their separate
parser/emulator semantics and bypass caches above 32 KiB; their deeper large-stream policy belongs
to the terminal reliability boundary rather than pretending ANSI input is syntax highlighting.

## Bounded static image pipeline

`BackgroundImageStore` applies one contract to backgrounds, foreground screenshots, Brand Kit
logos, drag/drop, remote downloads, and CLI image inputs. It reads at most 25 MiB, then
`ImageDecodePolicy` inspects ImageIO source and per-frame status plus dimensions with caching
disabled. Import validation therefore does not allocate every frame merely to prove that metadata
is plausible; truncated containers fail the completeness check, frame tables are capped at 256,
and cumulative source geometry is capped at 64 megapixels.

Vitrine produces static artifacts, so an animated source has an explicit **first-frame** contract.
The resolver never uses `NSImage(contentsOf:)`, which can retain a full-resolution animated
representation. It asks ImageIO for one orientation-corrected thumbnail and constrains that decode
to the interactive `RenderBudget` (16 megapixels and an 8,192-pixel axis ceiling) before creating
the AppKit image. The process cache is still cost-bounded at 256 MiB, but its cost now reflects the
actual downsampled surface rather than unbounded source metadata.

Picker, drag/drop, remote, Brand Kit, and image-memory-journey imports run bounded read,
validation, hashing, atomic persistence, and first decode on Swift 6.2's explicit concurrent
executor. The main actor publishes the reference and creates/caches the final `NSImage` only after
that work completes. Existing stored references retain a synchronous bounded fallback so launch,
CLI, and migration behavior remains compatible.

Remote image transport does not iterate `URLSession.AsyncBytes` one byte at a time. A dedicated
ephemeral `URLSessionDataDelegate` feeds the chunks delivered by Foundation into a
subtraction-safe collector. A known oversized `Content-Length` is rejected before body delivery;
otherwise the first chunk that would cross 25 MiB is rejected without being appended and the data
task is cancelled before the typed `tooLarge` error resumes its caller. The same one-shot state
machine makes caller cancellation authoritative while retaining the public-to-private redirect
block.

## Terminal rendering: two engines

Terminal capture is not "syntax highlighting with an ANSI palette". Two structurally
different programs write to a terminal, and rendering either one the other's way
produces a wrong image, so `VitrineDomain/Terminal/` and `VitrineRendering/Terminal/` ship **two renderers
behind one entry point**. The user-facing guide is [TERMINAL.md](TERMINAL.md); this section is
the design rationale behind it.

`ANSIRenderer.styledRuns(_:columns:)` is the router. Both engines return `[ANSIRun]`,
so everything downstream — image layout, themes, the copyable sidecars — is identical
whether the source was `git log` or `htop`.

**The routing decision.** `TerminalScreen.usesScreenAddressing(_:)` inspects the byte
stream for evidence that the program is addressing screen *cells* rather than
appending *lines*:

| Sequence                      | Meaning                       | Why it is a trigger                        |
| ----------------------------- | ----------------------------- | ------------------------------------------ |
| `ESC[?1049h` / `?47h` / `?1047h` | enter the alternate screen | the unambiguous signature of a TUI         |
| a second `ESC[2J` (`ED 2`)    | erase whole display, twice    | one is the `clear` idiom; two mean a repaint loop |
| `ESC[…d` (`VPA`)              | absolute row                  | positioning implies a fixed screen          |
| `ESC[…r` (`DECSTBM`)          | scroll region                 | only a screen model has regions             |
| `ESC[…H` / `f` (`CUP`) past home | absolute cell               | home alone is ambiguous, so it is excluded  |

Plain colored output carries only `SGR`, so `git`, `ls`, and a test run never trip
this and stay in line mode.

**Line mode is the correct answer, not the fallback.** Scrolling output has no final
frame — the transcript *is* the artifact, and a reader expects every line of it. So
line mode parses the whole stream verbatim after `ANSIRenderer.normalize(_:)` cleans
the control bytes a pseudo-terminal leaves behind (`\r` redraws, `\b` backspaces,
stray `^D`/BEL from `script`), keeping tab, newline, and ESC for the parser. A redraw
erases glyphs only: the SGR and OSC 8 escapes emitted on an erased line are kept, so the
text drawn after it keeps the pen state a terminal would show.

**Grid mode deliberately skips `normalize`.** That function collapses exactly the
`\r`/`\b` sequences the emulator needs to interpret as cursor motion, and strips
escapes it depends on. Feeding normalized text to the cell buffer would destroy the
input it exists to replay. `TerminalScreen` instead replays the stream into a
two-dimensional buffer of `TerminalCell` and reports the final frame — including
scroll regions, scroll up/down, and `ICH`/`DCH`/`ECH`. It also snapshots the alternate
frame before an in-alt full clear, because `nvim` and `lazygit` erase the screen
*before* leaving the alt buffer on exit, which would otherwise capture a blank screen.

**The progress-bar idiom is handled in line mode, on purpose.** Spinners (`ora`, npm,
cargo) emit `EL`/`CHA` but never address the screen, so routing them to the grid would
be wrong. `ANSIRenderer.lineEdit(finalByte:params:)` maps them where `\r` is already
handled:

| Sequence           | Mapped? | Reason                                                        |
| ------------------ | ------- | ------------------------------------------------------------- |
| `EL 1`, `EL 2`     | discard the line | with no column model, both erase the whole emitted line |
| `CHA` (empty or 1) | return to the line start | what `\r` means: the line is replaced once something is drawn or erased there |
| `EL 0`             | discard the line only after a return to its start | otherwise the cursor sits at the end of the emitted text, so it is a no-op |
| `CUU`/`CPL`, `CUD`/`CNL` | move to the line *n* rows up or down | multi-line renderers (log-update, listr2, buildkit) redraw a block in place |
| `CHA n>1`          | left to the parser | without a real cursor the options are to pad or truncate, and truncating deletes text a program aligned |

A return to the line start (`\r`, `CHA 1`, or a cursor move onto another line) does not
erase by itself, so `script`'s `\r\r\n` for a program that writes CRLF keeps its line.

**Cell width is a model, not a font question.** `CharacterWidth.displayWidth(_:)`
classifies each scalar as two columns (CJK, emoji), one, or zero (combining marks), so
a frame dense with wide glyphs does not drift column by column. The caveat is
downstream and honest: the image is laid out as flowed monospaced text, so *pixel*
alignment of a wide glyph still depends on the code font's advance. The cell model is
exact; the rendering is as good as the font.

**Width is inferred unless pinned.** `inferColumns`/`inferRows` derive a replay size
wide enough that no addressed cell or printed line wraps early. The error is
deliberately asymmetric: the grid trims trailing blanks, so over-estimating is
harmless, while under-estimating wraps a TUI's content wrong — hence a floor of 80
columns. Erases fill with the pen's background (`bce`, as xterm and Terminal.app do), so
a colored bar extends to the inferred right margin. `vgrab -w <cols>` and `vitrine render --terminal-width` pin the width
instead, so wraps match what was on screen.

**Verifying a change.** `ANSIRenderer.plainText(_:columns:)` returns the reconstructed
visible text and backs the `--text-sidecar` output, so a terminal-rendering change can
be asserted as text rather than compared as pixels — diff the sidecar, not the PNG.

## Comparison-board composition

The reusable comparison core accepts two to four finished `RenderedAsset` values and
produces one color-normalized `RenderedAsset`. `ComparisonBoard` is deliberately
path-free: each item contains rendered pixels plus a short user-visible label and
optional detail, never a source URL, security bookmark, or identifier into Recents.
Composing or exporting a board therefore cannot trigger an implicit file read.

`ComparisonBoardComposer` resolves row and column counts before rendering and gives
every item an equal, aspect-fit image area. Automatic layout keeps two or three items
in one row and uses a two-by-two grid for four; explicit horizontal, vertical, and grid
layouts are deterministic alternatives. The slider layout resolves two items into one
card through `Metrics.wipe`, whose whole-point geometry the composer draws and the
editor's divider control reads; each capture is clipped to its side, never stacked, and
any other item count draws as automatic. The finished image goes through the same color
normalization and PNG/PDF encoders as every other capture. This generic core remains
separate from `ResponsiveBoardComposer`, whose variable-width cards and viewport labels
are specialized for web snapshots.

The app workflow keeps that core behind two explicit state boundaries. Recents enters an
ephemeral selection mode backed by `ComparisonBoardSelection`, which owns ordered capture
identifiers only until the user cancels or creates a board.
`ComparisonBoardWindowController` then renders the selected captures once and hands
finished pixels with fresh draft-local identities to a `ComparisonBoardDraft`; later
caption, layout, and reorder edits never reread Recents or a source document. That one
render uses and retains the active output scale, preventing later Settings changes from
enlarging one-times source pixels. The controller injects app settings, feedback, and
sharing into `ComparisonBoardEditorView`, so the SwiftUI editor does not discover
process-global stores, HUDs, windows, or share services. `ComparisonBoardPreview` keeps
rendering, validation, and renderer-failure states distinct while retaining the last good
image during a debounced refresh. File encoding belongs to `ComparisonBoardExporter`,
which renders once through the draft's captured scale and sends the resulting pixels
through the shared raster/PDF encoders. Closing the window releases the entire draft and
preview, and no board state enters `UserDefaults` or restoration.
`ComparisonBoardPresenterWindowController` shows the scene crops the exporter makes in a
separate presenter window; it holds those pixels only while open and closes with the board.

## Command-line renderer

`vitrine render input.swift --out image.png` renders code to an image from the
command line, for docs pipelines and automation. It is a separate **`VitrineCLI`**
executable (built as `vitrine-cli` and exposed on `PATH` as `vitrine`) that links the
**`VitrineCLICore`** static library; the GUI app is unchanged.

**Hosting strategy.** `ImageRenderer` and AppKit text layout require AppKit on the **main
actor**, so a plain SwiftPM executable that never starts AppKit cannot render. Two
options were evaluated: (a) bundle a headless helper the CLI drives over IPC, or (b)
make the CLI itself a minimal AppKit host. Vitrine uses (b):
`CLICommandLine.run()` (`VitrineCLI/CLICommandLine.swift`, the only call in `main.swift`)
brings up the shared `NSApplication`, sets the **accessory**
activation policy (no Dock icon, no app-switcher entry, no menu bar), renders
synchronously on the main actor, and exits — it never shows a window and never calls
`app.run()`, so there is no UI and no event loop to get stuck in. This approach has no
IPC surface and keeps the render in-process where it can reuse the app's exact pipeline.

**Capability boundary.** `vitrine run`, `vgrab`, and `vpane` dispatch the deliberately
constrained `terminal-capture` command. It always resolves terminal language, requires
clipboard copy or editor handoff, and its parser allowlist accepts only capture width,
secret redaction, and filename/title context. That basic path is free. General `render`,
`multi-size`, `batch`, and `steps` remain PRO and verify the signed offline token at the executable
boundary before file work. `CLIOptions.Command.requiresPro` uses an exhaustive switch
so every future command must make an explicit product decision; a new general flag
remains unavailable to the free command until its allowlist is deliberately changed.

**Pixel-identical output.** The CLI does not re-implement or separately compile rendering.
App and CLI link the same `VitrineDomain` value/policy module and the same static
`VitrineRendering` engine containing `SnapshotCanvas`, `ExportManager`, `RenderBudget`,
the image policy/store, and `HighlightManager`. The CLI does not compile app lifecycle,
windows, Settings, menu-bar, onboarding, Recents, StoreKit, or WebKit UI. The thin CLI
layer lives in `Vitrine/CLI/` and compiles into `VitrineCLICore`, together with the command-line
entry adapter. Clipboard delivery comes from `VitrineRendering`; offline token verification
comes from `VitrineDomain`. No app adapters are compiled into the CLI. The executable and the hostless `VitrineCLITests` bundle both link that library,
because a tool target cannot be imported by tests. The app compiles only `EditorHandoff`
and `ShellInit` from `Vitrine/CLI/`. `CLIArguments` is the stable dependency-free
facade. `CLIArgumentSchema` is the single catalog for parser-owned commands, option
identities, aliases, value arity, constrained-command availability, mode-only validation,
and generated help. `CLIArgumentParser` consumes tokens and dispatches those stable
identities into mutable invocation state; `CLIArgumentValidation` retains cross-option
semantics and materializes `CLIOptions`; and `CLIArgumentValues` handles catalog and
range conversion. `CLIOptions` then builds a `SnapshotConfig` with the **same**
preset/theme precedence the GUI uses.
`CLIRenderer` is the stable operation facade, `CLIRenderResources` owns temporary
background and watermark preparation, `CLIBatchRenderer` owns folder discovery and
batch reporting, and `CLIOutputWriter` owns artifact preflight, shared encoding, and
sidecars. The output component still calls the unchanged `ExportManager`; none of these
boundaries introduces a second render implementation. Because the inputs and pipeline
are identical, a CLI render has the same normalized RGBA pixels as the app's export for
the same options. A focused output-contract test compares those pixels directly, while
the pinned golden suite protects the shared engine's visual contract.

**Portable workspace recipes.** `WorkspaceRecipeDocument` is a versioned JSON envelope
over the existing `StyleSnapshot` model. It can add portable header metadata, output
defaults, and one embedded custom theme, but it cannot encode source, workspace, or
output paths. The CLI accepts a recipe only through an explicit `--recipe <path>`;
`CLIRecipeLoader` requires a regular file, caps it at 1 MB, and never searches parent
folders, repositories, or app storage. `CLIRecipeCommand` provides stateless
`recipe validate` and `recipe show` inspection without creating a machine-local registry.
Configuration resolution stays deterministic: built-in defaults, destination sizing,
recipe values, an explicit built-in style preset, then explicit CLI flags. Recipe
inspection runs before AppKit initialization and the PRO render gate. Machine-local
workspace-to-recipe associations stay at an app-owned boundary and are never serialized
back into the portable document. `WorkspaceRecipeStore`, constructed by
`AppEnvironment`, persists only read-only security-scoped folder and recipe bookmarks
plus leaf display names. It resolves the most-specific associated ancestor only when a
source file is explicitly dropped, then `AppSettings.applyWorkspaceRecipe` preserves the
document and applies every app-representable style, metadata, destination, and output
value. A custom recipe canvas remains CLI-only and is reported as such by Settings.

**Session-only living snapshots.** `LivingSnapshotSession` belongs to one
`EditorSession`, not to `AppEnvironment` or a persistent store. The **Live file** picker
is the only entry point: it selects one source file, applies the same bounded text loader
used by drag and drop, and retains that file's security scope only while the editor
window remains open. Filesystem access sits behind an async, `Sendable` `FileClient`.
Swift 6.2 `@concurrent` entry points move metadata lookup and the bounded descriptor read
off the main actor; the shared bounded reader rejects descriptor size, modification-time,
and change-time changes between admission and completion, including same-length
in-place rewrites. It does not promise snapshot isolation against arbitrary writers.
Decoding policy stays centralized, and editor state is applied only
on the main actor. A 650 ms task compares file size, modification date, resource
identifier, and filesystem file/volume numbers; including inode identity detects editors
that save by atomically replacing the file instead of mutating its original inode.
Content is read only after the stamp changes. Explicit reload brackets its content
read with metadata checks and remembers a stamp only if both checks agree. Changed
or unavailable evidence leaves the stamp unknown, so the next poll retries instead
of associating newer path metadata with older bytes.

The session records the last text it applied. When the editor still equals that baseline,
a saved version replaces it and clears content-bound marks through the normal
`LoadedFile.apply` policy. When the user has edited locally, the disk version becomes a
visible pending change and requires **Reload** or **Keep**; it never overwrites the
draft in the background. A transient read failure does not advance the observed stamp,
so the same atomic save remains retryable. Replacing the document through another input,
loading an image, closing the window, restoring a draft, or stopping the watcher releases
the scope and cancels polling, picker reads, and content reads. Each replacement also
invalidates a monotonic generation. That second guard rejects a late filesystem result
even when cancellation cannot force an in-progress POSIX read to return immediately.
Only one content read is session-owned at a time. The URL, watcher, tasks, and security
scope are excluded from window restoration and app defaults; ordinary file drops remain
one-time imports.

**Test boundaries.** `Tests/CLI/` mirrors the production responsibilities and runs in
the hostless `VitrineCLITests` bundle, without launching the app: focused
suites cover entitlement, version and catalog contracts, argument parsing and
validation, configuration, rendering, and output behavior. Batch argument contracts
and filesystem rendering have separate suites because one is pure option validation
while the other creates real artifacts. `CLITestSupport` centralizes repository paths,
isolated scratch directories, and generated image fixtures without hiding assertions or
renderer calls.

**Defaults** match the app: a bare `vitrine render input.swift --out image.png` uses
`SnapshotConfig()`'s defaults (One Dark, JetBrains Mono, aurora background) at the
app's default scale. `--quiet` suppresses the success summary without hiding errors,
and `--json` swaps human success text for structured `render`/`batch` summaries; the
two flags are mutually exclusive so scripts cannot request JSON and suppress it.
`--theme`, `--language`, `--preset`, `--scale`, `--format`
(`png`/`pdf`/`heic`/`avif`), `--profile` (`srgb`/`p3`), `--font <family>`,
`--font-ligatures`, `--no-font-ligatures`, `--transparent`, `--background <id>`,
`--background-color <hex>`, `--background-image <path>`, `--background-fit <fill|fit>`,
`--background-blur <0...40>`, `--background-dimming <0...1>`, style controls
(`--font-size`, `--padding`, `--padding-mode`, `--corner-radius`, `--shadow-radius`,
`--shadow-mode <off|soft|adaptive>`, `--wrap-columns`, `--line-numbers`, `--no-chrome`, `--shadow`, `--no-shadow`, `--highlight-lines <spec>`,
`--redact-lines <spec>`, `--redact-secrets`, `--redaction-cover <bar|blur|color>`, `--focus-lines`, `--no-focus-lines`,
`--other-lines <normal|dim|blur|grey>`,
`--diff-bands`, `--no-diff-bands`, `--diff-stats`, `--no-diff-stats`,
`--diff-context <0...5>`, `--diff-view <unified|split>`, `--diff-word-marks`,
`--no-diff-word-marks`, `--diff-hunks <list>`,
`--diff-line-numbers <rows|old|new|both>`), and the header controls (`--window-title`,
`--filename`, `--title`, `--caption`, `--language-badge`, `--no-language-badge`) and
an explicit `--recipe <path>` override individual choices.
Line specs are strict 1-based line/range lists such as `3,7-9,12`, so automation fails
loud instead of silently dropping malformed fragments; `--redact-secrets` reuses the
same deterministic `SecretScanner` as the editor and merges detected rows with any
manual `--redact-lines` ranges. Redacted rows are replaced with `[redacted]` before
copyable sidecars are written. Without the flag, `ExportPreflight` reports the same
matches plus personal data (`SecretScanner.scan(_:includingPersonalData:)`: email
addresses, IP addresses, Luhn-valid card numbers) in the app, CLI, MCP and Shortcuts: the CLI
warns on stderr, the MCP server appends the same preflight warning to its tool response
for code and terminal renders whenever findings are unredacted, the app's export actions
ask first, and the Shortcuts `RenderCodeImageIntent` fails with an actionable error unless
`redactSecrets` covers every flagged row or `allowSensitiveExport` opts in explicitly;
Lines › Scan and `--redact-secrets` redact the same rows.
History retention and run headers keep scanning for secrets only, and a step video refuses only
secrets. `RedactionCover` (bar, blur, color) decides how `CodeLinesView` covers a
redacted row; every cover draws over the same neutral mask, never the source text. The scanner is a conservative line-based heuristic,
not a guarantee that all credentials are detected. Provider patterns run independently
of generic assignment parsing; the latter excludes constructor calls, a type name
directly followed by `(` such as `passwordField = NSSecureTextField()`, only when no
later quoted content needs protection. Quoted values, other bare values and a value
followed by a spaced parenthetical remain detected. A word-boundary assignment scan
and separate name check avoid nested greedy rescans. No line-length cutoff is used. A
deterministic positive/negative corpus covers issuer tokens, PEM blocks, Unicode/CRLF
and call-expression false positives; megabyte-scale adversarial cases enforce a
three-second hard ceiling and assert that secrets at the end of long lines are still
found. For single-file renders, known output extensions
(`.png`, `.pdf`, `.heic`, `.avif`) infer the export format when `--format` is omitted; if an
explicit `--format` is present, the extension must match so automation never receives
mislabeled bytes. For piped input, `--stdin-name <name>` supplies filename context for
extension-based language inference and default metadata while still reading the source
only from standard input.

`--lines <first-last>` renders one span of a file or stdin. `CLISourceLines` slices rows at
U+000A, the same rule as `LineSplitter.lineCount` and the redaction pass, and the gutter
starts at the span's first line (`SnapshotConfig.firstLineNumber`). `--highlight-lines` and
`--redact-lines` name file lines and are remapped onto rendered rows; a redaction wholly
outside the span, `--format-code`, `--edit`, Git diffs, images, batches and terminal output
are refused. The stderr secret warning names file lines too. For a file, `CLISourceOrigin`
titles the window with the work tree's folder and file name, reading `.git` and `HEAD` as
small regular files (never running Git) and never naming the home folder or `/`.

`vitrine run [options] [--] <command…>` (`CLIRunCommand`) is `vgrab` without the shell hook.
It validates its options as `terminal-capture` options (so it stays free), then starts
`/usr/bin/script -q -e` with `posix_spawn` in the CLI's own process group, so `script` can
own the terminal, and waits for it. The capture lives in a 0700 `mkdtemp` folder that
`CLIRunScratch` removes when the run ends or when SIGHUP, SIGINT or SIGTERM arrives, before
the CLI dies of that signal. The exit status is the command's, even when rendering fails;
`script` reports a command killed by a signal as the signal's number. The header shows only
the program (`CLIRunHeader.program`); `--title-from-command` shows the arguments with
credential-shaped values masked (`CLIRunHeader.command`, plus `SecretScanner`). The app
never runs commands.

Raster availability is capability-driven rather than version-switched:
`ExportFormat.availableCases` (`VitrineRendering/Export/ExportFormat+Encoding.swift`) caches
`CGImageDestinationCopyTypeIdentifiers()` once and interactive pickers expose only writers
the active ImageIO stack actually provides. The probe lives in the rendering layer because
encodability is a property of the running host, not of the portable `ExportFormat` value.
Persisted or imported AVIF settings fall back to PNG on a Mac without the writer; the
CLI grammar remains stable across OS versions and returns an encoding failure rather
than ever writing mislabeled bytes.
Every raster encode goes through one ImageIO helper in `ExportManager`, which takes an
`ImageFileMetadata` (`VitrineRendering/Export/ImageFileMetadata.swift`): the alternative text
as XMP `dc:description` plus EXIF `ImageDescription` and, for PNG only, the opt-in
`EmbeddedProject` link in the same XMP packet.
Saves pass the document's metadata; copies pass it only when `OutputBehavior.copiesAltText`
is on, or when the CLI was given `--alt-text`.
`--git-diff <revision-range>` is a bounded local source for `render` and `multi-size`.
`GitDiffInputLoader` executes `/usr/bin/git` directly with a fixed argument vector,
disables pagers, external diff drivers, textconv, and color, and puts repeatable
`--git-path` values after Git's `--` separator. Standard output is drained while Git
runs, avoiding pipe backpressure and terminating the process on the first byte above
the shared 5 MB source cap. Explicit source/destination prefixes and context prevent
global Git presentation settings from changing captures. Empty output fails before
rendering. Literal pathspecs prevent scope expansion, terminal prompts are disabled,
and `GIT_NO_LAZY_FETCH=1` prevents partial clones from reaching a promisor remote. The
loaded source is tagged `.diff`, and diff bands default on unless the caller explicitly
disables them.
With `--edit`, the handoff URL also carries a `DiffSource`: the range or staged set, pathspecs
made relative to the repository root (found by walking up to `.git`), a non-default context,
and the root folder's name unless it is the home folder or not a plain folder name. The
sandboxed app cannot run `/usr/bin/git`, so the inspector's Copy Command copies
`vitrine render --git-diff <range> --edit`, shell-quoted, instead of running anything.
`DiffSource` validates on every way in (handoff, window restoration, share links): revisions
allow only ASCII letters, digits and Git's revision punctuation, folder names only ASCII
letters, digits and `._-` up to 64 bytes, and pathspecs must stay inside the repository;
limits count UTF-8 bytes. A text edit drops the source: each load stamps a `loadID`, and a
config write that changes the text while carrying the same one forward is an edit. Settings
never store it, images never draw it, and share links carry it only after the user opts in
for that document. A received source applies only to a diff, and its folder name never
appears in the confirmation.
Local CLI background images are imported once into an invocation-scoped
`BackgroundImageStore`; `CLIRenderer` threads that isolated store independently from
the foreground-image store through `ExportManager`, then removes it after a single
render or the complete batch. Automation inputs therefore never enter Application
Support, while every output still uses the shared `SnapshotCanvas` image-background
path.
Fit, blur, and dimming map directly to `ImageBackground`; their parser ranges are the
model's own bounds, and they are rejected without `--background-image` so inert style
options cannot silently pass in automation.
`--no-overwrite` / `--no-clobber` is an opt-in artifact safety guard: single renders
fail before replacing an image or sidecar, while batch jobs skip existing image targets
(pair that with skipped reports or `--fail-on-skipped`) but fail if a requested manifest
or skipped report already exists. Publication re-checks every destination, including ones
created during rendering. A preset reframes
presentation/output (size, padding, background) and never touches the source, exactly
as in the GUI. Unknown ids and out-of-range values are rejected up front with
a clear message so an automation pipeline fails loud.

**Copyable sidecars.** `--text-sidecar`, `--markdown-sidecar`, `--html-sidecar`, and
the bundle shortcut `--sidecars <text|markdown|html|all>` write accessible source next
to the rendered image when `--out` is present. Terminal captures use the resolved
visible text (ANSI escapes and OSC links stripped) so the sidecar matches the pixels.
Markdown and HTML sidecars escape user-controlled filenames, image names, and source in
their respective syntax contexts before producing README or web embed blocks. If
`--redact-lines` or `--redact-secrets` is present, every sidecar is built from
`SnapshotConfig.sidecarText`, so the neutral placeholder is the only copyable
representation of those rows.

**Batch recursion.** `vitrine batch <folder> --out <folder>` remains top-level by
default for backward compatibility. `--recursive` opts into a full nested walk and
mirrors each input file's relative path under the output folder, so
`docs/examples/A.swift` becomes `out/docs/examples/A.png` (plus sidecars, when
requested) instead of colliding with another `A.swift` elsewhere in the tree.
`--dry-run` runs the discovery and text-decoding pass without creating the output folder
or writing images/sidecars, so CI can preflight a batch before spending render time.
`--include-ext <list>` narrows a batch to known source extensions, while
`--exclude-ext <list>` removes generated or temporary extensions before loading, so
filtered files are neither rendered nor reported as skipped. `--fail-on-empty` turns an
empty discovery/preflight into a failing exit, while `--fail-on-skipped` keeps successful
renders but returns a failing exit when any unreadable or non-text file was skipped,
which lets CI/docs jobs catch accidental inputs without losing the valid output
artifacts. `--skipped-report <json>` writes a local JSON array of skipped
`{path, reason}` entries before that strict exit, using paths relative to the input
folder so the artifact stays machine-independent; dry runs only write this artifact when
it is explicitly requested. `--manifest <json>` is the positive companion artifact: it
writes the successfully rendered outputs (or `planned` outputs during `--dry-run`) with
relative input/output paths, requested sidecar paths, language ids, formats, and
rendered dimensions when available. Same-stem inputs that would collide (`Widget.swift`
and `Widget.ts` → `Widget.png`) are disambiguated only for that group by preserving the
input extension, so non-colliding legacy output names stay unchanged.

**Catalog discovery.** `vitrine list <themes|languages|presets|style-presets|fonts|backgrounds|
background-fits|frames|frame-appearances|watermark-positions|formats|profiles> [--json]`
prints the same local catalog ids the parser validates for options such as `--theme`,
`--language`, `--preset`, `--font`, `--background`, `--format`, and `--profile`;
`vitrine list all --json` returns one keyed object with every catalog for setup scripts that want a single
metadata call. It runs before AppKit initialization and before the capability gate
because it reads only bundled metadata, so scripts can cheaply discover valid options
without touching user files or rendering images.

**Shell capture context.** `vitrine shell-init` emits opt-in `vgrab`, `vpane`, and
`vghostty` functions (plus opt-in `vlast` with `--with-vlast`) for zsh, bash, and fish
without installing prompt hooks or background processes, and `vitrine shell-init ghostty`
prints native Ghostty keybinds for one-shortcut screen or selection capture. `vgrab`
delegates directly to `vitrine run`, while `vpane` and `vghostty` dispatch the constrained
free `terminal-capture` command (`--clipboard-path` reads a Ghostty-dumped temp capture file
path directly from the clipboard). `vitrine run` resolves the local Git root
and attached branch natively in Swift (falling back to the current directory without
spawning `git` from shell), masks credential-shaped arguments in `--title-from-command`,
and preserves the header on `--edit` as well as `--copy`. Context stays outside the ANSI
transcript, never reads repository status, and `--no-context` omits it.

**Local MCP server.** `vitrine mcp` (`CLIMCPCommand.swift`) runs a zero-network JSON-RPC 2.0
Model Context Protocol server over stdio exposing `list_catalog`, `validate_recipe`,
`render_snippet`, and `render_terminal` under the same local validation and Free/PRO rules as
the CLI.

**Integration installation.** Settings never reads an arbitrary startup file with
`Data(contentsOf:)`. The granted file is opened once, required to be a regular file,
locked without waiting, and read in chunks under a 1 MiB ceiling. Vitrine verifies the
same descriptor identity and size before appending only the small integration suffix with
`O_APPEND`; it refuses invalid UTF-8, concurrent changes, devices, directories, and large
files without rewriting their contents. The CLI installer canonicalizes both absolute and
relative symlink destinations, prefers Homebrew's `/opt/homebrew/bin`, and falls back to
`/usr/local/bin` on Macs without Homebrew. New links are staged
as unique siblings and installed with `RENAME_EXCL` or `RENAME_SWAP`, so a regular file
named `vitrine` is never removed and stale links have no unlink/recreate gap. The copyable
Terminal fallback intentionally omits `ln -f` for the same fail-closed rule. Every
filesystem argument, including a user-selected destination and prefix creation, uses
the same POSIX single-quote encoder. Command-generation tests inspect strings only.

**Share-link encoding.** `vitrine://open` accepts one bounded, canonical RFC 4648
base64url representation. The decoder rejects padding, whitespace, standard base64
characters, impossible lengths, non-ASCII input, and non-zero unused tail bits before
bounded zlib expansion and JSON decoding. A deterministic seeded adversarial corpus guards
that contract against future normalization or Foundation decoder changes. The schema
version stays 1 when a style field is added, so an earlier build drops fields it does not
know: a link with balanced padding (`paddingMode`) opens there with manual padding.

**Card-template links.** `vitrine://card?template=release&title=…` fills a built-in
`CardTemplate` (Release, Snippet, Announcement) and opens it in the Social Card window.
`CardTemplateLink` accepts only `template` plus that template's slots, each once, within
16 KB, reading `+` as a space; values are length- and scalar-bounded text or allow-listed
choices (language, built-in theme, gradient accent), so no slot names a file or fetches
anything. A rejected link is logged by error case only, never with its values. A slot the
template owns comes from the link; everything else stays on the card. The replaced card is
persisted (`replacedSocialCard`, one level) and restorable from the HUD or the Social Card
toolbar after a relaunch; palette fills use the window's undo manager.

**Version metadata.** `vitrine --version` / `vitrine -v` / `vitrine version [--json]`
prints the installed CLI version before AppKit initialization and before the capability
gate. The helper prefers runtime bundle metadata, falls back to the enclosing app
bundle when the CLI is launched from `Vitrine.app/Contents/MacOS`, and finally uses
project-version constants guarded by tests against `project.yml` for development tool
builds.

**Local only.** Rendering needs no network, screen recording, or Accessibility — it is
the same fully local pipeline the app uses. The tool is not a sandboxed `.app`, so it
has no entitlements; it reads only the input file you name and writes only the output
you name.

**Bundled resources / distribution.** A command-line tool has no `Contents/Resources`,
so the build stages the resources the renderer needs **next to the binary**:

- The vendored **Highlight.js** assets (`HighlightJS/`) are staged beside the binary by a
  build phase, and `HighlightJSEngine` loads them directly into `JavaScriptCore` — this is
  what lets the CLI highlight without the app bundle.
- The **bundled monospaced fonts** are staged into a `Fonts/` folder beside the binary
  by a build phase (the GUI gets these via `ATSApplicationFontsPath`, which a tool
  lacks). `CLIEnvironment` locates that folder and `CLIFontRegistration` registers the
  fonts with Core Text at launch, so the default JetBrains Mono render matches the app
  instead of falling back to the system font.

For direct distribution, the app build embeds the CLI as
`Vitrine.app/Contents/MacOS/vitrine-cli`; the signed, notarized DMG signs it as nested
code, and the Homebrew cask exposes that exact embedded executable on `PATH` as
`vitrine`. `make cli` remains the standalone local build lane and stages its adjacent
resources in the same `BUILT_PRODUCTS_DIR`.

**Release trust boundary.** A stable annotated tag runs `release.yml` end to end through
fail-closed automated gates: `verify` requires green CI on the exact tagged commit,
`candidate` signs, notarizes, attests, and uploads the DMG with least-privilege permissions,
and `candidate-qa` downloads and runs `scripts/qa-release.sh` on a fresh runner before
`publish` checks distribution secrets and creates the immutable GitHub release. A third
runner (`published-qa`) then downloads and verifies the public DMG before Homebrew, the
production appcast, or the website moves. Manual clean-Mac QA remains available on demand
before or after a release; see [`docs/RELEASING.md`](RELEASING.md) for the operator
procedure.

Release identity remains one reviewable source contract: `MARKETING_VERSION` and
`CURRENT_PROJECT_VERSION` live in `project.yml`, while the newest changelog section,
bundled What's New entry, source cask template, App Store metadata, CLI fallback, and
website release highlights must agree before a release is tagged. Public website,
Homebrew-tap, appcast, and GitHub Release state intentionally remain unchanged until the
fresh-runner QA gates verify the exact built DMG bytes.

## Automation: Shortcuts, Services, and App Intents

Vitrine meets users in the macOS automation surfaces they already use. Two are
exposed, and both reuse the **exact same render pipeline** as the editor, quick
capture, and the CLI, so their output is identical and they inherit the app's privacy
and sandbox posture unchanged — rendering is fully local, needs no network, screen
recording, or Accessibility, and the actions write nothing to disk on their own.

**Composition boundary.** The Services provider retains the `AppEnvironment` supplied
when it is constructed, so its PRO gate and exported style resolve from the same graph.
`AppDelegate.applicationDidFinishLaunching` installs that provider after starting
entitlement updates. Each request reads the graph's current entitlement, so one that
arrives before the first refresh completes uses the cached value. A hosted
regression checks the actual registered provider after launch; external cold/warm
Services invocation remains a separate integration check, not a direct method call.
App Intents are constructed by the system rather than by an app-owned controller; each
`perform()` adapter therefore binds once to `AppEnvironment.shared` and uses that graph
for entitlement checks, Brand Kit watermarking, saved language history, and editor
handoff. The pure render request remains store-free and receives its base style as a
value. Theme lookup is also an operation dependency rather than a hidden store read:
portable callers use the built-in catalog by default, while app-owned adapters pass the
custom-theme resolver from their retained environment. This preserves deterministic
tests and keeps process-global state out of the render core.

**Shared core.** Like the CLI's `CLIOptions`/`CLIRenderer`, the automation surfaces
share one pure value type and one render shell, both in `Vitrine/AppIntents/`:

- `SnapshotRenderRequest` is the pure, value-typed request (code + optional language,
  theme, preset, scale, format, transparency, starting from a `baseStyle`). Its
  `makeConfig()` builds a `SnapshotConfig` with the **same precedence** the GUI uses
  (base style → preset → theme → transparent override), accepts theme lookup explicitly,
  and never lets a preset touch the code. It is unit-tested off the render path.
- `SnapshotRenderService` is the thin `@MainActor` shell that turns a request into
  PNG/PDF data or an `NSImage` through the **unchanged** `ExportManager`, adding only
  request resolution and an empty-input guard. A unit test asserts its bytes equal a
  direct `ExportManager` render of the same config — the same byte-identity guarantee
  the CLI carries.

**App Intents.** `RenderCodeImageIntent` ("Render Code to Image") is the headline
Shortcuts action: it takes code text plus task-named parameters (Language, Theme,
Destination, Format, Transparent Background, Resolution, Redact Secrets, Allow
Sensitive Export) and returns the rendered
image as an `IntentFile` the next Shortcut step can save, share, or copy. The picker
parameters are `AppEnum`s (`SnapshotLanguageAppEnum`, `…ThemeAppEnum`, `…PresetAppEnum`,
`…FormatAppEnum`) that mirror the model catalogs one-to-one, with sentinel cases
(Automatic / Default / None) for "let the app decide"; tests assert the cases and their
display titles cannot drift from `Language`/`Theme`/`ExportPreset`. `OpenCodeInEditorIntent`
("Open Code in Editor") is the "hand it to me to finish" path — it loads a snippet into
the editor for manual styling. `VitrineShortcuts` (an `AppShortcutsProvider`) surfaces
both to Spotlight/Siri with natural phrases. Linking `AppIntents.framework` (in
`project.yml`) is what lets the build's `appintentsmetadataprocessor` extract the actions
so they appear in Shortcuts.

**Services menu.** `CodeImageService` provides "Render Code Image with Vitrine" for a
text selection in any app that vends one to Services. The runtime hands the selection
in on an `NSPasteboard`; the provider renders it (detecting the language the same way
quick capture does) and writes the resulting PNG back onto that pasteboard so the host
app's paste/drop receives the image. Two things make a Service work and must agree: the
`NSServices` array in `Info.plist` (menu title, `NSMessage` = `renderCodeImage`, send
type plain text, return type image) and the runtime registration in `AppDelegate` via
`ServiceRegistration` (`NSApp.servicesProvider` + advertised send/return types). The
Objective-C selector is pinned with `@objc(renderCodeImage:userData:error:)` so it
matches the shape AppKit invokes regardless of the Swift argument label.

**No new permissions.** The automation surfaces add no entitlement and no Info.plist
capability beyond the `NSServices` declaration — the App Sandbox stays on, there is
still no network entitlement, and the only file access remains user-selected (the
Shortcuts-managed `IntentFile` and the Services pasteboard are not app-disk writes).
The CLI is excluded from compiling these files: it is the scriptable path itself and
does not link `AppIntents`.

## User flow (happy path)

```
Copy code in any app  →  New Capture from Clipboard (or the optional global hotkey)
    ↓
NSStatusItem (menu bar) → quick mode or editor
    ↓
CaptureEngine → NSPasteboard.general.string(forType: .string)
    ↓
RenderEngine (Product local rendering: code; web capture: URL/HTML/social cards)
  ├── SyntaxHighlighter (Vendored Highlight.js via JavaScriptCore)
  ├── Theme catalog (Theme + CustomThemeStore — selection persists via AppSettings)
  ├── BackgroundRenderer (gradients, solid, transparent)
  └── WindowChrome (decorative traffic lights, optional)
    ↓
Live preview with sliders (padding, radius, scale)  [editor mode only]
    ↓
RenderBudget preflight → ImageRenderer(content:) → PNG @ 2x/3x
    ↓
ExportEngine
  ├── Copy to clipboard (NSPasteboard) ← primary action
  └── Save to file (NSSavePanel) / Share sheet
```

## First-run quick-start

A lightweight, **skippable** welcome window teaches the core loop the first time the
app runs and never again. It is gated by a single persisted flag,
`AppSettings.hasSeenWelcome`, stored in the app's defaults store; `AppDelegate`
calls `WelcomeWindowController.presentIfFirstRun()` after its launch hooks, so the
gate lives in one place.

- **Compact, one screen.** No multi-page tutorial: identity, the three-step loop
  ("copy code → trigger a capture → paste the image"), a sample snippet, a starting
  style picker, the hotkey recorder, a launch-at-login toggle, a local-only privacy
  badge, and a clear **Skip / Get Started**. Both buttons mark the flow seen and
  close; skipping unlocks nothing because every feature is already reachable from the
  menu bar. The root has a 700-point ideal width but can shrink to 480 points, and the
  controller clamps it using AppKit's own visible-frame coordinate space so hosted,
  split-screen, and compact-display layouts keep their trailing actions reachable.
- **Sample capture with no clipboard.** "Try a sample capture" renders a built-in
  snippet through `QuickCapture.renderText` — the same exporter path as a real
  capture — so a brand-new user sees the full loop work without copying anything
  first. "Open the editor" seeds the editor with the same sample when the document is
  empty.
- **Privacy taught up front.** The local-only / no-network / no-screen-recording
  promise is shown *before* the first capture, matching the posture documented above
  and in the README.
- **Reset returns to first run.** `AppSettings.resetToDefaults()` clears the flag, so
  "Reset All Settings" brings the quick-start back. UI tests drive it deterministically
  through launch hooks (`--show-welcome`, `--skip-onboarding`)
  while isolating the flag via `VITRINE_USER_DEFAULTS_SUITE`.

`WelcomeWindowController` supplies `WelcomeNavigation` to the SwiftUI root, keeping the
sample-editor action at the AppKit composition boundary. `WhatsNewWindowController` does
the same with `WhatsNewNavigation`: opening Help still stamps the displayed release as
seen and dismisses the notes, but the view no longer discovers the process-wide Help
controller. Both roots remain directly composable in isolated tests without constructing
another application window.

## Architecture

```
┌─────────────────────────────────────────────────────┐
│  Helper process — painted NSStatusItem                │
└────────────────────────┬─────────────────────────────┘
                         │ Authenticated click anchor
                         ▼
             ┌────────────────────────────┐
             │ Main app — SwiftUI popover │
             └─────────────┬──────────────┘
                           │ Commands or optional global hotkey
             ┌─────────────┴──────────────┐
             ▼                            ▼
   ┌─────────────────┐          ┌──────────────────────────┐
   │ Quick mode      │          │ Editor (Window/NSPanel)  │
   │ clipboard → PNG │          │ Editor + Preview + ctrl  │
   │ no window       │          └────────────┬─────────────┘
   └────────┬────────┘                       │
            └──────────────┬─────────────────┘
                        ▼
            ┌──────────────────────────┐
            │  ExportManager            │
            │  RenderBudget → PNG →     │
            │  NSPasteboard / NSSavePanel│
            └──────────────────────────┘
```

## Module / folder structure

```
VitrineDomain/                # static Foundation/CoreGraphics value and policy module
├── Licensing/                 # pure offline signed-token codec and verification
├── Models/                    # portable themes (+ExternalThemeImporter), presets, recipes, OtherLinesMode, ShadowMode, diffs, search, metadata
├── Policies/                  # pure host/input safety classification
├── Settings/                  # typed defaults/schema and pure migrations
├── Support/                   # bounded local/transport reads and decode helpers
├── Text/                      # CodeFormatter (+JSON/Markup/Reindent/SQL/LanguageStrategy), LanguageDetector
└── Terminal/                  # portable ANSI and libghostty-vt terminal-screen engine
    ├── GhosttyTerminalEngine.swift # libghostty-vt bridge (graphemes, OSC 8, ITU SGR)
    ├── TerminalGrid.swift      # cells and bounded screen state
    ├── TerminalScreen+Scanner.swift # addressing detection and geometry inference
    ├── TerminalScreen+Parser.swift # byte-stream and CSI dispatch
    ├── TerminalScreen+Operations.swift # cursor, drawing, erase, and scrolling
    └── TerminalScreen+Serialization.swift # final frame and styled runs

VitrineRendering/             # static AppKit/SwiftUI engine linked by App and CLI
├── Canvas/                    # shared snapshot/social-card layout and visual adapters
├── DesignSystem/              # render-facing brand tokens and SwiftUI color bridges
├── Editor/                    # HighlightJSEngine adapter, bounded caches, large-document policy
├── Export/                    # encoders, RichClipboardANSI, safe rich payloads, shared clipboard delivery
├── Models/                    # SnapshotConfig, images, bundled + installed CoreText fonts, and social-card values
├── Rendering/                 # RenderBudget, CaptureInput, Renderer, RenderedAsset
├── Support/                   # rendering-owned logging and cost-limited LRU cache
└── Terminal/                  # AppKit palette over portable terminal values

Vitrine/
├── App/
│   ├── VitrineApp.swift       # @main + inert Settings scene
│   ├── AppDelegate.swift      # NSApp config, lifecycle, windows
│   ├── AppMenu.swift          # AppKit main-menu assembly and ownership
│   ├── VitrineCommands.swift  # command metadata and shortcut catalog
│   ├── AppCommandResponder.swift # process-scoped command actions
│   └── EditorCommandResponder.swift # key-editor command actions and validation
├── MenuBar/
│   ├── MenuBarAnchor.swift    # content-free helper/main message
│   ├── MenuBarHelperLauncher.swift # helper lifecycle + identity validation
│   ├── StatusItemController.swift # NSPopover + in-process fallback
│   ├── MenuBarContent.swift   # the popover panel (SwiftUI)
│   └── QuickCapture.swift     # no-UI quick mode: clipboard → PNG
├── Onboarding/
│   ├── WelcomeView.swift      # first-run quick-start + window controller
│   └── WelcomeNavigation.swift # injected sample-editor route
├── Editor/
│   ├── EditorView.swift       # scene shell + window-level state
│   ├── EditorExportSheet.swift # one export/paywall presentation destination
│   ├── EditorView+Toolbar/Stage/Annotations/DragDrop.swift
│   │                         # focused editor regions and interactions
│   ├── StagePreview.swift     # hovered preset/theme shown on the stage only, never in the document
│   ├── CodeEditorView.swift   # NSViewRepresentable over NSTextView
│   ├── LivingSnapshotSession.swift # volatile explicit-file refresh + conflict policy
│   └── CodeFormatOperation.swift # editor-side formatting command
├── Canvas/
│   └── BackgroundEditor.swift # app-owned image/gradient editing controls
├── Export/
│   ├── ExportManager+File.swift # save-panel and file delivery
│   ├── ExportManager+Batch.swift # multi-size and carousel delivery
│   ├── BatchOutputFiles.swift # non-replacing batch file-name plan
│   ├── BatchExportPresentation.swift # directory UI + completion policy
│   ├── ShareManager.swift     # NSSharingService
│   ├── MultiSizeExportView.swift # multi-size export sheet (PRO): the size wall
│   ├── MultiSizeExportRail.swift # its totals, output settings and pre-flight facts
│   ├── SizeWallLayout.swift   # every size on two rails at one common scale
│   ├── CarouselExportView.swift # multi-slide export sheet
│   ├── CarouselFilmstrip.swift # slide tiles, break handles, the window's split and dividers
│   ├── CarouselCaptions.swift # per-slide captions, cover and closing card pages
│   ├── ComparisonBoard.swift # path-free validated 2–4 item value
│   ├── ComparisonBoardComposer.swift # equal-card deterministic composition
│   └── ComparisonBoardExporter.swift # captured-scale raster/PDF encoding
├── Comparison/
│   ├── ComparisonBoardSelection.swift # ordered ephemeral Recents selection
│   ├── ComparisonBoardDraft.swift # rendered pixels + editable session captions
│   ├── ComparisonBoardPreview.swift # debounced preview phase and failure state
│   ├── ComparisonBoardEditorView.swift # preview, layout, captions, export controls
│   ├── ComparisonBoardDividerHandle.swift # slider divider: pointer, keyboard, VoiceOver
│   ├── ComparisonBoardPresenter.swift # scene timer: steps, clock, next-in countdown
│   ├── ComparisonBoardPresenterView.swift # current scene between dimmed neighbours
│   └── ComparisonBoardPresentation.swift # injected share operation
├── Settings/
│   ├── AppSettings.swift      # UserDefaults-backed settings store (injectable)
│   ├── SettingsWindow.swift / SettingsRootView.swift # custom preferences window
│   ├── General/Style/Output/Input/Library/AboutSettingsView.swift
│   │                         # pane-level settings surfaces
│   ├── DefaultLookCard.swift  # General’s default look; preview render shared with Style
│   ├── BrandKitSettingsSection.swift / SettingsSharedControls.swift
│   ├── LocalizedDomainText.swift # catalog copy for domain values (domain modules have none)
│   ├── CustomThemeStore.swift # built-in + user theme catalog and persistence
│   ├── CustomThemeFileExchange.swift # user-initiated theme JSON panels
│   ├── PresetStore.swift      # reusable-style catalog and persistence
│   └── PresetFileExchange.swift # user-initiated JSON import/export panels
├── Models/
│   ├── Capture.swift          # recent-capture adapter over shared config
│   └── GlobalShortcuts.swift  # KeyboardShortcuts.Name definitions
├── Feedback/
│   ├── Notifier.swift         # quick-capture outcome banners
│   └── DiagnosticsBundle.swift # privacy-safe "Export diagnostics…"
├── CLI/                       # `vitrine render` core → VitrineCLICore (app: EditorHandoff, ShellInit)
│   ├── CLIArguments.swift     # stable dependency-free parser facade
│   ├── CLIArgumentSchema.swift # commands, aliases, arity, mode rules, and help
│   ├── CLIArgumentParser.swift # token consumption and invocation state
│   ├── CLIArgumentValidation.swift # cross-option rules → immutable CLIOptions
│   ├── CLIAnnotationArguments.swift # invocation-local annotation state
│   ├── CLIArgumentValues.swift # catalog, range, color, and geometry conversion
│   ├── CLIError.swift / CLIUsage.swift # process errors and help contract
│   ├── CLICatalog.swift       # local theme/language/preset discovery for automation
│   ├── CLIClipboardPath.swift # `--clipboard-path` reader for Ghostty temporary capture files
│   ├── CLIMCPCommand.swift    # `vitrine mcp` local stdio JSON-RPC 2.0 MCP server
│   ├── CLIRecipeLoader.swift  # explicit bounded recipe file loading
│   ├── CLIRecipeCommand.swift # stateless recipe validate/show inspection
│   ├── CLIOptions.swift       # parsed options → SnapshotConfig (app-matching defaults)
│   ├── CLIRenderer.swift      # stable render/multi-size/edit/batch operation facade
│   ├── CLIStepsRenderer.swift # `vitrine steps`: step files → MP4/GIF via CodeStepVideoExporter
│   ├── CLISourceLines.swift   # --lines slicing and row remap; CLISourceOrigin (work tree, branch)
│   ├── CLIRunCommand.swift    # `vitrine run`: posix_spawn of script, CLIRunScratch cleanup
│   ├── CLIRunHeader.swift     # `vitrine run` header: program only, or masked arguments
│   ├── CLIRenderResources.swift # invocation-scoped backgrounds and watermark logos
│   ├── CLIBatchRenderer.swift # folder discovery, output planning, manifests, reports
│   ├── CLIOutputWriter.swift  # ExportManager encoding, artifact preflight, sidecars
│   └── CLIFontRegistration.swift # register bundled fonts with Core Text at launch
├── AppIntents/                # Shortcuts/Siri actions, app-only
│   ├── SnapshotRenderRequest.swift   # pure request → SnapshotConfig (app precedence)
│   ├── SnapshotRenderService.swift   # @MainActor shell over unchanged ExportManager
│   ├── SnapshotIntentEnums.swift     # AppEnum pickers mirroring the model catalogs
│   ├── RenderCodeImageIntent.swift   # "Render Code to Image" → IntentFile
│   ├── OpenCodeInEditorIntent.swift  # "Open Code in Editor" → editor window
│   └── VitrineShortcuts.swift        # AppShortcutsProvider (phrases for Spotlight/Siri)
├── Services/                  # macOS Services menu action, app-only
│   ├── CodeImageService.swift # provider: selected text → rendered PNG on pasteboard
│   └── ServiceRegistration.swift # NSApp.servicesProvider + send/return types
├── Pro/                       # Vitrine PRO open-core gate — see docs/PRO.md
│   ├── Entitlements.swift / StoreKitProvider.swift / LicenseKey.swift
│   └── BrandKit.swift / ProGate.swift   # (CLI side: CLI/CLIEntitlement.swift)
├── WebRendering/              # URL/HTML capture via WKWebView + remote image fetch, app-only
│   ├── RemoteImageFetcher.swift # bounded, SSRF-validated remote image download (excluded from CLI)
│   ├── URLRenderer.swift      # URL render facade, validation/error mapping
│   ├── URLSnapshotEngine.swift # bounded offscreen WKWebView rasterization
│   ├── URLLoadCoordinator.swift # navigation completion + redirect/host policy
│   ├── PrivateNetworkBlockRules.swift # all-resource literal-private content rules
│   ├── HTMLRenderer / WebSnapshotView
│   ├── WebSnapshotWindowController.swift # NSWindow presentation and teardown
│   ├── WebSnapshotModel.swift     # observable document and task lifecycle
│   ├── WebSnapshotCaptureOrchestration.swift # bounded concurrent capture pipeline
│   ├── WebSnapshotTypes.swift     # viewport results and injected renderer strategy
│   ├── WebSnapshotEditorView*.swift # declarative editor regions and actions
│   ├── WebSessionStore.swift      # authenticated WebKit data ownership
│   ├── WebSessionWindowController.swift # interactive sign-in lifecycle
│   ├── WebSnapshotConfig.swift       # viewport/wait/capture-mode value type
│   ├── WebURLValidation.swift        # http(s)-only + SSRF host blocklist (typed errors)
│   ├── NetworkCapability.swift       # network-entitlement gate for URL capture
│   └── ResponsiveBoardComposer.swift # multi-viewport board (deterministic)
├── SocialCards/               # social-card editor + renderer; Canvas/SocialCardCanvas
├── DesignSystem/              # VitrineTokens + Token components (the redesign system)
├── State/                     # RecentsStore + pure window-state model
├── Recents/ · Updates/ · Help/ # recents selection/navigation; updates; Help/What's New
├── Support/
│   ├── AppDefaults.swift      # UserDefaults routing (real app vs isolated UI tests)
│   └── Log.swift              # app-lifecycle os.Logger categories
└── Resources/
    ├── Assets.xcassets
    ├── Info.plist
    └── Vitrine.entitlements

VitrineMenuBarHelper/          # sandbox-inheriting status-item helper target
├── main.swift                 # paint-only NSStatusItem owner
└── VitrineMenuBarHelper.entitlements

VitrineCLI/                    # the `vitrine` executable: main.swift; the rest → VitrineCLICore
├── main.swift                 # calls CLICommandLine.run()
├── CLICommandLine.swift       # minimal accessory NSApplication host → CLIRenderer
└── CLIEnvironment.swift       # locates the Fonts/ folder staged next to the binary

Tests/                        # Swift Testing unit suite (hosted by the app)
UITests/                      # XCTest UI smokes + opt-in screenshot tour
DomainTests/                  # hostless VitrineDomain contract tests
RenderingTests/               # direct VitrineRendering facade and policy contracts
RepositoryTests/              # hostless repository contracts: workflows, packaging, docs
```

The editor owns batch-export presentation at the toolbar root rather than at an
individual density-specific control. Expanded buttons and the compact actions menu
select one `EditorExportSheet` destination, and one `.sheet(item:)` host presents the
multi-size exporter, carousel exporter, or the corresponding paywall. This keeps
window-level presentation mutually exclusive while the toolbar adapts to available
width.

The live editor keeps high-frequency document text in
`AppSettings.documentCode`, separately observable from the normalized
`renderConfiguration` that contains every other `SnapshotConfig` input.
`AppSettings.config` remains the complete, atomic facade used by export, session,
preset, and command paths: its getter merges both values and its setter splits them.
This boundary lets `PreviewCodeSynchronizer` debounce only typing while presentation
changes remain immediate. The preview receives the staged configuration through an
equatable `SnapshotCanvas`, so parent view updates with the same render inputs do not
re-run synchronous highlighting.

Views do not read `config` for presentation or content marks. Any field read through
it also reads `documentCode`, which invalidates the reading view on every keystroke.
Views read and bind through `AppSettings.style`, the render configuration with an empty
`code`. A view that only needs to know whether there is anything to render asks
`documentIsEmpty` or `hasRenderableContent`, and both change only when that answer
changes. The views that do depend on the text are small views of their own: the code
editor, whose document binding reads the text when it is created, the line count, the
large-document notice, the title suggestion, and `PreviewCodeSynchronizer`. A
keystroke updates those views, not `EditorView` or the inspector.
`StyleFacadeContractTests` rejects reading the `SnapshotConfig` members computed from
`code` through `style`, where they would describe an empty document.

This coalescing intentionally uses `SnapshotConfig` value equality rather than a
second render fingerprint or shared hash cache. The existing highlight and export
caches already make a default cached export approximately 1–2 ms in the performance
suite, while hashing the full document would add linear work to the typing path.
Introduce another fingerprint only if a measured workload demonstrates a remaining
cache-key bottleneck.

### Build boundaries

All app-owned targets inherit `SWIFT_TREAT_WARNINGS_AS_ERRORS`. Compiler diagnostics from
a new Swift or macOS SDK are compatibility signals that must be resolved deliberately;
they cannot accumulate silently behind otherwise-green CI results.

`make build-boundaries` measures architectural build costs before and after module
boundaries change. It runs clean and no-op builds plus low-fan-out Foundation and
high-fan-out domain-model changes in disposable DerivedData. It also compares clean
focused-test builds and test-runner startup between the app target and the real
hostless `VitrineDomainTests` target. Both test paths compile
and execute the same tracked Swift Testing suite, and the command rejects results when
their executed-test counts differ. Exact package downloads are resolved once into a
shared cache so clean samples measure compilation rather than network variance.
The app side uses a dedicated `VitrineHostedProbe` scheme so adding another test bundle
to the full `Vitrine` scheme cannot silently enlarge the historical workload. Schema 3
records the real Xcode domain-target timings under distinct metric names; it therefore
does not compare those values directly with schema-2 timings from the former temporary
SwiftPM package.

The command defaults to seven samples and writes every sample, min/median/max, median
absolute deviation, hardware/toolchain provenance, and complete relative-path logs beneath
ignored `build/` paths. A p95 is emitted only with at least twenty samples. The command
restores every sampled source timestamp and never changes tracked content. Run baseline
and candidate measurements on the same idle machine and power source; alternate their
order when thermal or background-load drift is plausible. Set `BUILD_BOUNDARY_BASELINE`
to the earlier JSON report to include per-metric median deltas in the new report;
comparison fails when the machine, memory, power source, macOS, architecture, or Xcode
version differs. Only a report whose provenance says `baseline_eligible: true` came from
a clean exact commit with at least the default seven samples; ineligible baselines are
rejected unless the caller explicitly overrides that guard. The two incremental scenarios
alternate order between samples to reduce systematic warming bias. A hostless micro-test
result alone does not justify shipping another module: the candidate must also improve
the real app build, preserve or improve incremental compilation, avoid duplicate model
definitions, and pass the full unit, performance, golden, and UI gates.

## Libraries

| Library             | How to add                                                   | For                                                   |
| ------------------- | ------------------------------------------------------------ | ----------------------------------------------------- |
| `Highlight.js` 11.13.0 | Vendored JS (`scripts/vendor-highlightjs.sh`, integrity-pinned; Dart, Java, Python, Ruby, Swift, and XML grammars held at 11.11.1; `scripts/highlightjs-patch.js` replaces the slow comment, Ruby, XML, nginx, and Erlang rules, restores C#, C++, and TypeScript function colors, and keeps every line break of the source, so line endings add no rows) + 13 CSS stylesheets (`VitrineRendering/Resources/HighlightJS/`) | Syntax highlighting via `JavaScriptCore` behind `VitrineRendering.HighlightManager` |
| `libghostty-vt` | Vendored XCFramework (`scripts/fetch-ghostty-vt.sh`, checksum-pinned) | VT100/xterm/kitty terminal state emulation behind `VitrineDomain.GhosttyTerminalEngine` |
| `KeyboardShortcuts` | SPM ([sindresorhus/KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)) | Configurable global hotkey                             |
| `Sparkle`           | Vendored framework (`scripts/fetch-sparkle.sh`, checksum-pinned) | Auto-update on the direct-download build only (stripped from the App Store binary) |
| AppKit / SwiftUI / `ImageRenderer` / `CryptoKit` / `WebKit` | Built-in | `NSStatusItem`, View→PNG, Ed25519 license verify, URL/HTML capture |

> The Settings window is a custom SwiftUI shell (`Settings/SettingsRootView.swift`), not
> the `sindresorhus/Settings` package, which has been removed.
> The Vitrine PRO monetization subsystem is documented in **`docs/PRO.md`**.

Syntax highlighting runs the vendored Highlight.js bundle directly inside system
`JavaScriptCore` via `HighlightJSEngine`, removing the unmaintained `Highlightr` Swift
package wrapper while preserving the 33-language and 13-theme contract (see
[ADR 0001](decisions/0001-syntax-highlighting-engine.md) for historical background).
`BuiltInStylesheet` applies each bundled stylesheet in deterministic source order.

## Data model

`VitrineRendering/Models/SnapshotConfig.swift` is the render contract — everything that defines the
final image (code, language, theme, typography, padding, background, chrome, line
numbers, annotations, watermark, redacted ranges, wrap columns, terminal geometry,
foreground image, …). The struct has outgrown any snippet that could live here
without rotting; **the source file and the doc comment on each field are
normative.** The supporting enums below are stable and small enough to quote:

Custom themes follow the same separation as reusable style presets. `Theme` remains the
render-facing value, `StoredCustomTheme` provides its portable record, and
`CustomThemeDocument` validates the JSON exchange envelope. `CustomThemeStore` owns the
built-in and user catalog plus user-defaults persistence without importing AppKit;
`CustomThemeFileExchange` alone presents user-initiated open and save panels. Tests under
`Tests/Themes/` mirror color parsing, palette validation, document, catalog, persistence,
rendering, and editor-draft responsibilities. Portable style application accepts a theme
resolver: standalone consumers retain the built-in fallback, while `AppSettings` supplies
the live custom-theme catalog.

Destination and reusable-style presets are deliberately separate. `ExportPreset`
describes fixed output surfaces such as OpenGraph and presentation guidance for those
surfaces. `StyleSnapshot` captures portable presentation state, `StylePreset` adds
identity and the built-in catalog, and `StylePresetDocument` validates the JSON exchange
envelope. `PresetStore` owns the in-memory/user-defaults catalog without importing AppKit;
`PresetFileExchange` alone presents user-initiated open and save panels. Tests under
`Tests/Presets/` mirror these boundaries so persistence, schema validation, catalog
immutability, and settings application can evolve independently.

`EditorPreferencesSnapshot` is the app-owned value boundary between persisted defaults
and per-window editors. It resolves the complete configuration against the real theme
catalog before entering an ephemeral store; it does not copy that catalog or resolve a
custom theme against an empty store. It also carries the selected destination and five
per-capture output values (scale, format, profile, rich text, plain-text sidecar). Session
creation and Make Default apply this same contract through the existing observable
properties. Auto-copy, save behavior, close-after-copy, and confidential clipboard markers
remain app-global. Make Default strips working content and marks; it never restyles other
open editors. Settings describes this scope and exposes every destination, including Slide.

The filesystem cleanup for historical editor-session plists belongs to
`EditorSessionMigration`, not to the observable settings store or Domain's pure schema
migration. Its background entry point preserves the age guard for concurrent instances.
Window implementations remain specialized: the editor retains a primary draft and releases
additional sessions; Web Snapshot cancels work and releases rendered assets on close;
pinned snapshots own floating panels across Spaces. Shared title-bar chrome already lives
in `TitleBarAlignedWindow`; combining these different lifetimes into another window factory
would obscure teardown rather than remove a duplicated behavioral contract.

`SettingsResetCoordinator` keeps global reset side effects out of the SwiftUI view.
`AppSettings` remains the single owner that removes persisted values and resets its own
state; the coordinator then reloads the independent preset, theme, and Brand Kit stores
so their observable catalogs match the cleared defaults immediately.

`AppDelegate` is the process-lifecycle composition boundary. It retains one
`AppEnvironment` and one capture-feedback presenter, so URL handoffs, entitlement
updates, onboarding gates, and global-hotkey captures cannot resolve data from different
store graphs. Explicit development and UI-automation arguments are handled by
`AppLaunchArgumentHandler`, which receives the same environment; this keeps fixture
seeding and window-capture support out of the production lifecycle delegate. AppKit
window controllers and the stateless highlighter cache remain UI lifecycle leaf
singletons as documented above.

`AppMenu` owns the AppKit command surface and retains one app-command responder plus one
editor-command responder for its full lifetime. Both are created from the
`AppEnvironment`, capture-feedback presenter, and editor-presentation operations supplied
by `AppDelegate`; rebuilding a menu after SwiftUI displaces it therefore reuses the same
command graph. Quick capture, theme resolution, fallback editor settings, image sharing,
and the What's New command cannot escape to independent global stores or presenters.
Window controllers remain process-wide UI lifecycle leaves, while toolbar formatting
constructs a responder over the current editor's own settings and presentation routes.
The command metadata remains in `VitrineCommands.swift`; app-scoped actions and key-editor
actions live in separate responder files so menu descriptions, process navigation, and
document mutation can evolve without sharing one implementation unit.

`SettingsRootView` accepts one `AppEnvironment` and passes that graph through every pane.
Settings views do not default back to global stores: the Style preview, Brand Kit
controls, reusable-style catalog, entitlement gates, and reset path therefore observe
the same instances in production, previews, and isolated tests. Live entitlement
providers likewise refresh their owning `Entitlements` instance rather than escaping
back to the shared graph.

`EditorWindowController` is the equivalent composition boundary for editor windows. It
passes one `AppEnvironment`, one transient-feedback operation, and one closure-backed
presentation value to each `EditorSession` and `EditorView`. A session owns ephemeral,
process-local document/style settings — primary windows adopt the current working document, while
additional windows seed only the default style — but those settings are constructed with
the same Brand Kit and entitlement instances the view observes. Toolbar, stage, and
session actions present outcomes through injected operations rather than discovering the
shared HUD, pinned-window controller, share-sheet manager, or key window. A successful
close-after-copy targets only the concrete window captured by the editor root; a failed
clipboard write leaves it open for recovery. Multi-size and carousel sheets receive the
session's feedback operation plus a narrow `BatchExportPresentation` value for directory
selection and Finder reveal. Their pure completion policy requires every expected output
before dismissing, so an inconsistent writer result cannot silently claim success.
Preset and carousel exports plan all image/sidecar names together before rendering,
allocating numeric suffixes around occupied names. Complete files are staged privately
and published with exclusive rename, preserving destinations created after planning.
`NonReplacingFilePublisher` in `VitrineRendering` owns the shared filesystem commit;
GUI batch planning stays in the app, while CLI `--no-overwrite` applies it to images,
sidecars, manifests, and skipped reports. Preflight remains useful for early diagnostics,
but publication enforces non-replacement when a destination appears during rendering.
Outputs commit independently: a late failure retains earlier completed files and returns
failure, without claiming whole-batch rollback. Volumes that refuse exclusive rename
fall back to an exclusive, non-following create. An I/O failure in that fallback can
leave a partial file. It is deliberately retained rather than unlinking a public name
that another process might have replaced.
A requested nonempty sidecar failure leaves its completed image in place and reports
an incomplete export. Cancellation stops further admission and publication; already
committed files remain available. The
application-menu editor responder receives the feedback and presentation operations from
the lifecycle-owned menu. Reusable styles, custom-theme resolution, watermark previews,
feature gates, upgrade sheets, feedback, pinning, sharing, and batch export presentation
therefore cannot fall back to a different process-global graph. Promoting a window's style
also targets the environment that created that window.

An editor window owns its AppKit hosting controller and SwiftUI tree; the hosted tree must
not own that same window in return. `WindowAccessor` therefore resolves into a stable weak
slot used only by concrete window actions such as close-after-copy and sharing. Its
coordinator invalidates queued resolution during dismantling, while `CodeEditorView`
cancels delayed highlighting and severs its text delegate, paste callback, undo actions,
and document view. Closing a window removes the controller's window/session/generation
entries and lets normal AppKit/ARC teardown release the tree; the primary session alone
may preserve its in-process draft for reopening.

Opt-in memory qualification records `TASK_VM_INFO.phys_footprint` only after each journey
has returned to its baseline and completed three bounded main-run-loop/autorelease-pool
drains. The local harness requires an exact ordered sample sequence and completion count,
then preserves every sample, full and post-warm-up slopes, `leaks` roots, memgraph, and
environment provenance. Image, editor-window, local-HTML WebKit, and large-document
journeys support 20/50/100 profiles. Comparisons require clean exact commits, the same
journey, iteration count, macOS, architecture, and Xcode; a changed commit is recorded,
not rejected, so before/after code changes can be compared. Slopes and allocation paths
are diagnostic signals rather than ownership verdicts. The local-HTML WebKit journey does
not open an editor window and covers the Vitrine host process, not separate WebContent
processes or interactive window lifetimes.

`SocialCardWindowController` and `WebSnapshotWindowController` apply the same boundary to
the app's singleton auxiliary editors. Each controller retains the `AppEnvironment` that
created it and supplies that graph to its SwiftUI root. Social Card resolves the working
card, custom-theme catalog, Brand Kit action, and entitlement gate from those instances;
Web Snapshot resolves capture consent, viewport preferences, and export settings from
the same app settings. Both controllers also supply transient feedback and app-owned
presentation operations. Social Card rendering remains independent from the share sheet,
while Web Snapshot keeps authenticated-session and sharing routes behind a closure-backed
adapter. Web Snapshot export-all reuses `BatchExportPresentation` for directory selection
and Finder reveal, plus `BatchExportCompletion` for exact output accounting; partial writes
remain visible as failures and never trigger a success reveal. Capture orchestration lives in a
model extension separate from the observable document/task lifecycle, while the AppKit controller
owns only presentation and teardown. Authenticated website-data ownership remains in
`WebSessionStore`, separate from the short-lived interactive sign-in window; closing that window
drops its `WKWebView` so timers and network work cannot survive off-screen. The windows remain
reusable and app-global, but isolated tests no longer create roots that silently observe or mutate
process-global stores or construct presentation windows.

`RecentsGalleryWindowController` owns the equivalent boundary for capture history. Its
SwiftUI root receives the retained `AppEnvironment`, an editor-navigation operation, and
a transient-feedback operation. The navigation value also routes an explicit ordered
capture selection to `ComparisonBoardWindowController`; neither the gallery nor the board
editor reaches that lifecycle owner directly. Gallery filtering and mutation therefore
observe the controller's Recents store and settings, while editor handoff and copy outcomes
remain testable without discovering app-owned windows or the HUD. Window ownership lives
in a separate source file so the gallery view stays a store-and-action surface rather than
a second composition root. The gallery keeps search and all library actions in an adaptive
in-content bar: `ViewThatFits` uses one row at desktop widths and two rows on compact
windows. This avoids AppKit toolbar overflow dropping actions from the accessibility tree.

```swift
enum BackgroundStyle {
    case solid(RGBAColor), gradient(GradientPreset), customGradient(CustomGradient)
    case mesh(MeshBackground)   // nine colors on an even 3 × 3 grid
    case image(ImageBackground), transparent
}

enum GradientPreset: String, CaseIterable {
    // `aurora` is the signature default; see docs/DESIGN-SYSTEM.md.
    case aurora = "Aurora", ocean = "Ocean", sunset = "Sunset",
         forest = "Forest", night = "Night", carbon = "Carbon"
}

struct Theme: Identifiable, Hashable {
    let id: String, displayName: String, hlJsTheme: String
    let appearance: Appearance      // .dark / .light — metadata only
    static let oneDark = Theme(id: "one-dark", displayName: "One Dark",
                               hlJsTheme: "atom-one-dark", appearance: .dark)
    // 13 built-ins, listed alphabetically by display name (Models/Theme.swift):
    // Dracula, GitHub, GitHub Dark, Gruvbox, Monokai, Night Owl, Nord, One Dark,
    // One Light, Solarized, Solarized Light, Tokyo Night, Xcode Dark.
    static let builtIns: [Theme] = [.dracula, .github, .githubDark, /* … */]
}
```

## New text versus restored documents

`SnapshotConfig.replacingContent(with:language:)` starts a new text document over an
existing style. It drops annotations, highlighted/redacted rows, foreground images,
and invocation-only terminal width. A missing language hint preserves the caller's
language; adapters that promise detection resolve it before replacement. CLI handoff,
Open Code in Editor, quick capture (including URL-as-text recovery), loaded files, and
recent captures use this boundary; editor paste and Make Default clear the same state with
`resetForNewContent()`. File append remains distinct and keeps existing marks.

A shared snapshot is already a complete document: its decoder applies its own validated
annotations and style, and `loadIntoPrimary` does not clear them. That window operation
stops live-file watching and loads exactly the supplied document. It must not become an
implicit new-content sanitizer.

Annotations sit in normalized canvas coordinates, with one exception: a text callout with a
`DiffLineAnchor` is a comment pinned to a source row and diff side. The code layout reports
the frame of each pinned row, and `SnapshotCanvas` places the callout from it (right-aligned,
wrapped inside the row, moved clear of a neighbor's), so the comment stays on its line through
Unified and Split, folds and wrapping. Rendered positions stay in the editor, which uses them
for handles; the model never stores them. A comment whose row is folded or missing is not
drawn. `AppSettings.documentCode` shifts anchors, including those in annotation undo, when
lines above or below change, and detaches an anchor whose own line changed. A detached comment
does not draw; it attaches again only if an edit restores that line's text in place, and the
line's text is kept in memory only.

| Entry | Free/PRO contract | Channel |
| --- | --- | --- |
| Editor text ingress / Open Code in Editor | Free handoff; no export performed | Direct download and App Store |
| `render --edit`, `vpane -e`, `vghostty -e` | Free handoff; no image, output file, sidecar, or general clipboard write | Direct-download CLI |
| `terminal-capture` / `vgrab` / `vpane` / `vghostty` / `vitrine run` | Constrained free terminal copy or handoff | Direct-download CLI |
| General CLI render/copy/save, multi-size, batch, steps video, `vitrine mcp` `render_snippet` & file output | PRO; authorized before input reads (`mcp` `list_catalog`, `validate_recipe`, and clipboard `render_terminal` stay free) | Direct-download CLI |
| Render Code Image intent / macOS image Service | PRO automation | Direct download and App Store |

The CLI has no StoreKit bridge. Parser validation rejects handoff/output combinations
before operation-based authorization, so `--edit` cannot turn a PRO output into a free one.

## UI/UX decisions

- **Native components:** SwiftUI/AppKit Picker, Slider, Toggle — they look native because they are.
- **Preview first:** the canvas takes ~60% of the editor. **WYSIWYG:** what you see is exactly what you export.
- **Dark mode by default:** One Dark as the initial theme.
- **Lightweight onboarding only:** first launch can teach the hotkey, local-only privacy
  posture, and a sample capture, but it must stay skippable and compact. Empty state:
  "Paste or type code…".
- **Perceived speed:** highlight with a debounce of ≤100ms; `Copy` < 300ms.

### Image-operation ownership

Each editor view owns one `ImageProcessingController`. It publishes the operation kind
for progress, cancels on image replacement/removal and view disappearance, and checks an
operation identity before publishing a result or clearing state. A cancelled recognizer
may finish internally, but it cannot replace a newer job's progress, modify its image, or
announce an obsolete error. The view also rechecks the source-image reference at publication.
The controller's task does not retain the editor owner across suspension.

`ImageTextExtractor` uses Vision's async `RecognizeTextRequest` on the concurrent executor,
with accurate recognition, language correction disabled, and normalized bottom-left boxes.
Recognition stays on-device. Cancellation discards pending results; it does not promise that
all system compute stops instantaneously. Clipboard feedback uses the actual write result.

Lifecycle regressions use controlled continuations, not sleeps. Separate synthetic Core Text
fixtures exercise real Vision reading order, boxes, blank images, and cancellation. For UI
qualification only, Debug builds accept `VITRINE_MANAGED_IMAGE_UI_TEST=pending` together with
an explicit `VITRINE_USER_DEFAULTS_SUITE`. That recognizer waits on a cancellable stream so
progress, Cancel, restart, and Remove can be exercised deterministically in EN/ES. It never
runs on normal launches and is absent from Release; this fixture does not certify OCR accuracy.

### Documentation packages

`SnapshotAltText` is bounded, document-bound semantic text in Domain. It is not header
style, a recipe, a default, or a Recents field. Shared text snapshots encode it as an
optional string; content replacement clears it. Rendering owns escaped Markdown/HTML
and the immutable package payload. The app owns parent-directory consent, security
scope, cancellation, and exclusive directory commit. CLI keeps its established
neighboring-sidecar IO contract while reusing the same markup builders. The editor
routes documentation, multi-size, carousel, and their paywalls through one sheet host.
