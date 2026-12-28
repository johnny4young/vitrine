# Changelog

All notable changes to Vitrine are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Vitrine also ships a curated **What's New** for each release
(`Vitrine/Help/ReleaseNotes.swift`); this file is the fuller, developer-facing
history behind those in-app highlights. A unit test keeps the newest entry here in
lockstep with the shipped `MARKETING_VERSION` and the bundled notes, so the three
can never drift.

## [Unreleased]

### Changed

- Updated the vendored **Highlight.js** from 11.11.1 to 11.13.0 and bundled 46 grammars instead
  of 192, which cuts the bundle from 1.09 MB to 190 KB. Shell flags, YAML anchors, Go method
  names, and CSS details gain color, and several wrongly colored tokens in Rust, C, and C++ are
  corrected. Dart, HTML and XML, Java, Python, Ruby, and Swift keep their 11.11.1 grammars,
  because the newer ones take colors away from ordinary code. Plain Text may be colored as a
  different guessed language, and PowerShell and HTTP are no longer guessed.
- Automatic updates now reach Macs gradually over six days, so a problem in a new version
  can be stopped before every Mac installs it. **Check for Updates…** still offers the newest
  version at once.

### Fixed

- Stopped **Plain Text** documents from freezing the editor for seconds: language guessing now
  reads up to 8 KB from the start, middle, and end instead of the whole text. A Git diff is
  recognized by its hunks, so a long one keeps its added and removed colors.
- Fixed line redactions that Windows line endings, or a lone carriage return, could move to the
  wrong rows, which left a secret visible.
- Fixed Markdown, C, C#, TypeScript, Perl, Ruby, and HTML snippets with certain repeated
  patterns that made Highlight.js run for seconds, and comments with a long run of spaces in
  every language except shell sessions.
- Pasting a license key of another app, such as Gancho or Portavoz, no longer uses up one of that
  key's activations: Vitrine releases it and the paywall says that the key isn't for Vitrine PRO.
  A key with no activations left cannot be identified, so that message now also asks you to check
  that it's your Vitrine PRO key. Vitrine also releases the seat of an accepted license when none
  of it could be stored on this Mac.
- When the Keychain cannot be read, Vitrine now says so and sends nothing, instead of acting as if
  this Mac had no license. The license comes back in **Settings ▸ About** or on the next attempt,
  without a relaunch.
- Sized the **Welcome to Vitrine** window explicitly to its ideal desktop frame and excluded
  `.intrinsicContentSize` from its hosting controller so macOS 15 (Sequoia) does not collapse
  the first-run window to its minimum dimensions and clip the bottom controls.
- Updated Sparkle to 2.11.1. Once this version is installed, **Check for Updates…** can resume an
  update that is already downloaded and waiting. Delta and signature decoding is also safer.
- Opening a crafted or very dense `.cast` or `.vt` file no longer makes Vitrine or `vitrine-cli`
  allocate memory without end or crash (`libghostty-vt` 1.1.0). Output with shell-integration
  prompt marks also renders closer to a real terminal: a prompt stays on its own row after a
  resize, and a wrapped command leaves no stale copies behind.
- Fixed line redactions that could cover the wrong row and leave a secret visible in built-in
  themes: a token starting with a variation selector, zero-width joiner, or combining mark could
  drop the lines after it from the rendered code.
- Fixed HTML and Markdown exports, and copyable shell commands, leaving a quote or other special
  character unescaped when a combining mark or variation selector followed it, so text such as a
  file name could inject markup or a command. The same applies to file name checks.
- Fixed secrets staying visible when one of those characters, a zero-width joiner or a prepending
  sign sat next to them (an enclosing keycap mark is not covered): `.cast` videos could show the password of a repository URL, a
  `vitrine run` header could show a token, and secret detection could miss an assigned value.
  Copied commands and saved recipes keep only the file name of such a path. A mark that turns a
  letter of a secret or of its name into an accented one can still keep it from being detected.

## [2.4.0] - 2026-12-19

### Added

- Per-app **Surface appearance** setting (Settings ▸ General) to switch between translucent
  **Glass** and flat **Solid** chrome surfaces across toolbars, inspectors, stage overlays,
  HUD panels, and export sheets while honoring macOS Reduce Transparency and Increase Contrast.

### Changed

- Lowered the minimum deployment target to macOS 15 Sequoia (`MACOSX_DEPLOYMENT_TARGET = 15.0`)
  on Apple silicon, guarding `FoundationModels` alt-text drafting and ImageIO AVIF encoding
  (macOS 26+, falling back to heuristic alt-text and PNG/PDF/HEIC export on macOS 15) and
  macOS 15.4+ clipboard access/pattern inspection behind availability checks with clean fallbacks.

### Fixed

- Polished Light Mode and Increased Contrast surfaces, text wells, and borders across Settings,
  `CustomThemeEditor`, and the workspace recipe gallery, added focus rings across plain-styled
  buttons (including Recents Gallery cards and Multi-size Export crop reset), fixed keyboard focus
  on split and disabled `TokenSegmentedPicker` controls, and completed VoiceOver labels, headers,
  and slider values across Settings and editor inspectors.

## [2.3.0] - 2026-12-15

### Added

- Export asciinema `.cast` (v2 and v3) terminal recordings as MP4 or GIF video from the editor
  (toolbar, Command Palette, and drag-and-drop) or from the command line with
  `vitrine steps --cast <recording.cast> --out <video.mp4|video.gif> [--idle-limit <seconds>]`,
  using automatic retroactive per-frame secret redaction.
- Draft alternative text on device with Apple FoundationModels when available, falling back to a
  deterministic local summary and screening both inputs and outputs for secrets and personal data.
- Extended `SecretScanner` with additional provider token prefixes (GitLab, Hugging Face, npm,
  Slack app tokens, PyPI, SendGrid, DigitalOcean, and 1Password) and Slack, Discord, Microsoft
  Teams, and Azure Logic Apps webhook URLs.
- Added the `vgrab` agent skill (`docs/skills/vgrab/SKILL.md`) for no-tmux full-screen TUI
  capture workflows.

### Changed

- Vitrine is now licensed under FSL-1.1-MIT: each release becomes MIT two years after it ships.
  Earlier releases keep the license they shipped with.
- PRO for the direct download is sold and activated through Polar instead of Lemon Squeezy, with a
  perpetual license and 1 year of included updates (optional renewal after 12 months; $19.99 Early
  Adopter window through March 15, 2027, $25 regular). A Mac that is already activated stays PRO.
- Updated Sparkle to 2.11.0 and disabled `.pkg` package updates on the direct-download updater.

### Fixed

- Enforced export preflight consistently across Shortcuts (`Render Code to Image`, with
  `Redact Secrets` and `Allow Sensitive Export` parameters), macOS Services, MCP responses,
  Recents Gallery and menu-bar re-exports and drags (notifying when a blocked drag delivers
  nothing), `.cast` video exports, and every code step plus header and annotation text.
- Fixed `.cast` per-frame secret indexing for repeated keywords, HTTP Basic Auth tokens, and
  webhook URLs, and exposed `.cast` video export in wide editor windows and the Command Palette.
- Routed Web Snapshot interactive sign-in through the first-use privacy disclosure, closed open
  sign-in windows when consent is revoked, and disabled URL-only capture controls in Mac App Store
  builds.
- Hardened clean-install and menu-bar lifecycle: reopening Vitrine from Spotlight or Finder opens
  the editor when no windows are visible; cold-launch `vitrine://` handoffs wait for startup
  without being covered by Welcome or What's New; clean installs stamp the installed version so the
  first upgrade shows What's New; deferred menu-bar actions preserve focus restoration; helper
  failure retries are bounded; Settings ▸ About observes direct-license state reactively; Launch
  at Login and CLI install status refresh on window focus; cold-launch App Store Shortcuts refresh
  entitlements before gating; and Vision OCR bounding boxes are clamped to `[0, 1]`.

## [2.2.0] - 2026-12-12

### Added

- Present a comparison board's scenes: **Present** in Scenes opens a presenter window with the
  scene on show between its dimmed neighbours, a clock, the scene count and a countdown to the
  next scene. Play advances each scene after its duration; the arrow keys step, Space pauses
  and Escape closes.
- The check before copy, save, share and export also finds email addresses, IP addresses and
  card numbers (a valid check digit and a known issuer), skipping documentation values such as
  `example.com` and loopback. It now opens as a sheet that shows the capture, lists each
  flagged row with its own switch, so a sample address can stay, and picks how redacted rows
  are covered: a bar, a blur or a bar in the background's color. The cover is also in Lines
  once a row is redacted, is remembered for new captures, and `vitrine render
  --redaction-cover bar|blur|color` sets it from the command line. The stage caption counts
  personal data as "things look private", and Lines › Scan and `--redact-secrets` cover
  personal data along with secrets.
- Export code steps as a video: the film button beside Steps opens a sheet with each step as a
  thumbnail and a timeline where you drag a step's edge, or press up and down, to set how long it
  shows. It writes an MP4 (30 fps), a GIF (15 fps, up to 960 px) or one PNG per step, with the
  same token animation as the preview, or cross-fades when Reduce Motion is on. A step holding a
  detected secret is refused, and step lengths are saved with the document.

  ![A Swift function moving from a completion handler to async/await in three code steps](https://raw.githubusercontent.com/johnny4young/vitrine/v2.2.0/site/public/screenshots/code-steps.gif)

- `vitrine steps <step-file> <step-file>… --out demo.mp4` (or `.gif`) writes the same video from
  the command line, one file per step, with `--step-duration` and `--transition morph|fade`
  (PRO).
- Mesh backgrounds: nine colors on a 3 × 3 grid blended smoothly. Magic now shows its results as
  tiles under the swatches, four gradients and a mesh derived from the capture's colors, and
  Shuffle steps through all five. Mesh is also a background kind with a color well per grid
  point, and `vitrine render --background-mesh <nine hex colors>` renders one from the command
  line. Presets, recipes, share links and the reproduction command carry a mesh by value; builds
  without it open such a preset or link on the signature gradient.
- The menu-bar panel shows the next capture rendered small above New Capture from Clipboard
  when macOS lets Vitrine read the clipboard without asking, with the summary line under it.
  It follows the theme you pick in the panel and renders terminal colors as the capture does.
  Images, URLs that open Web Snapshot, several code blocks and text over 16 KB show a symbol
  instead. Recent rows in the panel can be dragged out: the drop carries the same image as
  Copy Image, or a PNG file in Finder.
- Pick a diff's hunks on the preview: each hunk header carries a checkbox, the same one as the
  Hunks list in Lines. A hunk you leave out stays in the preview, faded, while the export still
  folds it to its counts. The checkboxes hide when the card is scaled too small to click a row.
- Settings › General opens on the default look: new captures rendered small on the lit wall,
  named by background and theme, with the font, padding, destination and format beside them
  and Edit in Style to change it.
- The alternative text is written into saved PNG, HEIC and AVIF files as their description, so
  it survives a download: Save Image, Also save to a file, multi-size exports and documentation
  packages carry it, beside an embedded project when that is on, and Spotlight lists it as the
  file's description. Copies carry it only with Settings › Export › Alternative text in copied
  images, which is off. The check before saving now also reads the alternative text.
  `vitrine render --alt-text` and `multi-size --alt-text` write it into the image (and `--copy`),
  so they no longer need a Markdown or HTML sidecar; a PDF output and `batch` still do.

### Changed

- The comparison board's Board size picker and its Scenes buttons use the neutral chrome of the
  rest of the app instead of the system accent color.
- Recents hangs each capture at its own shape in columns: a one-liner wide, a long file tall,
  up to 1:2 and 4:1, past which the preview keeps its top-left corner. Each piece is captioned
  with its first line, its time, and its kind: language and theme, or a diff's line counts.
  The footer shows how many captures Recents keeps and their size on disk, and the history
  switch moved to Settings › General as Keep recent captures, with the same line under it.
  Previews saved by earlier versions render again at their shape the first time Recents opens while history is on.
- Switching a gradient preset to the Custom kind keeps its direction instead of mirroring it left
  to right.
- Unified diff cards drop a single file's `diff --git` / `index` / `---` / `+++` rows when the
  stats header is on, as split cards already did, since the header names the file.
- A magnifier shows its lens beside the box it enlarges, joined by a leader line, so the code
  around the box stays readable. Drag the lens to move it; the box still picks what it shows.
  VoiceOver offers actions to move the lens. The lens has a heavier ring and a drop shadow.
  Magnifiers saved by earlier builds still enlarge in place, as does a box with no room for a
  lens beside it when it becomes a magnifier.
- The elbow arrow bends once: up or down from its tail, then sideways into the target, so the
  head meets a line of code from the side.
- A comment pinned to a diff line is drawn as a card with its file line ("Line 12") under the
  text, and sits after the line's code instead of over it. When the code fills the row, the card
  moves below the line at its column's trailing edge. The card is white on dark themes and dark
  on light ones.
- Word marks pair each changed line with its most similar partner when a block removes and adds
  a different number of lines, so a line replaced by two now marks the words that changed in the
  line it became. Marks no longer include the spaces at their edges.

## [2.1.0] - 2026-12-01

### Added

- Ghostty terminal workflow in one shortcut: `vitrine shell-init ghostty` prints Ghostty
  keybinds and an opt-in `--with-vlast` shell snippet, `vitrine terminal-capture --clipboard-path`
  reads a Ghostty-dumped capture file path directly from the clipboard (`vghostty` wraps it for
  zsh, bash, and fish), and the app opens `.vt`, `.ansi`, and `screen.txt` terminal capture files
  via drag-and-drop, Finder Open With, or `open -a Vitrine`.
- Theme importers for Ghostty, iTerm2 (`.itermcolors`), and VS Code JSON themes in Settings ▸
  Library.
- Installed monospaced fonts picker in the editor and Settings ▸ Style powered by CoreText,
  alongside the bundled fonts.
- Automatic RTF-to-ANSI clipboard extraction (`RichClipboardANSI`) during New Capture from
  Clipboard and empty-stage Paste when styled terminal output was copied from Ghostty, iTerm2,
  Apple Terminal, kitty, WezTerm, Alacritty, or Warp, while keeping IDE code pastes untouched.
- Built-in Model Context Protocol server (`vitrine mcp`) over stdio so local AI coding agents
  can render code, diffs, and terminal captures offline without network access.
- Website competitor comparison pages (`/compare/carbon`, `/compare/ray-so`, and
  `/compare/freeze`) in English and Spanish.
- Lines in the inspector replaces the Focus highlighted switch with Other lines: Normal, Dim,
  Blur or Grey. Blur softens the lines outside the highlight out of focus and Grey takes their
  syntax colors away; Dim fades them as Focus highlighted did. The same choice sits under a
  line number's menu in the code pane. Presets and folder recipes (`otherLines`) that chose a
  mode bring it along, while built-in looks leave yours as it is; share links and the window
  remember it, and the CLI takes `--other-lines normal|dim|blur|grey` beside `--focus-lines`.
  Documents and settings saved with Focus highlighted on open as Dim.
- Shadow in the inspector and in Settings › Style is now Off, Soft or Adaptive. Adaptive
  tints the shadow with a deep shade of the background (the average of a gradient, a color
  or a photo, under its dimming), so it keeps the background's color instead of going grey;
  with a transparent background it draws the soft shadow. The Depth slider beside the canvas
  diagram sets how far the shadow spreads in either mode. Presets, folder recipes
  (`adaptiveShadow`), share links and the window remember the choice, and the CLI takes
  `--shadow-mode off|soft|adaptive`. Existing documents and presets keep the soft shadow.
- Presets in the inspector shows the built-in looks on one row and your saved presets on the
  next, ending with a Save current tile that names and saves the style you have now. When the
  open file came from a folder with a recipe, that recipe joins the saved row with a folder
  badge; click it to bring back the recipe's look without changing size, format or header.
- Resting the pointer on a preset or theme in the inspector previews it on the stage, with a
  Previewing chip over the card and the caption striking the theme and background it would
  replace. Click to apply it; move away and the stage fades back to the current look. A
  preview never changes the document, undo, Recents, exports or share links.
- The carousel filmstrip shows a handle between slides. Drag it, or select a slide and press
  ⌥← or ⌥→, to move lines from one slide to the next; the break you moved stays pinned to its
  line through edits, other lines-per-slide counts and blank-line breaks, and the code pane's
  dividers mark it. Click the pin, choose Unpin from its menu, or press Delete to let the break
  move again; Undo takes back a move. Pins are saved with the window and travel in share
  links; a pin goes away when its line is deleted. A watched file that changes now waits for
  you to load it while a break is pinned, as it does for other marks.
- The carousel sheet warns under the filmstrip when a slide holds less than half the lines of
  the fullest one, names it, and suggests a nearby lines-per-slide count that evens the
  slides out. The warning follows every break you move, and VoiceOver reads it out.
- Export Sizes can crop one size on its own: Option-drag on it, or choose Crop This Size on Its
  Own from its menu, and that size keeps its own focal point while every other size follows
  the shared one. The size is tagged Own crop; click the tag, press Delete, or choose Use the
  Shared Crop to hand it back, and Clear resets every size. Arrow keys move the focal point the
  size uses, and Option-arrow gives it its own. Only the size you crop is measured again.
  `vitrine multi-size --focal-point x,y` sets the shared point from the command line, and
  `--focal-point <id>=x,y` crops one size; it is refused with PDF output or marks, which keep
  every size centered.

### Changed

- Streamline the editor inspector by moving Presets to the top, collapse Scenes by default in
  Comparison Board, speed up oversized documents with a compact single-`Text` layout and
  oversized highlight cache release, and isolate remote image fetching inside
  `Vitrine/WebRendering` (`RemoteImageFetcher`).
- Split diff cards omit redundant `diff --git` / `index` / `---` / `+++` headers for
  single-file diffs when the stats header is active, and strip the leading `+` / `-` / ` `
  prefix inside split cells while keeping diff tinting and word-level change marks.
- CLI usage errors now print a compact three-line hint instead of the full help catalog,
  `vitrine <subcommand> --help` scopes options to that subcommand, `USAGE` advertises
  `--copy` across file, image, and Git diff modes, and oversized `--git-diff`/`--git-staged`
  renders suggest `--git-path`, `--diff-hunks`, and `--diff-context`.
- `vitrine render --image` now accepts `--recipe` and applies canvas-compatible style and
  output fields (background, padding, corners, shadow, preset, scale, format) without
  leaking code-only theme or metadata headers.
- Unify `vgrab` in `vitrine shell-init` over `vitrine run` (native Git context, credential
  masking, private scratch cleanup, preserved header on `-e`) and route `vpane` through the
  free `terminal-capture` subcommand.
- Replace the custom VT100 terminal screen grid engine with vendored `libghostty-vt` 1.0.2
  (MIT XCFramework), bringing real xterm/kitty/DEC 2027 grapheme, OSC 8 hyperlink, and ITU
  colon-separated SGR (`38:2::r:g:b`, `38:5:n`, `4:0..5`) fidelity to terminal captures and
  full-screen TUI recordings.
- Replace the unmaintained `Highlightr` Swift package with vendored Highlight.js 11.11.1
  running directly in system `JavaScriptCore` alongside the 13 built-in stylesheets.
- Eliminate the 1.5-second idle polling timer in the menu-bar helper and main app lifecycle
  using event-driven process exit sources (`DispatchSource` + `NSWorkspace` notifications)
  and KVO visibility observation for zero idle wakeups.
- Ship real Bold and Italic faces for bundled `JetBrains Mono` and a real Bold face for
  `Fira Code` instead of falling back to Regular weights.
- Upgrade `KeyboardShortcuts` to 3.1.0, `Sparkle` to 2.10.1, `XcodeGen` to 2.49.0, and the
  website toolchain to Node 26 Active LTS with Astro 7.4.13, Sharp 0.35.6, and Wrangler 4.169.1.
- The recipe bar shows what changed instead of only counting it. Click the recipe's name to
  list each style field you changed since the recipe applied, its recipe value struck through
  next to the current one, and every field that still comes from the recipe. Revert stays
  undoable, closing the bar keeps your changes, and the bar no longer covers the canvas-mode
  button.
- Any carousel slide can be marked short, not only the last one, and the mark moved from a
  badge on the tile to its amber caption.
- The filled call-to-action button (such as Copy image and Get Started) is a rounded
  rectangle instead of a capsule, and the Welcome window's Skip button is an outline button.
- Selection no longer takes your macOS accent or the brand violet. Selected presets, themes,
  fonts, swatches, recents, slides and web capture sizes show a white outline (dark ink in light
  appearance), and selected segments, Settings sidebar items and annotation tools fill with
  that colour.
  Keyboard focus rings, switches and sliders still follow your macOS accent.
- Each window keeps one filled button: New Capture from Clipboard in the menu bar, Create Board
  in Recents and the confirm button of the export sheets use the gradient button, and in a web
  snapshot Capture becomes an outline button once there is an image to copy. The Welcome
  window's sample capture is a plain button beside Get Started. Bordered buttons in Settings,
  such as Install…, Save as Preset…, New Theme… and Add…, no longer take the accent, and
  menu-bar command rows highlight with a neutral tint instead of it.
- The app icon is a lit case: a violet-to-azure case holding code chevrons under one light,
  on a dark tile. The menu-bar icon and the mark in empty states share one drawing, code
  chevrons inside the four corners of the case, and in-app marks use the text colour instead
  of the brand gradient.
- A caption under the piece replaces the editor's status pill. It names the capture in a large
  italic, states its language, line count, theme and background, and checks it for secrets and
  alternative text; the theme, background and check results open their settings. The size row
  under it shows the format, scale and an estimated file size. The fit percentage moves to the
  stage's top-left corner.
- The editor's stage is a lit case: a darker wall, one light from the top, a floor under the
  piece with a short reflection, and a glow in the background's colours. Copying an image
  brightens the light beside the button's check. Reduce Transparency and Increase Contrast keep
  the flat stage, and exports never include any of it.
- The editor picks a destination from miniatures instead of a menu. Under the caption, every
  destination shows the current capture at its true shape with its pixel size, and Custom
  shows it at its own size; clicking one applies it. Documents over 2 KB show the shapes
  without a picture. The arrow keys move along the row, and when the stage is too narrow for
  every size, the row scrolls to keep the chosen one in view.
- The stage measures the piece like a drawing: dimension lines along its top and right edges
  show the output width and height, and count to the new size as the piece eases to another
  destination, or change at once with Reduce Motion. The piece keeps a little more room around
  it for them, and exports never include them.
- The inspector's Canvas section draws the frame beside its sliders: a small diagram labels the
  padding at the side and top as it renders and the corner radius, and follows Window chrome and
  Shadow. With Balance on, it shows the card lifted and the shadow counted in the padding, and
  the section header reads Balanced.
- Corner radius is named Corners in the inspector and in Settings › Style.
- Alternative text moves beside the code: its field sits under the code (or the image) in the
  editor's left column, above the code steps, and the inspector's Output header links to it.
  Draft becomes Redraft once the field holds text and replaces it as one undoable edit. The
  caption's alt-text check now focuses the field.
- Export sizes hangs every size on two rails at one true scale, so they compare by area, with
  a check on each to pick it and its measured file size under it. A side panel totals the
  files with their estimated size and a bar of each size's share, picks the format and folder
  before exporting, shows the file names, and lists what the export checks: secrets, kept
  files, legend fit and centred sizes. Its one button counts the sizes, as in Export 8 sizes.

### Fixed

- Draw carousel slide divider labels with Core Text instead of string drawing so `CGContext`
  text matrices and multi-byte/combining characters never corrupt adjacent lines, and serialize
  the Swift Testing app-hosted test run in CI.
- Turning on line numbers no longer fades every line when Focus highlighted stayed on after the
  highlight was cleared; the lines outside a highlight only change while something is
  highlighted.
- Fail loudly when `vitrine render` receives empty or whitespace-only input instead of
  silently rendering a blank card, and tolerate sparse NUL padding in terminal captures
  without breaking binary-file rejection.
- Copy Command no longer references a folder's recipe after another document replaced the
  file that recipe styled.
- A shadow set to zero depth no longer draws a sharp copy of the card below it.
- The menu bar's New Capture from Clipboard label is readable over the whole button: it used
  the lighter brand gradient, where white text fell below normal-text contrast.
- Reach the style pickers in a selected mark's toolbar from the keyboard when macOS keyboard
  navigation is on: Tab moves to them and the left and right arrows pick a segment, while the
  up and down arrows and Delete still move or delete the mark.

## [2.0.0] - 2026-11-20

### Added

- The Export Sizes sheet shows the capture rendered at every selected platform size at once.
  Drag on a selected size, or focus it and use the arrow keys, to set a focal point: a size too
  small for the capture then keeps that part in view instead of cutting off the end of the code.
  Exports without a focal point are unchanged, and captures with marks or PDF output keep every
  size centered. The focal point resets when the capture's content changes.
- Code steps: the stack button in the code header stores the current code as a step, and
  choosing a numbered step saves your edits into the current one, loads the other and
  animates the preview to it. Tokens both steps share glide, removed ones fade out and new
  ones fade in; with Reduce Motion on, or for very long steps, they cross-fade. Adding,
  removing and switching steps can be undone, and pasting a whole document keeps the steps.
  A step can't hold a detected secret, and steps can't be switched while a capture has
  redactions, blur boxes or terminal output. Exports show the current code only.
- Social card templates. Release, Snippet and Announcement each pick a layout and the fields
  they fill. Run one from the command palette (⌘K) to open the Social Card with the editor's
  code, or open a `vitrine://card?template=release&title=…` link from Shortcuts or a script.
  A link keeps the card it replaced: Undo in the confirmation or the restore button in the
  Social Card toolbar puts it back, even after a relaunch.
- Clicking a part of the preview opens the inspector section that styles it: the background,
  the drop shadow, the window chrome, the header, or, from the card around the code, its
  typography (the frame, for an image). In canvas mode it opens the dock's popover instead. A
  dashed outline marks the part under the pointer, and VoiceOver offers the same routes as
  actions on the preview. Clicks on the code text still select it, and clicks that select, draw
  or move a mark are unchanged.
- Settings ▸ Output ▸ Embed editable project in PNG files (off by default) stores the source
  code, style, header, marks and alt text inside PNGs written by the editor's Save Image and
  quick capture's Also save to a file, as the same payload a share link carries. Anyone with
  the file can extract the source. Clipboard copies, multi-size and carousel exports, boards,
  Recents, Services, App Intents and the CLI never embed it, and redacted lines, blur boxes,
  terminal captures or a secret-check finding leave it out with a note in the save
  confirmation. Dropping such a PNG on the editor asks whether to open it as an editable
  project, undoable in one step, or use it as an image.
- `vitrine run -- <command>` runs a command you type in a pseudo-terminal, as `vgrab` does, and
  copies a terminal image of its colored output with the project, branch and program name above
  it. It needs no shell setup, is free like `vgrab`, keeps the output on this Mac, and exits with
  the command's status. `--title-from-command` adds the arguments, with credential-shaped values
  masked. `--edit`, `--terminal-width`, `--no-context` and `--redact-secrets` work as they do for
  `vgrab`; `--redact-secrets` is now also accepted by `terminal-capture`.
- `vitrine render --lines 142-146` renders one span of a file, numbers the gutter from line 142,
  reads `--highlight-lines` and `--redact-lines` as file lines, and titles the window
  "project — File.swift" unless a window title is given.
- A Magic swatch beside the editor's background presets builds a gradient from the capture
  itself: the syntax colors the code uses, or the main colors of a beautified image. Shuffle
  steps through its variants. Each stop keeps the code card distinct, and the result is an
  ordinary custom gradient, so presets, recipes, share links and the CLI reproduce it.
- The code editor has a line-number gutter that shows each line's highlight and redaction.
  Click a number to highlight, redact or clear that line, or to turn on Focus highlighted;
  ⇧-click marks a range. Selecting code offers Highlight and Redact for the lines it covers,
  also in Edit ▸ Highlight Selected Lines / Redact Selected Lines and the editor's context
  menu. Mark edits can be undone, and highlights and redactions now stay on their text when
  you add or remove lines above them. Terminal captures keep their row-based redaction and
  show no gutter.
- A Balance switch under Padding (inspector and Settings ▸ Style) measures the padding to the
  card and the visible part of its shadow, and sets the card a little above center, in the
  window and in fixed-size destinations. `vitrine render --padding-mode balanced` does the
  same. Off by default, so existing styles and exports render as before; presets, recipes,
  restored windows and share links carry it. Blur boxes sit at canvas coordinates, so the
  switch is disabled while a capture has any, a preset or recipe leaves the mode as it is,
  and the CLI refuses `--padding-mode balanced` with `--blur-box`. Earlier builds reject a
  recipe that sets `paddingMode`, since they refuse unknown recipe fields; a recipe with
  Balance off writes no `paddingMode` and stays readable. Share links keep schema version 1,
  so an earlier build opens a balanced link with manual padding.
- Comparison board scenes: zoom and frame part of a board, then Add scene from view to save
  it with a name and a duration. The board shows each scene as a numbered frame, and the
  scenes export as a folder of PNGs or a PDF with one page each, cropped from the board's
  finished pixels.
- Theme variants: in Recents, choose Compare, select one capture and choose Theme Variants
  to see it in up to four themes on a comparison board, each captioned with its theme. The
  board's inspector adds or removes themes without capturing again.
- A box can become a magnifier from the selected mark's toolbar: it enlarges the content and
  marks under it, up to four per capture. Blur boxes and redacted lines stay hidden inside a
  lens, and a blur box drawn over a lens blurs what the lens shows.
- The selected mark's toolbar switches an arrow between straight, curved and elbow, and arrows,
  lines and boxes between a clean and a hand-drawn stroke. A hand-drawn stroke looks the same in
  every render and share link.
- Marks snap while you draw, drag or resize them: box edges to code rows, token edges and the
  card, arrow ends and placed marks to row centers and tokens, with a magenta guide on the
  target. Hold ⌘ to place freely. Blur boxes only snap outward, so a snap never uncovers text,
  and arrow-key nudges, opened documents and exports are unchanged.
- Add an optional stats header to diffs, with the file path, added and removed line counts
  and a diffstat bar, and a context slider that folds unchanged lines around each change.
  The CLI offers both through `--diff-stats` and `--diff-context`. Sidecars and shared
  links keep the full patch.
- Show a diff split, with the old and new file side by side, from the Layout control in the
  inspector's Lines section or with `--diff-view split` in the CLI. Each side keeps its own
  line numbers and redacted rows stay hidden on both sides. Unified stays the default.
- Mark the words that changed inside a diff's removed and added lines, in both layouts, with
  the Word marks switch in the inspector's Lines section or `--diff-word-marks` in the CLI.
  Lines too unlike to pair stay unmarked, and a redacted line hides its marks and its
  partner's.
- Fold diff hunks out of the image from the checkboxes in the inspector's Lines section, or
  with `--diff-hunks 1,3` in the CLI. A folded hunk draws as one row of added and removed
  counts. Like the context fold, it changes only the image: copied text, sidecars, alt text,
  shared links and carousel slides keep every hunk, so use Redact to hide text. With line
  numbers on, a diff can number its patch rows, its old or new file lines, or both, from the
  Numbering control or `--diff-line-numbers rows|old|new|both`.
- Pin a comment to a diff line with Edit › Comment on Selected Line (⇧⌘M) or the shortcut in
  the inspector's Lines section. The comment is a text callout on the line under the code
  editor's caret, and it stays on that line in Unified and Split, when hunks fold and when
  lines wrap. Long comments wrap inside the card and comments on neighboring lines don't
  overlap. Editing that line detaches it until an undo brings the line back; the inspector
  counts detached comments and removes them. Comments travel with shared links and restored
  windows.
- Show where a diff came from in the inspector's Lines section when the CLI handed it over
  with `vitrine render --git-diff <range> --edit` or `--git-staged --edit`: the revision range
  or staged changes, and the repository folder's name, never a full path. Copy Command copies
  the command that renders it again, to run at the repository root, since the app can't run
  Git itself. Editing the text drops the source. Images never show it, and share links carry
  it only when you check Include in share links, which lists what the link would carry.
- Crop a terminal capture to some rows and columns of its final screen from the inspector's
  Terminal section, or with `--terminal-crop-rows` and `--terminal-crop-columns`. Line numbers
  and redacted rows keep counting the whole screen, and text exports and share links carry only
  the kept cells. Clearing the fields restores the rest.
- A preview of the copied image floats in the bottom corner of the screen after Copy image,
  a quick capture or a copy from Recents. Drag it into another app or into Finder, click it
  to go back to the editor or Recents, or dismiss it. It skips copies marked confidential and
  can be turned off in Settings › Output.
- A selected mark gets a small toolbar beside it on the stage with its color, size and
  Duplicate. It sits clear of the mark and its handles whenever the stage has room, hides while
  you draw, drag or resize, and is never part of an export.
- Canvas mode (⇧⌘F, View ▸ Canvas Mode, the command palette, or the stage's corner button)
  hides the code and inspector columns. A dock on the stage shows the current theme,
  typography, background and padding, and opens the inspector's section for each in a
  popover. Each window has its own mode, and leaving it restores both columns as they were.
- When a dropped file picks up a workspace recipe, a bar over the stage names the recipe and
  its folder and counts the style fields you've changed since. Revert restores the recipe's
  look and can be undone; closing the bar keeps the style.
- Settings ▸ Library shows workspace recipes as a gallery. Each card renders the recipe's
  style on the same snippet, with its theme and output values as the file spells them, its
  folder, and which recipe wins where one folder sits inside another. Choosing a card selects
  it for Apply to Default and Remove.
- The carousel export sheet shows a filmstrip of the real slides before writing files, with
  redactions in place, a flag on a last slide that came out short, and the slide size. A new
  switch draws slide dividers in the code editor while you edit; they never touch the text. PRO
  users opening it on a terminal capture or one with blur boxes now see why it can't export.
- Carousel slides come in four sizes: LinkedIn 4:5, Instagram 1:1, X 16:9 and Story 9:16.
  The type sizes itself so the widest line and the tallest slide (at least eight rows,
  wrapped rows included) fill the frame, and the sheet says when a line can't fit even at the
  smallest size. The export writes a PNG per slide, one `carousel.pdf` with a page per slide
  for a LinkedIn document post, or both. The PDF is drawn locally as vector pages, or as
  images when lines overflow, so no clipped text stays in the file.
- Carousel slides can carry a one-sentence caption (up to 120 characters) in a band under
  the capture. Click a tile in the filmstrip to write its caption; a filled dot under a tile
  means it has its text and a hollow one that it is still empty. Once any slide has a
  caption, every slide keeps the band, so the code stays in the same place. A caption stays
  with the line that opens its slide, the sheet counts captions a new split can't show, and
  another document starts without them. Optional cover and closing slides add a title or a
  call to action and your Brand Kit handle, drawn like a headline social card in the
  capture's theme and background, and written first and last in both the PNG set and the
  PDF. A cover or closing slide left empty isn't written.
- Warn in the inspector's Theme header when a capture's code text has low measured contrast
  on the surface it's drawn on. The warning lists the ratios, offers an undoable switch to a
  stock theme only when it measures better, and can be dismissed for a theme until you quit.
- The empty editor says what the clipboard holds, such as "14 lines of Swift", counting
  the lines a paste would produce, when System Settings always allows Vitrine to read the
  clipboard. Otherwise it stays silent and the contents stay unread.
- The capture HUD shows the size of the PNG it put on the clipboard.
- Comparison boards get a Slider layout for two captures: one frame split at a divider you
  drag, or move with the arrow keys when macOS keyboard navigation is on. Exports draw the
  line at the chosen position.
- Preview the style presets as thumbnails of the current capture under Presets in the
  inspector, and apply one with a click. They show a preset's style on a short excerpt,
  update once typing settles, and mask redacted or blurred content. An image capture shows
  the image; an empty document shows the sample.
- Terminal captures get an ANSI palette control, Theme or Raw xterm colors, in the inspector
  and Settings ▸ Style, with `--terminal-palette`. The default is today's rendering.
- Terminal captures can draw their cursor, Hidden, Block or Bar, in the inspector and
  Settings ▸ Style, with `--terminal-cursor`. The default stays Hidden, and plain text exports
  never include the cursor.
- The inspector's Header section lists a terminal capture's filename and title as removable
  chips, with a prompt picker and an undoable Remove arguments. Text they remove also leaves
  the alternative text and window title.
- Open what a Help topic describes from a button on its card: the Settings pane it names
  or the editor. Help never runs a capture.
- What's New leads each highlight with a bold phrase, so a release scans at a glance.
- Chip rows that overflow fade only the edges that hide chips and add a button that pages
  through them, so they scroll without a trackpad. Selecting a theme, font, or background
  brings its chip into view. Nothing is drawn when the chips fit.
- The editor's Copy button turns into a check after a successful copy, without changing
  its width. A failed copy never shows the check.
- Annotation tools tint under the pointer and scale slightly on press; theme chips lift on
  hover like the swatches. Reduce Motion removes the scaling and every transition.
- Changing the theme cross-fades the preview, and changing the destination eases the card's
  frame to the new shape. Reduce Motion lands both at once, and exports are unaffected.
- Settings ▸ Style ▸ Background leads with the kind picker, so custom gradients, solid
  colors, images and transparency are one click away.
- A transparent background now shows a checker behind the editor's preview. The checker
  follows the system appearance there and on comparison boards.
- General settings report when the global hotkey is also a Vitrine menu command or an
  enabled macOS shortcut, with a Change… action that starts recording. macOS does not
  reveal other apps' hotkeys, so clashes with them are not reported. A macOS shortcut kept
  with the recorder's Use Anyway is not reported again.
- The locked Brand Kit pane previews a sample mark drawn by the real renderer.
- Type a legend on a selected counter, or pass `--counter-label`, to list it under the
  capture. Masking is best effort: a label that looks like a secret or matches a redacted
  line or a value in blurred code is replaced, so check the legend before sharing.
  A fixed-size frame gives the legend at most a third of its height and says when
  entries don't fit.
- Copy the command line that reproduces an editor window's image, from its More menu or
  the command palette. It names what the line can't include, such as annotations or a
  pasted image.
- See five copyable recipe commands with their free or PRO access, and the order in which
  defaults, recipes and flags override each other.
- Deleting a counter renumbers the badges above it, so they stay in order.
- The multi-size sheet shows an estimated total for the selected sizes, measured from real
  renders, except for very large documents.
- Show what the next capture will be under the menu bar's capture button: language, line
  count, theme and destination. Language and lines appear only when System Settings always
  allows Vitrine to read the clipboard; otherwise the panel leaves the contents unread.
- Carousel export can move slide breaks to nearby blank lines, keep line numbers
  continuous across slides, and draw a page badge and a "continues →" cue on each slide.
  The sheet shows the folder, the file names and an estimated size before anything is
  written, and ⌘⏎ confirms it and the multi-size sheet.
- Check for likely secrets on this Mac before copying, saving, sharing, or exporting. A
  clean capture is not interrupted; otherwise choose to redact the flagged lines, continue
  anyway, or cancel. `vitrine render` and `batch` warn on stderr and leave the output
  unchanged.
- Draft alternative text from the document's language, line count, filename, and title.
- Bring the main editor's code into a social card with Use editor code.
- Show a social card's empty code and footer slots in the preview, and its output size
  under it. Empty slots are never exported.
- Open the command palette from a toolbar button, and change the destination directly
  from the editor's status capsule.
- Show the ⌘1…⌘0 shortcuts on the annotation tools in the title bar, in shortcut order.
- Edit a comparison board's captions by clicking them on the board.
- Choose a comparison board's size (Auto, 16:10, OG 1200 × 630, Square), gap, background
  (including transparent), and a generated footer line.
- Show the current background, theme and font in the inspector's section headers.
- Show a watched file as a Live chip under the code header, with its name and its
  reload and stop actions, and add those actions to the command palette.
- State in the inspector that captures render locally.
- Scroll an inspector section into view when it opens.

### Changed

- Gather the Library's preset actions in one menu beside the preset picker. Export is
  labeled Export Saved Presets… because it writes every saved preset to one file.
- Move Pin snapshot and Make This Window the Default into the toolbar's More menu until
  the window is wide enough for every action.
- Open Web Snapshot on HTML in builds without URL capture, with the reason one click
  away.
- Summarize Web Snapshot's capture options in their header, move their long
  explanations behind info buttons, and link to the defaults in Settings ▸ Input.
- Show each Web Snapshot viewport chip's size.
- Require macOS 26 Tahoe or later on Apple silicon. Vitrine 1.3.0 remains the last
  release for macOS 15 Sequoia and Intel Macs, and Sparkle no longer offers those Macs
  newer updates.

### Performance

- Load the syntax highlighter at launch only when a global hotkey is set to quick capture.
  Otherwise it loads with the first render, which pays for it once. Measured on Release builds
  of the menu bar app with no window open, the footprint at rest went from 34.6 to 18.3 MB,
  and the first quick capture after launch took 122 ms instead of 90 ms (medians). The Mac
  was busy during the measurement, so the figures are indicative.
- Draw the code card's drop shadow from a plain rounded rectangle instead of the whole card.
  Shadowing the card made every export rasterize, blur and rescale all of it. Rendering 120
  lines with the Release CLI went from 0.62 to 0.40 s, 1.8 to 0.4 s of CPU, and 318 to 137 MB
  at peak. The shadow keeps its recipe; it no longer shows through a light card around the
  text.
- Draw a beautified image's shadow the same way when the image or its window or browser frame
  is opaque. A 2880×1800 screenshot exported at 2× went from 80 to 31 ms with no frame, 94 to
  33 ms in a window and 103 to 34 ms in a browser frame. Window and browser frames now cast
  one shadow, like the code card, instead of a shadow per layer that darkened the title bar
  and the edge below it. Images with transparent pixels and device frames are unchanged.

### Fixed

- Give every token the same color on every launch. The highlighter merged a theme's rules in
  an order that changed per process, so classes two rules style, such as a Swift attribute in
  One Dark, could switch color between runs of the same capture. Built-in themes now apply
  their stylesheet in source order, and a descendant selector styles a token only inside it.
- Fall back to the Dock when Control Center hides both of Vitrine's menu bar icons: the
  editor opens with an alert that links to Menu Bar settings, instead of Vitrine staying
  open with no way to reach it.
- Reject truncated or malformed BOM-marked source files instead of silently dropping a final
  UTF-16 byte or interpreting invalid Unicode as legacy text. A UTF-8 BOM no longer lets binary
  NUL bytes bypass file-input validation.
- Place code-step animation tokens at their measured text positions after emoji and CJK
  characters, while preserving the existing monospaced ASCII path.
- Keep accent-tinted buttons readable with bright macOS accent colors, in light and
  dark appearance.
- Draw destructive buttons in Settings in red, so they no longer look like routine actions.
- Keep the editor preview's accessible text in sync when the source changes.
- Preserve the selected code font and size in styled syntax tokens, including
  comments and Markdown emphasis in carousel and image exports.

### Testing

- Run the UI suite in English, only for the paths a UI test alone can prove, and without
  fixed sleeps. Pull requests run a smoke selection plus the UI tests they edit, and the
  visual tour only when they touch it; the whole suite and the tour run every night, and a
  failed nightly run opens an issue. Documentation-only pull requests run the repository
  contracts instead of the macOS gates.
- Let a push to `main` reuse its pull request's checks when it lands the same tree, and run
  WebKit integration only when its sign-in case changes. A version bump changes
  `project.yml`, so release commits still run every gate.
- Qualify the golden baselines on macOS 26.7.2 and accept a reviewed second runner image
  during a rollout, set the on-device OCR cases apart on the Xcode 27 preview image, and
  check the Library preset row by its laid-out width.
- Delete the preferences suites and shortcut keys that UI tests and the memory smoke create.
  CI path classification, compiler feature checks and documentation timing summaries no
  longer need Python.

### Security

- Override the website's `undici` to 7.30.1 for GHSA-xjj6-f33q-929c, GHSA-f72v-6w45-q472
  and GHSA-4qv8-2p9j-2685. Only the site's local development and deploy tools use it; the
  app does not include it.

## [1.3.0] - 2026-10-14

### Added

- Provide five checked, synthetic local CLI publishing workflows for external agents,
  with explicit inputs and fail-closed JSON/artifact verification; no client setup or activation.
- Export one editor document as a PNG documentation package with selected relative-link
  Markdown, static HTML, and safe plain text. Imported images never fabricate source.
- Add bounded, content-bound alternative text to documentation, shared snapshots, and
  CLI Markdown/HTML sidecars through `--alt-text`, without changing render pixels or gates.
- Optional confidential clipboard markers in Settings and CLI `--copy --conceal-clipboard`.
  Compatible clipboard managers can conceal exports; this is not access control or
  automatic clipboard expiration, and the preference is off by default.

### Changed

- Make the first CLI capture free and self-contained, and label paid automation explicitly.
- Global capture shortcuts are opt-in for new installations. Existing assignments and
  explicit disables are preserved; onboarding explains their system-wide scope.
- Remove unused export presenters, clipboard and automation wrappers, shell-path
  helpers, and visual tokens. Keep the active typed-outcome, rendering, and
  user-granted shell-installation paths and their behavioral tests.
- Remove the unconnected SVG background serializer and its implementation-only
  tests. PNG, PDF, HEIC, and AVIF remain the export formats; no shipped export
  capability is removed.
- Capture history now removes explicit redactions before creating records or previews.
  Suspected secrets require a fresh choice to skip history, save sanitized text, or retain
  the flagged text deliberately; this never silently changes the requested export.
- History can be disabled without deleting existing captures. Settings and Recents offer
  explicit cleanup of older history and cached previews, with clear backup limitations.
- Damaged history preserves its original archive and previews until the user recovers
  readable entries or explicitly deletes it, rather than silently replacing it with an empty list.
- Link app and CLI clipboard delivery and offline license verification from their shared modules instead of compiling app adapters twice. Keep Keychain, activation and purchase effects app-owned.
- Exercise terminal state with a bounded, reproducible command corpus, including
  sanitizer execution, and verify annotation drawing, selection, movement, resize
  and keyboard routing on natural and fixed-size canvases. Await actual debounce
  and formatting completion instead of arbitrary test delays.
- Run heavy visual and timing suites once in their dedicated CI lanes, with
  nonempty execution receipts, while keeping local full-suite commands complete.
  UI tests compile in the job that executes them rather than in both platform jobs.
  Universal Release, coverage floors and strict visual qualification are unchanged.

- The CLI reads standard input and files up to 5 MB and reports oversized input as such.
  Usage errors exit with status 2 and print the usage; runtime errors exit 1 with only
  the message. `--edit` refuses render-only options and carries `vgrab -w`; `--copy`
  without `--out` accepts PNG only, and with `--out` copies the raster it wrote (a PNG render for PDF output).
- Web Snapshot's network-quiet wait now waits for in-flight requests to settle. The
  sign-in window supports popups and HTTP authentication and shows the site's host.
- The editor inspector, Settings ▸ Style, and the social card share one background
  control and slider, with ranges from the settings schema. Settings ▸ Style can now
  edit corner radius, shadow depth, and the window title.
- Window placement, atomic file export, and app activation each go through one shared
  path; the comparison board window fits small screens.

### Fixed

- Reject malformed documentation UI timing markers and nonfinite aggregate durations
  instead of accepting incomplete evidence or emitting invalid JSON.
- CLI `--no-overwrite` also refuses images, sidecars, manifests, and skipped reports that
  another process creates while a run is rendering, instead of replacing them at write time.
- Preserve existing files during multi-size and carousel exports by choosing available names and refusing race-created destinations.
- Live-file Reload catches a save that lands while the file is being read, without losing a later local draft.
- Detect live-file saves that preserve the inode and byte count by refreshing URL
  metadata, and discard late failures from superseded or stopped file-opening reads.
- Reject observed file changes during bounded reads, including same-length saves, instead of accepting mixed text.
- Keep spaces and punctuation in the selected CLI installation folder literal in the copied Terminal command.
- Reject batch report paths that collide with images, sidecars, input resources, or each other before
  writing outputs. `--no-overwrite` protects reports too, and skipped inputs remain
  protected from sidecar replacement.
- Refuse to replace an existing in-input report destination unless it is a bounded,
  structurally matching prior report; preserve repeat runs and empty reports.
- A `render`/`multi-size` output or sidecar that would replace an input or image resource
  now exits 1 with only its message, like other runtime failures, instead of exit 2 with the
  usage text; the check also folds case, so `NOTES.md` cannot replace `notes.md`.
- Keep CLI batch outputs distinct when destination folders are symlink aliases, including
  relative or chained links whose target folders do not exist yet, and
  reject image/sidecar paths that collide before writing any artifacts.
- Resolve symbolic links whose targets end in a slash inside their real folder, so
  `--out link/notes.md` with `link -> ./` can no longer replace the `notes.md` source.
- CLI outputs and batch reports never replace the `--recipe` file, and a batch never
  renders a recipe stored inside its input folder.
- A batch that renders into its own input folder can run again: its earlier images, and the
  sidecars beside them, are replaced (or skipped with `--no-overwrite`) instead of being
  read as new sources or refused as input conflicts.
- A live-file poll no longer cancels an explicit Reload, so the click always adopts the
  file and discards local edits as requested.
- The secret scan reports its result after changing redactions, and the editor's Format
  and Destination tooltips are localized.
- The editor's secret scan adds to the lines you redacted by hand instead of replacing
  them, matching `--redact-secrets`, so a scan can no longer reveal a manual redaction.

- Align first-capture guidance with the optional global shortcut, explain
  menu-shortcut conflicts, and distinguish local rendering from Direct network
  features in English and Spanish.
- Image text recognition and secret redaction show cancellable progress. Replaced or
  cancelled operations cannot publish stale results, errors, or progress changes.
- Highlighted-code, image-text, and share-link copying report the actual pasteboard
  outcome instead of silently failing or announcing success after a failed write.

- Web capture sign-out now clears cached private responses and service worker data,
  closes the sign-in window, and refreshes the stored-site inventory. Temporary
  capture cookies are correctly documented as isolated, not disabled.

- Confirm named theme and preset deletions with Cancel as the safe default. Deleting
  the active default theme explicitly falls back to One Dark without changing other
  style settings or open editor snapshots.

- New text captures, editor handoffs, and Shortcuts clear the previous document's
  annotations, redactions, highlights, foreground image, and terminal width while keeping
  reusable style. Shared snapshot links still restore their own annotations.
- `render --edit` is a free editor-only handoff, consistent with Open Code in Editor.
  Image rendering, output files, clipboard exports, and sidecars keep their existing gates.
- Avoid flagging constructor calls such as `WordPieceTokenizer()` and
  `NSSecureTextField()` as secret values, without exempting quoted literals or
  provider tokens inside their arguments. Bound generic assignment scanning on
  adversarial long identifiers and verify that megabyte-line tails are not skipped.

- Register the macOS Services provider at application startup, using the same live
  settings and PRO entitlement as the app. The advertised code-image service keeps
  its PNG return contract and Free/PRO policy.

- Website preview filenames follow the selected code theme for readable contrast.
  CLI examples stay inside narrow viewports, and Reduce Motion disables smooth
  anchor scrolling and decorative motion.
- Website screenshots now reserve layout space and use responsive, lossless WebP
  variants with the original PNG fallback. Generated assets have matching cache rules.
- Download links validate published stable release assets rather than inferring
  availability from the source version. Patched the transitive devalue dependency.

- English and Spanish website pages now contain their complete localized content
  before JavaScript runs. Language links work natively on the home and CLI pages;
  accessible descriptions and installation feedback follow the selected language.
- Native controls and previews respect Reduce Motion without changing export geometry.
  Small chrome labels and white CTA text have measured contrast in light/dark appearances.
  Selected labels adapt to the actual macOS accent without changing the user's color.
  Code input retains its syntax theme background and readable caret, while preview status
  uses an adaptive opaque fill in both appearances.
- Segmented controls are a single keyboard stop whose arrow keys change the selection
  when macOS keyboard navigation is on, and a mouse click no longer takes focus from the
  editor. The command palette exposes selected results and announces search updates to
  assistive technology.
- Locked export controls announce their PRO requirement. The Store paywall displays
  the localized StoreKit price with retry and restore paths; direct-download pricing
  is never guessed.

- Require qualified visual comparisons for every export scenario and the social
  card, with exact environment provenance and fail-closed execution evidence.
  Other environments retain explicitly labeled render smoke; baseline candidates
  require review and cannot automatically turn a failed comparison green.

- Select the terminal domain tests in the Address Sanitizer lane and verify that
  every expected sanitizer suite actually executes passing tests. Empty, omitted,
  skipped or failed selections now fail instead of accepting build-only success.
  Sanitizers remain weekly/manual, non-required early-warning checks.

- Preserve custom default themes in additional editor windows without copying shared
  catalogs into draft storage. Keep per-window output preferences separate from global
  behavior, and explain the scope of Style defaults. Settings now includes the Slide
  destination instead of hiding it from the compact picker.

- Apply terminal redactions to reconstructed screen rows in rich-text copies and
  share links, including cursor movement, wrapping and alternate-screen output.
  Visible rich-text rows retain their colors; redacted share links never include the
  original ANSI transcript. Clarify that manual blur annotations are not source redaction.

- Editing a custom theme keeps its identity, so defaults, recents, recipes, comparison
  boards, and social cards keep resolving it instead of falling back to One Dark.
- Carousel slides keep their highlights and redactions; carousel export is unavailable
  for terminal captures and blur boxes. CRLF sources split into real rows, so
  redaction, line numbers, formatting, and asciinema casts handle Windows line endings.
- A watched file no longer refreshes over local marks. Pasting a whole document detects
  its language before tidying, external replacements clear stale undo, and the Format
  button finishes large documents.
- Annotation color and size edits are their own undo steps, a blank callout leaves no
  undo step, typing returns ⌘Z to the code editor, and Delete/Escape act on the
  selected mark. Duplicate and Bring to Front/Send to Back work at every toolbar width.
- The command palette offers exports only when there is something to export, includes
  custom themes, and uses the inspector's labels. Only an explicit Diff pick turns on
  diff bands, and recent languages appear first in the editor's picker.
- Restored editor windows keep their destination, scale, format, and color profile.
- The menu-bar panel returns focus to the previous app, stays on screen beside an edge
  icon, announces capture results to VoiceOver, and shows a capture made this second as
  "now". Relaunch to Apply no longer quits the app.
- What's New shows its release notes in Spanish for Spanish users.
- Settings, panels, errors, and window titles are localized; license activation explains
  each failure; launch at login reflects the system's real state.
- Full-screen captures keep the last frame of apps that clear with `ESC[H ESC[J` before
  exiting, such as current lazygit releases.
- The terminal emulator erases with the current background color, line mode follows
  cursor-up redraws and `\r\r\n` output, foreground images honor their DPI, and the
  secret scanner recognizes PGP keys, bearer headers, URL credentials, and `:=`/`=>`.
- Preserve complete CJK and emoji characters when terminal insertion shifts them
  from their leading cell; split or right-edge-truncated glyphs still clear safely.
- Fill both halves of partially erased or edited wide terminal glyphs with the active
  background, preserving neighboring glyphs and stripping other pen attributes.
- Social cards with image backgrounds export on an opaque matte, and raster PDFs use
  point-sized pages.

### Testing

- Controlled WebKit integration tests exercise redirects, private subresources,
  localhost opt-in, cancellation, timeouts, capture limits, and session removal.
  Dedicated result validation rejects missing or skipped scenarios. Fixture startup
  avoids reverse DNS, publishes readiness atomically, and retains failure logs.

### Security

- Raise the website's `sharp` to 0.35.5 for GHSA-wq5f-xc86-pv6w, a librsvg issue, and override
  `http-cache-semantics` to 4.3.0 for GHSA-ch52-4w7c-c8xp and `source-map-js` to 1.2.2 for
  GHSA-68fv-2mgg-jv7q. These are site build tools; the app does not include them.

## [1.2.3] - 2026-09-16

Vitrine 1.2.3 makes the editor responsive while you type and style. It stops the work each
keystroke and inspector step repeated for nothing: re-measuring the whole window,
re-evaluating the editor and its inspector, reapplying the font to the whole document, and
re-highlighting results it had just thrown away. It also takes development hooks out of
the signed build and stops compiling the command line into the app.

### Performance

The timings below were measured on macOS 26 Tahoe.

- Stop re-measuring the whole editor window on every keystroke. Its hosting controller
  kept the default sizing options, so every update measured the entire SwiftUI hierarchy
  to refresh the window's size limits: 71% of the main thread while typing. The editor now
  measures its minimum size when the window opens and when a live resize starts, and pins
  it with required constraints, so the minimum is unchanged. Per keystroke in a 60-line
  document, the Debug perf scenario went from 52 to 17 ms, and an optimized build from 79
  to 13.3 ms.
- Keep keystrokes from re-evaluating the editor, its inspector, and the annotation overlay.
  Those views read style fields through a configuration that also carried the document
  text, so each of them re-evaluated on every keystroke. They now read a style
  configuration without the text, and the few views that show the text observe it
  on their own. Per keystroke, the perf scenario went from 17 to 5 ms, and the inspector
  hosted on its own from 3.0 to 0.23 ms.
- Apply the code editor's font only when its name, size, or ligature setting changes.
  Setting the same font on every update laid the whole document out again: a keystroke in a
  300-line document went from 14.2 to 10.3 ms.
- Evaluate the editor once per padding or font-size step instead of twice. The preview
  card's measured size lived in the editor's own state, so every size change became a
  second update of the whole editor. A padding step's median went from 36.9 to 20.1 ms,
  the same as a corner-radius step.
- Keep up to 16 highlighting results per representation instead of 8, enough for one
  document at every font-size step and in every built-in theme. Moving back across the
  slider or through the themes re-highlighted what the first pass had produced. Cache keys
  now compare the document text last. With a 60-line document, the slowest font-size steps
  (p95) went from 56 to 46 ms.
- Remove stale per-window settings from earlier versions in the background instead of on
  the launch path. Fifty stale suites cost 14.6 ms before the menu bar icon appeared.

### Security

- Compile the development and release-QA launch hooks, and the memory journeys, only into
  Debug builds. The signed, notarized app carried them, including a switch that replaced the
  Web Snapshot renderer with a fake one. They were reachable only through launch arguments,
  and every consumer is a Debug build.
- Raise the website's `sharp` override to 0.35.4 for GHSA-rgj7-g3m4-5g8c, a libheif issue
  in the site's build tooling. The app does not include `sharp`.

### Changed

- Compile the command line into a `VitrineCLICore` static library, linked by the
  `vitrine-cli` tool and a hostless test bundle. The app no longer compiles the argument
  parser, batch renderer, or git diff loader it never runs. Recorded production coverage drops from about 51.7% to 48.9%, because
  the old figure counted those lines twice.
- Move the code formatter, language detector, asciinema reader, file input loader,
  filename suggestion, and share links out of the app into `VitrineDomain` or
  `VitrineRendering`, shrinking the CLI's hand-maintained source list. Split
  `BackgroundImageStore`'s remote fetch into `RemoteImageFetcher` and its decoded-image
  cache into `DecodedImageCache`.
- Import `VitrineDomain` and `VitrineRendering` explicitly, delete the typealias files that
  hid those dependencies, and enable `MemberImportVisibility` for every target.
- Call the Web Snapshot window and the session store directly, stop compiling the
  background editor into the CLI, and drop `@MainActor` annotations the module default
  already provides.
- Gate a release tag on the tagged commit's CI instead of re-running it. The candidate's
  `verify` job keeps the tag, version, and changelog guards, then requires the commit's
  static checks, builds, and UI tests on both macOS rows to have passed, waiting up to 45
  minutes.
- Share the macOS toolchain setup across workflows through one composite action; read
  `MARKETING_VERSION` through one script; add `make bump` for the version lockstep; lint
  the Python gate scripts with ruff and report npm audit findings; and compare CI
  performance medians with recorded baselines.
- Run the repository-contract and command-line suites in hostless bundles, and the
  formatter suites in the domain bundle.
  Derive the settings persistence guards from `SnapshotConfig` itself. Have the visual tour
  wait for each surface to stop changing instead of sleeping, and confirm each menu choice.

### Fixed

- Compile the app and its unit tests with Xcode 27. Swift 6.4 rejected the annotation
  shapes' `Shape` conformance and actors conforming to protocols that inherited the module's
  main-actor default.

## [1.2.2] - 2026-09-08

Vitrine 1.2.2 repairs the update channel itself, closes two ways a private destination
could be reached during a web capture, and makes the editor responsive on the inputs that
were slowest: large source files and large terminal captures.

### Changed

- Extract portable models, recipes, search, terminal policies, settings defaults, and
  bounded file/transport safety into a hostless `VitrineDomain` module shared by the app
  and CLI. The CLI now compiles only its render-facing source set instead of dragging app
  lifecycle, windows, Settings, menu-bar, onboarding, Recents, StoreKit, or WebKit UI.
- Link the app and CLI against one static `VitrineRendering` engine for canvas layout,
  highlighting, image policy, render budgets, and encoding. Direct module tests plus an
  App/CLI normalized-pixel contract protect the shared output from boundary drift.
- Measure build boundaries against the real `VitrineDomainTests` target rather than a
  temporary copied-source package, while preserving the matched app-hosted probe.
- Split terminal-screen scanning, ANSI dispatch, cell operations, and serialization into
  focused portable components, and separate Web Snapshot document lifecycle, capture
  orchestration, window presentation, and authenticated-session ownership without changing
  output or user-facing behavior.
- Generate CLI parsing, aliases, required-value arity, constrained-command allowlists,
  mode-only validation, and 80-column help from one dependency-free argument schema while
  preserving every command, alias, error contract, and render option.
- Retain exact Highlightr 2.3.0 behind the shared rendering adapter after a measured
  replacement review found incomplete theme compatibility and a 61.8% uncached-medium p95
  regression in its recommended successor. Record explicit migration gates in ADR 0001.

### Fixed

- Refuse a URL capture navigation that is not a web scheme, or that carries no host, in
  the frame the capture is rendering. The entry URL was validated once before the load,
  but a later navigation with no host — `file:`, `data:`, `about:` — skipped the host
  filter entirely. A navigation aimed at a new window is dropped rather than failing the
  capture, so a page that opens a popup still renders.
- Refuse IPv6 literals that embed a private IPv4 address through the 6to4 and NAT64
  transition formats, and the whole local-use translation prefix, which is registered as
  special-purpose and not globally reachable. A private destination could previously be
  spelled entirely in IPv6 and never reach the IPv4 table.
- Start the direct-download build's background update scheduler at launch. Sparkle's
  controller is configured to schedule checks as soon as it exists, but it was created
  only when someone opened "Check for Updates", so an install that never used that menu
  command was never offered an update. Sparkle's one-time prompt asking whether to check
  automatically now appears on the next launch.
- Validate every built-in syntax stylesheet against the engine catalog and fall back
  deterministically to One Dark if a stylesheet cannot load, instead of silently reusing
  the previously rendered theme.
- Keep the clean-Mac QA bundle free of AppleDouble sidecars, and fail the build if any
  appear, so the archive a reviewer opens matches the one that was verified.

### Performance

- Reuse the most recent highlighting result for a document too large for the derived
  caches. Editing a 90 KB file re-highlighted the same text three times per settle — once
  for the editor, again for the preview, again for the gutter — which took 473 ms against
  a 250 ms quiet window, so typing never caught up. It now takes 190 ms.
- Reuse the most recent terminal frame for a capture too large for those caches, and
  render captures above 512 KB as plain text. A two-megabyte capture cost 2659 ms per
  settle on the main thread; it now costs 1096 ms. Above the ceiling the escapes are still
  resolved away, so line redraws collapse exactly as they do in a colored render, and the
  editor shows the same notice a large source document gets.
- Decode a persisted image background before the first canvas draws it, instead of inside
  that first pass. A 24 MB photo background cost 207 ms of the launch's first frame.

### Removed

- Remove the CodeQL analysis lanes. They ran for one release cycle and produced one alert,
  already fixed, while never gating a merge. The Swift lane traced a full Xcode build on a
  hosted runner and was killed by a timeout in 14 of its last 26 runs. Sanitizer lanes, the
  SSRF host policy and its WebKit rule set, the secret scanner, and the coverage floor over
  critical logic are unchanged.

## [1.2.1] - 2026-08-30

Vitrine 1.2.1 is a focused safety release. It bounds every raster render allocation before
its bitmap is created, makes failures actionable across app and automation surfaces, and
strengthens Web Snapshot isolation without changing the supported workflow or public
distribution contract.

### Added

- Add shared preview and export render budgets with overflow-safe checks for logical
  dimensions, scale, total pixels, and estimated concurrent buffers.
- Add typed `tooLarge`, `allocationFailed`, `encodingFailed`, and `cancelled` render
  failures with consistent user-facing messages and CLI exit behavior.
- Add CodeQL `security-extended` analysis for Swift and JavaScript/TypeScript, plus
  focused weekly/manual Address Sanitizer and Thread Sanitizer evidence lanes.

### Changed

- Clamp full-page Web Snapshot height against page, axis, pixel-area, and estimated-memory
  ceilings before asking WebKit to allocate the snapshot.
- Bound syntax-highlighting caches by cost, debounce interactive work, and switch very large
  documents to an explicit plain-text mode instead of retaining duplicate attributed copies.
- Validate image metadata before decode, normalize supported imports to one static frame, and
  downsample with ImageIO inside the shared render budget.
- Move living-file metadata and bounded reads off the main actor, with cancellation and
  generation guards when a document changes or its window closes.
- Preserve the existing macOS 15 Sequoia floor, macOS 26 Tahoe qualification matrix,
  and universal Apple silicon + Intel direct-download contract.

### Fixed

- Reject extreme editor, CLI, App Intent, batch, social-card, comparison-board, Web
  responsive-board, and Web Snapshot renders before bitmap allocation instead of risking
  process termination or a blank result.
- Propagate render and encoding failures through copy, save, share, batch, and automation
  surfaces instead of collapsing them into generic or silent failures.
- Recheck actual WebKit image dimensions before composition so an engine result cannot
  bypass the preflight budget.
- Collect remote image bodies in bounded chunks and cancel the request as soon as its byte
  ceiling is crossed instead of accumulating an unbounded async byte sequence.
- Release editor-window and code-editor resources on teardown, backed by comparable
  20/50/100-iteration image, window, WebKit, and large-document memory journeys.
- Bound shell startup-file inspection to 1 MiB on one locked regular-file descriptor, append
  only the helper suffix, canonicalize CLI symlink targets, and atomically replace stale links
  without deleting regular files.

### Security

- Block literal localhost, LAN, link-local, metadata, reserved, IPv6-private, mapped IPv4,
  and ambiguous numeric WebKit subresources across images, CSS, scripts, frames, fetch,
  WebSockets, and other resource types. Explicit loopback opt-in remains narrow and does
  not allow other private destinations.
- Compile the production content-rule list in a real WebKit test and add a clean-Mac
  zero-request loopback probe. Public-host DNS resolution and rebinding remain documented
  residual risks because WebKit rules match request URLs rather than resolved addresses.
- Require canonical unpadded base64url for local snapshot links and reject alternate alphabets,
  whitespace, padding, impossible lengths, and ambiguous tail bits before decompression.

## [1.2.0] - 2026-08-28

Vitrine 1.2 is the first public successor to 1.0.1. It carries forward the complete
unpublished 1.1 candidate — including free basic `vgrab`, unified local search, safer image
and web workloads, compact-display fixes, and reliable Sparkle recovery — then strengthens
the file, lifecycle, compatibility, qualification, and delivery boundaries around it.

### Added

- Add fail-closed production coverage guardrails with separate hosted Sequoia and Tahoe
  baselines. Overall coverage may not fall by more than one percentage point, at least 80%
  of changed executable critical logic must be covered, and malformed or unreadable
  `xccov` evidence fails the lane.
- Add clean-Mac WebKit qualification fixtures for offline local HTML, controlled remote
  subresource blocking, a real public URL, and immediate loopback/private-destination
  rejection. The QA handoff includes a structured log and verifies its candidate DMG
  digest before staging any evidence.
- Add repeatable `window-churn` and `web-snapshot-cycle` memory journeys, plus
  `make memory-smoke-all` to run editor, image-import, window, and WebKit lifecycle
  evidence sequentially without committing memgraphs.
- Add a weekly/manual Xcode 27 preview lane on macOS 26. It is an early toolchain warning,
  not a macOS 27 runtime-support claim.

### Changed

- Raise the public deployment floor to macOS 15 Sequoia. Required qualification covers
  macOS 15 Sequoia and macOS 26 Tahoe, while direct-download artifacts remain universal
  arm64 + x86_64 and AVIF remains runtime-detected on Tahoe and newer.
- Refactor the UI suite around reusable application, editor, Settings, Web Snapshot, and
  Recents robots while preserving serial execution, all 84 UI journeys, the 26-test
  visual tour, and the 53-screenshot evidence contract.
- Extend command-search performance coverage with Unicode and worst-case full-scan
  benchmarks without replacing the existing local search architecture.
- Update Sparkle to 2.9.6 and KeyboardShortcuts to 2.4.0 while retaining Highlightr 2.3.0.
  The website build pins nanoid 3.3.18.

### Fixed

- Read local source files, workspace recipes, presets, and custom themes through one
  descriptor-first bounded reader. It accepts only regular files, opens paths
  non-blockingly, retains at most the public limit plus one byte, detects size changes,
  and maps failures to existing path-safe domain messages.
- Limit decoded preset and custom-theme imports to 1,000 entries per file so a small JSON
  envelope cannot expand into unbounded model allocation.
- Preserve task cancellation across background-image downloads and prevent cancelled
  editor work from mutating error state after teardown.
- Start the external menu-bar helper only when its embedded identity and signing team
  satisfy the Tahoe sandbox boundary; ad-hoc source builds retain the in-process item.
- Make multi-display menu-bar automation deterministic through an explicitly opted-in,
  per-launch authenticated test control while keeping the real status-item click as the
  primary UI path.
- Require real before/after network controls around the remote-subresource WebKit fixture;
  an `onerror` marker alone can no longer qualify the candidate.

### Security

- Verify the QA candidate's actual SHA-256 bytes against its sidecar before copying it into
  the handoff bundle.
- Patch the website toolchain's nanoid override to 3.3.18, resolving the affected
  high-severity advisory.

## [1.1.0] - 2026-08-12

Vitrine 1.1 opens the fastest terminal-capture path to everyone and hardens the edges
around the whole local workflow. Search is more forgiving, imported content is bounded,
compact Macs keep their controls reachable, and release evidence now spans Sequoia and
Tahoe before the same signed candidate can reach users.

### Added

- Add a repeatable dynamic-memory evidence lane with selectable editor and isolated image
  import/decode journeys. It retains raw memgraphs, reports allocation and leak roots
  without false framework allowlists, and compares only explicitly identified baselines
  from the same environment and journey.

### Changed

- **Public releases now promote an already-vetted candidate instead of building in
  public.** Stable tags produce a signed, notarized, attested Actions artifact and stop
  after an independent runner verifies its manifest, digest, and release QA. A separate
  manual promotion pins that successful run, annotated-tag commit, clean-Mac confirmation,
  and DMG SHA-256; it rechecks the same bytes before immutable publication, then requires
  public-artifact QA before Homebrew, the Sparkle feed, or the website can move.
- **The free-core evaluation and distribution contract is now explicit and regression
  tested.** There is no expiring trial: core capture/editing and basic `vgrab` remain
  available indefinitely, while advanced automation stays PRO. Homebrew and the signed,
  notarized DMG are the canonical channels; the App Store remains optional and GUI-only.
- **Swift compiler warnings now fail every app-owned target build.** The existing test
  diagnostics were removed, including a redundant optional requirement, an obsolete
  throwing helper, and unnecessary weak mutability.
- **The menu-bar helper lifecycle contract is now directly testable.** Its PID/token
  parser, exact owner identity, watchdog decision, executable name, and historical
  visibility repair are shared with the main app instead of living as private duplicated
  entry-point logic.
- **Direct-download artifacts now fail closed on partial architecture support.** DMG
  packaging explicitly builds arm64 and x86_64, then inspects every executable Mach-O in the app
  before signing. Clean-Mac release QA independently repeats the check against the
  downloaded artifact, including the CLI, menu-bar helper, frameworks, and XPC services.
- **Local search is more consistent and resilient.** Command Palette queries now accept
  multiple terms in any order and reuse pre-folded command targets; Recents, theme, and
  font filters share the same case-, diacritic-, and width-insensitive term matching.
  A deliberately oversized command catalog has a regression budget in the performance suite.
- **Basic `vgrab` terminal capture is now free.** Its dedicated CLI capability can copy
  a terminal capture or open it in the editor with optional width and context. General
  file/Git rendering, multi-size, batch, `vpane`, sidecars, and styling automation remain
  PRO behind the offline signed-token gate. The exhaustive command policy is evaluated
  lazily, so `vgrab` never reads the PRO token and locked automation exits before AppKit,
  font registration, or input work.
- **Visual UI evidence is now a strict CI gate.** The complete 53-state screenshot
  tour fails on missing surfaces, foreground-app contamination, invalid or duplicate
  captures, and manifest drift, then publishes stable PNG artifacts for review.

### Fixed

- **Installs that cannot auto-update now get a download link instead of a dead end.**
  Builds before Sparkle's Installer Launcher service was enabled cannot install an update
  at all, and shipping the fix does not repair them — the updater doing the work is the
  one already on disk. Each appcast entry is now marked informational for exactly those
  builds, so their update alert offers a download rather than an installer that always
  fails. Newer builds are unaffected and keep updating in place.
- **Welcome and Recents remain usable on compact macOS displays.** Welcome can shrink
  from its 700-point ideal width and clamps itself in AppKit's own screen coordinate
  space. Recents now owns an adaptive in-content action bar instead of depending on
  AppKit toolbar overflow, which could omit search, pin, sort, and cleanup controls on
  narrow hosted Sequoia windows. UI failures retain XCUIAutomation screen, window, and
  accessibility geometry, and targeted selectors prefer the hittable control when
  AppKit exposes the same identifier on nested wrapper nodes.
- **Output choices now follow the codecs the running macOS can actually write.** AVIF
  remains available on Tahoe, while Sequoia no longer offers or restores an AVIF choice
  its ImageIO stack recognizes as a type but cannot encode. PNG, PDF, and HEIC remain
  available across the supported compatibility matrix.
- **Sandboxed direct-download builds can install Sparkle updates again.** The app now
  enables Sparkle's required Installer Launcher XPC service, packaging and clean-Mac QA
  verify the final Info.plist, embedded service, and matching `-spks`/`-spki` entitlements,
  and every release must complete a real N-to-N+1 install before publication.
- **Invalid shipped URLs or license-verifier bytes no longer terminate startup.** Trusted external
  links now require absolute credential-free HTTPS URLs, license operations stop before networking
  when an endpoint is unavailable, an invalid embedded public key keeps PRO locked, and a local CLI
  editor-handoff construction failure exits with a typed error instead of trapping.
- **Editor drops no longer depend on an item provider calling back forever.** Image,
  file-URL, and text representations now share one exactly-once bridge with a ten-second
  timeout, task cancellation, late-callback rejection, and provider-progress teardown.
  Replacing a drop or closing its editor cancels the owned task instead of leaving
  fire-and-forget work suspended behind AppKit.
- **Every image import now has one memory-safety budget.** Picker, drag-and-drop,
  clipboard, URL, Brand Kit, and CLI inputs reject more than 25 MB, more than 256
  frames, or more than 64 million decoded pixels before AppKit creates a surface.
  Local reads remain bounded if a file grows while it is being read, and the editor
  and CLI now explain the specific rejection instead of falling through to a generic
  file or render error.
- **HTML and URL captures now share one bounded WebKit load state machine.** It keeps
  exactly one continuation, rejects accidental concurrent/repeated waits instead of
  hanging a render, ignores late delegate callbacks, and resolves timeout/cancellation
  races through the same deterministic path.
- **App Store PRO transaction observers now end with their owner.** Replacing or releasing
  the StoreKit provider cancels its previous update task, while purchase, cancellation,
  pending, restore, failure, and verified-entitlement cache transitions now have
  deterministic regression coverage without contacting an App Store account.
- **Welcome remains usable on shorter displays.** The first-run journey now scrolls
  when the available screen cannot hold its ideal height, keeping sample capture,
  setup, Skip, and Get Started controls reachable instead of clipping the footer.

## [1.0.1] - 2026-08-08

A stability release. Every user-facing change here is a fix found by a systematic audit
of the 1.0 codebase: two crashes, two paths that silently lost work, four terminal
rendering faults, and a set of resources the app never released.

### Fixed

- **Restoring an editor window no longer drops part of the document.** Five fields
  survived the window's own state but not its restoration, so a reopened window came
  back with the style intact and parts of the content missing. Restoration now carries
  the complete document, and two crash paths on the same route are closed.
- **Work started in a window no longer outlives it.** Renders, watchers, and consent
  prompts kept running after their window closed, so a result could arrive with nothing
  left to deliver it to. Each window now cancels what it started when it goes away.
- **Shadow depth now travels with the rest of the style.** Saving a preset, exporting a
  recipe, or restoring a session kept every other style value and quietly reset the
  shadow, so a style that looked right in the editor exported flat.
- **Batch exports can no longer overwrite each other's output.** Two sources whose names
  resolved to the same file — including names differing only in case or in Unicode
  normalization, which macOS treats as one file — silently produced a single image
  instead of two. Each output name is now claimed against the filesystem's own notion of
  identity before anything is written.
- **`clear && command` no longer leaves the cleared transcript in the capture.** The
  routing that decides between transcript and full-screen rendering counted a partial
  erase as a whole-display one, so the text you cleared stayed in the image.
- **Terminal escape sequences that carry data no longer print as text.** Sequences a
  terminal consumes silently (DCS, SOS, PM, APC) appeared as literal characters in the
  capture, and a stray BEL inside one could end it early.
- **Private terminal control sequences are no longer executed as standard ones.** A
  sequence a real terminal ignores could move the cursor or erase the screen in the
  capture, so full-screen apps rendered wrong.
- **Per-window preference files no longer accumulate on disk forever.** Each editor
  window created a volatile preferences suite that was never removed, leaving thousands
  of orphan files on a long-lived install. They are cleaned up when the window closes,
  and a launch sweep removes any left by earlier versions.
- **Dismissing a pinned snapshot now releases its image.** The floating reference panel
  is reused, so closing it — by unpinning *or* by its title-bar button — kept the
  full-resolution bitmap resident until the next pin or app quit.
- **The Welcome window's step tiles no longer touch the hero band.** They sat directly
  on the seam where the gradient ends; there is now a gap between the two.

### Changed

- **Vitrine is described by what it does best.** The README, repository description, and
  documentation now lead with terminal capture, and
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains the two rendering engines —
  transcript and screen — and how a capture is routed between them.
- **The unused render-routing indirection is gone.** `RenderCoordinator`, `CodeRenderer`,
  and the classification helper beside them had no caller in the shipping app and
  duplicated logic the live path already performed; their tests now pin the live path.

### Security

- **`undici` is pinned to the patched 7.29.0** for the documentation site's build
  toolchain, and the site's dependency group and the Sparkle updater pin are current.

## [1.0.0] - 2026-08-02

Vitrine 1.0 is the first stable release of the complete local capture workflow: create a
single polished image from the menu bar, keep it synchronized with an explicitly opened
file, reuse a portable visual recipe across a workspace and the CLI, or turn several
finished captures into one comparison board. The release keeps those workflows local,
explicit, and understandable after the image leaves the Mac.

### Added

- **Portable workspace recipes.** Export the current style, safe header metadata, output
  defaults, and an optional custom theme into a versioned JSON document with no source,
  workspace, output, history, or credential paths. The app can associate that recipe with
  a folder through a machine-local read-only bookmark, but only an explicitly dropped
  source file triggers matching; Vitrine never scans the repository.
- **Deterministic recipe automation.** The CLI accepts one explicitly named recipe through
  `--recipe` and exposes PRO-free `recipe validate` and `recipe show` inspection commands.
  Resolution is predictable: built-in defaults, destination sizing, recipe values, a
  named built-in style preset, and finally explicit CLI flags.
- **Session-only living snapshots.** Open one source file from the editor and a clean
  document refreshes after saves. If local edits exist, Vitrine presents **Reload** and
  **Keep** instead of overwriting work. The watcher, permission, and source URL are never
  restored after the editor closes.
- **Comparison boards.** Select two to four items from Recents in a visible order, then
  edit captions, details, item order, and Auto/Row/Column/Grid layout in a dedicated
  editor. Copy, save, or share the final board; its temporary draft retains rendered
  pixels rather than source paths or capture-history references.
- **A dedicated CLI documentation site.** The new bilingual `/cli` page explains
  installation, licensing, every command, practical Git/terminal/recipe/batch workflows,
  common workarounds, and the complete searchable option catalog with copyable examples.

### Changed

- **The README now teaches the CLI by intent.** Installation channels, the PRO boundary,
  a first render, the command model, and everyday recipes now come before the full web
  reference instead of presenting newcomers with one uninterrupted flag catalog.
- **New workflows have real visual evidence.** README and the website show real-build
  screenshots of living-file conflict handling, explicit recipe inspection and local
  folder association, ordered comparison selection, and the comparison-board editor.
- **Public product claims match the shipped boundaries.** The documented language count,
  URL versus pasted-HTML behavior, network use, direct-download CLI installation, PRO
  price, and channel differences now align with the current build.

### Fixed

- **Comparison previews cannot remain stuck on an indeterminate spinner.** Rendering,
  ready, invalid, and failed states are explicit, and a compositor failure now produces
  a localized error while preserving the last good preview when appropriate.
- **Comparison export quality is stable across formats.** PNG, HEIC, AVIF, and raster-PDF
  encoding share one exporter and honor the scale captured by the board draft instead of
  silently drifting with later app settings.
- **Recipe diagnostics point to the actual invalid field.** A strict structural pass
  rejects unknown keys with complete paths while typed decoding keeps actionable enum and
  value failures.
- **Visual tours remain opt-in.** Screenshot UI tests skip when no destination directory
  is supplied, preventing release and PR CI from accidentally executing evidence tours.

### Security

- Workspace recipes exclude file-system paths, credentials, capture history, and output
  destinations by construction; custom themes remain embedded portable values.
- Local folder associations are stored separately as read-only security-scoped bookmarks,
  and recipe application never performs implicit discovery or repository scanning.
- Comparison drafts and living snapshots remain window-scoped, with no persistent source
  reference after their owning window closes.

## [0.25.5] - 2026-08-01

### Fixed

- **Menu-bar copy actions now report through one feedback path.** Copying a recent
  image or its source updates both the transient HUD and the panel's retained status,
  including a visible failure when the clipboard write does not succeed.
- **Batch export sheets no longer discover AppKit presentation services.** Multi-size
  and carousel exports receive directory selection, Finder reveal, and transient
  feedback as explicit operations. An incomplete writer result now keeps the sheet open
  even when its failure counter is unexpectedly zero, instead of reporting success.
- **Editor export actions no longer discover app-owned pin or share presenters.** Each
  editor session receives explicit presentation operations from its window controller,
  and application-menu sharing receives the same boundary from the app lifecycle. A
  failed clipboard write now keeps the editor open so the user can retry or save instead.
- **Social Card exports no longer discover app-owned presenters from the SwiftUI
  editor or renderer.** Its window controller now supplies transient feedback and
  image sharing as explicit operations alongside the retained data-store graph.
- **Web Snapshot actions no longer discover app-owned presenters from the SwiftUI
  editor.** Its window controller now supplies transient feedback, sign-in-window routing,
  image sharing, and batch-export presentation as explicit operations alongside the
  retained data-store graph. Export-all now reveals Finder only after every expected image
  is written and reports partial output as a failure instead of claiming success.
- **The Recents gallery now stays inside one explicit dependency graph.** Its window
  controller supplies capture history, settings, editor navigation, and transient
  feedback instead of letting the SwiftUI view discover process-global stores or windows.
- **Editor actions no longer discover the shared HUD from views or command responders.**
  Editor sessions and application-menu commands receive one explicit feedback operation,
  keeping confirmations and failures deterministic without constructing AppKit windows.
- **Menu-bar commands no longer discover app-owned windows from the SwiftUI view.** The
  status-item composition boundary supplies explicit navigation operations for history,
  editors, settings, help, and supporting creation surfaces.
- **Quick-capture feedback recovery no longer hides window-global dependencies.** The
  lifecycle presenter receives HUD display and recovery navigation as explicit
  operations, keeping action routing deterministic and testable without creating AppKit
  windows.
- **Automation theme overrides no longer read app-global preferences from the render
  core.** Portable callers resolve the built-in catalog deterministically, while
  app-owned Shortcuts and Services adapters pass the custom-theme catalog from their
  retained environment.
- **Automation entry points now use one dependency graph per operation.** macOS
  Services retains the environment supplied at construction, and system-created App
  Intents bind once to the app-wide environment, keeping entitlement checks, exported
  style, Brand Kit watermarking, and editor handoff aligned.
- **Menu-bar captures now stay inside one injected data-store graph.** The panel,
  quick-capture renderer, Brand Kit watermark, recents history, and recovery actions
  resolve through the environment retained by the status-item controller instead of
  falling back to process-global stores.
- **Social Card and Web Snapshot windows now keep the app's injected data-store graph.**
  Their working documents, custom themes, Brand Kit actions, entitlement gates, capture
  preferences, and export settings resolve from the environment retained by each window
  controller instead of falling back to process-global instances.
- **Each editor window now stays inside one explicit data-store graph.** Its volatile
  document settings, reusable styles, custom themes, Brand Kit preview, entitlement
  gates, and upgrade sheets all resolve from the environment supplied by the window
  controller instead of mixing injected and process-global instances.
- **Settings now keeps one explicit data-store graph from window to pane.** Style
  previews, Brand Kit controls, reusable styles, and Reset All consume the same
  injected stores instead of silently falling back to app-global instances. Live
  entitlement updates also refresh the graph that started observation.
- **Saved style presets now restore their custom theme when it still exists.** Applying
  a reusable style resolves the theme through the live user catalog instead of silently
  falling back to One Dark.
- **Reset All Settings now clears every live custom-theme entry immediately.** The reset
  coordinates the preset, theme, and Brand Kit caches after removing their persisted
  values, so an open Settings window cannot keep showing stale user data.

### Changed

- **Menu-panel visual evidence no longer depends on status-item geometry.** Development
  and UI-automation launches can open the real panel at a validated on-screen anchor, so
  panel behavior smokes and screenshot tours run deterministically while the production
  helper and click path remain unchanged.
- **First-run and release-note navigation now enters through explicit composition
  boundaries.** Welcome receives its sample-editor action from its window controller,
  while What's New receives its Help action the same way; neither SwiftUI surface
  discovers another app-owned window controller.
- **Command metadata and command execution now have separate implementation boundaries.**
  The stable title, shortcut, and accessibility catalog remains independent from the
  app-scoped and key-editor responder implementations, keeping menu descriptions,
  process navigation, and document actions easier to review and maintain.
- **The AppKit command surface now owns one explicit dependency graph.** Rebuilt menus
  retain the same app and editor responders, while quick capture, theme resolution,
  fallback editor settings, and What's New use the environment supplied by the
  application lifecycle.
- **The app lifecycle now resolves data through one explicit environment.** URL
  handoffs, entitlement updates, onboarding gates, launch-time test fixtures, and the
  global hotkey use the graph retained by `AppDelegate`. Development and UI-automation
  launch arguments now live in a focused handler instead of expanding the production
  lifecycle delegate.
- **Typing now waits for the preview debounce before rebuilding the rendered canvas.**
  Document text is observed independently from the remaining render inputs, and
  equivalent canvas updates are coalesced. Theme, layout, annotation, and other
  presentation changes still appear immediately.
- **Architecture changes can now be evaluated with repeatable build-boundary metrics.**
  The contributor command records clean, low- and high-fan-out incremental, and no-op
  builds alongside app-hosted and hostless focused-test build and startup costs. Both
  test paths execute the same assertions, enforce count parity, and report robust
  distribution statistics with hardware provenance and optional baseline comparisons.
- **Code-formatting strategies now have focused source and test boundaries.** The stable
  formatter facade still selects the same safe transform for each language, while JSON,
  markup, SQL, brace/tag indentation, and language routing can evolve independently.
- **Export delivery now has focused source boundaries.** `ExportManager` remains the
  stable render-and-encode facade, while clipboard delivery, save-panel and file
  delivery, and batch and carousel exports can evolve independently.
- **URL capture now has focused WebKit boundaries.** `URLRenderer` remains the stable
  render facade, while bounded snapshot orchestration and navigation/redirect policy
  can evolve independently under their existing privacy and timeout contracts.
- **Destination and reusable-style presets now have focused boundaries.** Fixed output
  guidance remains in `ExportPreset`, while portable style state, catalog entries, JSON
  exchange, persistence, and AppKit file panels can evolve independently with matching
  focused tests.
- **Custom themes now have focused model, persistence, and file-exchange boundaries.**
  Portable theme records and JSON validation remain independent from the observable
  catalog, while AppKit panels and responsibility-aligned tests can evolve separately.

## [0.25.4] - 2026-07-27

### Fixed

- **The menu-bar panel now stays open while you choose an action.** The click that opens
  it comes from Vitrine's icon helper. The helper monitor could tear down the shared
  panel, while the invisible positioning window could hide during the cross-process
  activation handoff. Fallback ownership and panel lifetime are now independent, and the
  panel remains open while idle. It still closes naturally when you click elsewhere,
  change focus, press Escape, click the icon again, or choose an action that dismisses it.

## [0.25.3] - 2026-07-26

### Fixed

- **Controls no longer run off the inspector's right edge.** A picker whose options did
  not fit — the frame styles, at five options — overflowed its column instead of
  adapting, so the window cut the last one mid-word. Options that do not fit now wrap to
  a second line and stay readable.
- **The editor's style inspector really does widen now.** 0.25.2 said it widened with the
  window; it did not. The preview stage was sized first and took every spare point, so the
  inspector stayed at its old width no matter how large the window was. The inspector is
  now sized first and reaches its full width, with the stage absorbing the rest.
- **The menu-bar icon no longer disappears after Vitrine has launched.** Control Center
  could keep every status item owned by the main process unpainted while Vitrine remained
  running. A minimal sandboxed child now owns only the icon with a fresh process identity;
  the main app still owns the panel, settings, recents, and every command.

## [0.25.2] - 2026-07-25

### Changed

- **The editor's style inspector widens along with the window.** It was pinned to one
  width, so enlarging the editor only ever grew the preview — the theme and font strips
  clipped a chip mid-word on a 27-inch screen exactly as on a laptop. The inspector column
  now takes a share of the extra space, up to a cap that keeps the preview the widest
  column.
- **Chip strips no longer look clipped when everything fits.** The trailing fade that hints
  at more chips is drawn only when there actually are more, and the strips reserve room for
  it, so the last theme or font is fully readable once scrolled to the end.

## [0.25.1] - 2026-07-25

### Fixed

- **Copying no longer risks quitting the app.** The "Copied" confirmation toast could
  enter a layout feedback loop on macOS 26 and bring the whole app down moments after a
  copy, depending on which screen showed it. The toast's size is now set exactly once,
  so the loop cannot start.

## [0.25.0] - 2026-07-25

### Added

- **Capture pages that are behind a login.** Turn on "Use my logged-in session" and the
  Web Snapshot window offers to sign you in to the site first, in a real browser window;
  the capture that follows sees the signed-in page. The session belongs to Vitrine alone
  — nothing is read from Safari or Chrome — and Settings lists sites with saved WebKit
  data, with one button to clear it. This does not revoke server-side sessions.

### Fixed

- **Vitrine no longer quits moments after launch when its menu-bar icon has been
  hidden.** Hiding the icon — by dragging it out of the menu bar, or through a menu-bar
  manager — used to make macOS remove Vitrine's status item on every launch, and the app
  ended with it: no icon, no window, and no way to bring it back. The menu bar is now
  owned directly by the app, so the icon always appears and can no longer be dragged
  away.
- **Captures of commands with a progress bar no longer keep the spinner.** Terminal
  images of `npm audit` and anything else that animates a progress bar used to open with
  a line of leftover spinner frames run together before the real output. Only the
  finished line is drawn now, exactly as the terminal showed it.
- **The signed-in capture setting now does what it says.** It previously described using
  your existing cookies, which Vitrine has no way to reach, and switched to a session
  store that nothing could ever fill.

### Security

- **The website now permits only active runtime connections.** Its content security
  policy keeps the GitHub release API required for current downloads while removing the
  obsolete raw-content origin used by the former runtime changelog.

### Changed

- **Editor batch exports now use one stable presentation route.** Expanded toolbar
  buttons and the compact actions menu share the same mutually exclusive destination
  for multi-size export, carousel export, and their PRO paywalls.
- **CLI automation coverage is grouped by responsibility.** Entitlement,
  version and catalog contracts, batch argument validation, and filesystem rendering
  now live in focused suites that share repository, scratch-directory, and image fixtures.
- **CLI rendering now has explicit operation and output boundaries.** The stable renderer
  facade delegates temporary image resources, batch discovery and reporting, and
  artifact encoding and sidecars to focused components while retaining the same shared
  app render pipeline and output contracts.

## [0.24.0] - 2026-07-23

Terminal captures that carry their own context, a faster static website, and a
more reproducible path from source to release.

### Added

- **The public website is now a standalone Astro application.** English and Spanish
  routes, canonical and alternate-language metadata, structured data, crawl files,
  release-aware downloads, and build-time validation now ship as static, framework-free
  pages from `site/`.

### Changed

- **Shared terminal captures now explain themselves.** `vgrab` adds a compact header
  with the local project, current Git branch when available, and executed command;
  repository status stays private, while `--no-context` keeps output-only and
  sensitive-command captures clean.
- **CLI maintenance is now split along explicit boundaries.** Argument tokenization,
  cross-option validation, value conversion, help, and error contracts live in focused
  files, with parsing, validation, configuration, rendering, and output tests organized
  into matching suites.
- **App Store dry-run archives no longer treat app resources as CLI resources.** The
  command-line target excludes the app-only resource tree, and the sandboxed embed phase
  can follow Xcode's archived tool-product symlink without weakening script sandboxing.
- **Release tooling is reproducible and auditable.** CI installs the checksum-verified
  XcodeGen release, watches pinned external tools and artifact digests for upstream
  changes, validates App Store archives through Xcode instead of deprecated delivery
  tooling, and publishes an SPDX dependency inventory with every GitHub release.
- **Repository contributions now have an explicit lifecycle.** The public support and
  conduct policies, ownership rules, issue forms, squash-only merge policy, automatic
  merged-branch cleanup, and required CI checks make contribution and maintenance
  expectations discoverable and consistent.
- **Published releases are immutable and originate from annotated stable SemVer tags.**
  The release gate rejects lightweight or malformed tags before packaging starts, so a
  published version keeps durable metadata and cannot be rewritten in place.

## [0.23.0] - 2026-07-20

### Added

- **Faster, more precise annotation editing.** Selected marks can be duplicated,
  moved one point at a time with the arrow keys (ten with Shift), and sent to the
  front or back of the regular mark layer. Annotation undo/redo now uses a bounded,
  independently tested history.
- **Optional localhost webpage capture.** The direct-download build can capture a
  development server on this Mac after an explicit, default-off setting is enabled.
  The exception is limited to `localhost`, IPv4 `127/8`, IPv6 `::1`, and mapped
  loopback; `.local`, LAN, link-local, metadata, and other private addresses remain
  blocked for both initial requests and redirects.

## [0.22.0] - 2026-07-19

Faster editing, safer sharing, and a command palette that keeps every action close.

### Performance

- **The line-numbered / diff layout no longer re-splits the document every frame.** The
  gutter and diff bands slice the highlighted code into one line per row — a
  character-by-character walk that rebuilt on every preview frame. It's now cached on the
  same key as the highlight itself, so an unchanged snapshot reuses the split.
- **Custom themes are now cached like the built-ins.** A user-palette theme used to
  re-run its (slow) HTML-importer highlight on every preview frame — an inspector tweak
  or a keystroke re-tokenized the whole snippet each time. It's now cached on the palette
  itself, so a re-render that didn't change the code, palette, or font is a cache hit
  (measured: the custom-theme render's p95 dropped from ~88 ms to ~2 ms).
- **The live preview no longer re-highlights the whole document on every keystroke.**
  The editor's preview now renders a copy of the code that trails your typing by a short
  debounce, so a burst of keystrokes coalesces into one re-highlight once it settles
  instead of re-tokenizing the entire snippet on each character. Style edits (theme,
  padding, background) still update the preview instantly.

### Added

- **Share a snapshot as a link.** The copy menu gains *Copy share link*: a
  `vitrine://open` URL that reproduces the whole styled snapshot — code, theme,
  background, annotations, header — so a teammate opens your exact image with one click.
  Fully local (no server, no upload); the link carries no file references (an image
  background degrades to the signature gradient) and the code travels in clear text, so
  don't share a snapshot with a live secret. A snapshot too large to fit a link is
  reported rather than copied.
- **Redact secrets in a beautified image.** The one-click secret scan now works on
  dropped/pasted images, not just code: Settings-free, it runs on-device OCR (Vision),
  finds regions that look like API keys, tokens, or passwords, and covers them in the
  image itself — so the secret is gone from the exported bytes, correct whatever frame
  or padding is applied. Reuses the same detector as the code path, including its
  multi-line private-key handling.
- **Command palette (⌘K).** A fast, fuzzy-searched palette over the editor's actions —
  apply any theme, toggle line numbers / shadow / window chrome / wrap / ligatures, run
  Surprise Me, or copy/save/export — without hunting through the inspector. Type to
  filter (a subsequence match, so "clr" finds "Clear"), ↑/↓ to move, Return to run.

### Fixed

- **Latest editor and web-preview state now wins.** Cancelled or superseded asynchronous
  work can no longer publish a stale render after the user changes the input, mode, or
  configuration.
- **Keyboard and assistive-technology behavior is consistent across new controls.** The
  command palette, export actions, and related controls keep stable labels, identifiers,
  focus behavior, and complete English and Spanish localization metadata.
- **Shared snapshot links reject malformed or ambiguous URLs.** Parsing now accepts only
  the documented scheme and host, rejects credentials and unexpected components, and
  reports oversized or invalid payloads without partially applying them.

### Security

- **Remote and encoded inputs are bounded before expensive work.** Downloads,
  decompression, decoded images, snapshot-link payloads, and caches enforce explicit
  limits to prevent memory amplification and unbounded retention.
- **Remote destinations are validated throughout navigation.** URL capture and remote
  image import reject unsafe schemes, private/local destinations, and unsafe redirect
  results instead of validating only the initial string.

### Changed

- **Preview and rendering caches are bounded and keyed by the complete render inputs.**
  This keeps the performance gains deterministic without allowing caches to grow for the
  life of the process or reuse a result for a different configuration.

## [0.21.0] - 2026-07-16

From snapshot to post: split a long snippet into carousel slides, share to
X / LinkedIn / Bluesky in one paste, and annotate with a much bigger toolkit.

### Added

- **Carousel export (PRO).** Split a long snippet into numbered 4:5 slides
  (`carousel-01.png` …) for a LinkedIn/Instagram carousel: pick the lines per slide, the
  split balances so the last slide never trails with a line or two, and every slide
  renders through the standard pipeline with your style and brand mark (the font floors
  at 22 pt so slides stay legible at feed size).
- **Post to X / LinkedIn / Bluesky.** The share sheet gains compose targets: the image
  is staged on the clipboard and the network's compose page opens with a paste hint —
  one paste from posting, with nothing sent anywhere by Vitrine.
- **Measure tool.** A dimension callout for design handoffs: drag between two points
  and the mark draws a technical-style measurement — shaft, perpendicular end caps, and
  the span's length in pixels on a pill at the midpoint.
- **Pinned snapshot.** Pin the current render in a floating window that stays on top of
  every app (and follows you across Spaces), so the error or design you're working
  against stays visible while you code. One pin at a time; close it like any window.
- **Copy text from image.** A beautified screenshot can be turned back into copyable
  text: one click runs on-device OCR (Vision, nothing leaves the Mac) and puts the
  recognized text on the clipboard — the reverse of the copyable-text sidecar.
- **Suggested titles.** A wand next to the header-title field fills it from what the
  code declares — the filename chip, else the first declared identifier — shown only
  while it would change something.
- **QR link chip (PRO).** Give the Brand Kit a link (profile, repo, article) and the
  mark gains a scannable QR chip — generated fully on-device, integer-scaled so the
  modules stay crisp at any export scale.
- **Signature footer bar (PRO).** A new watermark placement: a full-width attribution
  strip along the bottom edge — logo and handle on the left, the QR chip on the
  right — instead of a floating corner badge.
- **Spotlight.** A new annotation tool dims everything except the regions you draw —
  the "look here" effect for walkthroughs. Multiple spotlights punch multiple holes in
  one scrim; arrows and callouts stay at full brightness above it.
- **Safe-area guides.** An editor-only overlay (Inspector ▸ Output ▸ Guides) draws the
  margin platforms may crop or cover over a fixed-size destination, plus a live
  "lines × widest column" chip — so you know the snippet fits before you post. Never
  part of the export.
- **Curved arrows.** A second arrow style (⌘0): a quadratic swoop with the chevron head
  kept tangent to the curve — the hand-drawn callout look — sharing the straight arrow's
  color and weight controls.
- **Emoji stickers.** A new annotation tool (⌘9) places reaction stickers — 👀 🔥 ✅ 🚀 and
  friends — from a curated picker; the size slider scales them, and they export exactly as
  previewed like every other mark.
- **Smart trim.** Format Code (⌥⌘F) and format-on-paste now also even out the whitespace
  around a snippet: stray blank lines above/below and per-line trailing spaces are dropped,
  so a paste lands balanced on the canvas. Markdown hard breaks (two trailing spaces) are
  preserved.
- **asciinema import.** Drop or open an asciinema recording (`.cast`, v2/v3) and Vitrine
  replays its output events into the terminal renderer — a recorded session becomes a styled
  terminal image with no conversion step.
- **`vpane` shell helper.** `vitrine shell-init` (zsh/bash/fish) now also defines
  `vpane [-e] [target-pane]`: copy a terminal image of a tmux pane's visible contents —
  colors included, nothing re-run — for what is already on screen (`vgrab` remains the
  run-and-capture path).
- **HEIC export.** A third output format alongside PNG and PDF — the same rendered,
  color-managed image in a far smaller container for docs sites and wikis. In the app's
  format picker and the CLI (`--format heic`).
- **Smarter save names.** The save panel now proposes a filename derived from the snapshot
  (the filename chip, else the first declared identifier in the code) instead of a fixed
  `vitrine.png`.
- **Markdown sidecar (CLI).** `vitrine render --markdown-sidecar` writes a `.md` next to the
  image: the image reference plus the source in a language-tagged fenced code block, ready to
  paste into a README or post so viewers can copy the code the image shows.

### Fixed

- Secret redaction now blurs every line of a PEM private key, not just its BEGIN banner.
- Terminal line mode: `ESC ( B` charset designations no longer leak a stray `B`; colon-form
  SGR parameters (`38:5:196`) no longer reset accumulated styles; a control byte inside a
  truncated CSI sequence no longer merges output lines.
- Files saved with a UTF-8 BOM no longer carry an invisible leading character into the editor.
- Malformed hex colors fall back to black instead of decoding a partial value; window
  restoration clamps the shadow radius like every other numeric field.
- Format-on-paste no longer re-indents the interior of multi-line string literals
  (backtick templates, Swift/Kotlin/Scala triple-quoted strings) or miscounts braces inside
  them.
- Importing a preset file (or loading the saved presets) with one corrupt entry now keeps
  the valid presets instead of discarding all of them.
- A wide (double-width) character rendered on a one-column terminal no longer writes past
  the right margin.
- Cancelling a webpage/HTML capture now stops promptly instead of waiting out the load
  timeout.

### Performance

- Image backgrounds and foreground ("beautify any image") snapshots are cached after the
  first decode, so dragging a slider or typing no longer re-reads the file from disk on
  every preview frame.
- A code-only edit (typing) no longer re-persists the whole style block to preferences.

## [0.20.0] - 2026-06-28

Turn *any* screenshot into a share-ready image — not just code.

### Added

- **Beautify any image.** Drop, paste, or quick-capture an arbitrary image (a screenshot, a
  design, a photo) and render it on the same backgrounds, padding, and shadow Vitrine gives
  your code. Wrap it in a frame — a macOS window, a browser window, or a **MacBook / iPhone**
  device mockup (drawn as crisp vectors, no bundled artwork). The editor's code column becomes
  an image panel (thumbnail + Remove), and the inspector swaps its code-only controls for a
  frame picker.
- **Auto frame chrome.** A frame's title/toolbar samples the image's top-edge color and tints
  itself to match, so it blends into the screenshot instead of clashing; the text color is
  chosen for contrast so it stays legible on any bar. Light and Dark remain manual overrides.

The plain image and the macOS window frame are free; the browser and device frames are part of
Vitrine PRO.

## [0.19.0] - 2026-06-28

A one-click safety net for the most embarrassing way to leak a credential: sharing a
screenshot with it still in frame.

- **Redact secrets in one click.** A new "Redact secrets" control in the editor's **Lines**
  section scans the capture for likely credentials — AWS / GitHub / Slack / Google / Stripe /
  OpenAI keys, JWTs, `-----BEGIN … PRIVATE KEY-----` blocks, and `name = long-value`
  assignments (`api_key`, `secret`, `token`, `password`, …) — and blurs the matching lines
  before you share. It errs toward catching: a false positive only blurs an extra line you
  can clear, while a miss would leak a key.
- **Leak-proof redaction, image *and* text.** Redacted lines are blurred in the rendered
  image, and the copyable text that travels with it — the clipboard text rider and the
  `--text-sidecar` / multi-size `.txt` — replaces those lines with a neutral `[redacted]`
  placeholder, so a secret the image hides can't slip out through the text either. For
  terminal captures the scan reads the ANSI-resolved screen, so the blur lands on the rows
  you actually see even after `\r`/`\b` redraws.

## [0.18.0] - 2026-06-28

A usability pass over the whole app from a 4-agent UX audit, shipped as one release.

### Added

- **Editable text annotations.** The Text annotation tool now opens a focused inline field
  on the canvas — type the note and press Return to commit; double-click an existing callout
  to edit it, and an empty one is dropped. (It previously dropped a fixed "Note" with no way
  to edit it.)
- **Keyboard shortcuts for annotation tools.** `⌘1`–`⌘8` select Select / Arrow / Line /
  Rectangle / Text / Highlighter / Blur / Counter; each tool's tooltip shows its shortcut.
- **Cancel a running web capture, with progress.** A multi-size URL capture now shows a
  Cancel button (and Escape) plus "Capturing N of M", so a long sequential batch is no
  longer a trap.
- **"Use my logged-in session" web capture.** An opt-in toggle captures URLs using your
  browser cookies/session; off by default, with a private per-render store otherwise.
- **Auto-capture a prefilled URL.** Quick-capturing a clipboard URL now starts the capture
  automatically instead of leaving you on a static form.

### Changed

- **Brand Kit is its own Settings pane** (was buried under Style), so the PRO feature is
  visible; the Settings panes also read clearer (Input → Export rename and a top-to-bottom
  pipeline order).
- **Scope clarity in the editor.** A note explains that the inspector styles *this capture*,
  while Settings ▸ Style sets the default that new captures start from.
- **Recents open consistently.** Opening a capture from the gallery now loads it into the
  editor window like the menu-bar Recents row, instead of overwriting your default style.
- **Quick-win polish.** Copy/Save confirm via the on-screen HUD, disabled buttons dim,
  inspector sliders show their value, the empty Recents state teaches the capture loop, and
  more controls carry VoiceOver labels.

### Fixed

- Robustness around the new capture-cancel and prefill flows: no dropped or stale
  auto-capture, and no capture re-entrancy races.

## [0.17.0] - 2026-06-27

### Added

- **Soft-wrap long code lines.** A new "Wrap long lines" control (editor inspector and the
  Settings Style pane) wraps a long line at a column width instead of producing an
  extremely wide image — the slider sets the width and the live preview reflows as you drag.
  Off by default, so existing snapshots render unchanged. In the line-number view the
  wrapped continuation hangs under the code column.

### Changed

- **Snappier live preview and recents.** The recents gallery now caches decoded thumbnails
  (no more re-reading PNGs from disk on every resize), and the editor's terminal and
  social-card previews cache their highlighted/bridged text, so editing stays smooth on
  large captures. Rendered output is byte-for-byte identical.
- **Modernized the state layer.** The settings/document stores moved to Swift's
  `@Observable` macro (finer-grained view updates, less boilerplate); no behavior change.
- **Release tooling.** The Homebrew-tap bump is now a reusable, validated script
  (`scripts/update-homebrew-tap.sh`) that refuses to publish a broken or unchecksummed cask.

## [0.16.1] - 2026-06-27

### Added

- **Responsive-board section on the landing page.** A new "One page, every screen" section
  shows how a single page is captured at several viewports and composed into one shareable
  responsive board, with a pure-CSS reconstruction of the real output (no image asset).

### Fixed

- **Responsive board captions no longer truncate.** A full-page capture is a tall, narrow
  card, so a one-line label like "Desktop (1440 × 900)" overran it and rendered as "Deskt…"
  in the exported image. The caption is now two lines — the preset name above its dimensions —
  with each card's column floored to a legible width, so every viewport reads in full.
- **Hardened remote background-image downloads.** Importing a background from a URL now
  streams through an ephemeral, size-bounded session that tears the transfer down the moment
  the cap is hit, and refuses private or redirected hosts before the request is followed.
- **Hardened PRO activation and CLI install.** License activation uses a private, bounded
  session instead of shared `URLSession` state, and the command-line tool's manual-symlink
  fallback POSIX-quotes its paths.

## [0.16.0] - 2026-06-26

### Changed

- **Web Snapshot & Social Card windows redesigned to match the Editor.** Both composers now
  use the shared inspector chrome (uppercase sections, labeled rows, collapsible disclosures
  for the advanced controls), branded empty states, a centered preview, and a title that sits
  in the traffic-light row — so they read as part of the same app as the editor instead of
  one-off panels. The multi-viewport viewport chips wrap into view in the narrow inspector.
- **Multi-viewport web capture is now discoverable.** "New Web Snapshot" and "New Social
  Card" appear in the menu-bar icon panel (not only the hidden top menu bar), and the README
  and landing page describe capturing several viewports at once into a shareable responsive
  board.

### Fixed

- **PRO purchase link.** The Lemon Squeezy store was renamed, so the checkout moved to a new
  subdomain; the in-app "Get Vitrine PRO" button and the landing page's buy button now point
  at the live store instead of a dead URL.

## [0.15.0] - 2026-06-26

### Added

- **Wide (double-width) characters in terminal captures.** The cell-buffer emulator now
  measures CJK ideographs and emoji as two columns and combining marks as zero, so a
  full-screen TUI dense with `你好` / `🚀` / accented text reconstructs without column
  drift — the value columns of an `htop` or a CJK dashboard line up where the program drew
  them.
- **`vitrine render --terminal-width <n>`** pins the reconstruction width (1–1000) instead
  of inferring it from the captured bytes, for pixel-exact wraps. `vgrab -w <cols>` now
  passes it through (alongside the `COLUMNS` it already exports for the captured program)
  and validates the value in zsh, bash, and fish.

### Changed

- **Faithful in-place line edits in terminal captures.** The emulator now honors character
  insert/delete/erase (`ICH` / `DCH` / `ECH`), so shells with inline autosuggestion and
  other programs that edit a line in place reconstruct correctly. Wide characters stay
  intact across edits, erases, and line clears — no orphaned half-glyphs.

## [0.14.0] - 2026-06-24

### Added

- **Full-screen terminal apps (TUIs) → image.** Vitrine now captures `htop`, `btop`,
  `vim`, `lazygit`, `k9s`, `tig`, `less`, `man`, and other full-screen terminal apps —
  not just scrolling output. A cell-buffer terminal emulator reconstructs the program's
  *final screen* (cursor positioning, screen clears, scroll regions, and the alternate
  screen) with its colors intact, rendered in your theme; the surrounding shell prompt is
  left out. It kicks in **automatically** by content — `vgrab htop` captures the dashboard
 — while plain scrolling output (a `git log`, a test run) keeps rendering the full
  transcript line by line. See [docs/TERMINAL.md](docs/TERMINAL.md).

## [0.13.0] - 2026-06-23

### Removed

- **The `vlast` shell helper and its passive recorder.** `vlast` shared the *last*
  command you already ran, but recovering its color required an always-on recorder
  that re-exec'd your shell under `script` and sliced output with prompt hooks — real
  terminal overhead, and unreliable on macOS, where the system `script` block-buffers
  its recording so a short command's output often never reached `vlast`. `vgrab` is now
  the only shell helper: a plain function with no background recorder, no re-exec, and
  no effect on your terminal's performance. To capture a command you already ran, recall
  it (↑ or `!!`) and prepend `vgrab` — e.g. `vgrab !!`.

## [0.12.0] - 2026-06-23

### Added

- **One-click shell-integration setup.** Settings ▸ General ▸ Shell integration ▸
  **Set Up…** appends the `eval "$(vitrine shell-init …)"` load line to your startup
  file for you, so you no longer have to edit a dotfile by hand to get `vgrab` and
  `vlast`. It detects your shell from `$SHELL` (zsh, bash, or fish), is idempotent
  (re-running never duplicates the line), creates the file if it is missing, and falls
  back to a copyable `echo … >> <rcfile>` command if you decline the file grant.
- **`vgrab` and `vlast` in bash and fish.** The capture helpers and the passive
  "share your last command" recorder were zsh-only; they now work in bash (a `DEBUG`
  trap plus `PROMPT_COMMAND`) and fish (native `fish_preexec` / `fish_postexec`
  events) as well. fish loads the helpers with `vitrine shell-init fish | source`.
- **Nerd Font / Powerline glyphs in terminal images.** Terminal captures now render
  Powerline separators and prompt icons from tools like `starship` and `eza --icons`
  by cascading to a Nerd Font you already have installed — no bundled font is added,
  and when none is installed the render is byte-identical to before (no missing-glyph
  boxes appear in their place).
- **Open a capture in the editor (`--edit`).** `vgrab --edit`, `vlast --edit`, and
  `vitrine render … --edit` open the captured output in Vitrine's editor instead of
  copying it, so you can restyle, annotate, and choose an export before sharing. The
  handoff travels over a private named pasteboard and a `vitrine://edit` URL, never the
  general clipboard. (PRO.)
- **Terminal hyperlinks and a copyable-text sidecar.** OSC 8 hyperlinks in terminal
  output now render as styled links, and a new **Output ▸ Clipboard ▸ plain-text
  sidecar** toggle (and the `--text-sidecar` CLI flag) keeps the underlying text
  selectable: copying adds the plain text alongside the image, and each multi-size
  export writes a `.txt` next to its PNG.

## [0.11.0] - 2026-06-20

### Added

- **Terminal / ANSI renderer.** Paste raw shell or program output that carries ANSI
  escape codes — `git`, test runners, `ls --color`, build logs — and Vitrine renders
  it as a styled terminal image: the colors come from the escape codes (standard 16,
  256-color, and 24-bit truecolor) with bold / dim / italic / underline / strikethrough
  / inverse. It is a new **Terminal** language; pasting, quick-capturing, or dropping a
  file of colored output detects it automatically (the ANSI escapes override the file
  extension, and ANSI inside a single Markdown fence is unwrapped first so surrounding
  prose is dropped), and `vitrine render … --language terminal` works from the CLI.
  Progress bars and spinners show their final line — carriage-return and backspace
  redraws are resolved instead of concatenated.
- **Theme-aware terminal palettes.** The terminal card follows your Style theme: a light
  theme renders on a light card — the right look for light blogs, docs, and slides — and
  Dracula and Nord map to their own signature ANSI palettes.
- **Zero-friction terminal capture (`vitrine shell-init`).** Because programs drop
  color when their output isn't a real terminal, `eval "$(vitrine shell-init zsh)"`
  installs two helpers that force it for you: `vgrab <command>` runs a command under a
  pseudo-terminal and copies a terminal image of its colored output to the clipboard —
  passing through the command's own exit status, with `-w <cols>` to set the capture
  width — and `vlast` shares the **last** command you already ran — without re-running
  it — via a passive session recorder. New `vitrine render` flags `--copy` (image to the
  clipboard) and `--stdin` (read a pipe) back them. See [docs/TERMINAL.md](docs/TERMINAL.md).

## [0.10.0] - 2026-06-19

### Added

- **Brand Kit · Free placement.** Alongside the four corners, a new "Free" placement
  lets you drag the brand mark to any point on the image — directly in the editor
  preview and in the Settings ▸ Style preview.
- **Menu-bar tooltip + logo glyph.** The status-bar icon is the real Vitrine logo
  (a template image) and shows a "Vitrine" tooltip on hover.

### Changed

- **Controls follow the macOS system accent.** Selection, hover, links, chips, and
  segmented controls now track System Settings ▸ Appearance ▸ Accent color; on the
  default Multicolor they keep Vitrine's brand accent rather than the system blue.
  Accent-filled chips use the AppKit on-accent text color so they stay legible for
  every accent.
- **Annotations and highlighted lines reset on a new capture.** Loading new content
 — the Paste button, a select-all paste, a dropped file that replaces the document,
  or a quick capture — clears marks that were positioned over the old code; a
  mid-edit paste keeps them. Reusable style (theme, font, background, header) stays.
- **Native, legible Settings buttons.** The Library and the other Settings panes use
  explicit `.bordered` / `.borderedProminent` styles with a clear primary/secondary
  hierarchy instead of low-contrast accent-tinted titles.
- **Refreshed website.** The landing page adopts the "The Vitrine" visual direction
  (light-first, appearance toggle, interactive style bench).

### Fixed

- The single-instance guard no longer affects the unit-test host (it could abort a
  local `make test` when a developer instance was open).
- The free-placement watermark overlay is non-interactive, so it never blocks
  selection or editing of the content beneath it.
- The Style settings preview drops the editor's free-form annotations, so a stray
  blur or "Note" callout no longer muddies the style thumbnail.

## [0.9.0] - 2026-06-18

### Added

- **Buy Vitrine PRO.** The paywall on the direct-download build now leads with a
  "Get Vitrine PRO" button that opens the Lemon Squeezy checkout; the license-key
  field stays below to activate the key you receive by email. The landing page gains
  a Pricing section with the regular ($25) and early-bird ($19.99, through 2026)
  prices and the same checkout link.

## [0.8.1] - 2026-06-16

### Changed

- **Vitrine PRO direct-download activation is live.** The signed release build now embeds
  the license-signing key, so pasting a Lemon Squeezy license key in the paywall unlocks
  Brand Kit, multi-size export, and automation — verified offline on every later launch. No
  app-logic change from 0.8.0; the release pipeline now ships the key (the public key was
  already committed). A from-source or PR build still has no key and stays free.

## [0.8.0] - 2026-06-16

Introduces **Vitrine PRO** (open-core), grows web capture into multi-resolution
"responsive boards", and folds in a broad security / performance / UX audit pass.

### Added

- **Vitrine PRO (open-core).** An optional one-time license unlocks **Brand Kit**
  (your logo, handle, and accent color as a watermark on every export),
  **multi-size one-pass export** (one capture → every platform size into a folder),
  and **automation** (the `vitrine` CLI, Shortcuts, and folder batch rendering). The
  free tier loses nothing, and gating lives only at the edges — the render core and
  golden outputs are byte-for-byte unchanged. (Direct-download license activation
  goes live in a follow-up.)
- **Multi-resolution web capture.** Pick several viewports and Vitrine captures each
  and composes them into a deterministic "responsive board" image (direct-download
  build).
- **"That looks like a URL" → Open Web Snapshot.** Copying a URL now offers to open
  the Web Snapshot window prefilled with it, instead of a dead-end notice.

### Changed

- Hardened the URL-capture SSRF defense to refuse resolver-equivalent host forms
  (`127.1`, `0x7f000001`, IPv4-mapped IPv6, zone IDs, trailing-dot FQDNs) on the
  entry URL **and** on post-redirect navigation targets.
- Faster across surfaces: syntax-highlight theme + tokenization memoization, a
  no-op-path short-circuit in color-profile normalization, a cheaper watermark diff,
  a cached brand logo, and downsampled Web Snapshot filmstrip thumbnails.
- Recents rows in the menu bar are now proper buttons (better VoiceOver and keyboard
  reach).
- Internal refactors with no behavior change: the web-capture settings moved into a
  focused `WebCaptureSettings` store, and the Brand Kit controls into their own
  Settings section.

### Fixed

- The File-menu Save / Share / Copy now apply the Brand Kit watermark, matching the
  editor toolbar.
- The Web Snapshot "network-quiet" wait no longer fails a capture when a page never
  goes quiet within its budget — it snapshots best-effort.
- A "Reset all settings" now clears the Brand Kit; the accent color can be reset to
  its legible default; a failed logo import is surfaced inline; and the "What's New"
  window footer no longer crowds its content.

## [0.7.0] - 2026-06-14

The first release tracked in this changelog. It folds in the editor polish
accumulated since 0.6.0.

### Added

- **Annotations.** A CleanShot-style tool palette in the editor's title bar —
  arrows, lines, rectangles, text callouts, a highlighter, blur/redaction boxes,
  and numbered counters — drawn directly on the live preview, moved and resized
  with handles, and baked into the exported image.
- **Undo/redo** for annotations (⌘Z / ⇧⌘Z), scoped so it never steals the code
  editor's own undo while you type.
- **Focus mode** dims the lines outside the current highlight.
- **Diff coloring** bands `+` lines green and `−` lines red, GitHub-style;
  choosing the Diff language turns it on automatically.
- **Canvas controls:** an optional window title, plus corner-radius and shadow
  sliders.
- **Export presets** for an Instagram Story (1080×1920) and a GitHub README
  banner, a View ▸ Theme quick menu, and searchable theme and font pickers.
- **Image background from a URL** (direct-download build only).
- A **“Close the editor after copying”** setting, on by default.

### Changed

- The editor title bar is now a unified toolbar carrying the language picker, the
  annotation tools, and the export actions, with the traffic lights centered to
  match.
- The inspector no longer has an annotations section — the title-bar palette owns
  annotation editing.

## [0.6.0] - 2026-06-13

### Added

- **Social cards:** compose a 1200×630 card from your code — pick a template,
  theme, and background, then copy, save, or share it.
- **Web snapshots:** render pasted HTML to an image locally in a new Web Snapshot
  window, with no network.
- **URL capture** (direct-download build): load a webpage locally in WebKit and
  snapshot it, behind a first-use privacy disclosure.

## [0.5.0] - 2026-06-12

### Added

- The **`vitrine` command-line renderer** now ships inside the app bundle, so a
  Homebrew install puts it on your PATH automatically.
- A **Settings ▸ General ▸ Command-line tool** action links the CLI for DMG
  installs.

## [0.4.0] - 2026-06-11

### Changed

- **Redesigned end to end:** the editor, Settings, Welcome, and the menu-bar panel
  now share one design language, in light and dark.
- The editor preview floats on an ambient-light stage and always scales to fit the
  window.
- Settings became a sidebar window with a pinned live preview and chip pickers for
  themes, fonts, and backgrounds.

### Added

- The menu-bar panel shows recent captures with thumbnails — reopen one, or copy
  its image again, in a click.
- The Welcome tour renders a real sample card you can restyle before your first
  capture.

## [0.3.0] - 2026-06-10

### Added

- New and restored editor windows size themselves to fit the screen, so nothing
  opens half off a smaller display.
- The Welcome tour and version-aware What's New now greet you on regular launches,
  not only from the Help menu.

## [0.2.0] - 2026-06-10

### Added

- Pasted code is re-indented by structure, so snippets copied from deep nesting
  land clean.

### Changed

- The AppKit main menu is fully localized, matching the rest of the app in Spanish.
- Updated KeyboardShortcuts to 2.4 and Sparkle to 2.9.3.

### Security

- Pasted-HTML snapshots no longer load remote subresources, keeping every render
  fully local.

## [0.1.0] - 2026-06-08

### Added

- Turn copied code into a beautiful image from the menu bar with a global hotkey.
- A focused editor with curated themes, developer fonts, and adjustable padding,
  corner radius, window chrome, and line numbers.
- Destination and style presets, plus custom solid, gradient, and image
  backgrounds.
- Copy or save as PNG or PDF, with rich-text and data-URI copy options.
- Private by design: fully local rendering, with no account, no network, and no
  screen-recording or Accessibility permission.

[Unreleased]: https://github.com/johnny4young/vitrine/compare/v2.4.0...HEAD
[2.4.0]: https://github.com/johnny4young/vitrine/compare/v2.3.0...v2.4.0
[2.3.0]: https://github.com/johnny4young/vitrine/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/johnny4young/vitrine/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/johnny4young/vitrine/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/johnny4young/vitrine/compare/v1.3.0...v2.0.0
[1.3.0]: https://github.com/johnny4young/vitrine/compare/v1.2.3...v1.3.0
[1.2.3]: https://github.com/johnny4young/vitrine/compare/v1.2.2...v1.2.3
[1.2.2]: https://github.com/johnny4young/vitrine/compare/v1.2.1...v1.2.2
[1.2.1]: https://github.com/johnny4young/vitrine/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/johnny4young/vitrine/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/johnny4young/vitrine/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/johnny4young/vitrine/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/johnny4young/vitrine/compare/v0.25.5...v1.0.0
[0.25.5]: https://github.com/johnny4young/vitrine/compare/v0.25.4...v0.25.5
[0.25.4]: https://github.com/johnny4young/vitrine/compare/v0.25.3...v0.25.4
[0.25.3]: https://github.com/johnny4young/vitrine/compare/v0.25.2...v0.25.3
[0.25.2]: https://github.com/johnny4young/vitrine/compare/v0.25.1...v0.25.2
[0.25.1]: https://github.com/johnny4young/vitrine/compare/v0.25.0...v0.25.1
[0.25.0]: https://github.com/johnny4young/vitrine/compare/v0.24.0...v0.25.0
[0.24.0]: https://github.com/johnny4young/vitrine/compare/v0.23.0...v0.24.0
[0.23.0]: https://github.com/johnny4young/vitrine/compare/v0.22.0...v0.23.0
[0.22.0]: https://github.com/johnny4young/vitrine/compare/v0.21.0...v0.22.0
[0.21.0]: https://github.com/johnny4young/vitrine/compare/v0.20.0...v0.21.0
[0.20.0]: https://github.com/johnny4young/vitrine/compare/v0.19.0...v0.20.0
[0.19.0]: https://github.com/johnny4young/vitrine/compare/v0.18.0...v0.19.0
[0.18.0]: https://github.com/johnny4young/vitrine/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/johnny4young/vitrine/compare/v0.16.1...v0.17.0
[0.16.1]: https://github.com/johnny4young/vitrine/compare/v0.16.0...v0.16.1
[0.16.0]: https://github.com/johnny4young/vitrine/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/johnny4young/vitrine/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/johnny4young/vitrine/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/johnny4young/vitrine/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/johnny4young/vitrine/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/johnny4young/vitrine/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/johnny4young/vitrine/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/johnny4young/vitrine/compare/v0.8.1...v0.9.0
[0.8.1]: https://github.com/johnny4young/vitrine/compare/v0.8.0...v0.8.1
[0.8.0]: https://github.com/johnny4young/vitrine/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/johnny4young/vitrine/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/johnny4young/vitrine/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/johnny4young/vitrine/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/johnny4young/vitrine/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/johnny4young/vitrine/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/johnny4young/vitrine/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/johnny4young/vitrine/releases/tag/v0.1.0
