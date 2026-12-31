<div align="center">

<img src="site/public/vitrine-icon.png" alt="" width="116" height="116">

# Vitrine

### Turn code — and your terminal — into beautiful images, straight from the menu bar.

**Vitrine** is a native macOS app that renders code, terminal output, and **full-screen
terminal apps** as share-ready images. Run `vgrab htop` and it reconstructs the screen
you actually saw — cursor moves, colors, and all — from one command, with no `tmux`
capture step and no escape-code wrangling. It also renders code, images, URLs, and
pasted HTML, entirely on your Mac.

[![Website](https://img.shields.io/badge/website-vitrineframe.app-6E56CF.svg)](https://vitrineframe.app)
[![License: FSL-1.1-MIT](https://img.shields.io/badge/License-FSL--1.1--MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2015%2B-black?logo=apple)](#requirements)
[![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg?logo=swift)](https://swift.org)
[![Version](https://img.shields.io/badge/version-v2.4.0-blue.svg)](#status)

| `vgrab htop` | `vgrab lazygit` | `vgrab nvim` |
| --- | --- | --- |
| <img src="site/public/screenshots/terminal-htop.png" alt="htop's system monitor reconstructed as an image — CPU and memory meters, the process table, and the function-key bar" width="270"> | <img src="site/public/screenshots/terminal-lazygit.png" alt="The lazygit multi-panel git dashboard reconstructed — status, files, branches, commits, and a diff pane" width="270"> | <img src="site/public/screenshots/terminal-nvim.png" alt="A Neovim editing session reconstructed with syntax highlighting and the status line" width="270"> |

*Real captures. Vitrine detects that a program is addressing the screen and replays it
through a cell-buffer emulator, so you get the final frame instead of a transcript of
escape codes.*

[Install](#install) · [Features](#features) · [CLI](#command-line-renderer) · [Vitrine PRO](#vitrine-pro) · [Documentation](#documentation) · [Contributing](#contributing)

</div>

---

## Why

**Terminal output is a first-class subject, not an afterthought.** Most tools that turn
code into images treat a terminal as text with some color in it. Vitrine models the
*screen*: when a program addresses cells instead of appending lines — `htop`, `lazygit`,
`k9s`, `vim`, a pager — it replays the stream through a cell-buffer emulator and renders
the final frame. Progress bars and spinners collapse to their last line instead of
stacking every frame. Wide CJK and emoji advance two columns, so dense frames stay
aligned. One command does it: `vgrab htop`. The design is documented in
[**ARCHITECTURE.md → Terminal rendering: two engines**](docs/ARCHITECTURE.md#terminal-rendering-two-engines).

**And the code path is the fastest one you have.** The usual tools for turning code into
images are **web apps**: open the browser, paste, configure, export. A developer who
shares code on X, in docs, or in slides does it many times a week, and every second of
friction adds up.

- **0 seconds to open** — always present in the menu bar.
- **Code already loaded** — read straight from the clipboard.
- **Live preview** in the editor, or a no-UI quick mode that just works.
- **`Copy` → retina PNG** on your clipboard, ready to paste into Notion, Slack, X, Keynote.

Code, terminal, image, and pasted-HTML rendering all work offline with no account or
telemetry. The direct-download build uses the network for Sparkle updates, license
activation, and URL content you explicitly ask it to load. Source-available under
FSL-1.1-MIT (converting to MIT after two years) — with an
optional [**PRO**](#vitrine-pro) tier for people who publish professionally.

The [Ray.so source](https://github.com/raycast/ray-so) documents a polished web
code-image tool. Vitrine takes a different route: a native Mac editor and menu-bar
workflow. A global shortcut is optional, not required for the first image. This
is a workflow distinction, not a claim that other tools lack offline use or
native integrations.

## The flow you'll actually use

1. **Copy** what you want to share — a snippet of code, terminal output, or a URL.
2. **Trigger Vitrine** — use the menu-bar icon, or enable and assign a global
   hotkey in Settings if you want one.
3. **Vitrine detects the content type** and picks the renderer:
   - **Code** → format + syntax highlight → a beautiful image, using the theme and
     style you preset in **Settings** (no questions asked).
   - **URL** → rendered as text by default. Turn on **Settings ▸ Input ▸ Treat copied
     URLs as a screenshot target** (direct download) and a copied URL opens the Web
     Snapshot editor instead, which loads the requested page **locally** with `WKWebView`
     after a first-use privacy disclosure (see [Rendering architecture](docs/RENDERING.md)).
   - **HTML** → paste it into the Web Snapshot editor; pasted HTML renders offline and
     remote subresources are blocked.
4. **Code captures** can land on your clipboard as a screenshot, ready to paste anywhere.
   URL snapshots are exported from the Web Snapshot editor.

Two modes, one engine:

- **Quick mode** — trigger → detect → render code with your saved settings → clipboard.
  With URL screenshots turned on in Settings ▸ Input, URL input opens Web Snapshot
  instead of silently pretending it is a code capture.
- **Editor mode** — opens a window with live preview and controls when you want to tweak before exporting.

New here? [Create your first image from a synthetic Swift snippet](docs/FIRST-CAPTURE.md).
For Free/PRO and direct-download/App Store differences, see the
[capability reference](docs/CAPABILITIES.md).

## Install

Requires macOS **15.0+** (Sequoia or later) on Apple silicon. Vitrine 1.3.0 is the last
release for Intel Macs; it stays on the
[Releases page](https://github.com/johnny4young/vitrine/releases/tag/v1.3.0), and Intel
Macs are not offered newer updates. **Homebrew and the signed, notarized DMG are
the canonical distribution channels.** Those builds update through Sparkle. An optional
App Store build is a secondary GUI-only channel, uses StoreKit for PRO, omits the CLI,
and is updated by the App Store. Source builds use your local signing configuration.

### Homebrew (recommended)

```bash
brew install --cask johnny4young/tap/vitrine
```

Homebrew downloads the DMG from the latest GitHub release, verifies its
SHA-256, and moves **Vitrine.app** into `/Applications`. Upgrades arrive
in-app ("Check for Updates…"), or via `brew upgrade --cask vitrine`. The cask
also puts the [`vitrine` CLI](#command-line-renderer) on your PATH.

### Direct download

Grab `Vitrine-x.y.z.dmg` from the
[latest release](https://github.com/johnny4young/vitrine/releases/latest) (or
from [vitrineframe.app](https://vitrineframe.app)), open it, and drag **Vitrine**
into **Applications**. Each DMG ships with a `.sha256` sidecar if you want to
verify the download:

```bash
shasum -a 256 -c Vitrine-x.y.z.dmg.sha256
```

The DMG embeds the direct-download `vitrine` CLI but does **not** add it to your
PATH automatically. After launching the app, use **Settings ▸ General ▸ Command-line
tool ▸ Install…**, or create the manual link described in [Where the CLI comes from](#where-the-cli-comes-from).

Choose Homebrew when you want the CLI on `PATH` automatically; choose the DMG when you
prefer a direct install. Neither route starts a countdown or requires an account for the
free core.

### Build from source

```bash
git clone https://github.com/johnny4young/vitrine.git
cd vitrine
./scripts/install-xcodegen.sh
export PATH="$HOME/.local/bin:$PATH"
make open
```

`make open` generates the project and opens it in Xcode; hit **▶︎ Run** to launch.
The installer verifies the checksum of the pinned XcodeGen release, and `make`
refuses any other version, so add the `PATH` line to your shell profile. See
[Requirements](#requirements) and [Getting started](#getting-started) for the
toolchain and test commands.

After launch, Vitrine lives in your **menu bar** (the `<>` viewfinder icon) — there is
no Dock icon, by design.

## Gallery

### The app

Captured from the real build (regenerate with the opt-in screenshot tour in
[`UITests/ScreenshotTourUITests.swift`](UITests/ScreenshotTourUITests.swift)).
The whole app follows one design system — a token layer
([`Vitrine/DesignSystem/`](Vitrine/DesignSystem)) shared by every surface, in
light and dark.

<div align="center">

<img src="site/public/screenshots/editor.png" alt="The editor: lit-case stage with edge dimensions, live caption, destination miniatures, code pane, and style inspector with Presets on top" width="760">

<img src="site/public/screenshots/code-steps.gif" alt="Code steps exported as a video: a Swift function moves from a completion handler to async/await, with shared tokens gliding between the three steps" width="760">

| First-run quick-start | Settings | Menu-bar panel |
| --- | --- | --- |
| <img src="site/public/screenshots/welcome.png" alt="Onboarding quick-start: the welcome header and three numbered steps, with capture triggered from the menu bar" width="250"> | <img src="site/public/screenshots/settings.png" alt="Settings — Style pane with the pinned live preview, sub-tabs, and theme and font chip pickers" width="250"> | <img src="site/public/screenshots/menu-bar.png" alt="The menu-bar panel: gradient capture action, recent captures, theme chips, and explicit command rows" width="250"> |

<img src="site/public/screenshots/comparison-board.png" alt="The comparison-board editor with two recent captures, editable Before and After captions, layout choices, and copy, save, and share actions" width="760">

</div>

### The exports

Every image below is **generated by Vitrine's own renderer** (`make gallery`), not a
hand-made mockup — so it's exactly what you'd export. The full launch gallery (themes,
languages, social presets, transparent backgrounds, and a high-contrast accessibility
sample) lives under [`Tests/Fixtures/Samples/`](Tests/Fixtures/Samples) and is reviewed
on every release.

<div align="center">

| Signature look (One Dark) | OpenGraph link card (1200×630) |
| --- | --- |
| <img src="Tests/Fixtures/Samples/theme-one-dark.png" alt="One Dark theme on the aurora gradient" width="380"> | <img src="Tests/Fixtures/Samples/preset-opengraph.png" alt="OpenGraph 1200×630 link-preview card" width="380"> |

| Real syntax highlighting (Python) | High-contrast / accessibility |
| --- | --- |
| <img src="Tests/Fixtures/Samples/lang-python.png" alt="Python highlighted on Dracula" width="380"> | <img src="Tests/Fixtures/Samples/a11y-high-contrast.png" alt="WCAG AA high-contrast palette" width="380"> |

| Annotated markup (counter, box, blur, arrow) | Clean side-by-side split diff |
| --- | --- |
| <img src="site/public/screenshots/annotated.png" alt="A snapshot marked up with a numbered counter, a rectangle, a blur box, an arrow, and a text callout" width="380"> | <img src="site/public/screenshots/diff.png" alt="A clean side-by-side split diff with file stats, word-level change marks, line numbers, and an adaptive tinted shadow" width="380"> |

*Full-screen TUI captures — `htop`, `lazygit`, and Neovim — are at the
[top of this page](#vitrine); the themes above apply to them too.*

</div>

> How the gallery is generated, what it covers, and the design-QA process live in
> [**docs/DESIGN-QA.md**](docs/DESIGN-QA.md).

## Features

Vitrine does one thing — turn code into an image worth sharing. Code, terminal, image,
and pasted-HTML rendering stays on your Mac; URL snapshots fetch the page you request
and render it locally in WebKit.

### Capture

Lives in the menu bar (`LSUIElement`, no Dock icon) and opens from anywhere with an
optional global hotkey (configure it in Settings → General). It reads the clipboard,
detects **code, terminal output, or a URL**, and picks the matching workflow —
one-step Quick mode for code using your saved style, or the editor when you want
to fine-tune. Pasted HTML opens the dedicated Web Snapshot editor.

### Live files

Open **Live file** from the editor's code header to connect one explicitly selected
source file for that window. Clean editor content refreshes after the file is saved; if
you have typed locally, Vitrine shows **Reload** and **Keep** instead of replacing
your work. The connection is session-only: ordinary drops stay one-time imports, no
folder is scanned, no bookmark is stored, and access ends when you stop watching or
close the window. See [Living snapshots](docs/LIVING-SNAPSHOTS.md).

### Comparison boards

Open **Recents**, choose **Compare**, then select two to four captures in the order you
want to explain them. Vitrine renders each selection once into a temporary board where
you can edit labels and details, reorder or remove items, and choose automatic, row,
column, grid, or (for two captures) slider layout before copying, saving, or sharing the
finished image. Select one capture and choose **Theme Variants** instead to see it in up
to four themes on one board. Zoom into part of a board and save it as a **scene** to
export a folder of PNGs or a PDF with one page per scene, or step through them on their
timers in a presenter window. The board
is session-only and path-free: it stores neither source-file locations nor references
back into Recents. See [Comparison boards](docs/COMPARISON-BOARDS.md).

| Ordered selection in Recents | Session-only board editor |
| --- | --- |
| <img src="site/public/screenshots/comparison-selection.png" alt="Recents in comparison mode with two captures selected in explicit order" width="380"> | <img src="site/public/screenshots/comparison-board.png" alt="Comparison-board editor with Before and After captions, layout controls, and export actions" width="380"> |

### Beautify any image

Not just code — drop, paste, or quick-capture **any screenshot** and render it on the
same gradients, padding, and shadow. Frame it as a **macOS window**, a **browser**, or a
**MacBook / iPhone** mockup, with chrome that auto-tints to the image's own colors so it
blends in. *(Browser and device frames are [PRO](#vitrine-pro).)*

### Style

Thirteen built-in themes (plus your own and **imported Ghostty, iTerm2, and VS Code themes**),
33 syntax languages plus Terminal (`libghostty-vt`) and Plain Text modes, bundled developer
fonts with true Bold and Italic faces (plus **any installed monospaced font**), and solid /
gradient / image backgrounds. **Other lines** under a highlight can stay Normal, Dim, **Blur**,
or **Grey**; **Shadow** can be Off, Soft, or **Adaptive** (tinted from the background); and the
**Presets strip** at the top of the inspector previews looks on hover and shows every field
changed since a folder recipe applied.

### Diffs for review

Show a diff unified or **side by side** — both drop redundant `diff --git` / `---` / `+++`
headers when the stats bar is active, and split cards strip leading `+`/`−` markers inside cells —
mark the **words that changed** inside paired lines, fold hunks out of the image from a checkbox
on each hunk header in the preview, number lines by patch
row or by the old or new file, and add a stats header. **Pin a comment** to a diff line with
⇧⌘M: it follows the line through edits and travels with share links. A diff handed over by
`vitrine render --git-diff … --edit` remembers its range so **Copy Command** can render it again.

### Editor

The stage frames your capture inside a **lit case** with live edge dimensions, a caption with
secret and alt-text checks, **true-shape destination miniatures**, and an alternative-text
field beside the code. **Code steps** store versions of the code and animate the preview
between them: shared tokens glide, removed ones fade out, new ones fade in. Export the steps
as an **MP4 or GIF**, or one PNG per step, with a length for each step. **Canvas mode**
(⇧⌘F) hides the code and inspector columns, and clicking any part of the preview opens the
controls that style it.

### Annotate

A CleanShot-style palette in the title bar — arrows (straight, **curved**, and **elbow**), lines,
rectangles, text callouts, a highlighter, blur boxes (visual only), numbered counters,
**emoji stickers**, a **spotlight** that dims everything but the regions you draw, and a
**measure** ruler that labels the pixel span between two points. Draw them on the live
preview, move and resize with handles, undo with ⌘Z; they are baked into the export.
A selected mark gets a small toolbar beside it for its color, size, shape, a **hand-drawn**
stroke, and a **magnifier** that shows the box enlarged in a lens beside it, joined by a
leader line you can move by dragging the lens. Marks snap to code
rows, tokens, and the card while you draw; hold ⌘ to place freely.
**Redact secrets** goes one better: one click scans the capture for API keys, tokens,
and passwords and blurs those lines for you — image *and* copyable text.

### Export & share

Retina **PNG**, **PDF**, and **HEIC** to the clipboard, a file, or the Share Sheet — plus
**AVIF** when the running macOS ImageIO stack provides its writer (Tahoe and newer) — sRGB
by default (Display P3 on demand), with real alpha for transparent backgrounds.
The editor's alternate copy menu can also produce highlighted RTF/HTML, a PNG data URI,
or a self-contained Markdown block with the rendered image and redaction-safe source.
The share sheet gains **Post to X / LinkedIn / Bluesky** compose targets — the image is
staged on the clipboard and the compose page opens, one paste from posting.
Destination presets cover **OpenGraph** (1200×630), an **Instagram Story**, and a
**GitHub banner**. [PRO](#vitrine-pro) adds **multi-size one-pass export** (a size wall at one
common scale, with shared or per-size **own crop** focal points), **carousel
export** (a long snippet split into numbered slides in four sizes with draggable **pinned slide
breaks**, short-slide warnings, optional captions, and cover/closing slides, as PNGs or a PDF),
and the bundled **`vitrine` CLI** (including a local stdio **`vitrine mcp`** server) that
renders the same pixels from your terminal.

### Social card templates

Fill a social card from a template: run **New Social Card from “Release” Template** from
the editor's command palette (⌘K) to use the editor's code, or open a link such as
`vitrine://card?template=release&title=Vitrine%201.3.0&handle=%40jane` from Shortcuts or a
script. Values are plain text (`+` reads as a space); a link never reads a file or fetches
anything. A link keeps the card it replaced: **Undo** in the confirmation, or the restore
button in the Social Card toolbar, puts it back, even after a relaunch.

| Template | Layout | Slots |
| --- | --- | --- |
| `release` | Standard | `title` `subtitle` `code` `language` `handle` `project` |
| `snippet` | Code focus | `title` `subtitle` `code` `language` `handle` `project` |
| `announcement` | Headline | `title` `subtitle` `handle` `project` |

Every template also takes `theme` (a built-in theme id such as `dracula`) and `accent` (a
gradient: `aurora`, `ocean`, `sunset`, `forest`, `night`, `carbon`). Code without a
`language` is plain text. Fields a template doesn't list keep the card's current value.

### Crafted & private

One design-token system drives every surface in light and dark. Localized in English
and Spanish, updated over Sparkle on the direct-download build, and reachable from
Shortcuts and App Intents.

> [!NOTE]
> **Private by design.** Code, terminal, image, and pasted-HTML rendering stays local
> and sandboxed — no Vitrine cloud renderer, account, analytics, or telemetry. The
> direct-download build uses network only for updates, license activation, and URL
> content you explicitly request.

**At a glance**

| Area | What you get |
| --- | --- |
| **Capture** | Menu-bar app, global hotkey, clipboard detection (code · terminal · URL), Quick and editor modes, explicit session-only live files; pasted HTML uses Web Snapshot |
| **Beautify** | Drop/paste any image → frame it (macOS window · browser · MacBook · iPhone) with auto-matched chrome |
| **Style** | 13 themes + custom + Ghostty/iTerm2/VS Code import, 33 syntax languages + Terminal (`libghostty-vt`) & Plain Text, bundled + installed fonts, gradient & image backgrounds, Other lines (Dim/Blur/Grey), Adaptive shadow, clean split diffs |
| **Annotate** | Arrows (straight · curved · elbow), magnifier lenses, hand-drawn strokes, lines, boxes, text, highlighter, blur, counters, spotlight, measure, stickers — with undo/redo |
| **Redact** | One-click secret scan — blurs API keys / tokens / passwords in the image *and* the copyable text |
| **Export** | Retina PNG/PDF/HEIC, AVIF where ImageIO supports it, Markdown/data-URI/rich-text copy, file · Share Sheet, post-to compose targets, OpenGraph · Story · GitHub-banner presets, 2–4 capture comparison boards |
| **Platform** | One design system (light & dark), English + Spanish, Sparkle updates, recents |
| **PRO** | Brand Kit watermark · multi-size one-pass export · rendering automation (general `vitrine` CLI, Shortcuts image render, Services image render, folder batch); editor handoffs remain free — optional perpetual license + 1 year of updates |

<details>
<summary>Everything, in detail</summary>

- 🍫 Native **menu-bar app** (`NSStatusItem`, `LSUIElement` — no Dock icon, no app switcher) with an event-driven zero-wakeup helper.
- ⌨️ Configurable **global hotkey**, opt-in for new installations, via [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts).
- 🌈 **Syntax highlighting** for 33 shipped syntax languages via vendored [Highlight.js](https://highlightjs.org) (JavaScriptCore), plus Terminal (`libghostty-vt`) and Plain Text modes. Use `vitrine list languages --json` to inspect the catalog shipped by your build.
- 🖥️ **Terminal output → image** — paste or drop colored terminal output (`git`, test runners, build logs) and Vitrine renders the ANSI/SGR styling (16 / 256 / truecolor, bold · italic · underline · strikethrough · inverse, plus OSC 8 hyperlinks); the palette follows your theme. The basic **`vgrab` shell helper is free**: it captures a command's output with its color intact and adds a compact project, current Git branch when available, and command header so the image keeps its context when shared (`--no-context` restores an output-only capture). It also supports **full-screen TUIs** (`htop`, `vim`, `lazygit`) in one command without a `tmux capture-pane` step, reconstructing the final screen with a cell-buffer emulator — wide CJK and emoji included. Both `vgrab` and `vpane` are free via `terminal-capture`, general CLI automation remains PRO, dropping an **asciinema** recording (`.cast`) replays it into the same renderer, and coding agents can reuse the portable [`vgrab` skill](docs/skills/vgrab/SKILL.md) with `vitrine run` and `vitrine mcp`. → [`docs/TERMINAL.md`](docs/TERMINAL.md).
- 🖼️ **Beautify any image** — drop, paste, or quick-capture any screenshot (not just code) and render it on the same backgrounds, padding, and shadow, optionally wrapped in a macOS-window, browser, or MacBook / iPhone device frame. The frame chrome auto-tints to the image's top-edge color so it blends in (Light/Dark are manual overrides). Browser and device frames are PRO.
- 🧹 **Tidy indentation on paste** — pasted code is re-indented by structure (braces, JSX tags, JSON), with a Settings toggle, undo with ⌘Z, and ⌥⌘F to format on demand.
- 🔄 **Living snapshots** — explicitly open one source file from the editor and its clean content refreshes after saves. Local edits are never overwritten: a changed disk version waits for **Reload** or **Keep**. The watcher is scoped to that window and is not restored or persisted. → [`docs/LIVING-SNAPSHOTS.md`](docs/LIVING-SNAPSHOTS.md).
- 🎨 **13 built-in themes** (One Dark, Dracula, Nord, Tokyo Night, Gruvbox, Monokai, Solarized, GitHub / GitHub Dark, Xcode Dark, Night Owl, and light variants) plus your own custom themes, gradients, window chrome, padding, fonts.
- ✏️ **Annotate the snapshot** — a CleanShot-style tool palette in the title bar: arrows (straight, curved, and elbow), magnifier lenses, lines, rectangles, text callouts, a highlighter, blur boxes (visual only — use **Redact secrets** to remove source text), numbered counters, emoji stickers, a **spotlight** that dims everything outside the regions you draw, and a **measure** ruler that labels the pixel span between two points. Draw them on the live preview, move/resize with handles, restyle color and thickness, and undo/redo with ⌘Z.
- 🔒 **Redact secrets in one click** — scan the capture for likely API keys, tokens, passwords, incoming webhook URLs, and private keys (AWS, GitHub, GitLab, Hugging Face, npm, Slack, PyPI, SendGrid, DigitalOcean, 1Password, Google, Stripe, OpenAI, JWTs, `name = value` assignments) and blur the matching lines before you share. The copyable text rider (clipboard / `--text-sidecar`) is sanitized too, so the secret can't leak through the text the image hides; terminal captures are scanned on the resolved screen.
- 🎯 **Focus & diff** — dim the lines outside your highlight, and color `+`/`−` diff lines GitHub-style (automatic for the Diff language). Plus an optional window title and tunable corner radius and shadow.
- 🖼️ **Retina PNG export** (`ImageRenderer` @2x/@3x) → clipboard or file, plus the macOS Share Sheet, with **PDF** as the scalable vector format, **HEIC** as a compact option for docs sites and wikis, and **AVIF** when the active ImageIO stack can encode it (Tahoe and newer). Shared preview/export budgets reject unsafe dimensions, pixel counts, or estimated working memory before bitmap allocation and return actionable errors. Exports are **sRGB by default** (Display P3 is an explicit advanced option) and transparent backgrounds keep real alpha.
- 📣 **Post to X / LinkedIn / Bluesky** — compose targets in the share sheet: the image is staged on the clipboard and the network's compose page opens with a paste hint. One paste from posting; Vitrine sends nothing anywhere.
- 🎠 **Carousel export** *(PRO)* — split a long snippet into numbered slides for LinkedIn (4:5), Instagram (1:1), X (16:9) or a story (9:16), as `carousel-01.png` …, a one-file `carousel.pdf` for a LinkedIn document post, or both, with an optional caption under each slide and a cover and closing slide. Pick the lines per slide and the type sizes itself to fill the slide; the split balances so the last slide never trails, and every slide carries your style and brand mark.
- 📌 **Pinned snapshot** — pin the current render in a floating window that stays above every app and follows you across Spaces, so the error or design you're working against stays visible while you code.
- 🔤 **Copy text from image** — one click runs on-device OCR (Vision) on a beautified screenshot and puts the recognized text on the clipboard. Nothing leaves the Mac. Progress is visible and cancellable; replacing the image or closing its editor discards outstanding results. Copy feedback reflects whether the clipboard write succeeded.
- 📐 **Safe-area guides** — an editor-only overlay that draws the margin platforms may crop over a fixed-size destination, with a live "lines × widest column" chip; never part of the export.
- 📝 **Developer-grade copy formats** — copy highlighted RTF/HTML, a standalone PNG data URI, or one self-contained Markdown block containing the image plus copyable fenced source. Redacted lines stay redacted in every text representation.
- 🪧 **Social cards** — compose a 1200×630 card from your code (template, theme, background) to copy, save, or share, with **Instagram Story** and **GitHub banner** export presets.
- 🌐 **Web snapshots** — render pasted **HTML** offline, or capture a **webpage** (direct-download build) after a first-use privacy disclosure. The requested page is fetched and rendered locally in WebKit; there is no remote screenshot service. Full-page output is clamped by total pixels and estimated working memory, and literal private-network subresources are blocked unless narrow loopback access is explicitly enabled. Pick **several viewports at once** (social · desktop · Full HD · mobile · custom) and Vitrine captures each in one pass, then composes them into a shareable **responsive board** — desktop, tablet, and phone side by side for responsive QA.
- ⚙️ **Settings** — a seven-pane sidebar window (General, Style, Brand Kit, Library, Input, Export, About) with a pinned live preview and chip pickers for themes, fonts, and backgrounds.
- ✨ A coherent **design system** — one token layer (colors, gradients, spacing, type) drives every surface in light and dark, and the editor stage is a lit case that catches the colors of your background.
- 🕘 **Recents gallery** — a local history of quick captures, one click from the menu bar. Disable new writes without deleting existing captures; suspected secrets require a per-capture retention decision. → [`docs/HISTORY.md`](docs/HISTORY.md). Enter **Compare** to select two to four captures in order and compose a labelled, path-free board for before/after reviews or release notes. → [`docs/COMPARISON-BOARDS.md`](docs/COMPARISON-BOARDS.md).
- 🚀 **First-run quick-start**, offline in-app **Help**, and a **What's New** window on upgrades.
- ⚡ **Shortcuts / App Intents** — open code in the editor (free) or render a code image *(PRO)* from Shortcuts and Spotlight. Rendering through macOS Services also requires PRO.
- 🔁 **Sparkle auto-updates** on the direct-download (DMG) channel — "Check for Updates…" in the menu.
- 🌍 **Localized** in English and Spanish (String Catalog), with pseudolocale and RTL layout tests.
- 🖥️ **Command-line tools** — `vgrab <command>`, `vpane`, `vghostty`, `vitrine run`, `vitrine terminal-capture --clipboard-path`, `vitrine render --edit` editor handoff, and `vitrine mcp` `list_catalog` / `validate_recipe` / clipboard `render_terminal` are free. General `vitrine render input.swift --out image.png`, multi-size, batch, and `vitrine mcp` `render_snippet` / file output are direct-download PRO, with output pixel-identical to the app's local render path (no URL capture, network, screen recording, or Accessibility needed).
- 💎 **PRO power features** — [Brand Kit](#vitrine-pro) watermark (now with a scannable **QR link chip** and a **signature footer bar** placement), multi-size one-pass export, carousel export, and the automation surfaces above; core capture and editing stay free.
- 🔒 Sandboxed local rendering — your code **never leaves your Mac** when Vitrine renders code. URL capture is the explicit exception because the requested page must be fetched.

</details>

## Vitrine PRO

Vitrine is source-available under [FSL-1.1-MIT](LICENSE) and free to use. Core capture and editing remain free — no
watermark, no resolution cap, no launch-time nags. **PRO** is an optional **perpetual license + 1 year
of included updates** (optional renewal after 12 months; no subscription) for people who publish
professionally:

- **Brand Kit** — your logo, handle, and accent color applied as a tasteful watermark to
  every export, in one click.
- **Multi-size export** — one capture rendered to every platform size (X, LinkedIn,
  OpenGraph, …) into a folder in a single pass.
- **Advanced automation** — general `vitrine render`, multi-size, Shortcuts /
  App Intents, and folder batch rendering. `vgrab`, `vpane`, and `vitrine run` stay free.

**Evaluate it without a clock.** There is **no expiring trial** and no temporary PRO
unlock to race through. The complete free core is the evaluation surface and remains
usable indefinitely; upgrade only when Brand Kit, multi-size/carousel workflows, or
advanced automation save you enough time. PRO prompts appear only after you invoke a
PRO action, never at launch.

It is **honor/convenience, not anti-fork DRM**. On the Mac App Store, PRO is a StoreKit
in-app purchase; on the direct-download build, a license key activates **once** online and
the app then verifies an **offline, signed token** on every launch (advanced bundled CLI
commands re-verify the same token), so PRO works without the network after activation. Nothing
about your code or usage is ever sent. Details: [`docs/PRO.md`](docs/PRO.md).

## Privacy

Vitrine is private by design, and that promise does not soften as the product grows:

- **Code rendering: your code never leaves your Mac.** Rendering a code image is fully
  local and on-device — no account, and no network at all on the App Store build (it ships
  sandboxed *without* the network entitlement). Rendering needs no Screen Recording or
  Accessibility permission.
- **Living snapshots are explicit and temporary.** Vitrine reads only the source file
  you choose, never scans its folder, never writes back to it, and retains no bookmark.
  The watcher and its security-scoped access end when you stop it or close the editor
  window. The loaded text remains an ordinary editor draft, but the file connection is
  never restored on a later launch.
- **Comparison boards retain pixels, not sources.** A board is created only from captures
  you explicitly select in Recents. Its draft contains the rendered images and the labels
  you see, with no file paths, security bookmarks, source text, or persistent reference to
  capture history; closing the board discards that draft.
- **URL capture: the requested webpage loads locally.** When a copied URL is captured,
  Vitrine loads that webpage **locally in WebKit on your Mac** and turns it into an image
  on-device. There is **no remote screenshot service** — the URL is never sent off your
  machine to be rendered. URL capture is opt-in, gated behind the network entitlement
  (present only on the direct-download build), and shows a first-use disclosure before any
  page loads. Only `http`/`https` URLs are accepted. Private and local-network hosts are
  refused; a separate default-off setting can allow only this Mac's loopback interface
  (`localhost`, `127/8`, and `::1`) for development servers. `.local`, LAN, link-local,
  metadata, and other private addresses stay blocked. A WebKit content-rule list also
  blocks literal private hosts in images, styles, scripts, frames, fetches, WebSockets,
  and other subresources. This is URL-level filtering rather than DNS resolver isolation,
  so public-host DNS rebinding remains a documented residual risk. The web view uses a
  non-persistent data store by default (no cookies or website data persist across captures
  unless you opt in). Pages can set temporary cookies during one capture. **Clear All
  Web Data** closes the sign-in window and clears Vitrine’s saved website data, including
  cached responses and service workers. This does not revoke server-side sessions or
  erase another browser’s data. See [web capture validation](docs/WEB-CAPTURE.md).
- **PRO activation contacts only the license provider.** On the direct-download build,
  activating a PRO license makes one online check to the license provider (Polar) to
  validate your key, and one more request only if Vitrine cannot use the seat that check
  created. Afterward PRO is verified from an offline signed token, and the network is needed
  again only to deactivate this Mac. Nothing about your code or usage is sent. (On the Mac
  App Store, PRO is an ordinary StoreKit purchase.)
- **No analytics, no telemetry, ever.** Code rendering, URL capture, and PRO activation
  collect, track, and transmit **no** usage data. The bundled privacy manifest declares no
  tracking and no collected data, so the App Store privacy label is **Data Not Collected**.

The permission and privacy posture is documented in
[**docs/PROJECT.md**](docs/PROJECT.md#privacy-and-permissions); the full
entitlement-by-entitlement audit table for each distribution channel is in
[**docs/PERMISSIONS.md**](docs/PERMISSIONS.md).

## Tech stack

| Layer            | Choice                                                        |
| ---------------- | ------------------------------------------------------------- |
| Language          | **Swift 6**                                                  |
| UI                | **SwiftUI** + AppKit (`NSStatusItem`, `NSPopover`, `NSTextView`, `NSPasteboard`) |
| Highlighting      | Vendored [Highlight.js](https://highlightjs.org) (JavaScriptCore) |
| Terminal VT       | [libghostty-vt](https://github.com/ghostty-org/ghostty) (`GhosttyVt` XCFramework) |
| Global hotkey     | [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) |
| Auto-updates      | [Sparkle](https://sparkle-project.org) (direct-download channel) |
| View → image      | `ImageRenderer` (built-in)                                    |
| Project gen       | [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`project.yml`) |

## Requirements

- macOS **15.0+** (Sequoia or later) on Apple silicon
- **Xcode 26+**
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), installed from the verified
  release asset with `./scripts/install-xcodegen.sh` — the `.xcodeproj` is generated,
  not committed.

## Getting started

```bash
git clone https://github.com/johnny4young/vitrine.git
cd vitrine
./scripts/install-xcodegen.sh
export PATH="$HOME/.local/bin:$PATH"

# Generate Vitrine.xcodeproj from project.yml and open it
make            # == make bootstrap → xcodegen generate → open
```

Or step by step:

```bash
make project    # xcodegen generate  → Vitrine.xcodeproj
make open       # open Vitrine.xcodeproj in Xcode
make build      # headless xcodebuild (Debug)
make build-release # optimized Apple-silicon xcodebuild (arm64)
make cli        # build the `vitrine` command-line renderer
make test          # run the Swift Testing suite without coverage (fast local feedback)
make test-coverage # run the same suite with coverage (CI parity)
make build-ui-tests # compile UI tests without automation permission
make test-ui    # run UI smoke tests (first local run prompts for automation permission)
make gallery    # (re)generate the launch-gallery design-QA samples
make format     # swift-format in place
make lint       # swift-format lint (CI gate)
make icon       # regenerate the app icon set
```

Then hit **▶︎ Run** in Xcode. Vitrine appears in the menu bar (the `<>` viewfinder
icon). There is no Dock icon — that's intentional (`LSUIElement`).

> **Why is `Vitrine.xcodeproj` not in the repo?** It's generated from
> [`project.yml`](project.yml) so it can never drift from the spec and never causes
> merge conflicts. Run `make project` (or `xcodegen generate`) after cloning. See
> [CONTRIBUTING.md](CONTRIBUTING.md).

## Command-line renderer

The `vitrine` CLI is for the moments when opening a window would interrupt the flow:
turning a source file into a README image, capturing the diff you are about to review,
preserving a colored test run, or rebuilding a whole documentation gallery in CI. It
uses the same renderer, themes, fonts, backgrounds, annotations, and export formats as
the app, so automation does not create a second visual system.

**New to the CLI?** Start with the searchable, bilingual
[**CLI guide and reference**](https://vitrineframe.app/cli). It explains every command
and option with copyable examples, practical workflows, and troubleshooting.

### Where the CLI comes from

| Installation | CLI availability |
| --- | --- |
| **Homebrew cask** | Installs Vitrine and puts `vitrine` on your `PATH` automatically. |
| **Signed DMG** | The binary is inside the app. Enable it from **Settings ▸ General ▸ Command-line tool ▸ Install…**. The DMG does **not** add it to your PATH automatically. |
| **Mac App Store** | Does not include the CLI because App Store apps do not distribute command-line tools on `PATH`. |
| **Source checkout** | `make cli` builds the development binary in DerivedData, next to its required resources. |

To link the DMG's binary by hand, use **Copy Command** in the same Settings row: it gives
the exact command for your Mac, such as
`sudo ln -s '/Applications/Vitrine.app/Contents/MacOS/vitrine-cli' '/usr/local/bin/vitrine'`.

Basic `vgrab <command>` terminal capture is **free**. It uses a deliberately constrained
CLI capability: terminal input can be copied or opened in the editor, with optional width
and context, but it cannot opt into general styling, sidecars, file output, or batch work.
`vitrine render INPUT --edit` is also free **only as an editor handoff**: it cannot be
combined with `--out`, `--copy`, or sidecars, and rendering, saving, or copying an image
is a separate PRO operation. General `render`, `multi-size`, `batch`, and `steps`
automation require an **activated direct-download PRO license** (`vgrab`, `vpane`, and `vitrine run` stay free).
Inspection commands — `--version`, `list`, and `recipe
validate/show` — also remain available without PRO. A Debug source build can use
`VITRINE_PRO_UNLOCK=1` for local QA; release builds ignore that variable.

### Your first useful image

```bash
# 1. Confirm the command is the version you expect.
vitrine --version

# 2. Render one file. Language comes from the extension; PNG comes from --out.
vitrine render Sources/App.swift --out app-card.png

# 3. Open the file to inspect the result.
open app-card.png
```

Without extra options, the CLI uses Vitrine's familiar defaults: One Dark, JetBrains
Mono, the aurora background, and retina output. Add choices only when the image needs
them:

```bash
vitrine render Sources/App.swift --out launch-card.png \
  --theme dracula --preset opengraph --title "Vitrine 1.0"
```

### Pick a command by intent

| You want to… | Command |
| --- | --- |
| Create one image from a file, pipe, Git diff, or local image | `vitrine render` |
| Export one source at several social/documentation sizes | `vitrine multi-size` |
| Generate images for a folder or documentation tree | `vitrine batch` |
| Animate versions of a file into an MP4 or GIF | `vitrine steps` |
| Validate or inspect a portable style recipe | `vitrine recipe` |
| Discover valid theme, language, preset, font, frame, or format IDs | `vitrine list` |
| Verify the installed version and build | `vitrine --version` |
| Run a command and copy an image of its colored output | `vitrine run` |
| Enable `vgrab`, `vpane`, `vghostty`, opt-in `vlast`, or Ghostty bindings | `vitrine shell-init` |
| Start a local stdio MCP server for AI coding agents | `vitrine mcp` |

Run `vitrine render --help` for the exact reference shipped by your installed build, or
use the [web reference](https://vitrineframe.app/cli#reference) to search every option.
Files and standard input are read up to 5 MB. Usage errors exit 2 and print the usage;
runtime failures, including output conflicts, exit 1 with only the message.

### Everyday workflows

**Pipe code without creating a temporary file.** `--stdin-name` gives Vitrine a safe
filename hint for language detection and metadata; it does not read that path.

```bash
cat Component.tsx | vitrine render --stdin \
  --stdin-name Component.tsx --copy
```

**Share exactly what is staged.** Vitrine asks `/usr/bin/git` directly, disables pagers
and external diff drivers, and never fetches missing objects.

```bash
vitrine render --git-staged --git-context 6 --out staged-review.png
vitrine render --git-diff main...HEAD --git-path Vitrine/CLI --out cli-review.png
```

**Capture a terminal command with the context a shared image needs.** The `vgrab`
helper preserves ANSI color and adds the project, current Git branch when available,
and exact command above the result. Use `--no-context` whenever arguments, paths, or
branch names should remain private.

```bash
# One-time zsh setup; bash, fish, opt-in --with-vlast, and Ghostty keybinds are supported too.
eval "$(vitrine shell-init zsh)"
vitrine shell-init ghostty          # ~/.config/ghostty/config native VT screen/selection bindings

vgrab npm test
vgrab -e git status                 # finish styling or annotating in the editor
vgrab --no-context date             # output only: no project, branch, or command header
vghostty                            # copy a Ghostty screen dump whose path is on the clipboard
vghostty -e                         # open that Ghostty capture directly in the editor
vitrine run -- swift test           # the same capture, free, with no shell setup
```

You can also open `.vt`, `.ansi`, or Ghostty `screen.txt` capture files directly in the app via
drag-and-drop, Finder **Open With**, or `open -a Vitrine <file>`.

**Show where a snippet comes from.** `--lines` renders one span of a file, numbers the
gutter from the file's own line, and titles the window with the project and file name.

```bash
vitrine render Sources/ForecastClient.swift --lines 142-146 --copy
```

See [Terminal capture](docs/TERMINAL.md) for `vpane`, full-screen TUIs, color-preserving
pipes, and shell-specific setup.

**Reuse one visual language without hidden repository configuration.** Export a
workspace recipe from **Settings ▸ Library**, inspect it, then pass its path explicitly.
The CLI never searches parent folders or app storage for a recipe, and explicit flags
still win over recipe values.

```bash
vitrine recipe validate docs.vitrine-recipe.json
vitrine recipe show docs.vitrine-recipe.json --json
vitrine render README.md --out readme.png \
  --recipe docs.vitrine-recipe.json --scale 2
```

| Explicit CLI inspection | Machine-local folder association |
| --- | --- |
| <img src="site/public/screenshots/workspace-recipe-cli.png" alt="Vitrine CLI validating and displaying an explicitly named workspace recipe" width="380"> | <img src="site/public/screenshots/workspace-recipes.png" alt="Workspace recipe export and local association controls in Settings Library" width="380"> |

See [Workspace recipes](docs/WORKSPACE-RECIPES.md) for the versioned schema, precedence,
privacy boundary, and a runnable tracked example.

**Create an image pack from one source.** Destination presets own their dimensions and
recommended scale, while your style and metadata apply to every result.

```bash
vitrine multi-size launch.swift --out launch-assets \
  --presets twitter,linkedin,opengraph \
  --recipe launch.vitrine-recipe.json
```

A capture taller than a size is cropped around `--focal-point x,y` (0–1 across and down);
`--focal-point instagram-story=0.5,0.2` gives one size its own crop.

**Animate a change or terminal recording as a video.** For code steps, each file is one
step in order; the `--out` extension picks MP4 or GIF. A step holds 1.5 seconds unless
`--step-duration` says otherwise (once for every step, or once per step), and
`--transition fade` cross-fades instead of gliding tokens. A code step with a detected
secret is refused, while terminal `.cast` recordings (`--cast`) automatically redact
secret rows per frame (including retroactively for typed secrets) and support
`--idle-limit` to cap long pauses.

```bash
vitrine steps before.swift after.swift --out refactor.mp4 \
  --step-duration 2 --theme dracula

vitrine steps --cast session.cast --out demo.mp4 --idle-limit 2 --theme dracula
```

**Make a documentation batch strict enough for CI.** Dry-run first, require at least one
matching input, fail when anything is skipped, and retain machine-readable evidence.

```bash
vitrine batch Sources --out docs/cards --recursive \
  --include-ext swift,md --dry-run --fail-on-empty

vitrine batch Sources --out docs/cards --recursive \
  --include-ext swift,md --fail-on-empty --fail-on-skipped \
  --manifest docs/cards/manifest.json \
  --skipped-report docs/cards/skipped.json
```

Reports cannot overlap rendered outputs, discovered inputs, input image resources, or the
`--recipe` file, and a recipe stored inside the input folder is never rendered. Inside the input
tree, an existing report must match the requested manifest/skipped-report structure
and be at most 5 MiB before it can be replaced; empty report arrays are supported.
This recognizes a report's structure, not its origin. Use separate output paths;
`--no-overwrite` also preserves existing reports. A batch can render into its own input
folder and run again: a non-text file where the batch writes an image, and the sidecars
beside it, count as earlier outputs rather than sources.

**Redact before adding selectable source.** `--redact-secrets` and `--redact-lines`
sanitize both the rendered rows and text/Markdown/HTML sidecars. A visual `--blur-box`
changes pixels only and must not be used as a text-sanitization boundary.

```bash
vitrine render config.swift --out safe.png \
  --redact-secrets --sidecars all
```

For terminal captures, redaction refers to rows in the final reconstructed screen,
not physical lines in the ANSI transcript. Rich-text copies preserve the colors of
visible rows; share links with redactions contain normalized, sanitized text rather
than the original ANSI stream. An unredacted share link retains the original stream.
Manual blur annotations change appearance only: use explicit line redaction or
`--redact-secrets` when the source must not accompany an export.

**Pre-flight check.** Before a copy, save, share, or export, the app scans the document on
this Mac for likely secrets and for personal data: email addresses, IP addresses and card
numbers (with a valid check digit). Documentation values such as `example.com`, loopback
and the reserved documentation address ranges are skipped. A clean capture is not
interrupted; otherwise a sheet shows the capture, lists each flagged row with its own
switch, and offers redact, continue anyway, or cancel. Redacted rows are covered with a
bar, a blur or a bar in the background's color (Lines › Cover, or
`--redaction-cover bar|blur|color`). Quick capture asks before it touches the clipboard.
The CLI cannot ask, so `render` and `batch` leave the output unchanged and warn on stderr
with row numbers and kinds, never the matched text; `--redact-secrets` covers the same
rows. The check reads text, not image pixels.

**Editable project in PNGs (opt-in):** **Settings → Export → Embed editable project in PNG
files** is off by default. When it is on, the editor's Save Image and quick capture's **Also
save to a file** write PNGs whose XMP metadata contains the source code, style, header,
annotations and alt text: the same payload as a share link. Anyone with the file can extract
that source code, wherever the image is posted. Clipboard copies, multi-size and carousel
exports, comparison boards, Recents, Services, App Intents and the CLI never embed it. The
project is left out, and the save confirmation says why, when the capture has redacted lines
or blur boxes, is a terminal capture, or the secret check finds anything; "continue anyway"
covers the image only. Dropping such a PNG on the editor asks whether to open it as an
editable project (one undo returns to the previous document) or use it as an image.

**Confidential clipboard exports (v1.3.0 and later):** enable **Settings → Export →
Clipboard → Mark clipboard exports as confidential**, or pass
`--copy --conceal-clipboard` to the CLI.
Vitrine's export actions then add the cooperative `org.nspasteboard.ConcealedType`
marker. Supporting clipboard managers can hide or exclude that content; other apps
can still read it. This does not erase existing history, automatically expire the
clipboard, or sanitize unredacted content. Native text-editor selection copies and
third-party share services follow their own clipboard behavior. The option is off
by default. See the [clipboard marker convention](https://nspasteboard.org/).

### Local by construction

The CLI renders code, terminal content, and local images only. It does not capture URLs,
call a hosted renderer, scan repositories for configuration, or require network, Screen
Recording, or Accessibility permissions. Local background images and `--image` inputs
are copied into invocation-scoped temporary storage and removed when the command exits;
watermark logos are read into memory only.

For the complete option catalog, aliases, bounds, examples, and workarounds, use the
[**Vitrine CLI documentation**](https://vitrineframe.app/cli). The installed binary
remains the final source of truth: `vitrine render --help` and `vitrine list all --json`
report exactly what that build accepts.

## Project layout

```
vitrine/
├── project.yml            # XcodeGen spec — source of truth for the Xcode project
├── Makefile               # bootstrap / project / build / test / gallery helpers
├── Vitrine/               # app source (see docs/ARCHITECTURE.md)
│   ├── App/               # @main, AppDelegate, main menu, window controllers
│   ├── MenuBar/           # helper coordination, AppKit popover + quick capture
│   ├── Onboarding/        # first-run quick-start
│   ├── Editor/            # code editor, lit stage, inspector, annotations
│   ├── Canvas/            # background editing controls
│   ├── Comparison/        # session-only comparison boards
│   ├── WebRendering/      # local URL/HTML snapshots (WebKit, on-device)
│   ├── SocialCards/       # social-card composition
│   ├── Export/            # ImageRenderer → capability-gated raster/PDF → clipboard / file / share
│   ├── Recents/           # capture history + gallery window
│   ├── Help/              # offline Help + What's New release notes
│   ├── Feedback/          # capture HUD, notifications, diagnostics bundle
│   ├── Settings/          # seven-pane Settings window, presets, custom themes
│   ├── Pro/               # open-core PRO gate: entitlements, StoreKit + license providers, Brand Kit, paywall
│   ├── DesignSystem/      # token layer (VitrineTokens) + shared chrome components
│   ├── AppIntents/        # Shortcuts / App Intents surface
│   ├── Updates/           # Sparkle auto-update integration (DMG channel)
│   ├── Services/          # macOS Services registration
│   ├── CLI/               # render core shared with the CLI target
│   ├── Models/, State/, Support/   # config, themes, persistence, logging
│   └── Resources/         # assets, Info.plist, entitlements, String Catalog
├── VitrineDomain/         # pure models, policies, terminal parsing, formatter, licensing
├── VitrineRendering/      # shared canvas, render pipeline, export, terminal renderer
├── VitrineCLI/            # the `vitrine` command-line renderer target
├── VitrineMenuBarHelper/  # sandbox-inheriting, paint-only status-item owner
├── Tests/                 # Swift Testing unit suite + golden/gallery fixtures
├── UITests/               # XCTest UI smokes + opt-in screenshot tour
├── DomainTests/, RenderingTests/, RepositoryTests/  # package and repository suites
├── scripts/               # build, release, coverage, and validation helpers
├── site/                  # Astro static website (semantic HTML + vanilla CSS/JS)
└── docs/                  # current product, architecture, privacy, and release docs
```

## Documentation

The repository keeps current product, architecture, privacy, and release documentation
in [`docs/`](docs/):

- [**CHANGELOG.md**](CHANGELOG.md) — the complete, versioned change history ([Keep a Changelog](https://keepachangelog.com)).
- [**docs/PROJECT.md**](docs/PROJECT.md) — vision, positioning, naming, distribution, risks.
- [**docs/FIRST-CAPTURE.md**](docs/FIRST-CAPTURE.md) — a first free image using only synthetic source.
- [**docs/AGENT-COOKBOOK.md**](docs/AGENT-COOKBOOK.md) — five checked local CLI workflows for external agents.
- [**docs/DOCUMENTATION-EXPORT.md**](docs/DOCUMENTATION-EXPORT.md) — documentation packages and content-bound alternative text.
- [**docs/CAPABILITIES.md**](docs/CAPABILITIES.md) — channel, Free/PRO, privacy, and release boundaries.
- [**docs/ARCHITECTURE.md**](docs/ARCHITECTURE.md) — menu-bar UX, user flow, modules, data model.
- [**docs/DESIGN-SYSTEM.md**](docs/DESIGN-SYSTEM.md) — semantic tokens, typography, surfaces, and accessibility rules.
- [**docs/TERMINAL.md**](docs/TERMINAL.md) — terminal capture workflows (`vgrab`, `vpane`, `vghostty`, `.cast` recordings, and `libghostty-vt` replay).
- [**docs/WEB-CAPTURE.md**](docs/WEB-CAPTURE.md) — local HTML and URL WebKit capture, responsive boards, and privacy boundaries.
- [**docs/skills/vgrab/SKILL.md**](docs/skills/vgrab/SKILL.md) — agent skill for capturing terminal output and TUIs cleanly with `vgrab`.
- [**docs/PRO.md**](docs/PRO.md) — the PRO subsystem: the open-core gate, per-build providers, Brand Kit, multi-size export, and automation.
- [**docs/ACTIVATION.md**](docs/ACTIVATION.md) — direct-download PRO activation runbook: keypair generation, build-time key injection, and the Polar product.
- [**docs/RENDERING.md**](docs/RENDERING.md) — how every supported input reaches the local render and export pipeline.
- [**docs/SCREEN-CAPTURE.md**](docs/SCREEN-CAPTURE.md) — why arbitrary screen/window capture is outside the product boundary.
- [**docs/LIVING-SNAPSHOTS.md**](docs/LIVING-SNAPSHOTS.md) — explicit session-only file refresh, conflict behavior, and privacy boundary.
- [**docs/WORKSPACE-RECIPES.md**](docs/WORKSPACE-RECIPES.md) — portable recipe schema, explicit CLI usage, local folder associations, and privacy boundaries.
- [**docs/COMPARISON-BOARDS.md**](docs/COMPARISON-BOARDS.md) — ordered Recents selection, board editing, export behavior, and session-only data ownership.
- [**docs/PERMISSIONS.md**](docs/PERMISSIONS.md) — every entitlement with its reason, user-facing behavior, and App Store impact by channel.
- [**docs/DESIGN-QA.md**](docs/DESIGN-QA.md) — the generated launch gallery and the design-QA process.
- [**docs/RELEASING.md**](docs/RELEASING.md) — signed/notarized candidate QA, manual immutable-release promotion, Homebrew, and Sparkle distribution.

## Status

**Feature descriptions in this README cover current source, including Unreleased changes.**
**v2.4.0 (build 44) remains the version identifier in source.** Public artifacts are published only
through the vetted release workflow; the [Releases page](https://github.com/johnny4young/vitrine/releases)
is the source of truth for the newest downloadable version. Everything under
[Features](#features) is driven by one design-token system
([`Vitrine/DesignSystem/`](Vitrine/DesignSystem)) in light and dark. The product is covered by a Swift Testing unit suite plus XCTest UI smokes. Pull-request
CI runs `Static checks (Linux)` plus tiered macOS jobs on macOS 26 Tahoe (unit/coverage
on Swift PRs, `VitrineRepository` on repository-contract PRs, and conditional macOS 15
Sequoia checks when floor-runtime fallbacks change); Release builds, performance budgets,
strict goldens, UI tests, and the strict visual tour run locally or via manual workflow
dispatch (see [docs/RELEASING.md](docs/RELEASING.md)).
The complete, versioned history lives in [CHANGELOG.md](CHANGELOG.md), and every release
also ships an in-app **What's New**.

Bumping the version in source does not publish an app. Homebrew, the Sparkle appcast,
and GitHub Release artifacts change through the separately authorized promotion of
qualified candidate bytes. The website deploys from main without waiting for a release,
so its feature descriptions are not proof of availability in a downloadable binary.
Anything added under **Unreleased** in the changelog belongs to a future build and is
not part of the v2.4.0 release line.

Two explicit product boundaries — no arbitrary screen/window capture and no dependency
on a hosted web-render service — are documented in
[docs/SCREEN-CAPTURE.md](docs/SCREEN-CAPTURE.md) and
[docs/RENDERING.md](docs/RENDERING.md).

## Contributing

Themes and language tweaks are especially welcome. See [CONTRIBUTING.md](CONTRIBUTING.md)
and the conventions in [AGENTS.md](AGENTS.md). Usage questions follow
[SUPPORT.md](SUPPORT.md), community participation follows
[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), and security issues go privately through
[SECURITY.md](SECURITY.md).

## License

[FSL-1.1-MIT](LICENSE) © 2026 johnny4young
