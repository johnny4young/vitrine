import AppKit
import VitrineDomain

/// Everything that defines the final image. This is the single source of truth
/// shared by the editor preview, the quick-capture path, and the exporter.
public struct SnapshotConfig: Equatable {
    public init() {}

    /// Creates a snapshot from source text while retaining every presentation default.
    /// This focused initializer keeps call sites concise without exposing the full model as
    /// one fragile, ever-growing memberwise initializer across the rendering-module boundary.
    public init(code: String, language: Language) {
        self.code = code
        self.language = language
    }

    public var code: String = ""
    public var language: Language = .swift
    public var theme: Theme = .oneDark
    public var fontName: String = "JetBrains Mono"
    public var fontSize: Double = 14

    /// Render programming ligatures (e.g. `->`, `=>`, `!=`) for ligature-capable
    /// fonts such as Fira Code or JetBrains Mono. Off by default so the
    /// signature look shows discrete glyphs; flipping it on is purely a glyph-level
    /// change and never reflows the code.
    public var fontLigatures: Bool = false
    public var padding: Double = 32
    /// `.balanced` reads `padding` as the visible margin; `.manual` keeps the geometric one.
    public var paddingMode: PaddingMode = .manual

    /// The on/off view of `paddingMode` that the Balance switches bind to.
    public var balancesPadding: Bool {
        get { paddingMode == .balanced }
        set {
            guard !locksPaddingMode else { return }
            paddingMode = newValue ? .balanced : .manual
        }
    }

    /// Blur boxes sit at canvas coordinates, and a new mode resizes the canvas and moves the
    /// card, so it would slide them off the code they hide.
    public var locksPaddingMode: Bool { annotations.contains { $0.kind == .blur } }
    public var background: BackgroundStyle = .gradient(.aurora)
    public var showChrome: Bool = true

    /// Optional text shown centered in the window-chrome bar (e.g. `ContentView.swift`),
    /// like ray.so / Snappify. Empty by default, so the default chrome (dots only) and
    /// every golden render are unchanged until the user types a title.
    public var windowTitle: String = ""

    public var showShadow: Bool = true
    // Defaults mirror the brand tokens `Brand.Radius.card` (8) and
    // `Brand.Shadow.elevated.radius` (20); kept as literals so the model carries no
    // dependency on the SwiftUI design-token layer (VitrineCore prerequisite).
    public var cornerRadius: Double = 8
    public var shadowRadius: Double = Self.defaultShadowRadius
    /// Named so persistence surfaces (`StyleSnapshot`'s pre-field decode fallback) can
    /// reference the same value the property initializes to.
    public static let defaultShadowRadius: Double = 20
    /// Tints the shadow from the background instead of black; see `ShadowMode.adaptive`.
    public var adaptiveShadow: Bool = false

    /// Draw a line-number gutter beside the code, in both preview and export.
    /// Off by default so the signature look is unchanged.
    public var showLineNumbers: Bool = false

    /// The number drawn on the first gutter row, so a slice of a longer document keeps its
    /// numbering. Invocation-only: set per carousel slide and never persisted, and 1
    /// leaves every other render unchanged.
    public var firstLineNumber: Int = 1

    /// Selected 1-based, inclusive line ranges to highlight, e.g. `[3...3, 7...9]`.
    /// Empty by default (no highlight). Kept normalized (sorted, merged)
    /// by the settings control via `LineHighlight`, but the renderer tolerates any
    /// ordering.
    public var highlightedLineRanges: [ClosedRange<Int>] = []

    /// 1-based, inclusive line ranges to redact — e.g. secret keys found by
    /// `SecretScanner` and applied via the editor's "Redact secrets" action. Empty by
    /// default (no redaction); replaced with neutral content before rendering and
    /// exporting text. Content-bound, so a new capture clears it (see `clearContentMarks`).
    public var redactedLineRanges: [ClosedRange<Int>] = []

    /// How redacted rows are covered. A preference rather than content, so it outlives
    /// the redactions it draws.
    public var redactionCover: RedactionCover = .default

    /// How the lines outside the highlight are drawn so the highlighted ones stand out.
    /// Normal by default; see `effectiveOtherLines` for what renders.
    public var otherLines: OtherLinesMode = .normal

    /// `otherLines` as it renders: without a visible highlight (none, or all cropped away)
    /// every line is the subject.
    public var effectiveOtherLines: OtherLinesMode {
        activeTerminalCrop.localRanges(highlightedLineRanges).isEmpty ? .normal : otherLines
    }

    /// Paint added (`+`) lines green and removed (`-`) lines red, GitHub-style, for
    /// diffs. Off by default so the default render is unchanged; when on it switches
    /// to the row layout to band each changed line.
    public var diffDecorations: Bool = false

    /// Draw the file path and added/removed counts above a diff. Off by default.
    public var showDiffStats: Bool = false

    /// Unchanged lines to keep around each change in a diff, or `nil` to show them all
    /// (the default). The fold is visual: sidecars and links carry the full patch, which
    /// would no longer apply with lines removed.
    public var diffContextLines: Int?

    /// Lay a diff out in one column (the default) or with old and new side by side.
    public var diffView: DiffViewMode = .unified

    /// Tint the words that changed inside paired removed and added lines. Off by default.
    public var diffWordMarks: Bool = false

    /// The 1-based hunks a diff shows; the others fold to one row of counts. `nil` shows
    /// every hunk (the default). Positions, not header text, so a refreshed patch whose line
    /// numbers shifted keeps its choice. Bound to one patch, so it is never a style default.
    /// The fold is visual: text riders and links carry the full patch.
    public var diffHunks: [Int]?

    /// What a diff's gutter numbers when line numbers are on. Patch rows by default.
    public var diffLineNumbers: DiffLineNumbers = .rows

    /// The CLI range or staged set this diff came from, for the inspector's Refresh. Bound to
    /// one patch and never drawn, so it is not a style and images never show it.
    public var diffSource: DiffSource?

    /// Freeform marks drawn over the snapshot — arrows, text callouts, and
    /// blur/redaction boxes. Empty by default, so the default render and
    /// every golden are unchanged until the user adds one. Stored in normalized
    /// canvas coordinates so a mark maps identically across every canvas size.
    public var annotations: [Annotation] = []

    /// Optional header context — filename, title, caption, and a language badge.
    /// Empty by default, so the header is omitted and the signature look
    /// is unchanged until the user adds context.
    public var metadata = SnapshotMetadata()

    /// Semantic description of this content, not a visible header or persisted style.
    public var altText: SnapshotAltText?

    /// An optional brand watermark composited onto the exported image — the PRO
    /// Brand Kit. `nil` by default, so the default render and every golden
    /// are byte-for-byte unchanged; the canvas only adds the overlay when a
    /// watermark is present. It is *derived* presentation, never part of the saved
    /// style: it is resolved from the app-global brand kit at the export/preview
    /// seam (`AppSettings.exportConfig`) and is never persisted into the document or
    /// fed to the golden suite, exactly like `annotations` leaves the default path
    /// untouched.
    public var watermark: Watermark?

    /// Where this image sits in a multi-slide export. Derived per slide at the export
    /// seam and never persisted, so `nil` keeps every other render unchanged.
    public var slideCue: SlideCue?

    /// The background drawn behind a canvas rendered transparent (a cropped size, a
    /// captioned slide), so an adaptive shadow still takes its color. Invocation-only.
    public var shadowBackdrop: BackgroundStyle?

    /// Set by the editor's stage only: every hunk stays drawn, one the pick leaves out faded
    /// instead of folded to its counts, and each hunk header reports its frame for the stage's
    /// include checkbox. Invocation-only, so an export always folds.
    public var picksDiffHunksInPlace = false

    /// What an overflowing fixed frame keeps in view, normalized over the padded content.
    public var focalPoint: CGPoint?

    /// A destination's own focal point, by preset id. Sizes without one use `focalPoint`.
    public var presetFocalPoints: [String: CGPoint] = [:]

    /// The "beautify any image" content: when set, the canvas renders this image —
    /// wrapped in `imageFrame` — as the card body instead of code, on the same
    /// background / padding / shadow. Stored *by reference* (a file in the app container,
    /// resolved through `foregroundImageStore`), mirroring image backgrounds, so the
    /// config stays small, `Equatable`, and deterministic. `nil` on the default path, so
    /// the code render and every golden are byte-for-byte unchanged.
    public var foregroundImage: ImageReference?

    /// The frame drawn around `foregroundImage` — none, a macOS window, a browser window,
    /// or a device mockup (MacBook / iPhone). Inert unless `foregroundImage` is set; `.none`
    /// by default. Everything past the macOS window is PRO.
    public var imageFrame: ImageFrame = .none

    /// Chrome tint for the image frame (window/browser bars, device body tint). `.auto` by
    /// default — the bar is sampled from the image's top edge so it blends in; inert for `.none`.
    public var imageFrameAppearance: FrameAppearance = .auto

    /// An explicit width (columns) to reconstruct `.terminal` output at, or `nil` to
    /// infer it from the captured stream. Set only by `vitrine render
    /// --terminal-width` (which `vgrab -w` passes), so a known-width capture wraps
    /// exactly as it did live. Invocation-only: it is not a persisted document style and
    /// stays `nil` on the default path, so non-terminal renders and the goldens are
    /// untouched.
    public var terminalColumns: Int?

    /// Which colors `.terminal` output uses. Persisted style, like the theme.
    public var terminalPalette: TerminalPaletteMode = .theme

    /// The cursor drawn on `.terminal` output. Only images and rich text carry it; the plain
    /// text a capture exports is the output alone.
    public var terminalCursor: TerminalCursorStyle = .hidden

    /// The part of a `.terminal` capture's final screen its image and text keep. Content-bound
    /// like redactions, whose rows keep numbering the whole screen.
    public var terminalCrop = TerminalCrop()

    /// The crop a render applies: only terminal text has a screen to crop.
    public var activeTerminalCrop: TerminalCrop {
        language == .terminal && !usesImageContent ? terminalCrop : TerminalCrop()
    }

    /// Soft-wrap long code lines at this column count, or `nil` to let a line run as wide
    /// as it needs (the default). Unlike `terminalColumns`, this is a persisted document
    /// style the user toggles in the Style pane: when set, the card is sized to the wrap
    /// width and long lines wrap (the gutter path hangs the continuation under the code
    /// column). `nil` on the default path keeps the single-`Text`, size-to-content render
    /// byte-for-byte unchanged, so the goldens are untouched.
    public var wrapColumns: Int?

    /// Earlier and later states of the code, in order, which the editor's stage animates
    /// between. Content-bound like redactions, and never drawn by an export.
    public var codeSteps: [String] = []
    /// The step the editor text was loaded from, which a step change saves edits back into.
    public var activeCodeStep: Int?
    /// How long each step holds in a video of the steps, by index. A missing entry holds
    /// for `CodeStepTimeline.defaultHold`.
    public var codeStepDurations: [Double] = []

    /// Document lines that open a carousel slide because the user moved a break there.
    /// Content-bound like redactions, and never drawn by a single-image export.
    public var carouselBreaks: [Int] = []

    /// Whether soft-wrap is on — the single source of truth for the optional→Bool mapping
    /// shared by the wrap toggle's binding and the wrap-width control's visibility, so the
    /// two can never drift if "off" stops meaning `nil`.
    public var wrapsLongLines: Bool { wrapColumns != nil }

    /// Whether a shadow shows: on, with some depth. Turning it back on restores its mode.
    public var drawsShadow: Bool {
        get { shadowMode != .off }
        set { shadowMode = newValue ? .shown(adaptive: adaptiveShadow) : .off }
    }

    /// The shadow as the Shadow picker shows it. Off keeps the depth and the tint, so turning
    /// the shadow back on restores both.
    public var shadowMode: ShadowMode {
        get { ShadowMode(showShadow: showShadow, radius: shadowRadius, adaptive: adaptiveShadow) }
        set {
            showShadow = newValue != .off
            guard newValue != .off else { return }
            adaptiveShadow = newValue == .adaptive
            if shadowRadius <= 0 { shadowRadius = Self.defaultShadowRadius }
        }
    }

    /// Whether the canvas renders a beautified image (the "beautify any image" path)
    /// instead of code. When true, the code-only controls (theme, fonts, line marks)
    /// don't apply and the canvas draws the framed image as the card body.
    public var usesImageContent: Bool { foregroundImage != nil }

    /// Whether export/copy/share commands have something visible to render. A beautified
    /// foreground image is renderable even when the code editor is empty.
    public var hasRenderableContent: Bool { usesImageContent || !code.isEmpty }

    /// Whether the row-by-row code layout (gutter, highlight bands, and/or diff
    /// bands) is active. When none of these are on, the canvas keeps drawing the code
    /// as a single `Text`, so the default render is byte-for-byte unchanged.
    public var usesLineRows: Bool {
        showLineNumbers || !highlightedLineRanges.isEmpty || !redactedLineRanges.isEmpty
            || diffDecorations
            || (diffOptionsApply && (diffContextLines != nil || diffHunks != nil))
            || !diffHunkHeaders.isEmpty || diffOmitsFileHeaders || diffUsesSplitView
            || diffUsesWordMarks || !diffCommentSlots.isEmpty
    }

    /// The file numbering the gutter draws, when it draws one for a diff.
    public var diffFileNumbering: DiffLineNumbers? {
        guard diffOptionsApply, showLineNumbers, diffLineNumbers != .rows else { return nil }
        return diffLineNumbers
    }

    /// The picked hunks that exist among `count`, or `nil` when that leaves every hunk or
    /// none: a stale pick never folds the whole diff.
    public func diffShownHunks(count: Int) -> [Int]? {
        guard let diffHunks, count > 0 else { return nil }
        let shown = diffHunks.filter { (1...count).contains($0) }
        return shown.isEmpty || shown.count == count ? nil : shown
    }

    /// The diff rows to draw after the context and hunk folds and without the file headers the
    /// stats header repeats, or `nil` for every row.
    public func diffDisplayRows(of diff: DiffDocument) -> [DiffDisplayRow]? {
        let hunks =
            diffHunks == nil || picksDiffHunksInPlace ? [] : DiffLayoutCache.shared.hunks(in: code)
        let shown = diffShownHunks(count: hunks.count)
        let omitted =
            diffOptionsApply && showDiffStats
            ? diff.omittedFileHeaderRows(redacting: redactions) : []
        guard diffContextLines != nil || shown != nil || !omitted.isEmpty else { return nil }
        var rows =
            diffContextLines.map {
                diff.displayRows(contextLines: $0, keeping: highlightedLineRanges)
            } ?? diff.rowKinds.indices.map { .line($0 + 1) }
        if !omitted.isEmpty {
            rows.removeAll { if case .line(let row) = $0 { omitted.contains(row) } else { false } }
        }
        return shown.map { diff.foldingHunks(rows, keeping: $0, hunks: hunks) } ?? rows
    }

    /// Whether a single-file diff's `diff --git` / `index` / `---` / `+++` rows give way to the
    /// stats header, which already names the file.
    var diffOmitsFileHeaders: Bool {
        diffOptionsApply && showDiffStats && !code.isEmpty
            && !DiffLayoutCache.shared.document(for: code)
                .omittedFileHeaderRows(redacting: redactions).isEmpty
    }

    private var redactions: [ClosedRange<Int>] { LineHighlight.normalize(redactedLineRanges) }

    /// The rows of each hunk the pick leaves out, drawn faded while the editor keeps them in
    /// view. Empty for an export, which folds them instead.
    public var diffFadedRows: IndexSet {
        guard diffHunks != nil, let hunks = stagePickedHunks,
            let shown = diffShownHunks(count: hunks.count)
        else { return [] }
        var rows = IndexSet()
        for (_, hunk) in hunks.leftOut(keeping: shown) { rows.insert(integersIn: hunk.rows) }
        return rows
    }

    /// The hunks the stage picks from, or `nil` outside the editor's stage.
    private var stagePickedHunks: [DiffHunk]? {
        guard picksDiffHunksInPlace, diffOptionsApply, !code.isEmpty else { return nil }
        return DiffLayoutCache.shared.hunks(in: code)
    }

    /// Each hunk's 1-based position by its header's row, when the editor lays an include
    /// checkbox over the headers. A diff with one hunk has nothing to pick.
    public var diffHunkHeaders: [Int: Int] {
        guard let hunks = stagePickedHunks, hunks.count > 1 else { return [:] }
        return Dictionary(
            uniqueKeysWithValues: hunks.enumerated().map { ($1.rows.lowerBound, $0 + 1) })
    }

    public var diffUsesSplitView: Bool { diffOptionsApply && diffView == .split }

    public var diffUsesWordMarks: Bool { diffOptionsApply && diffWordMarks }

    /// Whether the stats header and context fold apply. Diff bands alone do not qualify:
    /// they outlive a diff session, and a fold on other code would drop the user's rows.
    public var diffOptionsApply: Bool { !usesImageContent && language == .diff }

    /// Blur boxes are placed relative to the canvas, so the controls that resize a diff lock
    /// while one exists and the box stays on the text it covers.
    public var diffLayoutIsLocked: Bool { annotations.contains { $0.kind == .blur } }

    /// The parsed diff, only when an option on the canvas needs it.
    public var diffDocument: DiffDocument? {
        guard diffOptionsApply,
            showDiffStats || diffContextLines != nil || diffView == .split || diffWordMarks
                || diffHunks != nil || diffFileNumbering != nil
        else { return nil }
        return DiffLayoutCache.shared.document(for: code)
    }

    /// The neutral replacement used anywhere a redacted line would otherwise expose
    /// the original source through copyable text representations.
    public static let redactedLinePlaceholder = "[redacted]"

    /// The plain, copyable text that travels with the rendered image (the clipboard
    /// text rider and the `--text-sidecar` / multi-size `.txt`): terminal output is
    /// reduced to its visible lines with the ANSI escape codes stripped so it matches
    /// the image, while other languages are the source verbatim. Redacted rows are
    /// replaced with a neutral placeholder so optional text riders cannot leak a
    /// secret that the image visually hides.
    public var sidecarText: String {
        guard !usesImageContent else { return "" }
        if language == .terminal {
            return ANSIRenderer.plainText(
                code, columns: terminalColumns, redacting: redactedLineRanges, crop: terminalCrop)
        }
        return replacingRedactedLines(in: code)
    }

    /// `sidecarText` before any crop or redaction, numbered the way redactions are, for
    /// secret scans. A hidden PEM banner must not hide the key body below it.
    public var uncroppedSidecarText: String {
        var screen = self
        screen.terminalCrop = TerminalCrop()
        screen.redactedLineRanges = []
        return screen.sidecarText
    }

    /// Covers every row the secret scan flags, personal data included, on top of the
    /// existing redactions.
    public mutating func redactSecretRows() {
        let rows = SecretScanner.secretLines(in: uncroppedSidecarText, includingPersonalData: true)
        redactedLineRanges = LineHighlight.normalize(redactedLineRanges + rows.map { $0...$0 })
    }

    /// Source for portable text and share links. Unredacted terminal captures retain
    /// their ANSI transcript for faithful reopening; once any rows are redacted or cropped,
    /// only the final screen may leave the app, never the original transcript. A cropped one
    /// keeps its colors; a redacted one is plain text.
    public var richClipboardText: String {
        guard !usesImageContent else { return "" }
        if language == .terminal, !redactedLineRanges.isEmpty { return sidecarText }
        if language == .terminal, !terminalCrop.isEmpty {
            return ANSIRenderer.styledText(code, columns: terminalColumns, crop: terminalCrop)
        }
        return replacingRedactedLines(in: code)
    }

    /// Starts a new text document using this document's reusable style. Restoring a
    /// shared document must instead apply its own marks and content unchanged.
    public func replacingContent(with text: String, language: Language? = nil) -> SnapshotConfig {
        var document = self
        document.resetForNewContent()
        document.code = text
        if let language { document.language = language }
        return document
    }

    /// Clears content marks and the invocation-only terminal width before other content
    /// replaces this document's text.
    public mutating func resetForNewContent() {
        clearContentMarks()
        terminalColumns = nil
    }

    /// Whether the document carries marks that a content replacement would discard.
    public var hasContentMarks: Bool {
        altText != nil || !annotations.isEmpty || !highlightedLineRanges.isEmpty
            || !redactedLineRanges.isEmpty || !codeSteps.isEmpty || !terminalCrop.isEmpty
            || !carouselBreaks.isEmpty
    }

    /// Clears the marks tied to *this specific content* — alternative text, free-form annotations
    /// (arrows / text / blur), highlighted/redacted line ranges, and any beautified
    /// foreground image — so loading new content (paste, drop, quick capture) starts
    /// clean instead of stranding marks or an image from unrelated content. Style
    /// (theme, font, background, header text, frame choice) is reusable and kept.
    public mutating func clearContentMarks() {
        altText = nil
        annotations = []
        highlightedLineRanges = []
        redactedLineRanges = []
        terminalCrop = TerminalCrop()
        foregroundImage = nil
        codeSteps = []
        activeCodeStep = nil
        codeStepDurations = []
        carouselBreaks = []
        diffHunks = nil
        diffSource = nil
    }

    private func replacingRedactedLines(in text: String) -> String {
        let redactions = LineHighlight.normalize(redactedLineRanges)
        guard !redactions.isEmpty else { return text }

        var lines = text.components(separatedBy: "\n")
        for index in lines.indices where LineHighlight.contains(redactions, line: index + 1) {
            lines[index] =
                language == .diff
                ? DiffDocument.maskedRow(lines[index], placeholder: Self.redactedLinePlaceholder)
                : Self.redactedLinePlaceholder
        }
        return lines.joined(separator: "\n")
    }
}

extension SnapshotConfig {
    /// Writes an edited terminal header back. Text it drops also leaves the alt text and
    /// window title, which can hold a copy of it; words written around that copy stay.
    public mutating func applyTerminalHeader(_ edited: TerminalHeaderContext) {
        let old = TerminalHeaderContext(filename: metadata.filename, title: metadata.title)
        metadata.filename = edited.filename
        metadata.title = edited.title
        var description = altText?.text ?? ""
        let edits = [
            (old.title, edited.title), (old.titleText, edited.titleText),
            (old.filename, edited.filename),
        ]
        for case (let before?, let after) in edits where before != after {
            description = Self.replacing(before, with: after, in: description)
            windowTitle = Self.replacing(before, with: after, in: windowTitle)
        }
        altText = try? SnapshotAltText.normalized(description)
    }

    /// Whole words only, so removing the command `git` can't touch `digital`. A removal
    /// takes the separator the alt text draft put in front of it.
    private static func replacing(_ text: String, with new: String?, in source: String) -> String {
        let word = "(?<!\\w)" + NSRegularExpression.escapedPattern(for: text) + "(?!\\w)"
        return source.replacingOccurrences(
            of: new == nil ? "(?:[:,] )?" + word : word,
            with: NSRegularExpression.escapedTemplate(for: new ?? ""),
            options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The position cues drawn on one slide of a multi-slide export. Labels are resolved
/// strings, so the render path stays independent of the app's locale.
public struct SlideCue: Equatable {
    /// The canvas-corner badge, e.g. `2 / 4`.
    public var pageLabel: String?
    /// The document lines on this slide, e.g. `9–16`, at the foot of the card.
    public var rangeLabel: String?
    /// The swipe cue at the card's trailing foot, e.g. `continues →`.
    public var continuationLabel: String?

    public init(
        pageLabel: String? = nil, rangeLabel: String? = nil, continuationLabel: String? = nil
    ) {
        self.pageLabel = pageLabel
        self.rangeLabel = rangeLabel
        self.continuationLabel = continuationLabel
    }
}

/// A brand watermark composited onto an exported snapshot — the render-ready form
/// of the PRO Brand Kit.
///
/// It is deliberately **self-contained**: it carries the resolved logo bytes plus
/// an optional predecoded image (not a store reference) and a plain tint, so
/// `SnapshotCanvas` draws it deterministically with no dependency on the brand-kit
/// store, `SnapshotConfig` stays `Equatable`, and the value renders identically on
/// any machine. The store (`BrandKitStore`) is what turns the user's brand kit into
/// this value; the render core only ever consumes it.
public struct Watermark: Equatable {
    /// The handle/project line, e.g. `@jane · vitrine`. May be empty when the user
    /// supplied only a logo.
    public var text: String

    /// The brand logo's image bytes (any `NSImage`-decodable format), or `nil` for a
    /// text-only mark. Carried inline so the canvas needs no file/store access.
    public var logoImageData: Data?

    /// The predecoded logo image, when the brand-kit store could resolve it. This
    /// keeps `WatermarkBadge` from re-decoding `logoImageData` on every SwiftUI body
    /// pass; `logoImageData` remains the portable fallback for tests and hand-built
    /// values.
    public var logoImage: NSImage?

    /// A cheap, stable identity for the logo (its content-addressed file name) used by
    /// `==` so a SwiftUI diff of `SnapshotConfig` doesn't byte-compare the whole logo `Data`
    /// on every render. `nil` for a text-only or hand-built mark, where
    /// `==` falls back to the bytes.
    public var logoIdentity: String?

    /// The accent tint for the text, or `nil` to use the legible default.
    public var tint: RGBAColor?

    /// Which corner the mark sits in — or `.free`, where `freePosition` places it.
    public var placement: Placement = .bottomTrailing

    /// For `.free` placement: the mark's center as a normalized point in the canvas
    /// (x,y in 0…1). Ignored for the four corner placements. Defaults to the
    /// bottom-right region, so switching to Free starts where the default corner sat.
    public var freePosition: CGPoint = CGPoint(x: 0.84, y: 0.9)

    /// The pregenerated QR chip for the kit's link, or `nil` for no chip. It is carried
    /// as a finished bitmap so the render path never runs Core Image.
    public var qrImage: NSImage?

    /// A cheap, stable identity for the QR (the encoded link) used by `==`, mirroring
    /// `logoIdentity` so a SwiftUI diff never byte-compares the bitmap.
    public var qrIdentity: String?

    /// Where a watermark is anchored: one of the four corners, or `.free` (placed
    /// anywhere by dragging it in the preview).
    public enum Placement: String, CaseIterable, Codable, Sendable {
        case bottomTrailing, bottomLeading, topTrailing, topLeading, free, footerBar

        /// A human-readable name for the picker.
        public var label: String {
            switch self {
            case .bottomTrailing: String(localized: "Bottom right")
            case .bottomLeading: String(localized: "Bottom left")
            case .topTrailing: String(localized: "Top right")
            case .topLeading: String(localized: "Top left")
            case .free: String(localized: "Free")
            case .footerBar: String(localized: "Footer bar")
            }
        }

    }

    /// Clamps a normalized point into the canvas (each axis in 0…1), used so a free
    /// watermark position can never drift fully off the image.
    public static func clampFreePosition(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
    }

    /// Whether the mark has anything to draw — a logo, a non-empty line, or a QR chip.
    public var hasContent: Bool { logoImageData != nil || !text.isEmpty || qrImage != nil }

    public init(
        text: String,
        logoImageData: Data? = nil,
        logoImage: NSImage? = nil,
        logoIdentity: String? = nil,
        tint: RGBAColor? = nil,
        placement: Placement = .bottomTrailing,
        freePosition: CGPoint = CGPoint(x: 0.84, y: 0.9),
        qrImage: NSImage? = nil,
        qrIdentity: String? = nil
    ) {
        self.text = text
        self.logoImageData = logoImageData
        self.logoImage = logoImage
        self.logoIdentity = logoIdentity
        self.tint = tint
        self.placement = placement
        self.freePosition = Self.clampFreePosition(freePosition)
        self.qrImage = qrImage
        self.qrIdentity = qrIdentity
    }

    /// Equality compares the logo by its cheap content identity rather than its bytes, so a
    /// SwiftUI diff of `SnapshotConfig` stays O(1) on every render. When
    /// neither side has an identity (a text-only or hand-built mark) it falls back to the
    /// bytes, so correctness is unchanged.
    public static func == (lhs: Watermark, rhs: Watermark) -> Bool {
        guard lhs.text == rhs.text, lhs.tint == rhs.tint, lhs.placement == rhs.placement
        else { return false }
        // `freePosition` only changes the render under `.free` placement, so two
        // corner-placed marks that differ only in a stored free position stay equal —
        // this keeps a SwiftUI diff of `SnapshotConfig` from triggering needless
        // rerenders when the position is carried but unused.
        if lhs.placement == .free, lhs.freePosition != rhs.freePosition { return false }
        guard lhs.qrIdentity == rhs.qrIdentity else { return false }
        if lhs.logoIdentity != nil || rhs.logoIdentity != nil {
            return lhs.logoIdentity == rhs.logoIdentity
        }
        return lhs.logoImageData == rhs.logoImageData
    }
}

extension SnapshotConfig {
    /// Applies the shared CLI/Shortcuts presentation precedence on top of this base
    /// configuration, so every automation surface frames an image the same way the
    /// GUI does. This is the single resolver behind both
    /// `CLIOptions.makeConfig` and `SnapshotRenderRequest.makeConfig`, which used to
    /// carry byte-for-byte identical copies of these steps. Theme lookup is an
    /// explicit dependency: automation defaults to the deterministic built-in
    /// catalog, while an app-owned adapter can supply its retained custom-theme
    /// catalog without this value layer reaching into global preferences.
    ///
    /// Order of application, lowest precedence first:
    ///   1. This base configuration (factory defaults for the CLI, the user's saved
    ///      style for automation).
    ///   2. The destination preset's presentation guidance (padding/background).
    ///   3. The theme override.
    ///   4. The transparent-background override (wins over a preset's background).
    ///
    /// `code` and `language` are deliberately left untouched: they describe *what* is
    /// rendered, not *how* it is styled, and a preset is presentation/output only.
    /// The caller sets them after styling.
    public func styled(
        presetID: String?, themeID: String?, transparent: Bool,
        themeResolver: (String) -> Theme = Theme.theme(withID:)
    ) -> SnapshotConfig {
        var config = self
        // 2. Preset guidance (padding/background) layered onto the base.
        if let preset = ExportPreset.preset(withID: presetID) {
            preset.apply(to: &config)
        }
        // 3. Theme override — resolved by the caller's catalog. The default is the
        // built-in catalog used by portable automation; app adapters may inject their
        // retained custom-theme store.
        if let themeID {
            config.theme = themeResolver(themeID)
        }
        // 4. Transparency is the last word on the background, layering cleanly onto any
        // preset (the caller asked for real alpha regardless).
        if transparent {
            config.background = .transparent
        }
        return config
    }
}
