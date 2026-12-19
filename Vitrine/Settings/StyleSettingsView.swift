import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// Style pane: theme, background, padding, font, chrome, shadow + live preview,
/// in the current design's sticky-header layout — the live preview and
/// the segmented sub-tabs (Appearance / Lines & header / Background) stay
/// pinned while the groups beneath scroll.
struct StyleSettingsView: View {
    @Bindable var settings: AppSettings
    var themes: CustomThemeStore
    /// The injected PRO graph: observed so the live preview tracks Brand Kit placement
    /// changes while the dedicated Brand Kit pane owns the controls.
    @Bindable var brandKit: BrandKitStore
    var entitlements: Entitlements

    /// The rendered preview thumbnail, recomputed debounced off the `body` pass :
    /// rasterizing a full `ImageRenderer` canvas inside `body` re-ran the slowest path
    /// in the app on every color-picker frame. Now a `.task(id:)` coalesces rapid edits
    /// into one render after a short quiet window and stores the result here.
    @State private var previewImage: NSImage?

    /// The active sub-tab, remembered across openings (and seedable by the
    /// visual-regression tooling) through the app's defaults store.
    @AppStorage("settings.styleSubTab", store: AppDefaults.current)
    private var subTab: StyleSubTab = .appearance

    /// The Style pane's segmented sub-tabs.
    private enum StyleSubTab: String, CaseIterable {
        case appearance, linesAndHeader, background
    }

    var body: some View {
        ScrollView {
            LazyVStack(
                alignment: .leading, spacing: VitrineTokens.Spacing.md,
                pinnedViews: [.sectionHeaders]
            ) {
                Section {
                    VStack(alignment: .leading, spacing: VitrineTokens.Spacing.md) {
                        switch subTab {
                        case .appearance: appearanceGroups
                        case .linesAndHeader: linesAndHeaderGroups
                        case .background: backgroundGroup
                        }
                    }
                    .padding(.horizontal, 26)
                } header: {
                    stickyHeader
                }
            }
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("settings-style-pane")
        // Debounced live preview: `.task(id:)` cancels the prior render when any
        // preview input changes, so a color-picker drag coalesces to one render after a
        // short quiet window instead of rasterizing the canvas on every frame. Runs once
        // on appear for the initial thumbnail.
        .task(id: previewInputs) {
            previewImage = await DefaultLookPreview.image(
                for: previewInputs, replacing: previewImage)
        }
    }

    /// The pinned header: live preview + sub-tab segments over the window
    /// fill, with a soft drop so scrolled content reads as sliding beneath.
    private var stickyHeader: some View {
        VStack(spacing: VitrineTokens.Spacing.sm) {
            preview
            Text("Defaults for new windows and captures. Open editors keep their own style.")
                .font(.caption)
                .foregroundStyle(VitrineTokens.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings-style-scope")
            TokenSegmentedPicker(
                options: [
                    (StyleSubTab.appearance, Text("Appearance")),
                    (.linesAndHeader, Text("Lines & header")),
                    (.background, Text("Background")),
                ],
                selection: $subTab,
                fillsWidth: true,
                optionIdentifiers: [
                    "style-subtab-appearance", "style-subtab-lines", "style-subtab-background",
                ]
            )
            .accessibilityLabel("Style section")
        }
        .padding(.top, 18)
        .padding(.horizontal, 26)
        .padding(.bottom, VitrineTokens.Spacing.sm)
        .background(
            Rectangle()
                .fill(VitrineTokens.Surface.window)
                .brandShadow(VitrineTokens.Chrome.stickyHeaderShadow)
        )
    }

    @ViewBuilder private var preview: some View {
        if let image = previewImage {
            ZStack {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Live preview")
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("settings-style-preview")
                // Free-placement: drag the brand mark over the preview. The handle maps
                // the drag to the image's letterboxed content rect, not the frame.
                if watermark?.placement == .free {
                    GeometryReader { geo in
                        FreeWatermarkDragHandle(
                            position: $brandKit.brandKit.freePosition,
                            contentRect: FreeWatermarkDragHandle.aspectFitRect(
                                imageSize: image.size, in: geo.size))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 150)
            .clipShape(RoundedRectangle(cornerRadius: Brand.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Brand.Radius.md, style: .continuous)
                    .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                    .allowsHitTesting(false)
            )
            .help("Live preview of the current style")
            .accessibilityElement(children: .contain)
        } else {
            previewPlaceholder
        }
    }

    // MARK: Appearance

    @ViewBuilder private var appearanceGroups: some View {
        TokenGroup(title: Text("Destination")) {
            TokenRow(
                label: Text("Destination"),
                caption: Text("Sizes and styles the image for a place to post it")
            ) {
                DestinationSegmentedPicker(settings: settings)
            }
        }

        TokenGroup(
            title: Text("Theme"),
            caption: Text(
                "The theme recolors the code's syntax. The other Style tabs shape the image around it — font, background, header, and brand."
            )
        ) {
            ThemeChipPicker(settings: settings, themes: themes, searchable: true)
                .accessibilityIdentifier("style-theme-picker")
        }

        TokenGroup(title: Text("Typography")) {
            FontChipPicker(settings: settings, searchable: true)
                .accessibilityIdentifier("style-font-picker")
            TokenRow(label: Text("Ligatures")) {
                Toggle("Ligatures", isOn: $settings.config.fontLigatures)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .help(ligatureHelp)
                    .disabled(!fontHasLigatures)
                    .accessibilityIdentifier("ligatures-toggle")
            }
            TokenRow(label: Text("Font size")) {
                ValueSlider(
                    label: "Font size", value: $settings.config.fontSize,
                    range: Self.fontSizeRange, step: 1, identifier: "font-size-slider")
            }
        }

        TokenGroup(title: Text("Terminal")) {
            TokenRow(label: Text("ANSI palette")) {
                TokenSegmentedPicker(
                    options: [
                        (TerminalPaletteMode.theme, Text("Theme")),
                        (TerminalPaletteMode.raw, Text("Raw")),
                    ],
                    selection: $settings.config.terminalPalette
                )
                .help("Raw uses the standard xterm colors, lifted only where they would vanish.")
                .accessibilityLabel("ANSI palette")
                .accessibilityIdentifier("settings-terminal-palette-picker")
            }
            TokenRow(label: Text("Cursor")) {
                TokenSegmentedPicker(
                    options: [
                        (TerminalCursorStyle.hidden, Text("Hidden")),
                        (TerminalCursorStyle.block, Text("Block")),
                        (TerminalCursorStyle.bar, Text("Bar")),
                    ],
                    selection: $settings.config.terminalCursor
                )
                .help(
                    "Drawn where the output left it, unless the program hid it or a full-screen app already exited."
                )
                .accessibilityLabel("Cursor")
                .accessibilityIdentifier("settings-terminal-cursor-picker")
            }
        }

        TokenGroup(title: Text("Canvas")) {
            TokenRow(label: Text("Padding")) {
                ValueSlider(
                    label: "Padding", value: $settings.config.padding,
                    range: Self.paddingRange, step: 4, identifier: "padding-slider")
            }
            TokenRow(label: Text("Balance")) {
                Toggle("Balance", isOn: $settings.config.balancesPadding)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(settings.config.locksPaddingMode)
                    .help(
                        settings.config.locksPaddingMode
                            ? Text(
                                "Remove the blur boxes first: they would slide off what they hide.")
                            : Text(
                                "Counts the shadow in the padding and sets the card a little above center."
                            )
                    )
                    .accessibilityIdentifier("settings-padding-balance-toggle")
            }
            TokenRow(label: Text("Corners")) {
                ValueSlider(
                    label: "Corners", value: $settings.config.cornerRadius,
                    range: Self.cornerRadiusRange, step: 2, identifier: "corner-radius-slider")
            }
            TokenRow(label: Text("Window chrome")) {
                Toggle("Window chrome", isOn: $settings.config.showChrome)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityIdentifier("window-chrome-toggle")
            }
            // A Make Default or a recipe can set a title; this is where it is cleared.
            if settings.config.showChrome {
                TokenRow(
                    label: Text("Title"),
                    caption: Text(
                        "Shown in the window chrome of new captures. Leave empty for none.")
                ) {
                    TokenTextField(
                        prompt: Text(verbatim: "ContentView.swift"),
                        text: $settings.config.windowTitle
                    )
                    .frame(width: 180)
                    .accessibilityLabel("Title")
                    .accessibilityIdentifier("window-title-field")
                }
            }
            TokenRow(label: Text("Shadow")) {
                ShadowModePicker(mode: $settings.config.shadowMode)
            }
            TokenRow(label: Text("Depth")) {
                ShadowDepthSlider(
                    depth: $settings.config.shadowRadius, mode: settings.config.shadowMode)
            }
        }
    }

    // The persisted clamps are the slider bounds, so a stored value is always reachable.
    static let fontSizeRange = SettingsDefaults.fontSizeRange
    static let paddingRange = SettingsDefaults.paddingRange
    static let cornerRadiusRange = SettingsDefaults.cornerRadiusRange

    /// Whether the selected font ships programming ligatures, gating the toggle
    /// so it reads as inert for a font that has none.
    private var fontHasLigatures: Bool {
        CodeFont.hasLigatures(settings.config.fontName)
    }

    private var ligatureHelp: Text {
        fontHasLigatures
            ? Text("Render programming ligatures (->, =>, !=) for this font.")
            : Text("The selected font has no ligatures; choose Fira Code or JetBrains Mono.")
    }

    // MARK: Lines & header

    @ViewBuilder private var linesAndHeaderGroups: some View {
        TokenGroup(title: Text("Lines")) {
            TokenRow(label: Text("Line numbers")) {
                Toggle("Line numbers", isOn: $settings.config.showLineNumbers)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityIdentifier("line-numbers-toggle")
            }
            TokenRow(
                label: Text("Wrap long lines"),
                caption: Text("Soft-wrap past a column width instead of widening the card")
            ) {
                Toggle("Wrap long lines", isOn: settings.wrapsLongLines)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .accessibilityIdentifier("wrap-lines-toggle")
            }
            if settings.config.wrapsLongLines {
                TokenRow(label: Text("Wrap width")) {
                    HStack(spacing: 8) {
                        Slider(
                            value: settings.wrapColumnsValue,
                            in: SettingsDefaults.wrapColumnsSliderRange, step: 4
                        )
                        .frame(width: 110)
                        .accessibilityLabel("Wrap width")
                        .accessibilityValue(
                            Text(
                                "\(settings.config.wrapColumns ?? SettingsDefaults.wrapColumns) columns"
                            )
                        )
                        .accessibilityIdentifier("wrap-columns-slider")
                        Text(
                            verbatim:
                                "\(settings.config.wrapColumns ?? SettingsDefaults.wrapColumns)"
                        )
                        .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
                        .foregroundStyle(VitrineTokens.Text.tertiary)
                        .frame(width: 26, alignment: .trailing)
                        .accessibilityHidden(true)
                    }
                }
            }
            TokenRow(
                label: Text("Highlight lines"),
                caption: Text("Highlight specific lines or ranges")
            ) {
                HighlightedLinesField(settings: settings)
            }
        }

        TokenGroup(title: Text("Header")) {
            MetadataFields(settings: settings)
        }
    }

    // MARK: Background

    @ViewBuilder private var backgroundGroup: some View {
        TokenGroup(title: Text("Background")) {
            BackgroundControls(background: $settings.config.background, layout: .settings)
        }
    }

    /// Shown live on the preview while the Brand Kit is configured.
    private var watermark: Watermark? { brandKit.resolvedWatermark(isPro: entitlements.isPro) }

    private var previewInputs: DefaultLookPreview.Inputs {
        DefaultLookPreview.inputs(settings, watermark: watermark)
    }

    /// Shown when a render is not available yet (e.g. a font is still loading or
    /// the renderer returns nil) so the Preview section degrades to a labeled
    /// placeholder instead of an empty group.
    private var previewPlaceholder: some View {
        VStack(spacing: Brand.Spacing.xs) {
            BrandMark(size: 28)
            Text("Preview unavailable")
                .font(.subheadline)
                .foregroundStyle(Brand.Palette.textSecondary.color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Brand.Spacing.lg)
        .accessibilityElement(children: .combine)
        // A distinct identifier and explicit label so tests and VoiceOver can
        // tell this degraded fallback apart from the real rendered preview
        // (which keeps "settings-style-preview").
        .accessibilityLabel("Preview unavailable")
        .accessibilityIdentifier("settings-style-preview-placeholder")
    }
}
