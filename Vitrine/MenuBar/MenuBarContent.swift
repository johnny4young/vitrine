import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The menu-bar panel, built with the shared design system as the window-style
/// surface behind the status item: header with the live hotkey, the next capture
/// rendered small with its summary, the gradient "New Capture from Clipboard" CTA,
/// recent captures as draggable thumbnail rows, the theme chip strip, and the
/// explicit command rows with their shortcuts.
///
/// Titles, SF Symbols, and shortcuts come from `VitrineCommand` so the panel
/// and the application main menu never drift.
struct MenuBarContent: View {
    /// The long-lived stores retained by the status-item composition boundary.
    let environment: AppEnvironment
    /// The panel's transient feedback state is a UI lifecycle dependency, not a data
    /// store, so the controller supplies it explicitly beside the environment.
    let feedback: CaptureFeedbackPresenter
    /// Routes panel commands through the status-item composition boundary rather than
    /// letting this SwiftUI view discover app-owned windows.
    let navigation: MenuBarNavigation

    var settings: AppSettings { environment.appSettings }
    var recents: RecentsStore { environment.recents }

    /// Closes the panel after an action, mirroring how a native menu dismisses
    /// on selection. Injected by `StatusItemController`, which owns the popover this
    /// panel is presented in; it defaults to doing nothing so previews and tests can
    /// build the panel standalone.
    var dismiss = MenuBarDismissAction()

    /// Hotkey glyphs and purpose, refreshed by the controller each time the panel opens.
    var panelState = MenuBarPanelState()

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            // The next capture reads as one group: preview, summary, then its actions.
            VStack(alignment: .leading, spacing: 0) {
                capturePreview
                captureSummary
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                captureCTA
                presetCaptureMenu
                    .padding(.top, 10)
            }
            lastCaptureStatus
            recentsSection
            themeSection
            menuRows
        }
        .padding(14)
        .frame(width: 340)
        // Controls follow the user's macOS accent; `Color.accentColor` is the app's
        // brand asset in this repo, so use the token that reads the system accent.
        .tint(VitrineTokens.Accent.systemText)
        .chromeSurface(.popover)
        .environment(\.surfaceAppearance, settings.surfaceAppearance)
        .accessibilityContainerIdentifier("menubar-panel")
        .onExitCommand {
            dismiss()
        }
    }

    /// A one-off destination choice for the clipboard. This does not replace the
    /// user's default output preset; it only frames this render, so experimenting
    /// from the menu bar cannot silently change future captures.
    private var presetCaptureMenu: some View {
        Menu {
            ForEach(ExportPreset.all) { preset in
                Button {
                    dismiss.thenRunWithPreviousApp { previous in
                        QuickCapture.perform(
                            environment: environment,
                            feedback: feedback,
                            destinationPreset: preset,
                            returningFocusTo: previous)
                    }
                } label: {
                    Text(verbatim: preset.displayName)
                }
                .accessibilityIdentifier("menu-capture-preset-\(preset.id)")
            }
        } label: {
            HStack(spacing: VitrineTokens.Spacing.xs) {
                Image(systemName: "rectangle.3.group")
                    .accessibilityHidden(true)
                Text("Render Clipboard As…")
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(VitrineTokens.Text.secondary)
            .padding(.vertical, 5)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        // SwiftUI draws the label, so it keeps the quiet secondary ink in both appearances.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: .infinity)
        .accessibilityHint("Choose a destination size without changing the default preset")
        .accessibilityIdentifier("menu-capture-preset-picker")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            Text(verbatim: "Vitrine")
                .font(.system(size: VitrineTokens.FontSize.headline, weight: .bold))
                .foregroundStyle(VitrineTokens.Text.primary)
            Spacer(minLength: 0)
            if let glyphs = panelState.hotkeyGlyphs {
                KbdChip(glyphs: glyphs, purpose: panelState.hotkeyPurpose)
            }
        }
    }

    // MARK: - Capture CTA

    /// The full-width gradient capture action — the panel's primary command.
    @ViewBuilder private var captureCTA: some View {
        let command = VitrineCommand.newCapture
        let button = GradientCTAButton(fillsWidth: true, verticalPadding: 10) {
            Image(systemName: command.systemImageName)
                .font(.system(size: 12, weight: .semibold))
            Text(command.title)
        } action: {
            dismiss.thenRunWithPreviousApp { previous in
                QuickCapture.perform(
                    environment: environment, feedback: feedback, returningFocusTo: previous)
            }
        }
        .accessibilityIdentifier(command.accessibilityIdentifier)

        if let shortcut = command.swiftUIShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }

    private var capturesURLs: Bool {
        settings.treatURLsAsScreenshot && NetworkCapability.isURLCaptureEnabled
    }

    /// The next capture rendered small. Shown only when the panel may read the clipboard
    /// without asking (Always Allow), decided as the panel opens.
    @ViewBuilder private var capturePreview: some View {
        if panelState.showsClipboardPreview {
            MenuBarClipboardPreviewBox(
                subject: MenuBarClipboardPreview.subject(
                    content: panelState.clipboard, captureText: panelState.captureText,
                    isInspecting: panelState.isInspectingClipboard, capturesURLs: capturesURLs),
                style: settings.exportConfig,
                fixedSize: settings.effectiveFixedSize,
                capturesURLs: capturesURLs
            )
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("menu-capture-preview")
            // The summary below speaks the clipboard; only a rendered preview is a stop.
            .accessibilityHidden(panelState.captureText == nil)
        }
    }

    /// What the capture button will produce, updated live as the theme or clipboard changes.
    /// The row is always laid out because AppKit sizes the popover only when it opens.
    private var captureSummary: some View {
        let summary = MenuBarCaptureSummary.make(
            content: panelState.clipboard,
            themeName: settings.config.theme.displayName,
            destination: settings.selectedPreset,
            capturesURLs: capturesURLs)
        return ViewThatFits(in: .horizontal) {
            summaryRow(lead: summary?.lead ?? " ", look: summary?.look ?? "")
            summaryRow(lead: summary?.lead ?? " ", look: summary?.lookWithoutTheme ?? "")
        }
        .padding(.horizontal, 2)
        .help(summary?.line ?? "")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: summary?.accessibilityLabel ?? ""))
        .accessibilityHidden(summary == nil)
        .accessibilityIdentifier("menu-capture-summary")
    }

    /// The lead in the body voice and the look in the measure voice, as two ends of one row.
    private func summaryRow(lead: String, look: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: VitrineTokens.Spacing.xs) {
            if !lead.isEmpty {
                Text(verbatim: lead)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            if !look.isEmpty {
                MeasureText(
                    text: Text(verbatim: look), size: VitrineTokens.FontSize.caption,
                    color: VitrineTokens.Text.tertiary
                )
                .fixedSize()
            }
        }
        .lineLimit(1)
    }

    /// The last capture outcome plus any inline recovery actions.
    /// Hidden until a capture has run, so a clean launch shows no stale status.
    @ViewBuilder private var lastCaptureStatus: some View {
        if let last = feedback.lastFeedback {
            VStack(alignment: .leading, spacing: 4) {
                Label("Last capture: \(last.message)", systemImage: last.systemImageName)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .accessibilityIdentifier("menu-last-capture-status")
                ForEach(last.actions, id: \.self) { action in
                    Button(action.title) {
                        dismiss.thenRun {
                            feedback.run(action, environment: environment)
                        }
                    }
                    .buttonStyle(.link)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .accessibilityIdentifier("menu-recovery-\(action.accessibilityToken)")
                }
            }
        }
    }

    // MARK: - Recents

    private var recentsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                TokenGroupLabel(title: Text("Recents"))
                Spacer(minLength: 0)
                Button {
                    navigation.show(.recents)
                    dismiss()
                } label: {
                    Text("View All →")
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Accent.systemText)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("menu-recents-gallery")
            }

            if !recents.isEnabled, recents.captures.isEmpty {
                historyOffNotice
            } else if recents.captures.isEmpty {
                // Teach the core loop here — this panel is the first surface many users
                // open before any capture exists. The menu action works even when
                // the user has not opted in to a global shortcut.
                VStack(alignment: .leading, spacing: 2) {
                    Text("No recent captures")
                        .foregroundStyle(VitrineTokens.Text.secondary)
                    Text("Copy some code, then choose New Capture from Clipboard.")
                        .foregroundStyle(VitrineTokens.Text.tertiary)
                }
                .font(.system(size: VitrineTokens.FontSize.caption))
                .padding(.vertical, 4)
            } else {
                ForEach(Self.panelCaptures(from: recents.captures)) { capture in
                    RecentCaptureRow(
                        capture: capture,
                        theme: recents.theme(for: capture),
                        reopen: {
                            reopen(capture)
                            dismiss()
                        },
                        copyImage: { copyAgain(capture) },
                        copySource: { copySource(capture) },
                        dragItem: { dragItem(for: capture) },
                        dragPreview: { recents.thumbnail(for: capture) })
                }
            }
        }
    }

    /// With history off nothing new lands here, so say so instead of promising captures.
    private var historyOffNotice: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("History is off")
                .foregroundStyle(VitrineTokens.Text.secondary)
            Button {
                navigation.show(.settings)
                dismiss()
            } label: {
                Text("Turn on Keep recent captures in Settings ▸ General.")
                    .foregroundStyle(VitrineTokens.Accent.systemText)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("menu-history-off-settings")
        }
        .font(.system(size: VitrineTokens.FontSize.caption))
        .padding(.vertical, 4)
        .accessibilityIdentifier("menu-history-off")
    }

    /// The newest captures by date. The store lists pins first, which could keep a
    /// capture the user just made out of the three panel rows.
    static func panelCaptures(from captures: [Capture], limit: Int = 3) -> [Capture] {
        Array(
            captures.enumerated()
                .sorted { lhs, rhs in
                    lhs.element.date != rhs.element.date
                        ? lhs.element.date > rhs.element.date : lhs.offset < rhs.offset
                }
                .prefix(limit)
                .map(\.element))
    }

    // MARK: - Theme

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                TokenGroupLabel(title: Text("Theme"))
                Spacer(minLength: VitrineTokens.Spacing.xs)
                Button {
                    settings.applySurpriseStyle()
                } label: {
                    Label("Surprise Me", systemImage: "dice")
                        .font(.system(size: VitrineTokens.FontSize.caption, weight: .semibold))
                        .foregroundStyle(VitrineTokens.Accent.systemText)
                }
                .buttonStyle(.plain)
                .help("Apply the next curated style without changing your code")
                .accessibilityHint("Apply the next curated style without changing your code")
                .accessibilityIdentifier("menu-surprise-style-button")
            }
            ChipScroll(name: "menu-theme", topPadding: 5, bottomPadding: 4) {
                ForEach(ThemeChipColors.orderedBuiltIns) { theme in
                    themeChip(for: theme)
                        .chipScrollItem(
                            id: theme.id, isSelected: settings.config.theme.id == theme.id)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Theme")
        }
    }

    /// One named theme chip (`.tchip`): the selection outline when active.
    private func themeChip(for theme: Theme) -> some View {
        let isSelected = settings.config.theme.id == theme.id
        return Button {
            settings.selectTheme(theme)
        } label: {
            Text(verbatim: theme.displayName)
                .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                .foregroundStyle(
                    isSelected ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
                )
                .lineLimit(1)
                .fixedSize()
                .padding(.vertical, 4)
                .padding(.horizontal, 10)
                .selectionRing(isSelected, in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: theme.displayName))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Command rows

    /// The explicit menu rows — label + shortcut, nothing hidden behind icons.
    private var menuRows: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider()
                .overlay(VitrineTokens.Line.separator)
                .padding(.bottom, VitrineTokens.Spacing.xs)
            commandRow(.openEditor) {
                navigation.show(.editor)
            }
            commandRow(.newWebSnapshot) {
                navigation.show(.webSnapshot)
            }
            commandRow(.newSocialCard) {
                navigation.show(.socialCard)
            }
            commandRow(.settings) {
                navigation.show(.settings)
            }
            commandRow(.help) {
                navigation.show(.help)
            }
            commandRow(.about) {
                navigation.show(.about)
            }
            quitRow
        }
    }

    /// One hover-highlighted command row driven by a `VitrineCommand`: shared
    /// title, SF Symbol, keyboard shortcut, and accessibility identifier.
    @ViewBuilder
    private func commandRow(_ command: VitrineCommand, action: @escaping () -> Void) -> some View {
        let row = MenuPanelRow(
            title: command.title,
            systemImage: command.systemImageName,
            shortcutGlyphs: command.shortcutGlyphs
        ) {
            action()
            dismiss()
        }
        .accessibilityIdentifier(command.accessibilityIdentifier)

        if let shortcut = command.swiftUIShortcut {
            row.keyboardShortcut(shortcut)
        } else {
            row
        }
    }

    private var quitRow: some View {
        MenuPanelRow(
            title: String(localized: "Quit Vitrine"),
            systemImage: "power",
            shortcutGlyphs: "⌘Q"
        ) {
            navigation.terminateApplication()
        }
        .keyboardShortcut("q", modifiers: .command)
        .accessibilityIdentifier("command-quit")
    }

    // MARK: - Actions

    /// Loads a recent capture into the primary editor window and shows it. Builds the
    /// document over the app's default style so the recent's code/language/theme appear
    /// even if the editor is already open; a plain `show()` no longer clobbers an
    /// open window's per-window document.
    private func reopen(_ capture: Capture) {
        navigation.loadIntoPrimaryEditor(recents.document(for: capture, over: settings.config))
    }

    /// Re-renders a recent capture with the user's current output settings and
    /// copies the image — the row's hover action, so a past capture is one
    /// click from the clipboard again.
    private func copyAgain(_ capture: Capture) {
        // `exportConfig`, not `config`: every export surface renders through it so
        // the PRO Brand Kit watermark is applied at the export seam.
        let config = recents.document(for: capture, over: settings.exportConfig)
        let asks = !ExportPreflight(config, payload: .image).isClean
        dismiss.thenRunWithPreviousApp(ifAsking: asks) { previous in
            let focus = PromptFocus(
                returningTo: previous ?? AppActivation.frontmostOtherApplication())
            let prepared = ExportPreflightPrompt.prepareRecentsExport(
                config, payload: .image, action: .copy,
                resolve: { report, action, cfg in
                    focus.asking {
                        ExportPreflightPrompt.resolve(report, action: action, config: cfg)
                    }
                })
            focus.finish()
            guard let prepared else { return }
            var png: Data?
            let outcome = RenderedImageCopy.copy(prepared, settings: settings) { png = $0 }
            feedback.present(ExportFeedback.copyOutcome(outcome, pngBytes: png?.count))
            feedback.display.preview(
                png, behavior: settings.outputBehavior, reopen: feedback.routing.showRecents)
        }
    }

    /// The image Copy Image puts on the clipboard, rendered as the drag begins.
    /// Fails closed, and says so, when preflight detects unredacted sensitive content because
    /// a synchronous drag provider cannot run the confirmation sheet.
    func dragItem(for capture: Capture) -> NSItemProvider {
        let config = recents.document(for: capture, over: settings.exportConfig)
        guard ExportPreflight(config, payload: .image).isClean else {
            feedback.present(ExportFeedback.blockedDrag)
            return NSItemProvider()
        }
        guard let png = RenderedImageCopy.png(config, settings: settings) else {
            return NSItemProvider()
        }
        return CopyPreview.dragItem(png: png)
    }

    private func copySource(_ capture: Capture) {
        let config = recents.document(for: capture, over: settings.exportConfig)
        let asks = !ExportPreflight(config, payload: .transcript).isClean
        dismiss.thenRunWithPreviousApp(ifAsking: asks) { previous in
            let focus = PromptFocus(
                returningTo: previous ?? AppActivation.frontmostOtherApplication())
            let source = ExportPreflightPrompt.prepareRecentsSource(
                config,
                resolve: { report, action, cfg in
                    focus.asking {
                        ExportPreflightPrompt.resolve(report, action: action, config: cfg)
                    }
                })
            focus.finish()
            guard let source else { return }
            feedback.present(
                ExportFeedback.sourceCopyOutcome(
                    ExportManager.copySourceToPasteboard(
                        source, concealed: settings.outputBehavior.concealClipboard)))
        }
    }
}

// MARK: - Panel pieces

/// The small keyboard-glyph tag in the panel (`.kbd`): mono caption in a thin
/// bordered tag.
private struct KbdChip: View {
    let glyphs: String
    /// What the shortcut does. When set, VoiceOver announces it as the element's label
    /// and the glyphs as its value (e.g. "Capture hotkey: ⇧⌘S") instead of folding both
    /// into one concatenated, hard-to-localize label. Without it the glyphs are the
    /// label and there is no separate value.
    var purpose: String?

    var body: some View {
        let tag = Text(verbatim: glyphs)
            .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
            .foregroundStyle(VitrineTokens.Text.tertiary)
            .padding(.vertical, 2)
            .padding(.horizontal, 7)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
            )
            .accessibilityElement()
        if let purpose {
            tag.accessibilityLabel(Text(verbatim: purpose))
                .accessibilityValue(Text(verbatim: glyphs))
        } else {
            tag.accessibilityLabel(Text(verbatim: glyphs))
        }
    }
}

/// One recent capture as a thumbnail row (`.rrow`): a stylized mini card on
/// the brand gradient, the capture's first line and metadata, and compact image/source
/// copy actions. Clicking the row reopens the capture; dragging it drops the image.
private struct RecentCaptureRow: View {
    let capture: Capture
    let theme: Theme
    let reopen: () -> Void
    let copyImage: () -> Void
    let copySource: () -> Void
    let dragItem: () -> NSItemProvider
    /// Read only as a drag begins.
    let dragPreview: () -> NSImage?

    @State private var isHovered = false

    private static let thumbnailRadius: CGFloat = 7
    private static let dragPreviewWidth: CGFloat = 160

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: reopen) {
                rowContent
                    .padding(.trailing, 64)
            }
            .buttonStyle(.plain)
            .onDrag(dragItem) { dragImage }
            .accessibilityLabel(Text(verbatim: "\(capture.menuTitle), \(metadataLine)"))

            HStack(spacing: 4) {
                copyButton(
                    title: "Copy Image", systemImage: "doc.on.doc",
                    identifier: "menu-recent-copy-image", action: copyImage)
                copyButton(
                    title: "Copy Source", systemImage: "doc.text",
                    identifier: "menu-recent-copy-source", action: copySource)
            }
            .padding(.trailing, 6)
        }
        .onHover { isHovered = $0 }
        .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("menu-recent-row")
    }

    private func copyButton(
        title: LocalizedStringKey, systemImage: String, identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .frame(width: 26, height: 26)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }

    private var rowContent: some View {
        HStack(spacing: 10) {
            thumbnail
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: capture.menuTitle)
                    .font(.system(size: VitrineTokens.FontSize.subhead, weight: .medium))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: metadataLine)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                .fill(isHovered ? VitrineTokens.Chrome.tile : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous))
    }

    /// The cached render under the pointer, or the row's stylized card before one exists.
    @ViewBuilder private var dragImage: some View {
        if let dragPreview = dragPreview() {
            Image(nsImage: dragPreview)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: Self.dragPreviewWidth)
                .clipShape(
                    RoundedRectangle(cornerRadius: Self.thumbnailRadius, style: .continuous))
        } else {
            thumbnail
        }
    }

    /// Language · relative time · theme — the capture's visible context line.
    private var metadataLine: String {
        let time = capture.relativeDateText(using: Capture.shortDateFormatter)
        return "\(capture.language.displayName) · \(time) · \(theme.displayName)"
    }

    /// The 52×38 stylized thumbnail: a mini code card in the capture's theme
    /// color over the signature gradient.
    private var thumbnail: some View {
        let chip = ThemeChipColors.colors(for: theme)
        return RoundedRectangle(cornerRadius: Self.thumbnailRadius, style: .continuous)
            .fill(VitrineTokens.Gradients.signature)
            .frame(width: 52, height: 38)
            .overlay(
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 2) {
                        ForEach(Array(chip.dots.enumerated()), id: \.offset) { _, dot in
                            Circle().fill(dot).frame(width: 2.8, height: 2.8)
                        }
                    }
                    Capsule().fill(.white.opacity(0.4)).frame(width: 30, height: 2)
                    Capsule().fill(.white.opacity(0.25)).frame(width: 20, height: 2)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(chip.bg)
                        .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 2)
                )
                .padding(5)
            )
            .accessibilityHidden(true)
    }
}

/// One explicit command row (`.mrow`): icon + label + shortcut, with a neutral
/// wash under the pointer.
private struct MenuPanelRow: View {
    let title: String
    let systemImage: String
    var shortcutGlyphs: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 12))
                    .foregroundStyle(
                        isHovered ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
                    )
                    .frame(width: 15)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .foregroundStyle(VitrineTokens.Text.primary)
                Spacer(minLength: 0)
                if let shortcutGlyphs {
                    Text(verbatim: shortcutGlyphs)
                        .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
                        .foregroundStyle(
                            isHovered ? VitrineTokens.Text.secondary : VitrineTokens.Text.tertiary
                        )
                        .padding(.vertical, 2)
                        .padding(.horizontal, 7)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                        )
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, VitrineTokens.Spacing.xs)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? VitrineTokens.Chrome.toolHoverFill : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: 9)
        .onHover { isHovered = $0 }
        .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
    }
}

extension VitrineCommand {
    /// This command's shortcut as typed glyphs (e.g. `"⌘E"`), or `nil` when it
    /// has none — the panel shows shortcuts as visible `kbd` tags.
    var shortcutGlyphs: String? {
        guard let key = keyEquivalent, !key.isEmpty else { return nil }
        var glyphs = ""
        if modifiers.contains(.control) { glyphs += "⌃" }
        if modifiers.contains(.option) { glyphs += "⌥" }
        if modifiers.contains(.shift) { glyphs += "⇧" }
        if modifiers.contains(.command) { glyphs += "⌘" }
        return glyphs + key.uppercased()
    }
}
