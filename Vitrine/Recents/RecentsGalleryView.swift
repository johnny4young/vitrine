import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The visual recents gallery: a window that shows past captures as
/// preview cards instead of only a truncated line of code in a menu.
///
/// People recognize a screenshot far faster by its look — theme, language, and
/// the shape of the code — than by reading its first line, so each card pairs the
/// locally rendered thumbnail with its language, theme, and capture date. Picking
/// a card loads that capture back into the editor, exactly like the text Recents
/// submenu does, so the gallery is a richer entry point to the same history rather
/// than a separate store.
///
/// ## Privacy
///
/// Every thumbnail shown here is rendered on-device by the app's own export
/// pipeline and cached in a private app-container directory (see
/// `RecentsThumbnailCache`). Nothing in this view is uploaded or shared — it is a
/// local recognition aid only.
struct RecentsGalleryView: View {
    /// The long-lived store graph retained by the gallery window controller.
    let environment: AppEnvironment
    /// Presents copy outcomes without coupling this view to the shared HUD window.
    let feedback: FeedbackDisplay
    /// Routes editor handoff through the gallery's composition boundary.
    let navigation: RecentsGalleryNavigation

    var recents: RecentsStore { environment.recents }
    var settings: AppSettings { environment.appSettings }

    /// Drives the confirmation before clearing recents. Clearing is irreversible —
    /// it empties the capture list and deletes the on-disk thumbnail cache — so the
    /// toolbar button asks first rather than wiping history on a single click,
    /// matching every other destructive action in the app (see `EditorView`).
    @State private var isConfirmingClear = false

    /// Drives the safer bulk cleanup that removes disposable history while
    /// preserving captures the user explicitly pinned.
    @State private var isConfirmingClearUnpinned = false

    /// Local, ephemeral gallery filtering. Search never changes or persists the
    /// underlying history; closing the window naturally resets it.
    @State private var searchQuery = ""

    /// Narrows the gallery to the captures the user explicitly kept. This is
    /// ephemeral view state: pinning is persisted, but a future gallery launch
    /// should start by showing the complete history rather than appearing empty.
    @State private var showsPinnedOnly = false

    /// Local presentation preference. Sorting a gallery never rewrites capture
    /// history; every fresh window starts with the store's newest-first default.
    @State private var sortOrder = RecentsSortOrder.newestFirst

    /// The capture awaiting individual deletion confirmation. Keeping the model,
    /// rather than only a Boolean, guarantees the confirmation removes the exact
    /// card whose menu initiated it even if the grid updates meanwhile.
    @State private var pendingDeletion: Capture?

    /// Explicit, session-only selection mode for composing two to four captures.
    /// The ordered identifiers are discarded when the gallery closes or selection ends.
    @State private var isSelectingForComparison = false
    @State private var comparisonSelection = ComparisonBoardSelection()

    /// Columns as many as fit at this width; each capture hangs at its own shape.
    private static let minimumColumnWidth: CGFloat = 232
    private static let columnSpacing: CGFloat = 28
    private static let rowSpacing: CGFloat = 20

    var body: some View {
        Group {
            if recents.captures.isEmpty {
                emptyState
            } else {
                gallery
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if recents.needsRecovery || recents.hasLegacyHistory {
                HistoryNotices(recents: recents)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial)
            }
        }
        .frame(minWidth: 560, minHeight: 420)
        .background(Brand.Palette.stage.color)
        .tint(VitrineTokens.Accent.systemText)
        .accessibilityContainerIdentifier("recents-gallery")
    }

    // MARK: - Gallery

    private var gallery: some View {
        VStack(spacing: 0) {
            galleryToolbar
            Divider()
            ScrollView {
                if filteredCaptures.isEmpty {
                    if showsPinnedOnly
                        && searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    {
                        ContentUnavailableView(
                            "No pinned captures",
                            systemImage: "pin",
                            description: Text("Pin important captures to keep them easy to find.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 320)
                        .accessibilityIdentifier("recents-no-pinned-results")
                    } else {
                        ContentUnavailableView.search(text: searchQuery)
                            .frame(maxWidth: .infinity, minHeight: 320)
                            .accessibilityIdentifier("recents-no-search-results")
                    }
                } else {
                    MasonryLayout(
                        minimumColumnWidth: Self.minimumColumnWidth, spacing: Self.columnSpacing,
                        rowSpacing: Self.rowSpacing
                    ) {
                        ForEach(filteredCaptures) { capture in
                            RecentsCard(
                                capture: capture,
                                kind: capture.kind(
                                    themeName: recents.theme(for: capture).displayName),
                                thumbnail: recents.thumbnail(for: capture),
                                action: { cardAction(capture) },
                                comparisonIndex: comparisonSelection.index(of: capture.id),
                                isSelectingForComparison: isSelectingForComparison,
                                canAddToComparison:
                                    comparisonSelection.count
                                    < ComparisonBoard.itemCountRange.upperBound,
                                pin: {
                                    recents.updatePinned(
                                        id: capture.id, isPinned: !capture.isPinned)
                                },
                                copyImage: { copyImage(capture) },
                                copySource: { copySource(capture) },
                                renderAs: { preset in render(capture, as: preset) },
                                delete: { pendingDeletion = capture },
                                allowsHistoryChanges: !recents.needsRecovery)
                        }
                    }
                    .padding(.horizontal, Brand.Spacing.xl)
                    .padding(.vertical, Brand.Spacing.lg)
                }
            }
            Divider()
            storageFooter
        }
        // Previews cached before Recents kept each capture's shape render again here,
        // one at a time so the window stays responsive. Reruns once previews may be written.
        .task(id: recents.canWritePreviews) {
            for capture in recents.capturesMissingPreviews {
                await Task.yield()
                guard !Task.isCancelled else { return }
                recents.renderMissingPreview(of: capture)
            }
        }
        // Clearing recents cannot be undone — it empties the list and deletes the
        // cached previews — so confirm first. The destructive (red) action mirrors
        // the replace/discard prompts elsewhere in the app.
        .confirmationDialog(
            "Clear Recents?",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear Recents", role: .destructive) { recents.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This deletes every capture, including pinned captures, and cached previews from Vitrine. It does not erase backups or copies outside the app."
            )
        }
        .confirmationDialog(
            "Clear Unpinned?",
            isPresented: $isConfirmingClearUnpinned,
            titleVisibility: .visible
        ) {
            Button("Clear Unpinned", role: .destructive) { recents.clearUnpinned() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes every unpinned capture and its cached preview. Pinned captures stay in Recents. This can't be undone."
            )
        }
        .confirmationDialog(
            "Delete Capture?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Capture", role: .destructive) {
                if let id = pendingDeletion?.id { recents.remove(id: id) }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { pendingDeletion = nil }
        } message: {
            Text("This removes the capture and its cached preview. This can't be undone.")
        }
    }

    /// Keeps every library action visible instead of relying on AppKit toolbar
    /// overflow behavior, which can omit controls entirely on narrow windows.
    /// `ViewThatFits` preserves the single-row desktop treatment when it fits and
    /// switches to a two-row arrangement for compact displays and split-screen use.
    private var galleryToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Brand.Spacing.sm) {
                comparisonControls
                Spacer(minLength: 0)
                searchField
                    .frame(width: 220)
                pinnedFilter
                sortMenu
                clearMenu
            }
            VStack(spacing: Brand.Spacing.sm) {
                searchField
                    .frame(maxWidth: .infinity)
                HStack(spacing: Brand.Spacing.sm) {
                    comparisonControls
                    Spacer(minLength: 0)
                    pinnedFilter
                        .labelStyle(.iconOnly)
                    sortMenu
                        .labelStyle(.iconOnly)
                    clearMenu
                        .labelStyle(.iconOnly)
                }
            }
        }
        .padding(.horizontal, Brand.Spacing.md)
        .padding(.vertical, Brand.Spacing.sm)
        .background(.bar)
        // Bar actions stay neutral; the window tint is for switches and links.
        .tint(nil)
    }

    @ViewBuilder private var comparisonControls: some View {
        if isSelectingForComparison {
            Button("Cancel") { endComparisonSelection() }
                .accessibilityIdentifier("recents-compare-cancel")
            // One slot: a single selection makes variants, so the row fits a narrow window.
            if comparisonSelection.count == 1 {
                GradientCTAButton {
                    Text("Theme Variants")
                } action: {
                    createThemeVariantsBoard()
                }
                .accessibilityIdentifier("recents-theme-variants-button")
            } else {
                GradientCTAButton {
                    Text("Create Board (\(comparisonSelection.count))")
                } action: {
                    createComparisonBoard()
                }
                .disabled(!comparisonSelection.canCreateBoard)
                .accessibilityIdentifier("recents-create-comparison-button")
            }
        } else {
            Button {
                beginComparisonSelection()
            } label: {
                Label("Compare", systemImage: "rectangle.on.rectangle.angled")
            }
            .disabled(recents.captures.isEmpty)
            .help("Select one capture for theme variants, or two to four for a board")
            .accessibilityIdentifier("recents-compare-button")
        }
    }

    private var searchField: some View {
        TextField("Search Recents", text: $searchQuery)
            .textFieldStyle(.roundedBorder)
            .disabled(isSelectingForComparison)
            .accessibilityIdentifier("recents-search-field")
    }

    private var pinnedFilter: some View {
        Toggle(isOn: $showsPinnedOnly) {
            Label("Pinned only", systemImage: "pin")
        }
        .toggleStyle(SelectionToggleStyle())
        .help("Show only pinned recent captures")
        .accessibilityHint("Show only pinned recent captures")
        .accessibilityIdentifier("recents-pinned-filter")
        .disabled(isSelectingForComparison)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(RecentsSortOrder.allCases) { order in
                Button {
                    sortOrder = order
                } label: {
                    HStack {
                        Text(order.title)
                        if sortOrder == order {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .accessibilityIdentifier("recents-sort-\(order.rawValue)")
            }
        } label: {
            Label(sortOrder.title, systemImage: "arrow.up.arrow.down")
        }
        .help("Sort captures while keeping pinned favorites first")
        .accessibilityHint("Pinned captures remain first in every sort order")
        .accessibilityIdentifier("recents-sort-picker")
        .disabled(isSelectingForComparison)
    }

    private var clearMenu: some View {
        Menu {
            Button(role: .destructive) {
                isConfirmingClearUnpinned = true
            } label: {
                Label("Clear Unpinned", systemImage: "trash.slash")
            }
            .disabled(recents.needsRecovery || !recents.captures.contains(where: { !$0.isPinned }))
            .accessibilityIdentifier("recents-clear-unpinned-button")

            Divider()

            Button(role: .destructive) {
                isConfirmingClear = true
            } label: {
                Label("Clear All", systemImage: "trash")
            }
            .accessibilityIdentifier("recents-clear-all-button")
        } label: {
            Label("Manage Recents", systemImage: "ellipsis.circle")
        }
        .help("Clear recent captures while optionally keeping pinned favorites")
        .accessibilityIdentifier("recents-clear-button")
        .disabled(isSelectingForComparison)
    }

    /// What Recents keeps on this Mac, in the measure voice.
    private var storageFooter: some View {
        HStack {
            if let summary = recents.storage.summary {
                Text(verbatim: summary)
                    .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .lineLimit(1)
                    .accessibilityIdentifier("recents-storage-line")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Brand.Spacing.md)
        .frame(minHeight: 44)
        .background(.bar)
    }

    /// A prefiltered value keeps `ForEach` stable and makes the search contract easy
    /// to read: every visible card retains its persisted capture id.
    private var filteredCaptures: [Capture] {
        sortOrder.sorted(
            recents.captures.filter {
                (!showsPinnedOnly || $0.isPinned)
                    && $0.matchesSearch(searchQuery, themes: recents.themeLookup)
            })
    }

    @ViewBuilder private var emptyState: some View {
        if recents.isEnabled {
            capturesEmptyState
        } else {
            EmptyStateView(
                title: "History is off",
                message:
                    "New captures aren't saved. Turn on Keep recent captures in Settings ▸ General to keep them here.",
                actionTitle: "Open Editor",
                action: open
            )
        }
    }

    private var capturesEmptyState: some View {
        EmptyStateView(
            title: "No recent captures",
            message:
                "Captures you make appear here as previews. Copy some code, then choose New Capture from Clipboard in the menu bar to get started.",
            actionTitle: "Open Editor",
            action: open
        )
    }

    // MARK: - Actions

    /// Loads `capture` into the primary editor window as a per-window document — the same
    /// path the menu-bar Recents row uses (`EditorWindowController.loadIntoPrimary`).
    /// The earlier version mutated the shared `AppSettings` and only `show()`d the
    /// window, so reopening from the gallery silently overwrote the global default style
    /// *and* left the editor on its previous content; this matches the menu's semantics so
    /// the two recents surfaces behave identically.
    private func open(_ capture: Capture) {
        navigation.loadIntoPrimaryEditor(recents.document(for: capture, over: settings.config))
    }

    private func cardAction(_ capture: Capture) {
        if isSelectingForComparison {
            toggleComparisonSelection(capture.id)
        } else {
            open(capture)
        }
    }

    private func beginComparisonSelection() {
        comparisonSelection.reset()
        isSelectingForComparison = true
    }

    private func endComparisonSelection() {
        comparisonSelection.reset()
        isSelectingForComparison = false
    }

    private func toggleComparisonSelection(_ id: Capture.ID) {
        comparisonSelection.toggle(id)
    }

    private func createComparisonBoard() {
        let selected = comparisonSelection.resolved(in: recents.captures)
        guard ComparisonBoard.itemCountRange.contains(selected.count) else { return }
        navigation.showComparisonBoard(selected)
        endComparisonSelection()
    }

    private func createThemeVariantsBoard() {
        let selected = comparisonSelection.resolved(in: recents.captures)
        guard selected.count == 1, let capture = selected.first else { return }
        navigation.showThemeVariants(of: capture)
        endComparisonSelection()
    }

    /// Re-renders a past capture for one destination without changing the app's saved
    /// style or default output preset. The destination owns both the presentation
    /// guidance and exact geometry, matching the menu-bar one-off preset flow.
    private func render(_ capture: Capture, as preset: ExportPreset) {
        ExportPreflightPrompt.afterAction {
            // `exportConfig`, not `config`: every export surface renders through it so
            // the PRO Brand Kit watermark is applied at the export seam.
            var config = recents.document(for: capture, over: settings.exportConfig)
            preset.apply(to: &config)
            guard
                let prepared = ExportPreflightPrompt.prepareRecentsExport(
                    config, payload: .image, action: .copy)
            else { return }
            var png: Data?
            let outcome = RenderedImageCopy.copy(
                prepared, output: settings.export, behavior: settings.outputBehavior,
                scale: CGFloat(preset.scale), fixedSize: preset.sizing.fixedSize
            ) { png = $0 }
            feedback(ExportFeedback.copyOutcome(outcome, pngBytes: png?.count))
            feedback.preview(png, behavior: settings.outputBehavior) {
                RecentsGalleryWindowController.shared.show()
            }
        }
    }

    private func copyImage(_ capture: Capture) {
        ExportPreflightPrompt.afterAction {
            let config = recents.document(for: capture, over: settings.exportConfig)
            guard
                let prepared = ExportPreflightPrompt.prepareRecentsExport(
                    config, payload: .image, action: .copy)
            else { return }
            var png: Data?
            let outcome = RenderedImageCopy.copy(
                prepared, output: settings.export, behavior: settings.outputBehavior,
                scale: CGFloat(settings.effectiveExportScale), fixedSize: nil
            ) { png = $0 }
            feedback(ExportFeedback.copyOutcome(outcome, pngBytes: png?.count))
            feedback.preview(png, behavior: settings.outputBehavior) {
                RecentsGalleryWindowController.shared.show()
            }
        }
    }

    private func copySource(_ capture: Capture) {
        ExportPreflightPrompt.afterAction {
            let config = recents.document(for: capture, over: settings.exportConfig)
            guard
                let prepared = ExportPreflightPrompt.prepareRecentsExport(
                    config, payload: .text, action: .copy)
            else { return }
            let source = prepared.redactedLineRanges.isEmpty ? capture.code : prepared.sidecarText
            feedback(
                ExportFeedback.sourceCopyOutcome(
                    ExportManager.copySourceToPasteboard(
                        source, concealed: settings.outputBehavior.concealClipboard)))
        }
    }

    private func open() {
        navigation.showEditor()
    }
}

extension RecentsSortOrder {
    fileprivate var title: LocalizedStringKey {
        switch self {
        case .newestFirst: "Newest First"
        case .oldestFirst: "Oldest First"
        case .language: "Language A–Z"
        }
    }
}

// MARK: - Card

/// A single recents piece: the cached render hung at the capture's own shape (or a
/// branded placeholder before one exists) above its first line, kind and capture time.
private struct RecentsCard: View {
    let capture: Capture
    let kind: (name: String, detail: String)
    let thumbnail: NSImage?
    let action: () -> Void
    let comparisonIndex: Int?
    let isSelectingForComparison: Bool
    let canAddToComparison: Bool
    let pin: () -> Void
    let copyImage: () -> Void
    let copySource: () -> Void
    let renderAs: (ExportPreset) -> Void
    let delete: () -> Void
    let allowsHistoryChanges: Bool

    /// Space between the piece's edge and the controls hung on it.
    private static let controlInset = SelectionMetrics.outset + Brand.Spacing.xs

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 4) {
                    preview
                    caption
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(
                isSelectingForComparison && comparisonIndex == nil && !canAddToComparison
            )
            .accessibilityIdentifier("recents-card")
            .accessibilityLabel(accessibilityLabel)
            .help(cardHelp)

            if !isSelectingForComparison {
                HStack(spacing: Brand.Spacing.xs) {
                    if capture.isPinned { pinBadge }
                    copyImageButton
                    presetMenu
                }
                .padding(Self.controlInset)
            }
        }
        .overlay(alignment: .topLeading) {
            if let comparisonIndex {
                // Hung on the outline's corner, like a lot number.
                Text(verbatim: "\(comparisonIndex + 1)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(VitrineTokens.Chrome.selectedLabel)
                    .frame(width: 26, height: 26)
                    .background(VitrineTokens.Chrome.selectionInk, in: Circle())
                    .offset(x: -9, y: -9)
                    .accessibilityLabel(Text("Selected \(comparisonIndex + 1)"))
                    .accessibilityIdentifier("recents-comparison-selection")
            }
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Brand.Radius.sm, style: .continuous)
    }

    /// The preview's width over its height; renders already keep the capture's shape.
    private var aspect: CGFloat {
        guard let size = thumbnail?.size, size.width > 0, size.height > 0 else {
            return RecentsThumbnail.placeholderAspect
        }
        return size.width / size.height
    }

    private var preview: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    // A capture can outlive its cached thumbnail. Fall back to the brand
                    // mark so the card still reads as a Recents entry rather than a broken image.
                    ZStack {
                        Brand.Gradient.signatureWash()
                        BrandMark(size: 32, gradient: true)
                    }
                }
            }
            .clipShape(shape)
            // A plain caster, so the shadow never darkens the render's own layers.
            .background(shape.fill(VitrineTokens.Surface.panel).brandShadow(Brand.Shadow.card))
            .overlay(
                shape.strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
            )
            .selectionOutline(comparisonIndex != nil, cornerRadius: Brand.Radius.sm)
            .accessibilityHidden(true)
    }

    /// First line and time, then the kind: how the piece is labelled on the wall.
    private var caption: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: Brand.Spacing.xs) {
                Text(verbatim: capture.firstLine)
                    .font(.system(size: VitrineTokens.FontSize.body, weight: .medium))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(capture.relativeDateText(using: Capture.shortDateFormatter))
                    .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Text(verbatim: "\(kind.name) · \(kind.detail)")
                .font(.system(size: VitrineTokens.FontSize.subhead))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, SelectionMetrics.outset)
    }

    private var copyImageButton: some View {
        Button(action: copyImage) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Brand.Palette.textPrimary.color)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Brand.Palette.border.color))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Copy rendered image to the clipboard")
        .accessibilityLabel(
            "\(String(localized: "Copy Image")), \(kind.name), \(kind.detail)"
        )
        .accessibilityIdentifier("recents-copy-image")
    }

    private var presetMenu: some View {
        Menu {
            if capture.isPinned {
                Button(action: pin) {
                    Label("Unpin Capture", systemImage: "pin.slash")
                }
                .disabled(!allowsHistoryChanges)
                .accessibilityIdentifier("recents-unpin-capture")
            } else {
                Button(action: pin) {
                    Label("Pin Capture", systemImage: "pin")
                }
                .disabled(!allowsHistoryChanges)
                .accessibilityIdentifier("recents-pin-capture")
            }
            Divider()
            Button(action: copySource) {
                Label("Copy Source", systemImage: "doc.on.clipboard")
            }
            .accessibilityIdentifier("recents-copy-source")
            Divider()
            ForEach(ExportPreset.all) { preset in
                Button {
                    renderAs(preset)
                } label: {
                    Text(verbatim: preset.displayName)
                }
                .accessibilityIdentifier("recents-preset-\(preset.id)")
            }
            Divider()
            Button("Delete Capture", role: .destructive, action: delete)
                .disabled(!allowsHistoryChanges)
                .accessibilityIdentifier("recents-delete-capture")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Brand.Palette.textPrimary.color)
                .frame(width: 30, height: 30)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Brand.Palette.border.color))
                .contentShape(Circle())
        }
        .customLabelMenu(cornerRadius: 15)
        .fixedSize()
        .help("Copy, re-render, pin, or remove this recent capture")
        .accessibilityLabel("Capture actions")
        .accessibilityIdentifier("recents-preset-picker")
    }

    private var pinBadge: some View {
        Label("Pinned", systemImage: "pin.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Brand.Palette.textPrimary.color)
            .padding(.vertical, 4)
            .padding(.horizontal, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Brand.Palette.border.color))
            .accessibilityIdentifier("recents-pinned-badge")
    }

    /// One concise VoiceOver announcement combining the metadata the card shows
    /// visually, so the card reads usefully without the user inspecting each label.
    private var accessibilityLabel: String {
        let when = capture.relativeDateText(using: Capture.fullDateFormatter)
        let details = "\(capture.firstLine), \(kind.name), \(kind.detail), \(when)"
        if let comparisonIndex {
            return "\(String(localized: "Selected \(comparisonIndex + 1)")), \(details)"
        }
        return capture.isPinned ? "\(String(localized: "Pinned")), \(details)" : details
    }

    private var cardHelp: LocalizedStringKey {
        if !isSelectingForComparison { return "Open this capture in the editor" }
        if comparisonIndex != nil { return "Remove this capture from the selection" }
        if canAddToComparison { return "Add this capture to the comparison" }
        return "A board can contain up to four captures"
    }

}

#if DEBUG
    private func makeRecentsGalleryPreviewEnvironment() -> AppEnvironment {
        AppEnvironment(defaults: InMemoryUserDefaults())
    }

    #Preview("Gallery") {
        RecentsGalleryView(
            environment: makeRecentsGalleryPreviewEnvironment(),
            feedback: .noOp,
            navigation: .noOp
        )
        .frame(width: 720, height: 520)
    }
#endif
