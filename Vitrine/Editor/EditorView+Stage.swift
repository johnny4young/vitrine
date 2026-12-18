import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering
import os

/// The editor's three columns: the code input, the ambient preview stage, and the
/// inspector.
extension EditorView {
    // MARK: - Columns

    /// The code-input column on glass: a "CODE" header with the line count and
    /// the format action, the live-highlighted editor, then the alt text and steps.
    var codeColumn: some View {
        VStack(spacing: 0) {
            codeColumnSource
            codeColumnFooter
        }
        .background(.ultraThinMaterial)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(VitrineTokens.Line.border)
                .frame(width: Brand.Stroke.hairline)
        }
        .onChange(of: settings.style.foregroundImage) { _, _ in
            imageProcessing.cancel()
        }
        .onDisappear {
            dropTask?.cancel()
            dropTask = nil
            imageProcessing.cancel()
        }
    }

    /// The header and the code or image: the drop target, so text dropped on the alt-text
    /// field below never replaces the document.
    private var codeColumnSource: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TokenGroupLabel(
                    title: settings.style.usesImageContent ? Text("Image") : Text("Code"))
                Spacer(minLength: 0)
                // The line count + format action are code-only; a beautified image hides them.
                if !settings.style.usesImageContent {
                    CodeLineCountLabel(settings: settings)
                        .lineLimit(1)
                    if !session.livingSnapshot.isActive {
                        livingSnapshotMenu
                    }
                    addCodeStepButton
                    formatButton
                }
            }
            .padding(.top, VitrineTokens.Spacing.sm)
            .padding(.horizontal, 18)

            if settings.style.usesImageContent {
                imagePanel
            } else {
                VStack(spacing: 0) {
                    if session.livingSnapshot.isActive {
                        livingSnapshotMenu
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 18)
                            .padding(.vertical, VitrineTokens.Spacing.xs)
                    }
                    livingSnapshotNotice
                    LargeDocumentHighlightNotice(settings: settings)
                    CodeDocumentEditor(
                        settings: settings,
                        reindentOnPaste: environment.appSettings.reindentOnPaste,
                        pasteFromClipboard: pasteFromClipboard,
                        beginPastedDocument: beginPastedDocument,
                        leaveAnnotationContext: leaveAnnotationContext,
                        carouselSplit: session.carouselSplit,
                        thumbnails: session.presetThumbnails,
                        entitlements: entitlements,
                        isCollapsed: isCanvasMode)
                }
            }
        }
        // Accept a dropped source file or selected text. `.onDrop` with UTType
        // payloads is the current API; the bounded item-provider bridge runs in one
        // owned task so a replacement drop or disappearing editor cancels it.
        .onDrop(of: Self.droppableTypes, isTargeted: $isDropTargeted, perform: acceptDrop)
        .overlay { dropAffordance }
        .accessibilityContainerIdentifier("editor-drop-target")
    }

    /// The capture's description under its source, then the code's steps.
    private var codeColumnFooter: some View {
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.md) {
            AlternativeTextField(
                settings: settings, altText: settings.style.altText,
                usesImageContent: settings.style.usesImageContent,
                foregroundImage: settings.style.foregroundImage, stageRegions: stageRegions)
            if !settings.style.usesImageContent, !settings.style.codeSteps.isEmpty {
                VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
                    TokenGroupLabel(title: Text("Steps"))
                        .accessibilityHidden(true)
                    codeStepStrip
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, VitrineTokens.Spacing.sm)
        .padding(.bottom, 18)
    }

    static let droppableTypes: [UTType] = [.image, .fileURL, .text]

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        dropTask?.cancel()
        dropTask = Task { await handleDrop(providers) }
        return true
    }

    /// Compact access to the explicit, session-only file connection: an icon in the code
    /// header as the entry point, then a chip on its own row, because the header has no
    /// room for a file name beside the line count and the format action.
    var livingSnapshotMenu: some View {
        Menu {
            if session.livingSnapshot.isActive {
                Text("Watching \(session.livingSnapshot.displayName)")
                Button("Reload from File") {
                    session.livingSnapshot.reloadFromDisk()
                }
                Button("Open Different Live File…") {
                    openLivingSnapshotFile()
                }
                Divider()
                Button("Stop Watching", role: .destructive) {
                    session.livingSnapshot.stop()
                }
            } else {
                Button("Open Live File…") {
                    openLivingSnapshotFile()
                }
            }
        } label: {
            if session.livingSnapshot.isActive {
                livingSnapshotChip
            } else {
                livingSnapshotStatusIcon
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
        }
        .customLabelMenu(cornerRadius: session.livingSnapshot.isActive ? 13 : 4)
        // Only the chip gives up width, for its file name.
        .fixedSize(horizontal: !session.livingSnapshot.isActive, vertical: true)
        .help(livingSnapshotHelp)
        .accessibilityLabel("Live file")
        .accessibilityValue(session.livingSnapshot.isActive ? livingSnapshotAccessibilityValue : "")
        .accessibilityIdentifier("living-snapshot-menu")
    }

    /// The watched file as a first-class source: its state in both symbol and word, then
    /// the name, which gives way first in the narrow code header.
    private var livingSnapshotChip: some View {
        HStack(spacing: 5) {
            if session.livingSnapshot.status == .watching {
                Circle()
                    .fill(livingSnapshotColor)
                    .frame(width: 7, height: 7)
            } else {
                livingSnapshotStatusIcon
            }
            Text(verbatim: livingSnapshotStatusTitle)
                .fixedSize()
            Text(verbatim: session.livingSnapshot.displayName)
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
        }
        .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
        .foregroundStyle(VitrineTokens.Text.secondary)
        .padding(.horizontal, 8)
        .frame(height: 26)
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
        )
        .contentShape(Capsule(style: .continuous))
    }

    private var livingSnapshotStatusIcon: some View {
        Image(systemName: livingSnapshotSystemImage)
            .foregroundStyle(livingSnapshotColor)
    }

    private var livingSnapshotStatusTitle: String {
        switch session.livingSnapshot.status {
        case .inactive, .watching: String(localized: "Live")
        case .changeAvailable: String(localized: "Changed")
        case .unavailable: String(localized: "Unavailable")
        }
    }

    private var livingSnapshotAccessibilityValue: String {
        "\(livingSnapshotStatusTitle), \(session.livingSnapshot.displayName)"
    }

    @ViewBuilder var livingSnapshotNotice: some View {
        switch session.livingSnapshot.status {
        case .changeAvailable:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                    .foregroundStyle(.orange)
                Text("Saved file changed.")
                    .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                Spacer(minLength: 2)
                Button("Reload") {
                    session.livingSnapshot.reloadFromDisk()
                }
                Button("Keep") {
                    session.livingSnapshot.keepEditing()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))
            .overlay(alignment: .bottom) {
                Rectangle().fill(VitrineTokens.Line.border).frame(height: Brand.Stroke.hairline)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("living-snapshot-change-notice")
        case .unavailable:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Live file unavailable.")
                    .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                Spacer(minLength: 2)
                Button("Retry") {
                    session.livingSnapshot.reloadFromDisk()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))
            .overlay(alignment: .bottom) {
                Rectangle().fill(VitrineTokens.Line.border).frame(height: Brand.Stroke.hairline)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("living-snapshot-unavailable-notice")
        case .inactive, .watching:
            EmptyView()
        }
    }

    var livingSnapshotSystemImage: String {
        switch session.livingSnapshot.status {
        case .inactive: "doc.badge.plus"
        case .watching: "arrow.triangle.2.circlepath.circle.fill"
        case .changeAvailable: "exclamationmark.arrow.triangle.2.circlepath"
        case .unavailable: "exclamationmark.triangle.fill"
        }
    }

    var livingSnapshotColor: Color {
        switch session.livingSnapshot.status {
        case .watching: .green
        case .changeAvailable, .unavailable: .orange
        case .inactive: VitrineTokens.Text.tertiary
        }
    }

    var livingSnapshotHelp: String {
        switch session.livingSnapshot.status {
        case .inactive:
            String(localized: "Open a file and refresh this editor when it is saved")
        case .watching:
            String(localized: "Watching \(session.livingSnapshot.displayName) for saved changes")
        case .changeAvailable:
            String(
                localized:
                    "A saved change is waiting because this editor has local edits or marks. Reload replaces them."
            )
        case .unavailable:
            String(localized: "The live file is temporarily unavailable")
        }
    }

    /// Replaces the code editor when a beautified image is the content: a thumbnail of the
    /// loaded image, a hint that dropping replaces it, and a button to remove it (which
    /// returns the column to the code editor). The whole column is still a drop target.
    var imagePanel: some View {
        VStack(spacing: 14) {
            if let reference = settings.style.foregroundImage,
                let image = foregroundImageStore.image(for: reference)
            {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(VitrineTokens.Line.border))
            }
            Text("Drop a new image here to replace it.")
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
                .multilineTextAlignment(.center)
            // OCR the beautified image back into copyable text — the
            // reverse of the copyable-text sidecar, fully on-device via Vision.
            Button {
                copyTextFromImage()
            } label: {
                Label("Copy text from image", systemImage: "text.viewfinder")
            }
            .disabled(imageProcessing.isProcessing)
            .help("Recognize the image's text on-device and copy it")
            .accessibilityIdentifier("copy-image-text-button")
            // OCR the image, then cover regions whose text looks like a secret.
            Button {
                redactImageSecrets()
            } label: {
                Label("Redact secrets", systemImage: "eye.slash")
            }
            .disabled(imageProcessing.isProcessing)
            .help("Scan the image on-device and cover regions that look like secrets")
            .accessibilityIdentifier("redact-image-secrets-button")
            if let operation = imageProcessing.operation {
                let status = Text(
                    operation == .copyText ? "Recognizing text…" : "Redacting secrets…")
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(status)
                        .accessibilityIdentifier("image-processing-status")
                    status
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    Button("Cancel") {
                        imageProcessing.cancel()
                    }
                    .controlSize(.small)
                    .accessibilityLabel("Cancel image processing")
                    .accessibilityIdentifier("cancel-image-processing-button")
                }
            }
            Button(role: .destructive) {
                imageProcessing.cancel()
                // Marks and alt text described the screenshot, not the code beneath it.
                settings.style.clearContentMarks()
                settings.noteDocumentReplaced()
            } label: {
                Text("Remove image")
            }
            .accessibilityIdentifier("remove-image-button")
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Recognizes the beautified image's text on-device and copies it. Only the
    /// character count is logged, never the recognized text.
    func copyTextFromImage() {
        guard let reference = settings.style.foregroundImage,
            let image = foregroundImageStore.image(for: reference),
            let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        let settings = self.settings
        let feedback = session.feedback
        let behavior = settings.outputBehavior
        imageProcessing.start(
            .copyText,
            work: {
                try await ImageTextExtractor.recognizeText(in: cgImage)
            },
            publish: { text in
                guard settings.style.foregroundImage == reference else { return }
                guard !text.isEmpty else {
                    feedback(Notifier.confirmation(String(localized: "No text found in the image")))
                    return
                }
                let copied = ClipboardWriter.copy(text, concealed: behavior.concealClipboard)
                if copied {
                    Log.export.notice(
                        "Copied recognized image text (\(text.count, privacy: .public) chars)")
                }
                feedback(ExportFeedback.imageTextCopyOutcome(copied))
            },
            onFailure: { _ in
                guard settings.style.foregroundImage == reference else { return }
                Log.export.error("Image text recognition failed")
                feedback(
                    Notifier.failure(String(localized: "Couldn't recognize text in the image")))
            })
    }

    /// Redacts secrets in the beautified image: recognize text regions on-device, cover
    /// the ones `SecretScanner` flags, and replace the
    /// foreground image with the redacted copy so the secret is gone from the exported
    /// bytes — not merely hidden behind an overlay that a frame/padding offset could
    /// misplace. The redaction paints the image's own pixels, so it is correct whatever
    /// frame is applied, and destructive by design (a covered secret cannot be
    /// recovered). Only the count of redactions is logged, never the text.
    func redactImageSecrets() {
        guard let reference = settings.style.foregroundImage,
            let image = foregroundImageStore.image(for: reference),
            let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return }
        let settings = self.settings
        let store = foregroundImageStore
        let feedback = session.feedback
        imageProcessing.start(
            .redactSecrets,
            work: { () async throws -> (ImageReference, Int)? in
                let lines = try await ImageTextExtractor.recognizeLines(in: cgImage)
                try Task.checkCancellation()
                guard settings.style.foregroundImage == reference else { throw CancellationError() }
                guard
                    let result = try await ImageSecretRedactor.redactedPNG(
                        in: cgImage, recognizedLines: lines)
                else {
                    return nil
                }
                try Task.checkCancellation()
                let newReference = try await store.importImageConcurrently(
                    data: result.data, preferredExtension: "png")
                guard await store.preloadImage(for: newReference) != nil else {
                    throw BackgroundImageStore.ImportError.notAnImage
                }
                try Task.checkCancellation()
                return (newReference, result.regionCount)
            },
            publish: { result in
                guard settings.style.foregroundImage == reference else { return }
                guard let (newReference, count) = result else {
                    feedback(
                        Notifier.confirmation(String(localized: "No secrets found in the image")))
                    return
                }
                settings.style.foregroundImage = newReference
                Log.export.notice("Redacted image secrets (\(count, privacy: .public) regions)")
                feedback(Notifier.confirmation(String(localized: "Secrets redacted")))
            },
            onFailure: { _ in
                guard settings.style.foregroundImage == reference else { return }
                Log.export.error("Image secret redaction failed")
                feedback(
                    Notifier.failure(String(localized: "Couldn't redact secrets in the image")))
            })
    }

    /// The 26 pt format action in the code header — the mouse route to the
    /// same undo-aware behavior as the ⌥⌘F command.
    var formatButton: some View {
        Button {
            session.codeFormat.formatEditor(
                in: NSApp.keyWindow, language: settings.style.language)
        } label: {
            Image(systemName: VitrineCommand.formatCode.systemImageName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .frame(width: 26, height: 26)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: 8, padding: 2)
        .help("Tidy the code: re-indent JSON, or strip the indentation shared by every line.")
        .accessibilityLabel(VitrineCommand.formatCode.accessibilityLabel)
        .accessibilityIdentifier("format-button")
        .disabled(settings.documentIsEmpty)
    }

    // MARK: - Stage

    /// The stage: the preview card in a lit case, always scaled to fit. The card throws a
    /// shadow tinted by its background, its top and right edges are measured in output
    /// points, and a caption under it names the piece and reports its format and checks.
    var previewStage: some View {
        @Bindable var brandKit = brandKit
        let previewLook = stagePreviewLook
        return GeometryReader { proxy in
            // The card's measured size reaches this content through `PreviewCardStage`,
            // which reads it in its own body. See `PreviewCardGeometry` for why the
            // editor's body must not read it.
            PreviewCardStage(geometry: cardGeometry, stageSize: proxy.size) { canvasSize in
                // The preview mirrors the active preset's framing, so selecting a
                // fixed-size preset (e.g. OpenGraph 1200×630) updates the canvas
                // immediately. The interactive annotation overlay is a sibling at
                // the canvas's natural size, so it shares the canvas coordinate space and
                // scales with it — a pointer drag maps straight to normalized
                // annotation coordinates. Top-aligned, because a legend band extends
                // the card below that coordinate space.
                let destination = settings.effectiveFixedSize
                let document = settings.documentGeneration
                let canvasConfig = stageCanvasConfig
                ZStack(alignment: .top) {
                    ThemeFadingCanvas(
                        canvas: SnapshotCanvas(
                            config: canvasConfig, fixedSize: destination,
                            codeStepAnimation: codeStepAnimation),
                        // Both only grow, so the sum changes whenever either does.
                        fadeGeneration: codeStepFade + session.stagePreview.generation
                    )
                    .fixedSize()
                    .onGeometryChange(for: PreviewCardGeometry.Measurement.self) {
                        .init(size: $0.size, destination: destination, document: document)
                    } action: {
                        cardGeometry.record($0)
                    }
                    .onPreferenceChange(CounterLegendReportKey.self) {
                        cardGeometry.legendHeight = $0.height
                        cardGeometry.legendDropped = $0.dropped
                    }
                    .onPreferenceChange(DiffCommentPositionsKey.self) {
                        diffCommentPositions = $0
                    }
                    // Marks the export's transparent pixels, and only those.
                    .background {
                        if case .transparent = stageBackground {
                            TransparencyGrid()
                        }
                    }
                    .compositingGroup()
                    .shadow(color: ambientShadowColor, radius: 24, x: 0, y: 24)
                    // Expose the canvas text as children: as one aggregate element,
                    // automated drags on annotation endpoint handles stop landing.
                    .accessibilityElement(children: .contain)
                    .modifier(
                        StageRegionRouting(
                            model: stageRegions, config: previewConfig, canvasSize: canvasSize,
                            isCanvasMode: isCanvasMode,
                            isEnabled: activeTool == .select && selectedAnnotationID == nil
                                && editingAnnotationID == nil))
                    AnnotationEditingOverlay(
                        settings: settings, selection: $selectedAnnotationID,
                        editingAnnotationID: $editingAnnotationID,
                        canvasSize: canvasSize, activeTool: activeTool,
                        drawColor: newDrawColor, drawThickness: newDrawThickness,
                        stickerGlyph: newStickerGlyph,
                        snapper: cardGeometry.snapper,
                        onBeginEdit: beginAnnotationEdit,
                        onEndEdit: endAnnotationEdit,
                        placedComments: diffCommentPositions)
                    // Free-placement: drag the brand mark anywhere on the canvas. The
                    // handle shares the canvas coordinate space (a sibling at cardSize),
                    // so a drag maps straight to the normalized brand-kit position.
                    if previewConfig.watermark?.placement == .free {
                        FreeWatermarkDragHandle(
                            position: $brandKit.brandKit.freePosition,
                            contentRect: CGRect(origin: .zero, size: canvasSize))
                    }
                    // Safe-area guide: editor-only chrome over the preview —
                    // never part of the export, which is why it lives here beside the
                    // annotation overlay rather than inside SnapshotCanvas.
                    if showsSafeAreaGuides {
                        SafeAreaGuideOverlay(
                            canvasSize: canvasSize,
                            code: previewConfig.sidecarText,
                            showsGuideRect: settings.effectiveFixedSize != nil)
                    }
                }
                // The canvas shares this stack's origin, so its anchors resolve to canvas points.
                .backgroundPreferenceValue(CanvasSnapAnchorsKey.self) { anchors in
                    GeometryReader { proxy in
                        Color.clear.onChange(of: anchors.resolved(in: proxy), initial: true) {
                            cardGeometry.snapper.layout = $1
                        }
                    }
                    .accessibilityHidden(true)
                }
                .overlayPreferenceValue(DiffHunkHeaderFramesKey.self) { headers in
                    if !headers.isEmpty {
                        DiffHunkStageToggles(
                            settings: settings, headers: headers, code: canvasConfig.code,
                            cardIsDark: HighlightManager.shared.drawsDarkCard(
                                canvasConfig.theme),
                            geometry: cardGeometry, stageSize: proxy.size,
                            isInteractive: activeTool == .select)
                    }
                }
                // Route arrow keys to a selected mark without competing with code-editor
                // navigation when the annotation canvas has no selection.
                .focusable(selectedAnnotationID != nil && editingAnnotationID == nil)
                .focused($stageFocused)
                .focusEffectDisabled()
                .onChange(of: selectedAnnotationID) { _, id in
                    // A Duplicate pressed from the keyboard keeps the toolbar's focus.
                    if markToolbarFocused, id != nil { return }
                    stageFocused = id != nil && editingAnnotationID == nil
                }
                .onChange(of: editingAnnotationID) { _, id in
                    stageFocused = id == nil && selectedAnnotationID != nil
                }
                .onKeyPress(
                    keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, .deleteForward],
                    action: markKeyPress
                )
                // Buttons take focus only with macOS keyboard navigation on, as elsewhere.
                .onKeyPress(keys: [.tab]) { press in
                    guard press.modifiers.isEmpty, activeTool == .select,
                        NSApp.isFullKeyboardAccessEnabled
                    else { return .ignored }
                    markToolbarFocused = true
                    return .handled
                }
                .onExitCommand(perform: clearAnnotationSelection)
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { stageSize = $0 }
        .clipped()
        .overlay {
            ZStack {
                StageMeasures(settings: settings, geometry: cardGeometry, stageSize: stageSize)
                    .opacity(previewLook == nil ? 1 : 0)
                    .accessibilityHidden(previewLook != nil)
                if let previewLook {
                    StagePreviewBanner(
                        look: previewLook, geometry: cardGeometry, stageSize: stageSize
                    )
                    .transition(.opacity)
                }
            }
            .motionSensitiveAnimation(.easeOut(duration: 0.22), value: previewLook)
        }
        // Once applied, by a click or any other route, the look is no longer a preview.
        .onChange(of: previewLook == nil && session.stagePreview.look != nil) { _, applied in
            if applied { session.stagePreview.present(nil) }
        }
        .background { StagePreviewInactiveWatcher(model: session.stagePreview) }
        // An inset, so the card fits above the caption instead of under it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            StageCaption(
                settings: settings, config: previewConfig,
                previewedOver: previewLook == nil ? nil : settings.renderConfiguration,
                geometry: cardGeometry,
                stageSize: stageSize,
                watchedFile: session.livingSnapshot.isActive
                    ? session.livingSnapshot.displayName : nil,
                stageRegions: stageRegions, isCanvasMode: isCanvasMode)
        }
        // One strip, so the fit readout, the recipe bar and the canvas button make room for
        // each other. The bar is sized first and the two sides split what is left, so it
        // stays centered.
        .overlay(alignment: .top) {
            HStack(alignment: .top, spacing: VitrineTokens.Spacing.xs) {
                // The spacer keeps this side when the readout has nothing to show.
                HStack(spacing: 0) {
                    StageFitLabel(geometry: cardGeometry, stageSize: stageSize)
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                RecipeAppliedBar(session: session, settings: settings)
                    .layoutPriority(1)
                CanvasModeButton(isCanvasMode: isCanvasMode) { session.isCanvasMode.toggle() }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        // An inset, not an overlay, so the card fits above the dock instead of under it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isCanvasMode {
                CanvasDock(
                    settings: settings, themes: themes, presets: presets,
                    entitlements: entitlements, legibility: legibility,
                    presetThumbnails: session.presetThumbnails, stageRegions: stageRegions,
                    magicBackground: session.magicBackground,
                    presentFramePaywall: { exportSheet = .framePaywall }
                )
                .markToolbarAvoids()
            }
        }
        // The code column is the drop target until canvas mode collapses it.
        .onDrop(
            of: isCanvasMode ? Self.droppableTypes : [], isTargeted: $isDropTargeted,
            perform: acceptDrop
        )
        .overlay { if isCanvasMode { dropAffordance } }
        .background {
            StageLighting(
                geometry: cardGeometry, stageSize: stageSize, tint: stageTint,
                confirmation: session.copyConfirmation)
        }
        // Last, outside the preview's scale: it keeps its size and never reaches an export.
        // Stage chrome joins `MarkToolbarAnchors.avoiding` to keep the toolbar off it.
        .overlayPreferenceValue(MarkToolbarAnchorsKey.self) { anchors in
            if let mark = anchors.mark {
                GeometryReader { proxy in
                    MarkToolbarPlacer(
                        mark: proxy[mark], avoiding: anchors.avoiding.map { proxy[$0] },
                        stage: proxy.size
                    ) { popoverEdge, holdPlace in
                        AnnotationMarkToolbar(
                            color: annotationStyleColor, thickness: annotationStyleThickness,
                            showsColor: annotationStyleUsesColor,
                            showsThickness: annotationStyleUsesThickness,
                            popoverEdge: popoverEdge, focus: $markToolbarFocused,
                            onStyleEditEnded: endAnnotationEdit, onSizeDragging: holdPlace,
                            onDuplicate: duplicateSelection, onMarkKey: markKeyPress,
                            onExit: { stageFocused = selectedAnnotationID != nil },
                            arrowStyle: selectedMarkStyle(\.arrowStyle) { $0.arrowStyle = $1 },
                            magnifier: selectedMarkStyle({
                                $0.kind == .rectangle && canMagnify($0) ? $0.isMagnifier : nil
                            }) {
                                $0.isMagnifier = $1
                            },
                            stroke: selectedMarkStyle({ $0.supportsStrokeStyle ? $0.stroke : nil })
                            {
                                $0.stroke = $1
                            })
                    }
                }
            }
        }
        .layoutPriority(EditorLayout.stageLayoutPriority)
        // A container, so the canvas text and the inline callout field keep their own ids.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-preview-stage")
        // Keep high-frequency text observation in a tiny sibling. The expensive
        // SnapshotCanvas receives only the staged value and is equatable, so raw
        // keystrokes can restart the debounce without rebuilding the render subtree.
        .background {
            PreviewCodeSynchronizer(settings: settings) { code in
                stagedPreviewCode = code
                stagedCommentAnchors = Self.commentAnchors(in: settings.style.annotations)
                legibility.stagedCode = code
                session.presetThumbnails.stage(code, generation: settings.documentGeneration)
            }
        }
    }

    /// The background the card shows, the hovered look's while one is previewed.
    var stageBackground: VitrineDomain.BackgroundStyle {
        session.stagePreview.look?.applied(to: settings.renderConfiguration).background
            ?? settings.style.background
    }

    /// The two colors the stage catches from the current background: the gradient's end
    /// stops, a mesh's opposite corners, a solid's own color twice, or none for an image or
    /// transparent background.
    var stageTint: StageTint? {
        switch stageBackground {
        case .gradient(let preset):
            let colors = preset.colors
            guard let first = colors.first, let last = colors.last else { return nil }
            return StageTint(leading: first, trailing: last)
        case .customGradient(let gradient):
            let stops = gradient.sortedStops
            guard let first = stops.first?.color, let last = stops.last?.color else { return nil }
            return StageTint(leading: first, trailing: last)
        case .mesh(let mesh):
            guard let first = mesh.colors.first, let last = mesh.colors.last else { return nil }
            return StageTint(leading: first.color, trailing: last.color)
        case .solid(let color):
            return StageTint(leading: color.color, trailing: color.color)
        case .image, .transparent:
            return nil
        }
    }

    /// The card's ambient drop shadow, tinted from the background's leading
    /// stop (`drop-shadow(0 24px 48px rgba(g1, 0.28))`). The export has no such shadow, so
    /// a transparent capture must not show one around its checker.
    var ambientShadowColor: Color {
        if case .transparent = stageBackground { return .clear }
        return (stageTint?.leading ?? .black).opacity(0.28)
    }

    /// The focused inspector column with progressive disclosure for advanced
    /// controls, on glass per the current design.
    var inspectorColumn: some View {
        EditorInspectorView(
            settings: settings, themes: themes, presets: presets, entitlements: entitlements,
            legibility: legibility, presetThumbnails: session.presetThumbnails,
            magicBackground: session.magicBackground, stageRegions: stageRegions,
            isCanvasMode: isCanvasMode, folderRecipe: folderRecipeEntry)
    }

    /// The open document's folder recipe, as the Presets strip loads it.
    private var folderRecipeEntry: RecipeGalleryModel.Entry? {
        guard let id = session.folderRecipeID,
            let association = environment.workspaceRecipes.associations.first(where: {
                $0.id == id
            })
        else { return nil }
        return RecipeGalleryModel.entries([association]).first
    }

    /// The config the center stage renders. When the editor is empty it shows a
    /// representative sample so the preview is never a blank card — the empty state
    /// over the code column still invites pasting, but the user immediately sees
    /// what a finished image looks like with the current presets. The substitution is preview-only and never
    /// mutates the live document (see ``EditorPreview``).
    /// The preview as the stage draws it: a hunk the pick leaves out stays in view, faded,
    /// under its include checkbox.
    var stageCanvasConfig: SnapshotConfig {
        var config = previewConfig
        config.picksDiffHunksInPlace = true
        return config
    }

    var previewConfig: SnapshotConfig {
        // Before the synchronizer's first immediate handoff, fall back to the live
        // document so opening an existing draft never flashes the empty-state sample.
        // Once staged, this expression stops reading `documentCode`; subsequent raw
        // keystrokes are observed only by PreviewCodeSynchronizer.
        let code = stagedPreviewCode ?? settings.documentCode
        var config = EditorPreview.configForPreview(
            session.stagePreview.look?.applied(to: settings.renderConfiguration)
                ?? settings.renderConfiguration,
            stagedCode: code)
        // WYSIWYG: the preview shows the same brand watermark the export will apply,
        // resolved from the observed brand kit + entitlement so it tracks
        // changes live. Off unless the user enabled it and PRO is unlocked.
        config.watermark = brandKit.resolvedWatermark(isPro: entitlements.isPro)
        // While a text callout is being edited, blank its canvas copy so the inline
        // field (in the overlay) is the only text drawn — no doubled pill. Preview-only:
        // export surfaces render `settings.exportConfig`, so this never mutates the
        // rendered/exported image configuration.
        if let editing = editingAnnotationID,
            let index = config.annotations.firstIndex(where: { $0.id == editing }),
            config.annotations[index].kind == .text
        {
            config.annotations[index].text = ""
        }
        // Until the debounced text catches up, place pinned comments against the rows shown.
        if !stagedCommentAnchors.isEmpty {
            for index in config.annotations.indices {
                guard let anchor = stagedCommentAnchors[config.annotations[index].id] else {
                    continue
                }
                config.annotations[index].lineAnchor = anchor
            }
        }
        return config
    }

    /// The hovered preset or theme, while it would change what the stage shows.
    var stagePreviewLook: StagePreviewLook? {
        guard let look = session.stagePreview.look, look.changes(settings.renderConfiguration)
        else { return nil }
        return look
    }

    /// A subtle border + label shown while a drag hovers the editor, so the editor
    /// reads as a drop target. Non-interactive so it never intercepts the
    /// drop itself.
    @ViewBuilder
    var dropAffordance: some View {
        if isDropTargeted {
            RoundedRectangle(cornerRadius: Brand.Radius.card)
                .strokeBorder(
                    Brand.Palette.accent.color, style: StrokeStyle(lineWidth: 2, dash: [6])
                )
                .background(Brand.Palette.accent.color.opacity(0.08))
                .overlay {
                    Label("Drop to load", systemImage: "square.and.arrow.down")
                        .font(.headline)
                        .padding(Brand.Spacing.sm)
                        .background(.regularMaterial, in: Capsule())
                }
                .padding(Brand.Spacing.xs)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Fills the editor from the clipboard, detecting the language so the empty
    /// state's "Paste Code" action produces an immediately useful preview.
    func pasteFromClipboard() {
        guard let text = QuickCapture.readClipboardText(), !text.isEmpty else {
            return
        }
        let intake = beginPastedDocument(text)
        // Tidy the indentation on paste when the user opts in; the global
        // preference (not the per-window session) owns this behavior.
        settings.documentCode = Self.pastedCode(
            intake, reindents: environment.appSettings.reindentOnPaste)
    }

    /// The document text that Paste Code produces.
    static func pastedCode(
        _ intake: LanguageDetector.Interpretation, reindents: Bool
    ) -> String {
        reindents ? CodeFormatter.tidy(intake.code, language: intake.language) : intake.code
    }

    /// Pasting a whole document is a new capture: it stops the live file, drops marks
    /// placed over the old content, and adopts the pasted text's language.
    func beginPastedDocument(_ text: String) -> LanguageDetector.Interpretation {
        let intake = LanguageDetector.interpret(text)
        session.livingSnapshot.stop()
        settings.style = CodeStepRules.pastingDocument(
            over: settings.style, language: intake.language)
        settings.noteDocumentReplaced()
        return intake
    }
}

/// The preview card's measured, unscaled size.
///
/// An observable reference the editor holds instead of `@State`, so only the views that
/// read the size in their own bodies depend on it: `PreviewCardStage` and the stage chrome
/// around the card. The size changes whenever the preview does — a padding or font-size step, a
/// staged document — and as editor state, read while laying out the stage, every such
/// change evaluated the whole editor a second time.
@Observable
final class PreviewCardGeometry {
    var size: CGSize = .zero
    /// The part of `size` a legend band takes up below the annotation canvas.
    var legendHeight: CGFloat = 0
    /// Legend entries a fixed frame had no room for.
    var legendDropped = 0
    /// Where the card and code landed, for snapping marks while they are dragged.
    @ObservationIgnored let snapper = AnnotationSnapper()

    /// The latest destination change that moved the card.
    private(set) var morph = StageFitMorph()
    private var destination: CGSize?
    private var document = 0

    /// A size and what it was measured under, read together so a destination that leaves
    /// the size alone cannot pass for one still on its way.
    nonisolated struct Measurement: Equatable, Sendable {
        let size: CGSize
        let destination: CGSize?
        let document: Int
    }

    /// A loaded document can move the destination too, but it is new content, not the same
    /// card reshaped.
    func record(_ measurement: Measurement) {
        if measurement.destination != destination, measurement.document == document,
            measurement.size != size, size.width > 0, size.height > 0
        {
            morph = StageFitMorph(generation: morph.generation + 1, previousCard: size)
        }
        destination = measurement.destination
        document = measurement.document
        size = measurement.size
    }

    /// The space normalized annotations are placed in.
    var canvasSize: CGSize {
        CGSize(width: size.width, height: max(size.height - legendHeight, 0))
    }
}

/// Scales the preview card to fit the stage and pins its layout footprint to the scaled
/// size, handing `content` the annotation canvas's size, without any legend band.
struct PreviewCardStage<Content: View>: View {
    let geometry: PreviewCardGeometry
    let stageSize: CGSize
    let fitAnimation: Animation
    let morphSpring: Spring
    let content: (CGSize) -> Content

    @ReducesMotion private var reduceMotion
    @State private var settledMorph = 0

    init(
        geometry: PreviewCardGeometry, stageSize: CGSize,
        fitAnimation: Animation = StageLayout.fitAnimation,
        morphSpring: Spring = StageFitMorph.spring,
        @ViewBuilder content: @escaping (CGSize) -> Content
    ) {
        self.geometry = geometry
        self.stageSize = stageSize
        self.fitAnimation = fitAnimation
        self.morphSpring = morphSpring
        self.content = content
    }

    var body: some View {
        let cardSize = geometry.size
        let scale = StageLayout.fitScale(card: cardSize, in: stageSize)
        let morph = geometry.morph
        content(geometry.canvasSize)
            // A drag on a card still changing shape would place a mark away from the pointer.
            .allowsHitTesting(reduceMotion || settledMorph == morph.generation)
            .scaleEffect(scale)
            .onChange(of: scale, initial: true) { geometry.snapper.scale = $1 }
            // `scaleEffect` does not shrink the layout footprint, so without this the
            // unscaled (often very wide) card stays full-width in layout and its
            // centered overflow is clipped on the right. Pinning the footprint to the
            // *scaled* size centers the card on its visible bounds and keeps it fully
            // inside the stage at every window size (usability fix).
            .frame(width: cardSize.width * scale, height: cardSize.height * scale)
            // Inside the animations, or the card's position is not animated with its size.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A morph animates the frame through its effect, so the fit itself lands at once.
            .transaction(value: morph.generation) { $0.animation = nil }
            .motionSensitiveAnimation(fitAnimation, value: scale)
            .modifier(
                StageFitMorphEffect(
                    generation: morph.generation,
                    startingScale: morph.startingScale(to: cardSize, in: stageSize))
            )
            .motionSensitiveAnimation(.spring(morphSpring), value: morph.generation)
            .task(id: morph.generation) {
                guard settledMorph != morph.generation else { return }
                try? await Task.sleep(for: .seconds(morphSpring.settlingDuration))
                guard !Task.isCancelled else { return }
                settledMorph = morph.generation
            }
    }
}

/// How far the card is scaled to fit, shown only when it is, and any legend entries a
/// fixed frame had no room for.
private struct StageFitLabel: View {
    let geometry: PreviewCardGeometry
    let stageSize: CGSize

    var body: some View {
        if let line {
            MeasureText(
                text: Text(verbatim: line), size: VitrineTokens.FontSize.caption,
                color: VitrineTokens.Text.tertiary
            )
            .padding(.top, 14)
            .padding(.leading, VitrineTokens.Spacing.md)
            .allowsHitTesting(false)
            .accessibilityIdentifier("editor-stage-fit")
        }
    }

    private var line: String? {
        var parts: [String] = []
        if stageSize.width > 0 {
            let fit = StageLayout.fitScale(card: geometry.size, in: stageSize)
            let zoom = Int((fit * 100).rounded())
            if zoom < 100 { parts.append(String(localized: "fit \(zoom)%")) }
        }
        if geometry.legendDropped > 0 {
            parts.append(String(localized: "Legend: \(geometry.legendDropped) hidden"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The code editor and the empty state over it.
///
/// Creating the document-text binding reads the text, so the view that creates it is
/// invalidated by every keystroke. Creating it here keeps that to this view instead of
/// the whole editor.
private struct CodeDocumentEditor: View {
    @Bindable var settings: AppSettings
    let reindentOnPaste: Bool
    let pasteFromClipboard: () -> Void
    let beginPastedDocument: (String) -> LanguageDetector.Interpretation
    let leaveAnnotationContext: () -> Void
    let carouselSplit: CarouselSplitModel
    let thumbnails: PresetThumbnailModel
    let entitlements: Entitlements
    let isCollapsed: Bool
    @State private var selectionBar = CodeSelectionBarModel()

    var body: some View {
        CodeEditorView(
            text: $settings.documentCode,
            language: settings.style.language,
            theme: settings.style.theme,
            fontName: settings.style.fontName,
            fontSize: settings.style.fontSize,
            fontLigatures: settings.style.fontLigatures,
            reindentOnPaste: reindentOnPaste,
            onReplaceAllPaste: beginPastedDocument,
            onUserEdit: leaveAnnotationContext,
            slideDividers: carouselSplit.dividerLayout,
            isHidden: isCollapsed,
            selectionBar: selectionBar
        )
        .background {
            // A collapsed editor draws no dividers, so it does not lay them out either.
            if !isCollapsed {
                SlideDividerRefresher(
                    settings: settings, model: carouselSplit, thumbnails: thumbnails,
                    entitlements: entitlements)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isCollapsed { CodeSelectionBar(model: selectionBar) }
        }
        .overlay {
            if settings.documentIsEmpty {
                // The overlay is non-interactive except for its "Paste Code" button
                // (see EmptyStateView): a click anywhere else falls through to the
                // text view so the caret can land and the user can start typing —
                // matching the "paste or type" affordance the copy promises.
                EmptyStateView(
                    title: "Nothing to show yet",
                    message:
                        "Paste code or terminal output, or open a live file to turn it into a beautiful image.",
                    actionTitle: "Paste Code",
                    action: pasteFromClipboard,
                    compact: true,
                    // A new identity measures again when the preference changes.
                    footer: {
                        EmptyStageClipboardLine(reindentsOnPaste: reindentOnPaste)
                            .id(reindentOnPaste)
                    }
                )
            }
        }
    }
}

/// Childless, and it reads the document only while dividers are on and only once settled, so
/// a keystroke never re-evaluates it.
struct SlideDividerRefresher: View {
    let settings: AppSettings
    let model: CarouselSplitModel
    let thumbnails: PresetThumbnailModel
    let entitlements: Entitlements

    private struct Input: Equatable {
        let code: String?
        let split: CarouselSplit
        let pins: [Int]
        /// Text that settles back to what it was still needs its split, or a divider an edit
        /// removed stays gone after that edit is undone.
        let handoffs: Int
    }

    var body: some View {
        let handoffs = model.showsDividers ? thumbnails.stagedHandoffs : 0
        let style = settings.style
        let code = model.dividerSource(
            style: style, isUnlocked: entitlements.isUnlocked(.carouselExport),
            thumbnails: thumbnails, documentGeneration: settings.documentGeneration)
        let pins = code == nil ? [] : style.carouselBreaks
        Color.clear
            .frame(width: 0, height: 0)
            .task(id: Input(code: code, split: model.split, pins: pins, handoffs: handoffs)) {
                await model.refreshDividers(code: code, pins: pins)
            }
            .accessibilityHidden(true)
    }
}

/// The line count shown beside the CODE label, or an em dash when empty.
///
/// It reads the document text, so it observes that text on its own: a keystroke
/// re-evaluates this label instead of the whole editor.
private struct CodeLineCountLabel: View {
    let settings: AppSettings

    var body: some View {
        Text(Self.label(for: settings.documentCode))
            .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
            .foregroundStyle(VitrineTokens.Text.tertiary)
    }

    /// One interpolated key whose plural variant the catalog chooses.
    private static func label(for code: String) -> String {
        guard !code.isEmpty else { return "—" }
        let count = LineSplitter.lineCount(of: code)
        return String(localized: "\(count) lines")
    }
}

/// Makes the intentional large-document fallback visible instead of silently flattening syntax
/// colors. The source remains editable and the shared render/export path uses the same legible
/// plain-text representation, so this is a capability notice rather than an error.
///
/// Whether the fallback applies depends on the document text, so the notice observes that
/// text on its own instead of making every keystroke re-evaluate the whole editor.
private struct LargeDocumentHighlightNotice: View {
    let settings: AppSettings

    var body: some View {
        if HighlightPolicy.mode(
            for: settings.documentCode, language: settings.style.language
        ).usesPlainTextFallback {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "text.badge.minus")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Syntax colors paused")
                        .font(.system(size: VitrineTokens.FontSize.caption, weight: .semibold))
                    Text("This large document stays editable and exportable in plain text.")
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.12))
            .overlay(alignment: .bottom) {
                Rectangle().fill(VitrineTokens.Line.border).frame(height: Brand.Stroke.hairline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("large-document-highlight-notice")
        }
    }
}

/// Observes only the editor's high-frequency document text and publishes a debounced
/// value to the preview owner.
///
/// Keeping this observer outside `EditorView.previewStage` prevents every raw keystroke
/// from becoming a dependency of the expensive `SnapshotCanvas` subtree. The initial
/// value is immediate; later changes coalesce across the short preview debounce.
private struct PreviewCodeSynchronizer: View {
    let settings: AppSettings
    let synchronize: (String) -> Void

    @State private var hasSynchronized = false

    /// The generation is here so a replacement with identical text still hands off.
    private struct Document: Equatable {
        let code: String
        let generation: Int
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .task(
                id: Document(code: settings.documentCode, generation: settings.documentGeneration)
            ) {
                let code = settings.documentCode
                if !hasSynchronized {
                    hasSynchronized = true
                    synchronize(code)
                    return
                }
                try? await Task.sleep(for: HighlightPolicy.previewDebounce(for: code))
                guard !Task.isCancelled else { return }
                synchronize(code)
            }
            .accessibilityHidden(true)
    }
}
