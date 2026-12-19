import Foundation

/// The bundled, offline release notes that back the "What's New" surface.
///
/// Notes live in the repo (here) rather than being fetched, so the whole feature
/// works with no network access: the same binary that ships a version also ships
/// the notes for it. Each entry is a short, human-readable summary of what changed
/// in one shipped version; the newest entry leads the list.
///
/// The version strings are dotted numeric identifiers that match the app's
/// `CFBundleShortVersionString` (the `MARKETING_VERSION` in `project.yml`). The
/// gate that decides whether "What's New" should appear compares the latest
/// bundled version against the last one the user has seen, using
/// `SemanticVersion`'s numeric ordering rather than string comparison, so `0.10.0`
/// correctly sorts after `0.9.0`.
struct ReleaseNote: Identifiable, Equatable {
    /// The shipped version this note describes (e.g. `"0.1.0"`).
    let version: String
    /// A one-line headline for the release.
    let headline: String
    /// The notable changes in this version, each a short user-facing sentence.
    let highlights: [String]
    /// The bold phrases What's New leads each highlight with, index-aligned with
    /// `highlights`. Empty on older notes, which the window no longer shows.
    private(set) var leads: [String] = []

    init(version: String, headline: String, highlights: [String]) {
        self.version = version
        self.headline = headline
        self.highlights = highlights
    }

    /// A note whose highlights each lead with a phrase, written as `lead: highlight`.
    init(version: String, headline: String, ledHighlights: KeyValuePairs<String, String>) {
        self.init(version: version, headline: headline, highlights: ledHighlights.map(\.value))
        leads = ledHighlights.map(\.key)
    }

    /// A stable identity for `ForEach`: a version ships its notes exactly once.
    var id: String { version }

    /// The version parsed for ordered comparison. A malformed string (not expected
    /// for a hand-authored note) sorts as the zero version so it can never mask a
    /// real, newer release in the gate.
    var semanticVersion: SemanticVersion { SemanticVersion(version) ?? .zero }
}

/// The single source of truth for Vitrine's bundled release notes.
///
/// Authoring a release adds an entry here (newest first) as part of the release
/// checklist in `docs/RELEASING.md`, keeping the notes versioned in the repo and
/// shipped inside the app. Nothing here touches the network.
enum ReleaseNotes {
    /// Every shipped version's notes, newest first.
    ///
    /// Keep this ordered with the most recent release at the top; `latest` and the
    /// "What's New" list both assume index `0` is newest.
    static let all: [ReleaseNote] = [
        ReleaseNote(
            version: "2.4.0",
            headline: "macOS 15 Sequoia, Solid or Glass, sharper Light Mode",
            ledHighlights: [
                "Runs on macOS 15 Sequoia.":
                    "Vitrine now supports macOS 15 Sequoia and later on Apple silicon, with "
                    + "automatic fallbacks for macOS 26-only capabilities like FoundationModels "
                    + "alt text and AVIF export.",
                "Solid or Glass surface appearance.":
                    "Choose translucent Glass or flat Solid chrome in Settings ▸ General across "
                    + "toolbars, inspectors, stage overlays, HUD panels, and export sheets, while "
                    + "honoring macOS Reduce Transparency and Increase Contrast.",
                "Sharper Light Mode contrast.":
                    "Refined Daylight and Increased Contrast surfaces, text wells, and borders "
                    + "across Settings, CustomThemeEditor, and the workspace recipe gallery for "
                    + "clearer legibility.",
                "Complete keyboard focus and VoiceOver.":
                    "Added keyboard focus rings across plain-styled controls in Settings, Recents, "
                    + "and Multi-size Export, fixed segmented picker focus, and completed "
                    + "VoiceOver labels, headers, and slider values.",
            ]),
        ReleaseNote(
            version: "2.3.0",
            headline: "Terminal video, on-device alt text, wider preflight",
            ledHighlights: [
                "Export .cast recordings as video.":
                    "Turn asciinema v2 and v3 terminal recordings into MP4 or GIF video from the "
                    + "editor or CLI, with automatic per-frame secret redaction.",
                "Draft alt text on device.":
                    "Generate concise image descriptions locally with on-device FoundationModels "
                    + "and a deterministic fallback, screened for secrets before and after "
                    + "drafting.",
                "Wider secret detection.":
                    "Secret scanning now recognizes more provider tokens (GitLab, npm, PyPI, "
                    + "Hugging Face, SendGrid, DigitalOcean, 1Password) and Slack, Discord, and "
                    + "Teams webhook URLs.",
                "Preflight across every surface.":
                    "Shortcuts, macOS Services, MCP, Recents, code steps, and .cast exports now "
                    + "check for unredacted secrets and personal data before content leaves your "
                    + "Mac.",
                "Perpetual PRO on Polar.":
                    "Direct-download PRO licenses now activate through Polar with perpetual "
                    + "ownership plus one year of included updates, and Vitrine adopts "
                    + "FSL-1.1-MIT.",
                "Smoother launch and privacy.":
                    "Reopening from Spotlight or Finder opens the editor, Web Snapshot sign-in "
                    + "honors first-use disclosure, Sparkle updates to 2.11.0, and Settings "
                    + "refreshes live.",
            ]),
        ReleaseNote(
            version: "2.2.0",
            headline: "Code steps as video, safer sharing, scene presenter",
            ledHighlights: [
                "Export steps as video.":
                    "Turn code steps into an MP4, a GIF, or one PNG per step, and drag each "
                    + "step's edge on the timeline to set how long it shows.",
                "Personal data check.":
                    "Before you copy, save, share, or export, Vitrine also flags email "
                    + "addresses, IP addresses, and card numbers, and lets you cover them with "
                    + "a bar, a blur, or the background's color.",
                "Present your scenes.":
                    "Step through a comparison board's scenes in a presenter window with a "
                    + "clock, a scene count, and a countdown to the next one.",
                "Mesh backgrounds.":
                    "Blend nine colors on a grid, or pick one of the five backgrounds Magic "
                    + "derives from your capture.",
                "Sharper diff reviews.":
                    "Pick hunks right on the preview, read pinned comments as cards beside "
                    + "the code, and see word marks on the lines that really changed.",
                "Magnifier beside the code.":
                    "The lens now sits next to the box it enlarges, so the code around it "
                    + "stays readable, and you can drag it anywhere.",
                "Recents at true shape.":
                    "Recents hangs each capture at its own proportions and shows how many it "
                    + "keeps and how much space they use.",
                "Preview from the menu bar.":
                    "The menu-bar panel can show the next capture before you open it, and "
                    + "recent captures drag straight into other apps.",
                "Alt text travels along.":
                    "Saved PNG, HEIC, and AVIF files carry the alternative text as their "
                    + "description, and Settings can add it to copied images too.",
            ]),
        ReleaseNote(
            version: "2.1.0",
            headline: "Sharper stage, Ghostty engine, richer presets",
            ledHighlights: [
                "A lit stage.":
                    "The editor places your capture inside a lit case with edge dimensions, a "
                    + "live caption with secret and alt-text checks, and true-shape destination "
                    + "miniatures.",
                "Real Ghostty terminal engine.":
                    "Terminal captures now run on libghostty-vt for true TUI fidelity, with "
                    + "one-shortcut Ghostty capture via vghostty, --clipboard-path, and direct "
                    + ".vt/.ansi file opening.",
                "Blur or grey other lines.":
                    "Other lines under a highlight can stay Normal, Dim, Blur out of focus, or "
                    + "turn Grey without syntax colors.",
                "Adaptive shadow.":
                    "Shadow can tint itself from the background color, gradient, or photo so "
                    + "cards keep a natural glow instead of turning grey.",
                "Hover presets and recipe diffs.":
                    "Presets sit at the top of the inspector with saved looks and folder "
                    + "recipes, live hover preview on the stage, and a recipe bar that shows "
                    + "each changed field.",
                "Cleaner split diffs.":
                    "Split diff cards drop redundant file headers and leading +/- markers "
                    + "inside cells while keeping tinting and word-level change marks.",
                "Pin breaks, crop one size.":
                    "Drag carousel filmstrip handles to pin slide breaks with short-slide "
                    + "warnings, and Option-drag a single platform card in Export Sizes to give "
                    + "it its own focal point.",
                "Import themes and system fonts.":
                    "Bring in Ghostty, iTerm2, and VS Code themes from Settings, pick any "
                    + "installed monospaced font, and enjoy true Bold and Italic bundled fonts.",
                "Built-in MCP and zero wakeups.":
                    "Run vitrine mcp over stdio for local AI coding agents, keep terminal RTF "
                    + "colors on paste, and rely on an event-driven menu-bar helper with zero "
                    + "idle polling.",
            ]),
        ReleaseNote(
            version: "2.0.0",
            headline: "Made for code review and storytelling",
            ledHighlights: [
                "Diffs made for review.":
                    "Show a diff side by side, mark the words that changed, fold hunks out of the "
                    + "image, and pin comments to lines with Shift-Command-M.",
                "Magnify and sketch.":
                    "Turn a box into a magnifier, switch an arrow between straight, curved and "
                    + "elbow, and give marks a hand-drawn stroke from the toolbar beside them.",
                "Code that moves.":
                    "Save the code as steps and switch between them: shared tokens glide, removed "
                    + "ones fade out and new ones fade in.",
                "Carousels that tell stories.":
                    "Preview the real slides before export, pick a LinkedIn, Instagram, X or Story "
                    + "size, and add captions plus cover and closing slides.",
                "Boards with scenes.":
                    "Comparison boards gain a Slider layout, theme variants and scenes you can "
                    + "export as PNGs or a PDF.",
                "Every size at once.":
                    "Export Sizes renders the capture at every selected platform size, with a "
                    + "focal point that keeps the important part in view.",
                "Canvas mode.":
                    "Shift-Command-F hides the code and inspector columns, and clicking a part of "
                    + "the preview opens the controls that style it.",
                "Secrets caught first.":
                    "Vitrine checks for likely secrets before you copy, save, share or export, and "
                    + "offers to redact the flagged lines.",
                "Now requires macOS 26.":
                    "Vitrine 2.0 requires macOS 26 Tahoe on Apple silicon. Vitrine 1.3.0 remains "
                    + "the release for macOS 15 Sequoia and Intel Macs.",
            ]),
        ReleaseNote(
            version: "1.3.0",
            headline: "Private by default, safer to automate",
            ledHighlights: [
                "Private history.":
                    "Capture history leaves out the lines you redacted, asks before keeping text "
                    + "that looks like a secret, and can be turned off without deleting what is "
                    + "already saved.",
                "No default hotkey.":
                    "New installations start without a global capture shortcut, so Vitrine claims "
                    + "no system-wide keys until you pick one. Shortcuts you already set are kept.",
                "Ready for your docs.":
                    "Export for Documentation saves a PNG with matching Markdown, HTML, and plain "
                    + "text, and the alt text you write travels with the image and its share "
                    + "links.",
                "Safer command line.":
                    "The command line refuses an output that would replace a source file, a recipe, "
                    + "or another output, even through a symbolic link or a difference in letter "
                    + "case, before it writes anything. Sending code to the editor with "
                    + "render --edit is free.",
                "Services menu fixed.":
                    "The Services menu command that turns selected code into an image now works; "
                    + "Vitrine registers it at launch.",
                "Truer terminal captures.":
                    "Terminal captures keep CJK characters and emoji whole, erase with the right "
                    + "background color, and keep the final screen of apps such as lazygit.",
                "Now in Spanish.":
                    "Settings, errors, and What's New now appear in Spanish for Spanish users, and "
                    + "controls respect Reduce Motion and keyboard navigation.",
                "Same macOS support.":
                    "Vitrine continues to require macOS 15 Sequoia or later and qualifies "
                    + "Tahoe, and direct downloads remain universal for Apple silicon and "
                    + "Intel.",
            ]),
        ReleaseNote(
            version: "1.2.3",
            headline: "An editor that keeps up",
            highlights: [
                "Typing in the editor is much lighter. Each keystroke used to re-measure the "
                    + "whole window and redraw the inspector beside it; now only the parts "
                    + "that show your text update.",
                "Dragging the padding or font-size slider updates the editor once per step "
                    + "instead of twice, and the code editor no longer reapplies its font to "
                    + "the whole document when nothing about the font changed.",
                "Going back across font sizes or themes you already tried reuses the "
                    + "highlighting Vitrine produced the first time.",
                "Launch no longer waits while Vitrine removes old window settings left by "
                    + "earlier versions.",
                "The signed app no longer contains the testing hooks used during development.",
                "Vitrine continues to require macOS 15 Sequoia or later and qualifies "
                    + "Tahoe, and direct downloads remain universal for Apple silicon and "
                    + "Intel.",
            ]),
        ReleaseNote(
            version: "1.2.2",
            headline: "Updates that arrive, and a faster editor",
            highlights: [
                "Vitrine now checks for updates on its own. Until this release it only "
                    + "checked when you opened Check for Updates yourself, so an install "
                    + "that never used that menu was never told a new version existed.",
                "Editing a large file keeps up with your typing. A 90 KB document used to "
                    + "re-highlight itself three times between keystrokes; now it does that "
                    + "work once.",
                "Large terminal captures render about twice as fast. Past 512 KB — a "
                    + "recorded session, not a screenshot — the text stays exact and "
                    + "readable but loses its colors, and the editor tells you so.",
                "Opening Vitrine with a photo background no longer stalls on the first "
                    + "frame while the image decodes.",
                "Web capture refuses a page's attempt to navigate somewhere that is not a "
                    + "web address, and recognizes private destinations written in the IPv6 "
                    + "forms that hide an internal address inside them.",
                "Vitrine continues to require macOS 15 Sequoia or later and qualifies "
                    + "Tahoe, and direct downloads remain universal for Apple silicon and "
                    + "Intel.",
            ]),
        ReleaseNote(
            version: "1.2.1",
            headline: "Safer rendering, stricter web capture",
            highlights: [
                "Extreme canvases and full-page web captures now stop before allocating "
                    + "unsafe bitmaps, with clear guidance instead of a blank result or crash.",
                "Copy, save, share, batch, social-card, comparison-board, CLI, and Shortcuts "
                    + "exports now report the same actionable render failures.",
                "Web snapshots block literal local and private subresources by default across "
                    + "images, styles, scripts, frames, and requests; loopback remains explicit.",
                "CodeQL and focused Address and Thread Sanitizer lanes add repeatable security "
                    + "and lifecycle evidence before a candidate can be promoted.",
                "Large code and image inputs now use bounded caches, metadata-first decoding, "
                    + "and explicit fallbacks that keep editing responsive.",
                "Living files, remote images, and closed editor windows now cancel and release "
                    + "their work through measured lifecycle paths.",
                "Shell and CLI setup now bounds startup-file reads, preserves existing files, "
                    + "and installs canonical command links for Apple silicon or Intel.",
                "Vitrine continues to require macOS 15 Sequoia or later and qualifies Tahoe "
                    + "while direct downloads remain universal for Apple silicon and Intel.",
            ]),
        ReleaseNote(
            version: "1.2.0",
            headline: "Safer inputs, stronger foundations",
            highlights: [
                "Basic vgrab terminal capture is free, and search handles multi-word "
                    + "Unicode queries consistently across commands, recents, themes, and fonts.",
                "Local source files, recipes, presets, and custom themes now use bounded "
                    + "reads, reject non-files, and fail safely if an input changes while loading.",
                "Cancelled image downloads stop cleanly instead of surfacing a late error after "
                    + "their editor has closed.",
                "Vitrine now requires macOS 15 Sequoia or later, remains qualified on Tahoe, "
                    + "and continues to ship universal Apple silicon and Intel downloads.",
                "Web captures, update packaging, memory lifecycle checks, and release evidence "
                    + "have stronger safeguards before the same candidate can reach users.",
            ]),
        ReleaseNote(
            version: "1.1.0",
            headline: "Faster capture, safer edges",
            highlights: [
                "Basic vgrab terminal capture is now free: copy one command's output "
                    + "or open it in Vitrine without a PRO license.",
                "Search now finds multiple words in any order across commands, recents, "
                    + "themes, and fonts, with consistent case and accent handling.",
                "Large image imports, stalled drops, and web captures now stop at explicit "
                    + "size or time limits instead of hanging or exhausting memory.",
                "Compact Sequoia and Tahoe displays keep Welcome and Recents controls "
                    + "reachable, and export choices follow the formats each Mac can write.",
                "Older builds that cannot install an update now offer a working download "
                    + "path, while newer builds continue updating in place.",
            ]),
        ReleaseNote(
            version: "1.0.1",
            headline: "Steadier everywhere it counts",
            highlights: [
                "Reopening an editor window now brings the whole document back, not "
                    + "just most of it, and two crashes on that path are fixed.",
                "Terminal captures are more faithful: a cleared screen stays cleared, "
                    + "control sequences your terminal hides stay hidden, and full-screen "
                    + "apps render the way they look.",
                "Shadow depth now travels with the rest of your style, so a saved preset "
                    + "or exported recipe looks the same when you come back to it.",
                "Batch exports never overwrite each other anymore, even when two source "
                    + "names differ only in capitalization.",
                "Vitrine cleans up after itself: dismissing a pinned snapshot frees its "
                    + "image, and per-window preference files no longer pile up on disk.",
            ]),
        ReleaseNote(
            version: "1.0.0",
            headline: "A complete local workflow, from source to story",
            highlights: [
                "Keep an explicitly opened source file connected to its editor window. "
                    + "Clean content refreshes after saves, while local edits always wait "
                    + "for your Reload or Keep choice.",
                "Export a portable workspace recipe, associate it locally with a folder, "
                    + "or pass it explicitly to the CLI so repeated captures keep one style "
                    + "without repository scanning or hidden configuration.",
                "Select two to four recent captures and turn them into a comparison board "
                    + "with editable captions, ordering, layouts, copy, save, and share.",
                "Learn the CLI through the new searchable English and Spanish guide, with "
                    + "practical Git, terminal, recipe, batch, redaction, and export examples.",
            ]),
        ReleaseNote(
            version: "0.25.5",
            headline: "More dependable exports and feedback",
            highlights: [
                "Copying a recent image or its source now confirms the result in both "
                    + "the menu-bar panel and the transient HUD, including a clear failure "
                    + "when the clipboard write does not succeed.",
                "Batch exports now report success only after every expected image is "
                    + "written, so partial output stays visible as a failure you can retry.",
                "A failed clipboard export no longer closes the editor, leaving your work "
                    + "open so you can retry or save it instead.",
            ]),
        ReleaseNote(
            version: "0.25.4",
            headline: "The menu-bar panel waits for you",
            highlights: [
                "The menu-bar panel now stays open while idle, giving you time to choose "
                    + "an action. It still closes naturally when you click elsewhere, "
                    + "change focus, press Escape, click the icon again, or choose an "
                    + "action that dismisses it."
            ]),
        ReleaseNote(
            version: "0.25.3",
            headline: "The menu-bar icon stays put",
            highlights: [
                "Fixes the icon vanishing from the menu bar while Vitrine kept "
                    + "running, which left the app reachable only by its hotkey. A small "
                    + "companion process now owns the icon so macOS cannot hide it; "
                    + "everything else — the panel, your settings, your recents — still "
                    + "lives in Vitrine itself.",
                "The editor's style inspector really does widen with the window now, "
                    + "and controls that do not fit wrap instead of running off its right "
                    + "edge.",
            ]),
        ReleaseNote(
            version: "0.25.2",
            headline: "Room to work in the editor",
            highlights: [
                "The editor's style inspector now widens with the window instead of "
                    + "staying one fixed width, so a larger display gives the theme and "
                    + "font pickers real room rather than only stretching the preview.",
                "Those pickers no longer look cut off: the fade that hints at more "
                    + "chips appears only when there really are more, and the last theme "
                    + "or font stays fully readable.",
            ]),
        ReleaseNote(
            version: "0.25.1",
            headline: "A copy no longer risks quitting the app",
            highlights: [
                "Fixes a crash where the \"Copied\" confirmation could bring the whole "
                    + "app down moments after copying an image. Whether it happened "
                    + "depended on which screen showed the confirmation, so it could look "
                    + "random — it is fixed for every screen."
            ]),
        ReleaseNote(
            version: "0.25.0",
            headline: "Sign in to capture, steadier menu bar",
            highlights: [
                "Capture pages behind a login: turn on \"Use my logged-in session\", "
                    + "sign in to the site in a real browser window, and the capture sees "
                    + "the signed-in page. The session is Vitrine's own — nothing is read "
                    + "from Safari or Chrome — and Settings can clear its saved website data.",
                "The menu-bar icon can no longer disappear and take the app with it: "
                    + "Vitrine now owns its status item, so a hidden icon never again "
                    + "quits the app at launch with no way back.",
                "Terminal captures of npm audit and other progress bars now show only "
                    + "the finished line — no more spinner frames mashed together.",
            ]),
        ReleaseNote(
            version: "0.24.0",
            headline: "Terminal context, sturdier releases",
            highlights: [
                "Share terminal output that explains itself: vgrab now adds the project, "
                    + "current Git branch when available, and exact command above the result. "
                    + "Use --no-context whenever the command or branch should stay private.",
                "Release builds now use checksum-verified tooling, carry a dependency "
                    + "inventory, and exercise a safer App Store archive path before shipping.",
            ]),
        ReleaseNote(
            version: "0.23.0",
            headline: "Precise annotations, local previews",
            highlights: [
                "Edit annotations faster: duplicate a selected mark, nudge it one point "
                    + "at a time with the arrow keys (ten with Shift), and send it to the "
                    + "front or back — all backed by a bounded, reliable undo history.",
                "Capture a local dev server (direct-download build): turn on the "
                    + "explicit, default-off setting to snapshot a page running on this Mac. "
                    + "Access stays limited to localhost and loopback — LAN, .local, and "
                    + "metadata addresses remain blocked, including on redirects.",
            ]),
        ReleaseNote(
            version: "0.22.0",
            headline: "Faster previews, safer sharing",
            highlights: [
                "Find and run editor actions from the new Command Palette: press ⌘K, "
                    + "type a few letters, and apply themes, change the preview, or export "
                    + "without leaving the keyboard.",
                "Copy a fully local share link that opens the same styled snapshot in "
                    + "Vitrine — no server or upload. The link contains the snapshot's code, "
                    + "so review it before sharing sensitive content.",
                "Secret redaction now works on images with on-device OCR, while faster "
                    + "bounded preview caches and stricter input validation keep editing "
                    + "responsive and predictable.",
            ]),
        ReleaseNote(
            version: "0.21.0",
            headline: "From snapshot to post",
            highlights: [
                "Carousel export (PRO): split a long snippet into numbered 4:5 slides "
                    + "for a LinkedIn or Instagram carousel — balanced pages, your style "
                    + "and brand mark on every slide.",
                "Post to X, LinkedIn, or Bluesky straight from the share sheet: the "
                    + "image is staged on the clipboard and the compose page opens — one "
                    + "paste from posting, nothing sent by Vitrine.",
                "A bigger annotation toolkit: spotlight dimming, a pixel-measure ruler, "
                    + "curved arrows, and emoji stickers — plus a pinned floating "
                    + "snapshot, on-device OCR, HEIC export, and asciinema import.",
            ]),
        ReleaseNote(
            version: "0.20.0",
            headline: "Beautify any image, not just code",
            highlights: [
                "Drop, paste, or quick-capture any screenshot and render it on your "
                    + "backgrounds, padding, and shadow — then frame it as a macOS window, a "
                    + "browser, or a MacBook / iPhone mockup.",
                "Auto frame chrome: the title bar samples the image's top edge and tints "
                    + "itself to match, so the frame blends into the shot. Browser and device "
                    + "frames are PRO.",
            ]),
        ReleaseNote(
            version: "0.19.0",
            headline: "Redact secrets before you share",
            highlights: [
                "One-click Redact secrets: Vitrine scans your capture for likely API keys, "
                    + "tokens, passwords, and private keys and blurs those lines for you — "
                    + "terminal output included.",
                "The blur is leak-proof: the copyable text that travels with the image hides "
                    + "the same lines, so a secret can't slip out through the sidecar or clipboard.",
            ]),
        ReleaseNote(
            version: "0.18.0",
            headline: "Editable annotations, tool shortcuts, and a usability pass",
            highlights: [
                "Text annotations are editable: pick the Text tool and type right on the "
                    + "canvas — double-click to edit, Return to commit. Switch tools fast with "
                    + "⌘1–⌘8.",
                "Web captures you can stop: a long multi-size URL capture now shows progress "
                    + "and a Cancel button, and a quick-captured URL starts on its own.",
                "Clearer settings: Brand Kit is its own pane, and the editor explains that its "
                    + "controls style this capture while Settings sets the default for new ones.",
            ]),
        ReleaseNote(
            version: "0.17.0",
            headline: "Wrap long lines, and a snappier preview",
            highlights: [
                "New \"Wrap long lines\": a long line now soft-wraps to a column width instead "
                    + "of making an extremely wide image. Toggle it in the editor inspector and "
                    + "drag the width — the preview reflows live; off by default.",
                "Snappier editing: the recents gallery and the terminal / social-card previews "
                    + "render from a cache, so the app stays smooth even on large captures.",
            ]),
        ReleaseNote(
            version: "0.16.1",
            headline: "Sharper responsive boards and safer downloads",
            highlights: [
                "The responsive board's viewport labels no longer truncate — each render is "
                    + "captioned with its name above its exact size, so a tall full-page "
                    + "capture reads cleanly instead of showing \"Deskt…\".",
                "Hardened remote background-image downloads: size-bounded streaming that "
                    + "tears the transfer down the moment the cap is hit, with private and "
                    + "redirected targets refused before the request is followed.",
            ]),
        ReleaseNote(
            version: "0.16.0",
            headline: "Web Snapshot & Social Card, refined",
            highlights: [
                "The Web Snapshot and Social Card windows were redesigned to match the "
                    + "editor — cleaner inspectors, branded empty states, and a centered "
                    + "preview.",
                "Capture a webpage at several viewports at once — social, desktop, Full HD, "
                    + "mobile — composed into a shareable responsive board. New Web Snapshot "
                    + "and New Social Card are now in the menu-bar icon panel too.",
                "Fixed the Get Vitrine PRO purchase link after the store moved.",
            ]),
        ReleaseNote(
            version: "0.15.0",
            headline: "Sharper terminal captures — emoji, CJK, exact width",
            highlights: [
                "Full-screen terminal captures now handle wide characters: CJK text and "
                    + "emoji line up correctly instead of drifting, so an htop or a 你好 / 🚀 "
                    + "dashboard reconstructs cleanly.",
                "vgrab -w <cols> now pins the exact reconstruction width, so wide output "
                    + "like git log --graph wraps just as it did in your terminal.",
                "In-place line edits — shell autosuggestion and the like — reconstruct "
                    + "faithfully, with wide characters kept whole.",
            ]),
        ReleaseNote(
            version: "0.14.0",
            headline: "Capture full-screen terminal apps",
            highlights: [
                "Vitrine now turns full-screen terminal apps — htop, vim, lazygit, k9s, "
                    + "less — into images, not just scrolling output. It reconstructs the "
                    + "program's final screen, colors and all, in your theme.",
                "It's automatic: vgrab htop captures the dashboard, while a plain git log "
                    + "or test run still renders as the full scrolling transcript.",
            ]),
        ReleaseNote(
            version: "0.13.0",
            headline: "A lighter terminal integration",
            highlights: [
                "The vitrine shell integration is now a single vgrab function — it no "
                    + "longer runs a background recorder or re-execs your shell, so it has "
                    + "no effect on your terminal's performance.",
                "To capture a command you already ran, recall it (↑ or !!) and prepend "
                    + "vgrab — for example, vgrab !!.",
            ]),
        ReleaseNote(
            version: "0.12.0",
            headline: "Terminal capture, now in any shell",
            highlights: [
                "Set up the shell helpers in one click from Settings ▸ General ▸ Shell "
                    + "integration — no more editing a dotfile by hand. Works with zsh, bash, "
                    + "and fish.",
                "vgrab and vlast now work in bash and fish, not just zsh, so the last command "
                    + "you ran is one keystroke from a beautiful image in any shell.",
                "Terminal images show Powerline separators and prompt icons from tools like "
                    + "starship and eza --icons, using a Nerd Font you already have installed.",
                "vgrab --edit, vlast --edit, and vitrine render --edit open the capture in the "
                    + "editor so you can restyle and annotate before sharing.",
                "Terminal hyperlinks render as styled links, and an optional plain-text sidecar "
                    + "keeps the words selectable right next to the image.",
            ]),
        ReleaseNote(
            version: "0.11.0",
            headline: "Turn terminal output into beautiful images",
            highlights: [
                "Paste colored terminal output — git, test runners, build logs — and "
                    + "Vitrine renders the ANSI colors and styles (bold, italic, underline, "
                    + "strikethrough) as a clean terminal image.",
                "The terminal card follows your theme: a light theme renders on a light "
                    + "card, and Dracula and Nord use their own signature palettes.",
                "Set up the shell helpers once with vitrine shell-init: vgrab copies an "
                    + "image of a command's colored output, and vlast shares the last command "
                    + "you ran — without re-running it.",
            ]),
        ReleaseNote(
            version: "0.10.0",
            headline: "Your accent, free brand placement, and polish",
            highlights: [
                "Vitrine's controls now follow your macOS accent color. On the default "
                    + "Multicolor, they keep Vitrine's signature accent.",
                "Brand Kit gains a Free placement: drag your mark anywhere on the image — in "
                    + "the editor or the Style preview.",
                "Annotations and highlighted lines now reset when you load new code (paste, "
                    + "drop, or quick capture), so old marks never strand over new content; a "
                    + "mid-edit paste keeps them.",
                "The menu-bar icon is the Vitrine logo now, with a tooltip on hover, and the "
                    + "Settings buttons and website got a cleaner, more legible pass.",
            ]),
        ReleaseNote(
            version: "0.9.0",
            headline: "Vitrine PRO, now available",
            highlights: [
                "You can buy Vitrine PRO now: the paywall and the website both link to a secure "
                    + "checkout, and the license key you get by email activates PRO — verified "
                    + "offline after the first check.",
                "Early-bird pricing: $19.99 through 2026 (regular price $25). One-time, not a "
                    + "subscription.",
                "PRO unlocks Brand Kit watermarks, multi-size one-pass export, and automation "
                    + "(the vitrine CLI, Shortcuts, and folder batch). The free tier loses nothing.",
            ]),
        ReleaseNote(
            version: "0.8.1",
            headline: "Vitrine PRO is here",
            highlights: [
                "Vitrine PRO unlocks Brand Kit watermarks on every export, multi-size "
                    + "one-pass export, and automation (the vitrine CLI, Shortcuts, and "
                    + "folder batch).",
                "Activate a one-time license key in the paywall — it's verified offline after "
                    + "the first check, so PRO keeps working with no network.",
                "The free tier loses nothing: no watermark, no resolution cap, no nags.",
            ]),
        ReleaseNote(
            version: "0.8.0",
            headline: "Web boards, and a faster Vitrine",
            highlights: [
                "Capture a page at several viewport sizes at once and Vitrine lays them out "
                    + "into one shareable responsive board (direct-download build).",
                "Copy a URL and Vitrine offers to open Web Snapshot prefilled with it, so a "
                    + "link becomes an image in two clicks.",
                "Faster across the board: quicker syntax highlighting, lighter exports, and a "
                    + "lighter Web Snapshot filmstrip.",
                "Menu-bar recents are now proper buttons for VoiceOver and the keyboard, the "
                    + "accent color resets to its default, and the What's New layout is tidier.",
                "Vitrine PRO is on the way: Brand Kit watermarks, multi-size one-pass export, "
                    + "and automation (the vitrine CLI, Shortcuts, and folder batch).",
            ]),
        ReleaseNote(
            version: "0.7.0",
            headline: "Annotate your screenshots",
            highlights: [
                "Mark up a snapshot from a new toolbar — arrows, lines, rectangles, text, "
                    + "a highlighter, blur boxes, and numbered counters — drawn right on the preview.",
                "Pick a tool and drag to draw, move and resize with handles, restyle the "
                    + "color and size, and undo or redo with ⌘Z.",
                "Two new export shapes — an Instagram Story (1080×1920) and a GitHub README "
                    + "banner — plus a View ▸ Theme quick menu and searchable theme and font pickers.",
                "Focus mode dims the lines outside your highlight, diff coloring paints + and − "
                    + "lines (automatic for the Diff language), and you can add a window title and "
                    + "tune corner radius and shadow.",
                "Drop an image background straight from a URL, and the editor now closes itself "
                    + "after you copy (with a Settings toggle).",
            ]),
        ReleaseNote(
            version: "0.6.0",
            headline: "Social cards and web snapshots",
            highlights: [
                "Compose a 1200×630 social card from your code — pick a template, "
                    + "theme, and background, then copy, save, or share it.",
                "Render pasted HTML to an image locally in the new Web Snapshot "
                    + "window — fully on your Mac, with no network.",
                "On the direct-download build, capture a webpage to an image: "
                    + "Vitrine loads it locally in WebKit, with a privacy disclosure first.",
            ]),
        ReleaseNote(
            version: "0.5.0",
            headline: "The command line, included",
            highlights: [
                "The vitrine command-line renderer now ships inside the app — "
                    + "Homebrew installs put it on your PATH automatically.",
                "Installed from the DMG? Settings ▸ General ▸ Command-line tool "
                    + "links the command for you.",
                "vitrine render input.swift --out image.png — output "
                    + "pixel-identical to the app, fully offline.",
            ]),
        ReleaseNote(
            version: "0.4.0",
            headline: "A fresh new look",
            highlights: [
                "Vitrine is redesigned end to end: the editor, Settings, Welcome, and "
                    + "the menu-bar panel now share one design language, light and dark.",
                "The editor preview floats in ambient light cast by your background "
                    + "and always scales to fit the window.",
                "Settings is a sidebar window with a pinned live preview and chip "
                    + "pickers for themes, fonts, and backgrounds.",
                "The menu-bar panel shows your recent captures with thumbnails — "
                    + "reopen one, or copy its image again, in a click.",
                "The Welcome tour now renders a real sample card you can restyle "
                    + "before your first capture.",
            ]),
        ReleaseNote(
            version: "0.3.0",
            headline: "Smarter windows, smarter paste",
            highlights: [
                "New and restored editor windows now size themselves to fit the screen, "
                    + "so nothing opens half off a smaller display.",
                "Pasted code is re-indented by structure, so snippets copied from deep "
                    + "nesting land clean.",
                "The Welcome tour and version-aware What's New now greet you on regular "
                    + "launches, not just from the Help menu.",
                "The main menu is fully localized, matching the rest of the app in Spanish.",
                "Pasted-HTML snapshots no longer load remote resources, keeping every "
                    + "render fully local.",
            ]),
        ReleaseNote(
            version: "0.1.0",
            headline: "Welcome to Vitrine",
            highlights: [
                "Turn copied code into a beautiful image from the menu bar with a global hotkey.",
                "A focused editor with curated themes, developer fonts, and adjustable padding, "
                    + "corner radius, window chrome, and line numbers.",
                "Destination and style presets, plus custom solid, gradient, and image backgrounds.",
                "Copy or save as PNG or PDF — with rich-text and data-URI copy options.",
                "Private by design: rendering is fully local, with no account, no network, and no "
                    + "screen-recording or Accessibility permission.",
            ]),
    ]

    /// The newest bundled release note, or `nil` if none are bundled. Callers gate
    /// on this being present, so an empty catalog simply never shows "What's New".
    static var latest: ReleaseNote? { all.first }

    /// The version string of the newest bundled note, used as the value to persist
    /// once the user has seen "What's New" for this version.
    static var latestVersion: String? { latest?.version }

    /// Decides whether the version-gated "What's New" should be presented.
    ///
    /// It appears only when the newest bundled notes are strictly newer than the
    /// version the user last saw. The rules, in order:
    ///
    /// - With no bundled notes, there is nothing to show.
    /// - On a clean first run (`lastSeenVersion == nil`), it does **not** appear:
    ///   onboarding owns the first-run experience, so a brand-new user is
    ///   never shown both. The current version is instead recorded as already seen
    ///   by the launch path so the *next* upgrade is what surfaces notes.
    /// - Otherwise it appears exactly when `latest > lastSeen`, and never for the
    ///   same or an older last-seen version (so it shows at most once per upgrade).
    ///
    /// This is a pure function of its inputs so the gate is trivial to unit-test
    /// without a running app or any persistence.
    static func shouldPresent(latest: ReleaseNote?, lastSeenVersion: String?) -> Bool {
        guard let latest else { return false }
        // First run: onboarding owns it; never show What's New on a clean install.
        guard let lastSeenVersion else { return false }
        // An unparseable persisted value is treated as "nothing meaningful seen
        // yet" — but since we already passed the first-run guard, fall back to the
        // zero version so a real, newer bundled version still surfaces once.
        let seen = SemanticVersion(lastSeenVersion) ?? .zero
        return latest.semanticVersion > seen
    }
}

/// A minimal, dependency-free semantic-version value for *ordering* version
/// strings.
///
/// It parses a dotted numeric string (`"1.2.3"`, `"0.10"`, `"2"`) into its numeric
/// components and compares them component-by-component, so `"0.10.0"` sorts after
/// `"0.9.0"` where a plain string comparison would get it wrong. Missing trailing
/// components are treated as zero (`"1.2" == "1.2.0"`). A pre-release/build suffix
/// (anything after `-` or `+`) is ignored for ordering, matching the intent of
/// "is this build newer than what the user last saw".
///
/// This is intentionally tiny and total: any unparseable component makes the whole
/// parse fail (returning `nil`), and callers substitute `.zero`, so the gate can
/// never trap on a hand-edited or corrupt persisted value.
struct SemanticVersion: Comparable, Equatable {
    /// The numeric components, most-significant first (e.g. `[1, 2, 3]`).
    let components: [Int]

    /// The zero version (`0.0.0`), used as a safe floor for unparseable input.
    static let zero = SemanticVersion(components: [0])

    /// Parses a dotted numeric version, ignoring any `-`/`+` suffix. Returns `nil`
    /// for an empty string or a non-numeric component so callers can fall back.
    init?(_ string: String) {
        // Drop a SemVer pre-release/build suffix; only the numeric core orders.
        let core = string.prefix { $0 != "-" && $0 != "+" }
        let trimmed = core.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var parsed: [Int] = []
        for part in trimmed.split(separator: ".", omittingEmptySubsequences: false) {
            guard let value = Int(part), value >= 0 else { return nil }
            parsed.append(value)
        }
        guard !parsed.isEmpty else { return nil }
        components = parsed
    }

    private init(components: [Int]) {
        self.components = components
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let width = max(lhs.components.count, rhs.components.count)
        for index in 0..<width {
            // Treat a missing trailing component as zero, so "1.2" == "1.2.0".
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}
