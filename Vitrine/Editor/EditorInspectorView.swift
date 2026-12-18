import SwiftUI
import VitrineDomain
import VitrineRendering

/// The editor's right-hand inspector, restyled per design system: a
/// 302 pt glass column of uppercase-labeled sections — Background swatches,
/// Theme chips, Typography pills, Canvas — with the specialized controls
/// (Lines, Header, Output) behind collapsed disclosures, so a first-time user
/// sees a short, legible set of choices and never a wall of sliders.
///
/// The chip pickers are the same components the Settings Style pane uses
/// (``ThemeChipPicker``, ``FontChipPicker``, ``GradientSwatch``), at the editor
/// inspector's slightly larger metrics, so there is one accessible set of style
/// controls in the app rather than two that can drift.
struct EditorInspectorView: View {
    @Bindable var settings: AppSettings

    /// Whether the stage draws the safe-area guide. Same key/store as
    /// `EditorView.showsSafeAreaGuides`, so the toggle here and the stage overlay stay
    /// in sync through the shared defaults without any plumbing.
    @AppStorage(SafeAreaGuide.storageKey, store: AppDefaults.current)
    private var showsSafeAreaGuides = false
    var themes: CustomThemeStore
    var presets: PresetStore
    var entitlements: Entitlements
    var legibility: LegibilityModel
    var presetThumbnails: PresetThumbnailModel
    var magicBackground: MagicBackgroundModel
    /// Shows only this section, for canvas mode's popovers; `nil` is the full column.
    var pane: InspectorPane? = nil
    /// A popover cannot host the paywall sheet, so it asks the editor window to.
    var presentFramePaywall: (() -> Void)? = nil
    var windowUndoManager: UndoManager? = nil
    /// Stage clicks that open and scroll to a section of the column.
    var stageRegions: StageRegionModel? = nil
    /// Canvas mode collapses the column, which must stay where the user left it.
    var isCanvasMode = false
    /// The association whose recipe styled the open document, shown in Presets.
    var folderRecipe: RecipeGalleryModel.Entry? = nil

    /// Persisted, so someone who uses the thumbnails keeps them; closed renders nothing.
    @AppStorage(PresetThumbnailModel.expandedStorageKey, store: AppDefaults.current)
    private var showPresets = false

    /// Disclosure state for the advanced sections. All start collapsed so the
    /// inspector opens compact; the primary style cluster above them is always
    /// visible. State is per-window and intentionally not persisted — it is view
    /// chrome, not a user preference.
    @State private var showLines = false
    @State private var showHeader = false
    @State private var showOutput = false

    /// Presents the PRO paywall when the user reaches for a gated image frame (browser).
    @State private var showingFramePaywall = false
    /// The last scan's outcome, so a scan that finds nothing still answers.
    @State private var secretScan: SecretScanReport?
    @Environment(\.foregroundImageStore) private var foregroundImageStore
    @Environment(\.undoManager) private var environmentUndoManager
    @Environment(StagePreviewModel.self) private var stagePreview: StagePreviewModel?

    var body: some View {
        if let pane {
            section(pane)
                .padding(VitrineTokens.Spacing.md)
                .frame(width: EditorLayout.inspectorMaxWidth)
                .chromeSurface(.popover)
                .tint(VitrineTokens.Accent.systemText)
        } else {
            column
        }
    }

    /// The same section views the column stacks, so a popover cannot drift from it.
    @ViewBuilder private func section(_ pane: InspectorPane) -> some View {
        switch pane {
        case .background: backgroundSection
        case .frame: frameSection
        case .theme: themeSection
        case .typography: typographySection
        case .canvas: canvasSection
        }
    }

    private var column: some View {
        ScrollViewReader { proxy in
            inspectorScrollView
                .onChange(of: showLines) { _, open in
                    reveal("inspector-disclosure-lines", when: open, proxy)
                }
                .onChange(of: showHeader) { _, open in
                    reveal("inspector-disclosure-header", when: open, proxy)
                }
                .onChange(of: showOutput) { _, open in
                    reveal("inspector-disclosure-output", when: open, proxy)
                }
                .onChange(of: showPresets) { _, open in
                    reveal("inspector-disclosure-presets", when: open, proxy)
                }
                .onChange(of: stageRegions?.reveal) { _, request in
                    guard !isCanvasMode else { return }
                    switch request?.target {
                    case .header where !showHeader: showHeader = true
                    case .header: reveal("inspector-disclosure-header", when: true, proxy)
                    case .lines where !showLines: showLines = true
                    case .lines: reveal("inspector-disclosure-lines", when: true, proxy)
                    case .pane(let pane):
                        reveal("inspector-section-\(pane.rawValue)", when: true, proxy)
                    case .altText, nil: break
                    }
                }
        }
    }

    /// A section opened at the bottom edge would otherwise expand out of view.
    private func reveal(_ section: String, when isExpanded: Bool, _ proxy: ScrollViewProxy) {
        guard isExpanded else { return }
        Task {
            await Task.yield()
            proxy.scrollTo(section, anchor: .top)
        }
    }

    private var inspectorScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xl - 12) {
                PresetThumbnailSection(
                    settings: settings, themes: themes, presets: presets,
                    model: presetThumbnails, folderRecipe: folderRecipe,
                    isExpanded: $showPresets
                )
                .id("inspector-disclosure-presets")
                backgroundSection.id("inspector-section-background")
                // A beautified image swaps the code-only style controls (theme, fonts)
                // for the frame picker; everything else (background, canvas, header,
                // output) applies to both.
                if settings.style.usesImageContent {
                    frameSection.id("inspector-section-frame")
                } else {
                    themeSection.id("inspector-section-theme")
                    typographySection.id("inspector-section-typography")
                    if settings.style.language == .terminal {
                        terminalSection
                    }
                }
                canvasSection.id("inspector-section-canvas")

                VStack(alignment: .leading, spacing: 0) {
                    // The line gutter / highlight / redact controls only make sense for
                    // code, so they're hidden when a beautified image is the content.
                    if !settings.style.usesImageContent {
                        InspectorDisclosure(
                            label: Text("Lines"), identifier: "inspector-disclosure-lines",
                            isExpanded: $showLines
                        ) {
                            InspectorRow(label: Text("Line numbers")) {
                                Toggle("Line numbers", isOn: $settings.style.showLineNumbers)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .accessibilityIdentifier("line-numbers-toggle")
                            }
                            InspectorRow(label: Text("Wrap long lines")) {
                                Toggle("Wrap long lines", isOn: settings.wrapsLongLines)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .help(
                                        "Soft-wrap past a column width instead of widening the card"
                                    )
                                    .accessibilityIdentifier("wrap-lines-toggle")
                            }
                            if settings.style.wrapsLongLines {
                                InspectorRow(label: Text("Wrap width")) {
                                    HStack(spacing: 8) {
                                        Slider(
                                            value: settings.wrapColumnsValue,
                                            in: SettingsDefaults.wrapColumnsSliderRange, step: 4
                                        )
                                        .frame(width: 90)
                                        .accessibilityLabel("Wrap width")
                                        .accessibilityValue(
                                            Text(
                                                "\(settings.style.wrapColumns ?? SettingsDefaults.wrapColumns) columns"
                                            )
                                        )
                                        .accessibilityIdentifier("wrap-columns-slider")
                                        Text(
                                            verbatim:
                                                "\(settings.style.wrapColumns ?? SettingsDefaults.wrapColumns)"
                                        )
                                        .font(
                                            .system(
                                                size: VitrineTokens.FontSize.caption,
                                                design: .monospaced)
                                        )
                                        .foregroundStyle(VitrineTokens.Text.tertiary)
                                        .frame(width: 26, alignment: .trailing)
                                        .accessibilityHidden(true)
                                    }
                                }
                            }
                            InspectorRow(label: Text("Highlight lines")) {
                                HighlightedLinesField(settings: settings)
                            }
                            OtherLinesRow(mode: $settings.style.otherLines)
                                .disabled(settings.style.highlightedLineRanges.isEmpty)
                            InspectorRow(label: Text("Diff bands")) {
                                Toggle("Diff bands", isOn: $settings.style.diffDecorations)
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                    .help(
                                        "Color lines that start with + green and − red, GitHub-style. Choosing the Diff language turns this on for you."
                                    )
                                    .accessibilityIdentifier("diff-decorations-toggle")
                            }
                            DiffViewInspectorRows(settings: settings)
                            InspectorRow(label: Text("Redact secrets")) {
                                HStack(spacing: 6) {
                                    Button("Scan", action: scanForSecrets)
                                        .help(
                                            "Remove lines that look like API keys, tokens, or passwords from images and exported text."
                                        )
                                        .disabled(settings.documentIsEmpty)
                                        .accessibilityLabel("Scan for secrets")
                                        .accessibilityIdentifier("redact-secrets-button")
                                    if !settings.style.redactedLineRanges.isEmpty {
                                        Button("Clear") { settings.style.redactedLineRanges = [] }
                                            .accessibilityLabel("Clear redactions")
                                            // Names the redacted lines for VoiceOver.
                                            .accessibilityValue(
                                                Text(
                                                    verbatim: LineHighlight.describe(
                                                        settings.style.redactedLineRanges))
                                            )
                                            .accessibilityIdentifier("clear-redactions-button")
                                    }
                                }
                            }
                            if !settings.style.redactedLineRanges.isEmpty {
                                // A long translation stacks the picker under its label.
                                ViewThatFits(in: .horizontal) {
                                    InspectorRow(
                                        label: Text(verbatim: RedactionCoverPicker.label())
                                    ) {
                                        RedactionCoverPicker(cover: $settings.style.redactionCover)
                                    }
                                    VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
                                        Text(verbatim: RedactionCoverPicker.label())
                                            .font(.system(size: VitrineTokens.FontSize.body))
                                            .foregroundStyle(VitrineTokens.Text.primary)
                                            .accessibilityHidden(true)
                                        RedactionCoverPicker(cover: $settings.style.redactionCover)
                                    }
                                }
                            }
                            if let summary = secretScan?.summary(
                                describing: settings.style.redactedLineRanges)
                            {
                                Text(verbatim: summary)
                                    .font(.system(size: VitrineTokens.FontSize.caption))
                                    .foregroundStyle(VitrineTokens.Text.tertiary)
                                    .accessibilityIdentifier("secret-scan-summary")
                            }
                        }
                        .id("inspector-disclosure-lines")
                    }

                    InspectorDisclosure(
                        label: Text("Header"), identifier: "inspector-disclosure-header",
                        isExpanded: $showHeader
                    ) {
                        if settings.style.language == .terminal, !settings.style.usesImageContent {
                            TerminalContextChips(settings: settings)
                        }
                        MetadataFields(settings: settings)
                    }
                    .id("inspector-disclosure-header")

                    InspectorDisclosure(
                        label: Text("Output"), identifier: "inspector-disclosure-output",
                        isExpanded: $showOutput
                    ) {
                        outputControls
                    } accessory: {
                        alternativeTextLink
                    }
                    .id("inspector-disclosure-output")
                }
            }
            .padding(.top, 18)
            .padding(.horizontal, VitrineTokens.Spacing.xl - 12)
            .padding(.bottom, VitrineTokens.Spacing.lg)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { privacyFooter }
        .chromeSurface(.panel)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(VitrineTokens.Line.border)
                .frame(width: Brand.Stroke.hairline)
        }
        .tint(VitrineTokens.Accent.systemText)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Inspector")
        .accessibilityIdentifier("editor-inspector")
        .onChange(of: settings.documentGeneration) { secretScan = nil }
        .sheet(isPresented: $showingFramePaywall) {
            PaywallSheet(feature: .advancedFrames, entitlements: entitlements)
        }
    }

    // MARK: - Sections

    private var privacyFooter: some View {
        Text("Rendered locally · your code never leaves this Mac")
            .font(.system(size: VitrineTokens.FontSize.caption))
            .foregroundStyle(VitrineTokens.Text.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, VitrineTokens.Spacing.xs)
            .padding(.horizontal, VitrineTokens.Spacing.xl - 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .chromeSurface(.bar)
            .overlay(alignment: .top) {
                Rectangle().fill(VitrineTokens.Line.border).frame(height: Brand.Stroke.hairline)
            }
            .accessibilityIdentifier("inspector-privacy-footer")
    }

    /// Background: the shared preset swatches, with the kind picker and per-kind
    /// controls once the background is no longer a stock gradient.
    private var backgroundSection: some View {
        InspectorSection(
            title: Text("Background"),
            value: InspectorReadout.background(settings.style.background).map {
                ($0, "inspector-value-background")
            }
        ) {
            BackgroundControls(
                background: $settings.style.background, layout: .inspector,
                identifierPrefix: "inspector-", magic: magicControl)
        }
    }

    /// The closures read the document at the press, never in `body`, so typing can't reach here.
    private var magicControl: MagicBackgroundControl {
        let settings = settings
        let store = foregroundImageStore
        let undoManager = windowUndoManager ?? environmentUndoManager
        return MagicBackgroundControl(
            model: magicBackground,
            input: { MagicBackgroundModel.Input(settings) },
            derive: {
                guard let reference = settings.style.foregroundImage else {
                    return await MagicBackground.backgrounds(for: settings.config)
                }
                guard let url = store.url(for: reference) else { return [] }
                return await MagicBackground.backgrounds(forImageAt: url)
            },
            apply: { MagicBackgroundModel.apply($0, to: settings, undoManager: undoManager) })
    }

    /// The frame for a beautified image — none, a macOS window, a browser window, or a
    /// device mockup (MacBook / iPhone). Shown only when the content is an image. Everything
    /// past the macOS window is PRO: selecting a locked frame opens the paywall instead of
    /// applying (the free frames stay one tap away). The window title doubles as the
    /// window/browser-address text.
    private var frameSection: some View {
        InspectorSection(title: Text("Frame")) {
            InspectorRow(label: Text("Style")) {
                TokenSegmentedPicker(
                    options: [
                        (ImageFrame.none, Text("None")),
                        (ImageFrame.macOSWindow, Text("Window")),
                        (ImageFrame.browser, Text("Browser")),
                        (ImageFrame.macBook, Text("MacBook")),
                        (ImageFrame.iPhone, Text("iPhone")),
                    ],
                    selection: Binding(
                        get: { settings.style.imageFrame },
                        set: { newFrame in
                            if newFrame.isPro, !entitlements.isUnlocked(.advancedFrames) {
                                if let presentFramePaywall {
                                    presentFramePaywall()
                                } else {
                                    showingFramePaywall = true
                                }
                            } else {
                                settings.style.imageFrame = newFrame
                            }
                        }
                    )
                )
                .accessibilityLabel("Frame style")
                .accessibilityIdentifier("image-frame-picker")
            }
            if settings.style.imageFrame != .none {
                InspectorRow(label: Text("Appearance")) {
                    TokenSegmentedPicker(
                        options: [
                            (FrameAppearance.auto, Text("Auto")),
                            (FrameAppearance.light, Text("Light")),
                            (FrameAppearance.dark, Text("Dark")),
                        ],
                        selection: $settings.style.imageFrameAppearance
                    )
                    .accessibilityLabel("Frame appearance")
                    .accessibilityIdentifier("image-frame-appearance-picker")
                }
            }
            // The title/address applies only to the window and browser chrome.
            if settings.style.imageFrame.hasWindowChrome {
                InspectorRow(label: Text("Title")) {
                    TokenTextField(
                        prompt: Text(verbatim: "vitrineframe.app"),
                        text: $settings.style.windowTitle
                    )
                    .accessibilityLabel("Window title")
                    .accessibilityIdentifier("image-frame-title-field")
                }
            }
        }
    }

    private var themeSection: some View {
        InspectorSection(
            title: Text("Theme"),
            value: (settings.style.theme.displayName, "inspector-value-theme"),
            accessory: {
                LegibilityBadge(
                    settings: settings, model: legibility, windowUndoManager: windowUndoManager)
            }
        ) {
            ThemeChipPicker(
                settings: settings, themes: themes,
                chipSize: CGSize(width: 52, height: 34), dotSize: 6,
                topPadding: 5, bottomPadding: 6,
                onHoverTheme: stagePreview.map { model in
                    { [settings, themes] theme, isInside in
                        model.pointer(
                            StagePreviewLook(
                                change: .theme(themes.theme(withID: theme.id)),
                                keeping: settings.style.theme.displayName),
                            isInside: isInside)
                    }
                }
            )
            .accessibilityIdentifier("style-theme-picker")
        }
        .background { LegibilityMeter(settings: settings, model: legibility) }
    }

    private var typographySection: some View {
        InspectorSection(
            title: Text("Typography"),
            value: (
                InspectorReadout.typography(
                    fontName: settings.style.fontName, fontSize: settings.style.fontSize),
                "inspector-value-typography"
            )
        ) {
            FontChipPicker(
                settings: settings, fontSize: 11.5, verticalPadding: 6, horizontalPadding: 13,
                topPadding: 2, bottomPadding: 6
            )
            .accessibilityIdentifier("style-font-picker")
            InspectorRow(label: Text("Ligatures")) {
                Toggle("Ligatures", isOn: $settings.style.fontLigatures)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(ligatureHelp)
                    .disabled(!fontHasLigatures)
                    .accessibilityIdentifier("ligatures-toggle")
            }
            InspectorRow(label: Text("Font size")) {
                ValueSlider(
                    label: "Font size", value: $settings.style.fontSize,
                    range: SettingsDefaults.fontSizeRange,
                    step: 1, identifier: "font-size-slider", width: 92)
            }
        }
    }

    private var terminalSection: some View {
        InspectorSection(title: Text("Terminal")) {
            InspectorRow(label: Text("ANSI palette")) {
                TokenSegmentedPicker(
                    options: [
                        (TerminalPaletteMode.theme, Text("Theme")),
                        (TerminalPaletteMode.raw, Text("Raw")),
                    ],
                    selection: $settings.style.terminalPalette
                )
                .help("Raw uses the standard xterm colors, lifted only where they would vanish.")
                .accessibilityLabel("ANSI palette")
                .accessibilityIdentifier("terminal-palette-picker")
            }
            InspectorRow(label: Text("Cursor")) {
                TokenSegmentedPicker(
                    options: [
                        (TerminalCursorStyle.hidden, Text("Hidden")),
                        (TerminalCursorStyle.block, Text("Block")),
                        (TerminalCursorStyle.bar, Text("Bar")),
                    ],
                    selection: $settings.style.terminalCursor
                )
                .help(
                    "Drawn where the output left it, unless the program hid it or a full-screen app already exited."
                )
                .accessibilityLabel("Cursor")
                .accessibilityIdentifier("terminal-cursor-picker")
            }
            InspectorRow(label: Text("Crop rows")) {
                TerminalCropField(settings: settings, axis: .rows)
            }
            InspectorRow(label: Text("Crop columns")) {
                TerminalCropField(settings: settings, axis: .columns)
            }
        }
    }

    /// Scans `sidecarText`, not `code`: a terminal capture renders the ANSI-resolved
    /// screen, so raw line numbers would redact the wrong rows.
    private func scanForSecrets() {
        let report = SecretScanReport(
            scanning: settings.config.uncroppedSidecarText,
            keeping: settings.style.redactedLineRanges)
        settings.style.redactedLineRanges = report.ranges
        secretScan = report
    }

    private var canvasSection: some View {
        InspectorSection(
            title: Text("Canvas"),
            value: InspectorReadout.canvas(settings.style.paddingMode).map {
                ($0, "inspector-value-canvas")
            }
        ) {
            HStack(alignment: .center, spacing: 14) {
                FrameDiagram(style: settings.style)
                VStack(alignment: .leading, spacing: 11) {
                    InspectorRow(label: Text("Padding")) {
                        ValueSlider(
                            label: "Padding", value: $settings.style.padding,
                            range: SettingsDefaults.paddingRange,
                            step: 4, identifier: "padding-slider", width: Self.diagramSliderWidth)
                    }
                    .frame(minHeight: Self.diagramRowHeight)
                    InspectorRow(label: Text("Balance")) {
                        Toggle("Balance", isOn: $settings.style.balancesPadding)
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .disabled(settings.style.locksPaddingMode)
                            .help(balanceHelp)
                            .accessibilityIdentifier("padding-balance-toggle")
                    }
                    .frame(minHeight: Self.diagramRowHeight)
                    InspectorRow(label: Text("Corners")) {
                        ValueSlider(
                            label: "Corners", value: $settings.style.cornerRadius,
                            range: SettingsDefaults.cornerRadiusRange,
                            step: 2, identifier: "corner-radius-slider",
                            width: Self.diagramSliderWidth)
                    }
                    .frame(minHeight: Self.diagramRowHeight)
                }
            }
            .padding(.bottom, VitrineTokens.Spacing.xxs)
            InspectorRow(label: Text("Shadow")) {
                ShadowModePicker(mode: $settings.style.shadowMode)
            }
            InspectorRow(label: Text("Depth")) {
                ShadowDepthSlider(
                    depth: $settings.style.shadowRadius, mode: settings.style.shadowMode,
                    width: Self.diagramSliderWidth)
            }
            // The code card's macOS chrome. For a beautified image the Frame section
            // owns the window/browser chrome, so these rows are hidden there.
            if !settings.style.usesImageContent {
                InspectorRow(label: Text("Window chrome")) {
                    Toggle("Window chrome", isOn: $settings.style.showChrome)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("window-chrome-toggle")
                }
                if settings.style.showChrome {
                    InspectorRow(label: Text("Window title")) {
                        HStack(spacing: 6) {
                            TokenTextField(
                                prompt: Text(verbatim: "ContentView.swift"),
                                text: $settings.style.windowTitle
                            )
                            .accessibilityLabel("Window title")
                            .accessibilityIdentifier("window-title-field")
                            WindowTitleSuggestionButton(settings: settings)
                        }
                    }
                }
            }
        }
    }

    /// The sliders beside the frame diagram share its row with it.
    private static let diagramSliderWidth: CGFloat = 72
    /// A switch is taller than a slider; one row height keeps the gaps even.
    private static let diagramRowHeight: CGFloat = 22

    private var balanceHelp: Text {
        settings.style.locksPaddingMode
            ? Text("Remove the blur boxes first: they would slide off what they hide.")
            : Text("Counts the shadow in the padding and sets the card a little above center.")
    }

    /// Output lists the description it carries; the one field to edit it lives under the source.
    private var alternativeTextLink: some View {
        CaptionLink(
            text: settings.style.usesImageContent
                ? String(localized: "alt text in Image") : String(localized: "alt text in Code"),
            help: Text("Edit alt text"), identifier: "inspector-output-alt-text-link"
        ) { [stageRegions] in stageRegions?.open(.altText) }
        .font(.system(size: VitrineTokens.FontSize.caption))
        .lineLimit(1)
        .fixedSize()
    }

    /// The Output disclosure: destination segments in two rows,
    /// then resolution and format.
    @ViewBuilder private var outputControls: some View {
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            InspectorRow(label: Text("Destination")) {
                // Row 1: Custom + the first three chips. Labels come from the shared
                // `DestinationChips` source so the editor and Settings never drift.
                TokenSegmentedPicker(
                    options: [(nil, Text("Custom"))]
                        + DestinationChips.all.prefix(3).map {
                            ($0.id, Text(verbatim: $0.label))
                        },
                    selection: settings.destinationSelection
                )
            }
            HStack {
                Spacer(minLength: 0)
                // Row 2: the remaining chips. Both surfaces expose the full catalog;
                // the inspector keeps two compact rows beside its other controls.
                TokenSegmentedPicker(
                    options: DestinationChips.all.dropFirst(3).map {
                        ($0.id, Text(verbatim: $0.label))
                    },
                    selection: settings.destinationSelection
                )
            }
        }
        .help(ExportPreset.localizedHelp(for: settings.selectedPreset))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Destination preset")
        .accessibilityIdentifier("editor-destination-preset-picker")

        InspectorRow(label: Text("Resolution")) {
            TokenSegmentedPicker(
                options: [
                    (1, Text(verbatim: "1×")), (2, Text(verbatim: "2×")), (3, Text(verbatim: "3×")),
                ],
                selection: $settings.export.scale
            )
            .accessibilityLabel("Resolution")
            .accessibilityIdentifier("inspector-resolution-picker")
        }
        InspectorRow(label: Text("Format")) {
            TokenSegmentedPicker(
                options: ExportFormat.availableCases.map { ($0, Text(verbatim: $0.displayName)) },
                selection: $settings.export.format,
                optionIdentifiers: ExportFormat.availableCases.map {
                    "inspector-format-\($0.rawValue)"
                }
            )
            .help(settings.export.format.localizedSummary)
            .accessibilityLabel("Format")
            .accessibilityIdentifier("inspector-format-picker")
        }
        InspectorRow(label: Text("Guides")) {
            Toggle("Safe-area guides", isOn: $showsSafeAreaGuides)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(
                    "Show the margin platforms may crop or cover, plus the live line and column count"
                )
                .accessibilityLabel("Safe-area guides")
                .accessibilityIdentifier("inspector-safe-area-toggle")
        }
    }

    // MARK: - Bindings & helpers

    /// Whether the selected font ships programming ligatures, gating the toggle
    /// so it reads as inert for a font that has none.
    private var fontHasLigatures: Bool {
        CodeFont.hasLigatures(settings.style.fontName)
    }

    private var ligatureHelp: LocalizedStringKey {
        fontHasLigatures
            ? "Render programming ligatures (->, =>, !=) for this font."
            : "The selected font has no ligatures; choose Fira Code or JetBrains Mono."
    }
}

/// The current values the inspector's section headers print.
enum InspectorReadout {
    /// Only a preset needs naming: its swatch has no label, and every other kind shows
    /// its value in the controls right below the header.
    static func background(_ background: VitrineDomain.BackgroundStyle) -> String? {
        guard case .gradient(let preset) = background else { return nil }
        return preset.rawValue
    }

    /// Manual padding is the default and needs no name.
    static func canvas(_ mode: PaddingMode, bundle: Bundle = .main) -> String? {
        mode == .balanced ? String(localized: "Balanced", bundle: bundle) : nil
    }

    static func typography(fontName: String, fontSize: Double) -> String {
        "\(fontName) \(Int(fontSize.rounded()))"
    }
}

/// Smart title: fills the header from what the code declares — the filename chip, else
/// the first declared identifier. Shown only while it would actually change something,
/// so it never sits around as dead chrome.
///
/// The suggestion depends on the document text, so it observes that text on its own: a
/// keystroke re-evaluates this button instead of the whole inspector.
private struct WindowTitleSuggestionButton: View {
    let settings: AppSettings

    var body: some View {
        if let suggestion = SuggestedFilename.suggestedTitle(for: settings.config),
            suggestion != settings.style.windowTitle
        {
            Button {
                settings.style.windowTitle = suggestion
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(VitrineTokens.Accent.systemText)
            }
            .buttonStyle(.plain)
            .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
            .help(Text("Suggest a title: \(suggestion)"))
            .accessibilityLabel("Suggest a title")
            .accessibilityIdentifier("window-title-suggest-button")
        }
    }
}

/// A code scan's summary and the redactions it set. The summary describes only those
/// redactions, so it hides once they change and reappears if they are restored.
struct SecretScanReport {
    let summary: String
    let ranges: [ClosedRange<Int>]

    /// Adds the detected lines to `existing`, like `--redact-secrets`, so a scan never
    /// reveals a line the user redacted by hand.
    init(scanning text: String, keeping existing: [ClosedRange<Int>] = []) {
        let lines = SecretScanner.secretLines(in: text, includingPersonalData: true)
        ranges = LineHighlight.normalize(existing + lines.map { $0...$0 })
        summary =
            lines.isEmpty
            ? String(localized: "No secrets found")
            : String(localized: "\(lines.count) lines redacted")
    }

    func summary(describing current: [ClosedRange<Int>]) -> String? {
        current == ranges ? summary : nil
    }
}
