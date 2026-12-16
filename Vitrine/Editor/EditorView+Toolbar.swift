import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

private enum EditorToolbarDensity: Equatable {
    case full
    case condensed
    case compact

    var annotationDensity: AnnotationToolbarDensity {
        switch self {
        case .full: .full
        case .condensed: .condensed
        case .compact: .compact
        }
    }

    var usesCompactCopyButton: Bool { self != .full }
    var foldsPinAndDefault: Bool { self != .full }
    var collapsesSecondaryActions: Bool { self == .compact }
    var spacing: CGFloat {
        switch self {
        case .full: 14
        // The default 1180 pt window must still fit the whole tool row.
        case .condensed: 12
        case .compact: 10
        }
    }
}

/// The editor's glass toolbar and the export/copy actions behind it.
extension EditorView {
    // MARK: - Toolbar (design system: glass band merged into the title bar)

    /// The glass toolbar: brand mark + title, the language picker, then the
    /// secondary export actions as bordered icon buttons and the gradient
    /// "Copy image" CTA. Each action mirrors its File-menu command,
    /// sharing the command's VoiceOver label and keyboard shortcut.
    var editorToolbar: some View {
        @ViewBuilder func contents(_ density: EditorToolbarDensity) -> some View {
            HStack(spacing: density.spacing) {
                // Just the app mark — the "Vitrine Editor" wordmark was redundant next to
                // the window and only crowded the toolbar.
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .accessibilityLabel("Vitrine Editor")

                // The recent-language order is app-wide, so read and record it there.
                Picker(
                    "Language",
                    selection: Binding(
                        get: { settings.style.language },
                        set: { language in
                            settings.selectLanguageFromUser(language)
                            environment.appSettings.noteLanguageUsed(language)
                        })
                ) {
                    ForEach(environment.appSettings.orderedLanguages) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .labelsHidden()
                .fixedSize()
                .help("The language used to syntax-highlight the code.")
                .accessibilityLabel("Language")
                .accessibilityIdentifier("language-picker")

                Spacer(minLength: 8)

                // The annotation tool palette lives in the title bar, so marks
                // are drawn with the cursor like a dedicated screenshot tool. Picking a
                // draw tool deselects any mark so its options show the new-draw style.
                AnnotationToolbar(
                    activeTool: $activeTool,
                    color: annotationStyleColor,
                    thickness: annotationStyleThickness,
                    stickerGlyph: $newStickerGlyph,
                    showsColor: annotationStyleUsesColor,
                    showsThickness: annotationStyleUsesThickness,
                    canUndo: annotationHistory.canUndo,
                    canRedo: annotationHistory.canRedo,
                    shortcutsActive: annotationContextActive,
                    onUndo: undoAnnotations,
                    onRedo: redoAnnotations,
                    hasSelection: selectedAnnotationID != nil,
                    onDuplicate: duplicateSelection,
                    canBringToFront: canBringSelectionToFront,
                    canSendToBack: canSendSelectionToBack,
                    onBringToFront: bringSelectionToFront,
                    onSendToBack: sendSelectionToBack,
                    density: density.annotationDensity,
                    onStyleEditEnded: endAnnotationEdit,
                    legend: annotationLegendEdit,
                    onLegendSubmitted: { stageFocused = selectedAnnotationID != nil }
                )
                .onChange(of: activeTool) { _, newTool in
                    if newTool != .select { selectedAnnotationID = nil }
                }

                Spacer(minLength: 8)

                copyOptionsMenu
                if !density.collapsesSecondaryActions {
                    iconButton(
                        .saveImage, "save-button", help: "Render and save the image as a file",
                        systemImage: "square.and.arrow.down",
                        action: saveImage)
                    iconButton(
                        .shareImage, "share-button", help: "Share the rendered image",
                        systemImage: "square.and.arrow.up", action: share)
                }
                if !density.foldsPinAndDefault {
                    pinSnapshotButton
                    if session.activeCastRecording != nil {
                        castVideoExportButton
                    }
                }
                if !density.collapsesSecondaryActions {
                    multiSizeExportButton
                    carouselExportButton
                }
                savePresetButton
                if density.foldsPinAndDefault {
                    editorActionsMenu(foldsExports: density.collapsesSecondaryActions)
                } else {
                    makeDefaultButton
                }

                commandPaletteButton
                copyImageCTA(compact: density.usesCompactCopyButton)
            }
        }

        return ViewThatFits(in: .horizontal) {
            contents(.full)
            contents(.condensed)
            contents(.compact)
        }
        .padding(.vertical, 10)
        .padding(.trailing, VitrineTokens.Spacing.md)
        // Clears the traffic lights, which overlay the leading edge of the band.
        .padding(.leading, 86)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(VitrineTokens.Line.border)
                .frame(height: Brand.Stroke.hairline)
        }
        .accessibilityContainerIdentifier("editor-toolbar")
        .accessibilityLabel("Toolbar")
        .sheet(
            item: $exportSheet,
            onDismiss: { castVideoSource = nil },
            content: editorExportSheet)
    }

    /// The gradient "Copy image" capsule — the window's primary action. Bound
    /// to the Copy Image command's shortcut so the menu and CTA stay in lockstep.
    @ViewBuilder func copyImageCTA(compact: Bool) -> some View {
        let button = GradientCTAButton {
            CopyImageCTALabel(confirmation: session.copyConfirmation, compact: compact)
        } action: {
            copyImage()
        }
        .help("Render and copy the image to the clipboard")
        .disabled(!settings.hasRenderableContent)
        .accessibilityLabel(VitrineCommand.copyImage.accessibilityLabel)
        .accessibilityIdentifier("copy-button")

        if let shortcut = VitrineCommand.copyImage.swiftUIShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }

    /// Narrower windows reach secondary actions through this menu, which keeps the primary
    /// copy action and the annotation controls from clipping out of the title bar. Compact
    /// windows fold the save, share and batch exports into it as well.
    func editorActionsMenu(foldsExports: Bool) -> some View {
        Menu {
            if foldsExports {
                Button(action: saveImage) {
                    Label(VitrineCommand.saveImage.title, systemImage: "square.and.arrow.down")
                }
                .disabled(!settings.hasRenderableContent)
                .accessibilityIdentifier("save-button")

                Button(action: share) {
                    Label(VitrineCommand.shareImage.title, systemImage: "square.and.arrow.up")
                }
                .disabled(!settings.hasRenderableContent)
                .accessibilityIdentifier("share-button")

                Divider()
            }

            Button(action: pinSnapshot) {
                Label("Pin snapshot", systemImage: "pin")
            }
            .disabled(!settings.hasRenderableContent)
            .accessibilityIdentifier("pin-snapshot-button")

            if let title = reproductionCommandTitle {
                Button(title, systemImage: "terminal", action: copyReproductionCommand)
                    .disabled(!settings.hasRenderableContent)
                    .accessibilityIdentifier("copy-reproduction-command-button")
            }

            if session.activeCastRecording != nil {
                Button(action: presentCastVideoExport) {
                    Label("Export Recording as Video…", systemImage: "film")
                }
                .accessibilityIdentifier("export-cast-video-button")
            }

            if foldsExports {
                Button(action: presentMultiSizeExport) {
                    Label(
                        entitlements.isUnlocked(.multiSizeExport)
                            ? "Export sizes" : "Export sizes — Requires PRO",
                        systemImage: "square.grid.2x2")
                }
                .disabled(!settings.hasRenderableContent)
                .accessibilityIdentifier("export-sizes-button")

                Button(action: presentCarouselExport) {
                    Label(
                        entitlements.isUnlocked(.carouselExport)
                            ? "Export carousel" : "Export carousel — Requires PRO",
                        systemImage: "rectangle.stack")
                }
                .disabled(!carouselCanOpen)
                .help(carouselHelp)
                .accessibilityIdentifier("export-carousel-button")
            }

            Divider()

            Button(action: session.makeDefault) {
                Label(
                    VitrineCommand.makeDefault.title,
                    systemImage: VitrineCommand.makeDefault.systemImageName)
            }
            .accessibilityIdentifier("make-default-button")
        } label: {
            GlassIconMenuLabel(systemImage: "ellipsis.circle")
        }
        .customLabelMenu()
        .fixedSize()
        .help("More editor actions")
        .accessibilityLabel("More editor actions")
        .accessibilityIdentifier("editor-actions-menu")
    }

    /// Renders and copies the image, then — by default — closes the editor window so
    /// it gets out of the way once its job is done. Users who copy more than
    /// once can keep it open from Settings.
    func copyImage() {
        ExportPreflightPrompt.afterAction {
            // *This* window, captured via `WindowAccessor`, so it never depends on `keyWindow`.
            session.copyImage(closing: editorWindow.value)
        }
    }

    /// A failed clipboard write leaves the editor open so the user can retry or save
    /// instead of losing the surface that explains the failure.
    static func shouldCloseAfterCopy(copied: Bool, preferenceEnabled: Bool) -> Bool {
        copied && preferenceEnabled
    }

    /// Renders and saves the image, confirming the outcome through the shared HUD so the
    /// toolbar Save button gives the same feedback as the File-menu command.
    /// A cancelled save panel is silent.
    func saveImage() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.save, EditorPresentation.savePayload(of: settings)) else {
                return
            }
            if let feedback = EditorImageSave.run(settings) {
                session.feedback(feedback)
            }
        }
    }

    /// The explicit alternative copy targets behind the rich-text icon:
    /// "Copy Highlighted Code" (syntax colors and font as RTF/HTML),
    /// "Copy as Markdown" (self-contained image plus source), and "Copy as Data
    /// URI" (`data:image/png;base64,…`). A menu so the
    /// one-click CTA stays the primary action while the developer-grade
    /// formats stay clearly labeled, one click away.
    var copyOptionsMenu: some View {
        Menu {
            Button("Export for Documentation", action: presentDocumentationExport)
                .disabled(!settings.hasRenderableContent)
                .accessibilityIdentifier("documentation-action")

            if !settings.style.usesImageContent {
                Button {
                    copyHighlightedCode()
                } label: {
                    Label(
                        VitrineCommand.copyHighlightedCode.title,
                        systemImage: VitrineCommand.copyHighlightedCode.systemImageName)
                }
                .accessibilityIdentifier("copy-highlighted-code-button")

                Button {
                    copyMarkdown()
                } label: {
                    Label(
                        VitrineCommand.copyMarkdown.title,
                        systemImage: VitrineCommand.copyMarkdown.systemImageName)
                }
                .accessibilityIdentifier("copy-markdown-button")

                // A reproducible link: the whole styled snapshot as a
                // `vitrine://open` URL a teammate can open to get your exact image.
                Button {
                    copyShareLink()
                } label: {
                    Label("Copy share link", systemImage: "link")
                }
                .accessibilityIdentifier("copy-share-link-button")
            }

            Button {
                copyDataURI()
            } label: {
                Label(
                    VitrineCommand.copyDataURI.title,
                    systemImage: VitrineCommand.copyDataURI.systemImageName)
            }
            .accessibilityIdentifier("copy-data-uri-button")
        } label: {
            GlassIconMenuLabel(systemImage: "doc.on.doc")
        }
        .customLabelMenu()
        .fixedSize()
        .help("Copy the code or image in alternate formats")
        .accessibilityLabel("More copy options")
        .accessibilityIdentifier("copy-options-menu")
        .disabled(!settings.hasRenderableContent)
    }

    /// The PRO multi-size export entry: when unlocked it opens the size picker; when
    /// locked it shows a discreet "PRO" badge and routes to the feature paywall.
    /// Disabled with the rest of the toolbar when there is no code to render.
    var multiSizeExportButton: some View {
        GlassIconButton(systemImage: "square.grid.2x2", action: presentMultiSizeExport)
            .overlay(alignment: .topTrailing) {
                if !entitlements.isUnlocked(.multiSizeExport) {
                    ProBadge().accessibilityHidden(true)
                }
            }
            .help("Export this snapshot to several platform sizes at once")
            .disabled(!settings.hasRenderableContent)
            .accessibilityLabel(Text("Export sizes"))
            .accessibilityValue(entitlements.proRequirementValue(for: .multiSizeExport))
            .accessibilityIdentifier("export-sizes-button")
    }

    /// The carousel export entry: split a long snippet into numbered
    /// slides for a carousel post. Same PRO gate as multi-size —
    /// it is the same batch-export family.
    var carouselExportButton: some View {
        GlassIconButton(systemImage: "rectangle.stack", action: presentCarouselExport)
            .overlay(alignment: .topTrailing) {
                if !entitlements.isUnlocked(.carouselExport) {
                    ProBadge().accessibilityHidden(true)
                }
            }
            .help(carouselHelp)
            .disabled(!carouselCanOpen)
            .accessibilityLabel(Text("Export carousel"))
            .accessibilityValue(entitlements.proRequirementValue(for: .carouselExport))
            .accessibilityIdentifier("export-carousel-button")
    }

    /// Terminal transcripts can't be cut by raw lines, and blur boxes are placed against
    /// the whole canvas, so neither can be carried onto slides safely.
    /// Moves the document's pinned carousel breaks as one undoable edit.
    static func setCarouselBreaks(
        _ pins: [Int], in settings: AppSettings, undoManager: UndoManager?
    ) {
        let previous = settings.style.carouselBreaks
        undoManager?.registerUndo(withTarget: settings) { settings in
            setCarouselBreaks(previous, in: settings, undoManager: undoManager)
        }
        undoManager?.setActionName(String(localized: "Move Break"))
        settings.style.carouselBreaks = pins
    }

    static func carouselAccepts(_ style: SnapshotConfig) -> Bool {
        carouselRule(for: style) == nil
    }

    /// Why this capture can't become slides, printed in the tooltip and in the sheet.
    static func carouselRule(for style: SnapshotConfig) -> LocalizedStringKey? {
        if style.language == .terminal {
            return "Carousel export isn't available for terminal captures"
        }
        if style.annotations.contains(where: { $0.kind == .blur }) {
            return "Remove blur boxes, or use Redact secrets, to export a carousel"
        }
        return nil
    }

    private var carouselHelp: LocalizedStringKey {
        Self.carouselRule(for: settings.style)
            ?? "Split the snippet into numbered carousel slides"
    }

    /// With PRO, a refused capture still opens the sheet, which says why. Without it the button
    /// stays off, so the paywall never sells something this capture can't use.
    static func carouselCanOpen(
        _ style: SnapshotConfig, hasRenderableContent: Bool, isUnlocked: Bool
    ) -> Bool {
        hasRenderableContent && !style.usesImageContent && (carouselAccepts(style) || isUnlocked)
    }

    private var carouselCanOpen: Bool {
        Self.carouselCanOpen(
            settings.style, hasRenderableContent: settings.hasRenderableContent,
            isUnlocked: entitlements.isUnlocked(.carouselExport))
    }

    /// Routes both toolbar densities through one presentation state and one sheet host.
    func presentMultiSizeExport() {
        ExportPreflightPrompt.afterAction {
            if entitlements.isUnlocked(.multiSizeExport),
                !clearsPreflight(
                    .export,
                    .file(
                        format: settings.export.format, altText: settings.style.altText,
                        sidecar: settings.export.textSidecar))
            {
                return
            }
            exportSheet = .multiSize(isUnlocked: entitlements.isUnlocked(.multiSizeExport))
        }
    }

    func presentCarouselExport() {
        ExportPreflightPrompt.afterAction {
            if entitlements.isUnlocked(.carouselExport), Self.carouselAccepts(settings.style),
                !clearsPreflight(.export, .image)
            {
                return
            }
            exportSheet = .carousel(isUnlocked: entitlements.isUnlocked(.carouselExport))
        }
    }

    @ViewBuilder
    func editorExportSheet(_ sheet: EditorExportSheet) -> some View {
        switch sheet {
        case .documentationExport:
            DocumentationExportSheet(
                config: settings.exportConfig,
                scale: CGFloat(settings.effectiveExportScale),
                fixedSize: settings.effectiveFixedSize,
                profile: settings.export.colorProfile, feedback: session.feedback)
        case .multiSizeExport:
            MultiSizeExportView(
                baseConfig: settings.exportConfig, format: settings.export.format,
                profile: settings.export.colorProfile, textSidecar: settings.export.textSidecar,
                feedback: session.feedback, presentation: session.presentation.batchExport,
                preflight: { payload in
                    clearsPreflight(.export, payload) ? settings.exportConfig : nil
                })
        case .multiSizePaywall:
            PaywallSheet(feature: .multiSizeExport, entitlements: entitlements)
        case .carouselExport:
            CarouselExportView(
                baseConfig: settings.exportConfig,
                profile: settings.export.colorProfile,
                feedback: session.feedback,
                presentation: session.presentation.batchExport,
                splitModel: session.carouselSplit,
                documentGeneration: settings.documentGeneration,
                pinBreaks: { [settings, undoManager] in
                    Self.setCarouselBreaks($0, in: settings, undoManager: undoManager)
                })
        case .carouselPaywall:
            PaywallSheet(feature: .carouselExport, entitlements: entitlements)
        case .stepsVideo:
            StepsVideoExportView(
                baseConfig: settings.exportConfig, fixedSize: settings.effectiveFixedSize,
                exportScale: settings.effectiveExportScale,
                profile: settings.export.colorProfile, feedback: session.feedback,
                presentation: session.presentation.batchExport,
                setDurations: { [settings, undoManager] in
                    Self.setCodeStepDurations($0, in: settings, undoManager: undoManager)
                })
        case .castVideo:
            // Held since the button press: the document can be replaced behind the sheet.
            if let loadedCast = castVideoSource {
                CastVideoExportView(
                    baseConfig: settings.exportConfig,
                    recording: loadedCast.recording,
                    sourceFilename: loadedCast.filename,
                    hasEdits: settings.documentCode != loadedCast.text,
                    fixedSize: settings.effectiveFixedSize,
                    exportScale: settings.effectiveExportScale,
                    profile: settings.export.colorProfile,
                    feedback: session.feedback,
                    preflight: session.presentation.resolvePreflight)
            }
        case .automationPaywall:
            PaywallSheet(feature: .automation, entitlements: entitlements)
        case .framePaywall:
            PaywallSheet(feature: .advancedFrames, entitlements: entitlements)
        }
    }

    /// Opens the `.cast` recording video exporter with the currently loaded recording.
    func presentCastVideoExport() {
        guard let recording = session.activeCastRecording else { return }
        castVideoSource = recording
        exportSheet = .castVideo
    }

    var castVideoExportButton: some View {
        GlassIconButton(systemImage: "film", action: presentCastVideoExport)
            .help("Export Recording as Video…")
            .accessibilityLabel("Export Recording as Video…")
            .accessibilityIdentifier("export-cast-video-button")
    }

    /// Opens the Save Preset prompt, named after the current theme.
    func promptToSavePreset() {
        savePresetName = settings.style.theme.displayName
        showSavePresetPrompt = true
    }

    /// The star: applies a saved style preset or saves the current style as a
    /// new one. Carries the legacy picker identifier so the UI tests keep
    /// addressing one stable element for style presets in the editor.
    var savePresetButton: some View {
        Menu {
            Button {
                settings.applySurpriseStyle()
            } label: {
                Label("Surprise Me", systemImage: "dice")
            }
            .accessibilityHint("Apply the next curated style without changing your code")
            .accessibilityIdentifier("editor-surprise-style-button")
            Divider()
            Section("Built-in") {
                ForEach(StylePreset.builtIns) { preset in
                    Button(action: { settings.applyStylePreset(preset, themes: themes) }) {
                        Text(preset.name)
                    }
                }
            }
            if !presets.userPresets.isEmpty {
                Section("Saved") {
                    ForEach(presets.userPresets) { preset in
                        Button(action: { settings.applyStylePreset(preset, themes: themes) }) {
                            Text(preset.name)
                        }
                    }
                }
            }
            Divider()
            Button("Save Current Style…", action: promptToSavePreset)
                .accessibilityIdentifier("editor-save-style-preset-button")
        } label: {
            GlassIconMenuLabel(systemImage: "paintpalette")
        }
        .customLabelMenu()
        .fixedSize()
        .help("Style presets — apply a saved or built-in look, or save the current style.")
        .accessibilityLabel("Style presets")
        .accessibilityIdentifier("editor-style-preset-picker")
    }

    /// Promotes this window's current style to the app-wide default. Distinct
    /// from the export buttons in that it is code-independent — adopting a look is
    /// meaningful even before any code is typed — so it does not disable on an empty
    /// editor. It mirrors the File-menu "Make This Window the Default" command.
    var makeDefaultButton: some View {
        GlassIconButton(systemImage: VitrineCommand.makeDefault.systemImageName) {
            session.makeDefault()
        }
        .help(
            "Make this window's style the default — theme, font, background, and output — for new windows and captures."
        )
        .accessibilityLabel(VitrineCommand.makeDefault.accessibilityLabel)
        .accessibilityIdentifier("make-default-button")
    }

    /// The mouse route to the ⌘K palette, which the zero-size button in `editorLayout`
    /// keeps reachable by keyboard from anywhere in the editor.
    var commandPaletteButton: some View {
        GlassIconButton(systemImage: "command") { showCommandPalette = true }
            .help("Command palette (⌘K)")
            .accessibilityLabel("Command palette")
            .accessibilityIdentifier("command-palette-button")
    }

    /// One bordered toolbar icon button mirroring a `VitrineCommand`: same
    /// VoiceOver label and keyboard shortcut as its File-menu counterpart.
    @ViewBuilder
    func iconButton(
        _ command: VitrineCommand, _ identifier: String, help: String, systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        let button = GlassIconButton(systemImage: systemImage, action: action)
            .help(help)
            .disabled(!settings.hasRenderableContent)
            .accessibilityLabel(command.accessibilityLabel)
            .accessibilityIdentifier(identifier)

        if let shortcut = command.swiftUIShortcut {
            button.keyboardShortcut(shortcut)
        } else {
            button
        }
    }

    /// Pin the current render in a floating always-on-top reference window,
    /// so an error/design stays visible while you work against it.
    var pinSnapshotButton: some View {
        GlassIconButton(systemImage: "pin", action: pinSnapshot)
            .help("Pin the snapshot in a floating window that stays on top")
            .disabled(!settings.hasRenderableContent)
            .accessibilityLabel("Pin snapshot")
            .accessibilityIdentifier("pin-snapshot-button")
    }

    func pinSnapshot() {
        do {
            let image = try ExportManager.renderNSImageChecked(
                settings.exportConfig, scale: CGFloat(settings.effectiveExportScale),
                fixedSize: settings.effectiveFixedSize,
                profile: settings.export.colorProfile)
            session.presentation.pin(image)
        } catch let error {
            session.feedback(ExportFeedback.renderFailure(error))
        }
    }

    // MARK: - Export/share actions

    func share() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.share, .image) else { return }
            do throws(RenderBudgetError) {
                let image = try ExportManager.renderNSImageChecked(
                    settings.exportConfig, scale: CGFloat(settings.effectiveExportScale),
                    fixedSize: settings.effectiveFixedSize, profile: settings.export.colorProfile)
                session.presentation.share(image, relativeTo: editorWindow.value?.contentView)
            } catch let error {
                session.feedback(ExportFeedback.renderFailure(error))
            }
        }
    }

    /// Copies the rendered image to the clipboard as a `data:image/png;base64,…`
    /// URI string, honoring the active preset's framing.
    func copyDataURI() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.copy, .image) else { return }
            session.feedback(
                ExportFeedback.copyOutcome(
                    RichPasteboard.copyDataURIOutcome(
                        for: settings.exportConfig,
                        scale: CGFloat(settings.effectiveExportScale),
                        fixedSize: settings.effectiveFixedSize,
                        profile: settings.export.colorProfile,
                        concealed: settings.outputBehavior.concealClipboard)))
        }
    }

    /// Copies a self-contained Markdown image embed followed by the visible,
    /// redaction-safe source in a language-tagged code fence.
    func copyMarkdown() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.copy, .text) else { return }
            session.feedback(
                ExportFeedback.copyOutcome(
                    RichPasteboard.copyMarkdownOutcome(
                        for: settings.exportConfig,
                        scale: CGFloat(settings.effectiveExportScale),
                        fixedSize: settings.effectiveFixedSize,
                        profile: settings.export.colorProfile,
                        concealed: settings.outputBehavior.concealClipboard)))
        }
    }

    /// Copies the highlighted code as styled RTF/HTML, preserving the syntax colors
    /// and the selected font.
    func copyHighlightedCode() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.copy, .text) else { return }
            session.feedback(
                ExportFeedback.sourceCopyOutcome(
                    RichPasteboard.copyHighlightedCode(
                        for: settings.config,
                        concealed: settings.outputBehavior.concealClipboard)))
        }
    }

    /// Copies a self-contained `vitrine://open` link that reproduces this snapshot. The
    /// link carries redaction-safe text and no local file references; an image background
    /// degrades to the default gradient.
    func copyShareLink() {
        ExportPreflightPrompt.afterAction {
            guard clearsPreflight(.copy, .transcript) else { return }
            do {
                let url = try SnapshotShareLink.url(for: SharedSnapshot(capturing: settings.config))
                let copied = ClipboardWriter.copy(
                    url.absoluteString, concealed: settings.outputBehavior.concealClipboard)
                session.feedback(ExportFeedback.shareLinkCopyOutcome(copied))
            } catch SnapshotShareLink.ShareLinkError.tooLarge {
                session.feedback(
                    Notifier.failure(
                        String(localized: "This snapshot is too large to share as a link")))
            } catch {
                session.feedback(
                    Notifier.failure(String(localized: "Couldn't copy the share link")))
            }
        }
    }
}
