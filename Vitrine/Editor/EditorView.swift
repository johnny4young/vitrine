import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The editor window, redesigned around presets: a preset-first command
/// strip on top, then code on the left, a hero preview on a neutral stage in the
/// center, and a focused inspector on the right.
///
/// ## Why this layout
///
/// Beautiful output should come from picking a strong preset first, not from
/// tweaking many sliders before seeing value. So the very first controls are the
/// destination/style presets (``PresetStripView``) and the primary export actions
/// (the window toolbar); the live preview gets visual priority in the center; and
/// the advanced style controls live behind progressive disclosure in
/// ``EditorInspectorView`` rather than crowding the canvas.
///
/// The view is large, so it is organized across focused extensions in sibling
/// files — `EditorView+Toolbar`, `EditorView+Stage`, `EditorView+Annotations`,
/// and `EditorView+DragDrop` — that share this type's stored state. Those state
/// properties are therefore module-internal (not `private`) so the extensions can
/// reach them; nothing outside `EditorView` references them.
struct EditorView: View {
    @Environment(AppSettings.self) var settings
    @Environment(\.foregroundImageStore) var foregroundImageStore
    let environment: AppEnvironment

    /// This window's editor session. Each editor window has its own session
    /// (and therefore its own `settings` above), so a window can promote *its* style to
    /// the app-wide default without affecting the others. Injected by
    /// `EditorWindowController` when the window is created.
    @Environment(EditorSession.self) var session

    /// Long-lived stores come from the same graph the AppKit window controller used
    /// to create this window's session. Reading them through the root keeps the editor
    /// reactive without silently mixing process-global instances into an isolated
    /// preview or test.
    var presets: PresetStore { environment.presets }
    var themes: CustomThemeStore { environment.customThemes }
    var brandKit: BrandKitStore { environment.brandKit }
    var entitlements: Entitlements { environment.entitlements }

    /// True while a drag is hovering the editor, used to draw the drop affordance.
    @State var isDropTargeted = false

    /// A binary/too-large/unreadable file the user tried to drop; presented as an
    /// alert so the rejection is clearly explained.
    @State var dropError: FileInputLoader.LoadError?

    /// A dropped image that exceeded the shared import budget or could not be
    /// recognized/read. Kept separate from source-file errors so a failed image does
    /// not fall through to the misleading binary-source alert.
    @State var imageDropError: BackgroundImageStore.ImportError?

    /// The current callback-backed item-provider bridge. A replacement drop cancels
    /// the previous request, and the stage tears it down when this editor disappears.
    @State var dropTask: Task<Void, Never>?

    /// A successful load that is waiting on the user to choose replace vs. append,
    /// because the editor already has code. `nil` when no decision is
    /// pending.
    @State var pendingDrop: PendingDrop?

    /// A dropped image that carries an editable project, waiting on open-or-beautify.
    @State var pendingProject: PendingEmbeddedProject?
    /// The document an opened project replaced, until its undo can be registered.
    @State var pendingDocumentUndo: SnapshotConfig?

    /// The natural (unscaled) size of the preview card, measured so the stage
    /// can scale it to always fit (the shared scale-to-fit rule). Never read in this
    /// view's body; see ``PreviewCardGeometry``.
    @State var cardGeometry = PreviewCardGeometry()

    /// The stage's current size, recorded so the capsule can report the live
    /// zoom percentage.
    @State var stageSize: CGSize = .zero

    /// Stage clicks that open inspector sections; an observable box so hovering never
    /// evaluates the editor's body.
    @State var stageRegions = StageRegionModel()

    /// The currently selected annotation, shared between the preview's interactive
    /// overlay and the inspector's annotation controls. `nil` when nothing
    /// is selected. Editor-only UI state, not persisted.
    @State var selectedAnnotationID: UUID?

    /// Whether the preview stage holds keyboard focus while a mark is selected. The
    /// stage is focusable only in that state, so it does not compete with the code
    /// editor for caret navigation.
    @FocusState var stageFocused: Bool
    /// Tab from the focused stage moves here, into the selected mark's toolbar.
    @FocusState var markToolbarFocused: Bool

    /// The text callout being edited inline . Non-nil shows a focused
    /// field over the mark and blanks its canvas copy so the field is the only text
    /// drawn; committing keeps non-empty content or drops an empty callout. Editor-only.
    @State var editingAnnotationID: UUID?

    /// Where the canvas last drew each pinned comment, normalized. Editor-only: the model
    /// never stores a rendered position.
    @State var diffCommentPositions: [UUID: CGPoint] = [:]
    /// Each pinned comment's anchor as of the staged preview text, so the preview places
    /// comments against the rows it shows without reading every keystroke.
    @State var stagedCommentAnchors: [UUID: DiffLineAnchor] = [:]

    /// The active annotation tool. `.select` moves/resizes existing marks;
    /// any other tool puts the preview into draw mode. Editor-only UI state.
    @State var activeTool: AnnotationTool = .select

    /// The color and size the next drawn mark inherits. When a mark is selected, the
    /// toolbar edits *its* color/size instead (see `annotationStyleColor`).
    @State var newDrawColor: Color = Annotation.defaultColor.color
    @State var newDrawThickness: Double = Annotation.defaultThickness

    /// The emoji the sticker tool places next. Defaults to the first of
    /// the curated set; the toolbar's sticker picker changes it.
    @State var newStickerGlyph: String = AnnotationTool.stickerChoices[0]

    /// Each editor owns its OCR progress and cancellation independently. Late
    /// results cannot publish into a replacement operation or a closed window.
    @State var imageProcessing = ImageProcessingController()

    /// Whether the stage draws the safe-area guide over the preview:
    /// the margin platforms may crop or cover, plus the live line/column budget.
    /// Editor-only chrome — the export never includes it. Persisted app-wide (it is
    /// a working preference, not a per-document style).
    @AppStorage(SafeAreaGuide.storageKey, store: AppDefaults.current)
    var showsSafeAreaGuides = false

    /// Undo/redo history for annotation edits. Full snapshots are captured before
    /// each discrete change, while stack semantics and bounds live in a testable value
    /// type rather than in the view.
    @State var annotationHistory = AnnotationHistory()

    /// True while the save-style-preset prompt is up (the toolbar star).
    @State var showSavePresetPrompt = false
    @State var savePresetName = ""

    /// Whether the ⌘K command palette overlay is up. Editor-only UI state for the fast
    /// path over the inspector's panes.
    @State var showCommandPalette = false

    /// The code the live preview renders, trailing the document's `code` by a short
    /// debounce. The stage embeds `SnapshotCanvas` as a *live* view
    /// that syntax-highlights synchronously in its body, and the highlight cache keys
    /// on the whole code string — so without this, every keystroke is a guaranteed
    /// cache miss and a full re-tokenize + relayout inside the SwiftUI body pass.
    /// Feeding the preview a debounced copy keeps the cache key stable between
    /// keystrokes (cache hits, no re-tokenize) and re-highlights once the typing
    /// settles; style edits still update the preview instantly because only `code`
    /// is debounced. `nil` until the first sync, which is immediate (no placeholder
    /// flash on open).
    @State var stagedPreviewCode: String?

    /// The stage's change to a code step while it plays, or a cross-fade to one.
    @State var codeStepAnimation: CodeStepAnimation?
    @State var codeStepFade = 0
    @ReducesMotion var reduceMotion
    @Environment(\.undoManager) var undoManager

    /// Feeds the contrast warning that debounced code without tying the inspector to it.
    @State var legibility = LegibilityModel()

    /// This editor's own weak `NSWindow` slot, captured via `WindowAccessor`, so actions
    /// like close-after-copy target it directly without making the hosted SwiftUI tree
    /// own its AppKit window.
    @State var editorWindow = WeakWindowReference()

    /// The export surface currently presented from either toolbar density. One optional
    /// destination owns multi-size, carousel, and their paywalls so separate toolbar
    /// branches cannot compete to present sibling sheets.
    @State var exportSheet: EditorExportSheet?
    @State var castVideoSource: LoadedCastRecording?

    struct PendingEmbeddedProject {
        var image: ImageReference
        var snapshot: SharedSnapshot
    }

    enum EmbeddedProjectChoice {
        case image, imageFromNowOn, editable
    }

    /// A loaded drop awaiting the user's replace-vs-append choice, kept so the
    /// confirmation dialog can apply exactly what was dropped.
    struct PendingDrop {
        var loaded: FileInputLoader.LoadedFile
        /// Whether the explicit file picker should start a session-only watcher after
        /// the user confirms replacement. Ordinary drops remain one-time imports.
        var startsLivingSnapshot = false
        /// The editor shows a beautified image, so appending to its hidden code would
        /// change nothing visible; only replacement is offered.
        var replacesImage = false

        /// The dialog title names the source so the choice has context — the
        /// filename for a dropped file, or a generic label for dropped text.
        /// Localized through the String Catalog; the filename is inserted
        /// into the localized template.
        var promptTitle: String {
            loaded.filename.isEmpty
                ? String(localized: "Add Dropped Text")
                : String(localized: "Load “\(loaded.filename)”")
        }

        var promptMessage: String {
            if replacesImage {
                return startsLivingSnapshot
                    ? String(
                        localized:
                            "This editor shows an image. Replace it and watch the selected file for saved changes?"
                    )
                    : String(
                        localized:
                            "This editor shows an image. Replace it with the dropped content?")
            }
            return startsLivingSnapshot
                ? String(
                    localized:
                        "This editor already has code. Replace it and watch the selected file for saved changes?"
                )
                : String(
                    localized:
                        "This editor already has code. Replace it with the dropped content, or append to the end?"
                )
        }
    }

    var isCanvasMode: Bool { session.isCanvasMode }

    // Split so each part type-checks quickly on older compilers.
    var body: some View {
        withDialogs(withEvents(editorLayout))
            .tint(VitrineTokens.Accent.systemText)
            .environment(\.surfaceAppearance, environment.appSettings.surfaceAppearance)
    }

    /// The editor's columns and window-level chrome.
    private var editorLayout: some View {
        VStack(spacing: 0) {
            editorToolbar
            HStack(spacing: 0) {
                // Canvas mode collapses the side columns instead of removing them, so the
                // text view keeps its undo stack and wrap width, and the inspector its
                // disclosures. Each keeps its own width and overflows off the window.
                codeColumn
                    .frame(width: EditorLayout.codeColumnWidth)
                    .modifier(CollapsedColumn(isCollapsed: isCanvasMode, overflow: .trailing))
                previewStage
                inspectorColumn
                    // Grows with the window, up to a cap, so the chip strips can finish a
                    // chip on a large screen instead of clipping one mid-word.
                    .frame(
                        minWidth: EditorLayout.inspectorMinWidth,
                        maxWidth: EditorLayout.inspectorMaxWidth
                    )
                    .modifier(CollapsedColumn(isCollapsed: isCanvasMode, overflow: .leading))
                    // The priority is what makes that frame mean anything, and it has to
                    // beat `EditorLayout.stageLayoutPriority`. The stage is unboundedly
                    // flexible, so whichever of the two is sized first takes everything:
                    // at a lower priority the inspector was handed only its minimum and
                    // measured 302 pt even in a 2400 pt window, which is why the frame
                    // alone changed nothing. Sizing the bounded column first lets it
                    // reach the cap and leaves the unbounded one to absorb the rest — the
                    // order those two constraints require.
                    .layoutPriority(EditorLayout.inspectorLayoutPriority)
            }
        }
        // Merge the toolbar into the title bar: the window is `fullSizeContentView`
        // with a hidden, transparent title bar, but SwiftUI still insets its content
        // below the title bar by default, leaving an empty strip above the toolbar.
        // Extending into the top safe area pulls the glass toolbar up to the window
        // edge, with the traffic lights floating over its leading 86 pt.
        .ignoresSafeArea(.container, edges: .top)
        // A comfortable minimum that still fits the three columns on the smallest
        // supported window; the stage column absorbs all extra width.
        .frame(minWidth: 940, minHeight: 520)
        .background(WindowAccessor { editorWindow.value = $0 })
        // A zero-size button carries the ⌘K shortcut so the palette opens from
        // anywhere in the editor without stealing a letter the code editor needs.
        .background {
            Button("", action: { showCommandPalette = true })
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
        // The command palette floats over the whole editor.
        .overlay {
            if showCommandPalette {
                CommandPaletteView(
                    isPresented: $showCommandPalette, commands: commandPaletteCommands)
            }
        }
    }

    /// Per-window reactions: document replacement, menu routing, and dev hooks.
    private func withEvents(_ content: some View) -> some View {
        content
            .onChange(of: settings.documentGeneration) {
                // Marks and history belonged to the replaced content.
                annotationHistory.reset()
                selectedAnnotationID = nil
                editingAnnotationID = nil
                pendingDrop = nil
                pendingProject = nil
                session.copyConfirmation.clear()
                if let previous = pendingDocumentUndo {
                    pendingDocumentUndo = nil
                    let undoManager = editorWindow.value?.undoManager
                    // Runs after this update pass, once the code editor holds the new text.
                    Task {
                        Self.registerDocumentUndo(
                            restoring: previous, in: settings, undoManager: undoManager)
                    }
                }
            }
            .onChange(of: session.isCanvasMode) { _, isCanvasMode in
                // A collapsed column's field must not keep taking keystrokes.
                guard isCanvasMode, editingAnnotationID == nil,
                    let window = editorWindow.value, window.firstResponder is NSText
                else { return }
                window.makeFirstResponder(nil)
            }
            .onReceive(NotificationCenter.default.publisher(for: .vitrineSelectAnnotationTool)) {
                notification in
                guard let targetWindow = notification.object as? NSWindow,
                    targetWindow === editorWindow.value,
                    let rawValue = notification.userInfo?["tool"] as? String,
                    let tool = AnnotationTool(rawValue: rawValue)
                else { return }
                activeTool = tool
            }
            .onReceive(NotificationCenter.default.publisher(for: .vitrineCommentOnSelectedLine)) {
                notification in
                guard let targetWindow = notification.object as? NSWindow,
                    targetWindow === editorWindow.value
                else { return }
                commentOnSelectedLine()
            }
            .onReceive(NotificationCenter.default.publisher(for: .vitrineRemoveDetachedComments)) {
                notification in
                guard let targetWindow = notification.object as? NSWindow,
                    targetWindow === editorWindow.value
                else { return }
                removeDetachedComments()
            }
            .task {
                // Undo snapshots follow each edit, so a restored comment lands on its line.
                let history = $annotationHistory
                settings.lineEditObserver = { history.wrappedValue.follow($0) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .vitrineAnnotationMarkAction)) {
                notification in
                guard let targetWindow = notification.object as? NSWindow,
                    targetWindow === editorWindow.value,
                    let rawValue = notification.userInfo?["action"] as? String,
                    let action = AnnotationMarkAction(rawValue: rawValue)
                else { return }
                switch action {
                case .duplicate: duplicateSelection()
                case .bringToFront: bringSelectionToFront()
                case .sendToBack: sendSelectionToBack()
                }
            }
            // The `--open-command-palette` dev hook: read the argument when the editor
            // appears (guaranteed after its subscriptions are live) rather than relying on
            // a one-shot notification's timing. Gated on the argument, so a normal launch
            // never opens the palette.
            .task {
                if ProcessInfo.processInfo.arguments.contains("--open-command-palette") {
                    showCommandPalette = true
                }
                #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--canvas-mode") {
                        session.isCanvasMode = true
                    }
                    // Same gates as the toolbar button: a refused capture opens the rule with
                    // PRO, and otherwise stays shut. Without PRO an accepted one gets the paywall.
                    if Self.carouselHookOpens(
                        settings.style, hasRenderableContent: settings.hasRenderableContent,
                        isUnlocked: entitlements.isUnlocked(.carouselExport),
                        arguments: ProcessInfo.processInfo.arguments)
                    {
                        presentCarouselExport()
                    }
                    if ProcessInfo.processInfo.arguments.contains("--demo-magic-background") {
                        let settings = settings
                        session.magicBackground.request(
                            advancing: false, current: settings.style.background,
                            input: { MagicBackgroundModel.Input(settings) },
                            derive: { await MagicBackground.backgrounds(for: settings.config) },
                            apply: { settings.style.background = $0 })
                    }
                    if ProcessInfo.processInfo.arguments.contains("--demo-recipe-bar") {
                        var baseline = settings.style
                        baseline.background = .gradient(.forest)
                        baseline.padding += 8
                        session.appliedRecipe = AppliedRecipe(
                            associationID: UUID(), name: "Documentation", workspaceName: "docs",
                            baseline: baseline, documentGeneration: settings.documentGeneration)
                    }
                    if ProcessInfo.processInfo.arguments.contains("--open-multi-size-export"),
                        settings.hasRenderableContent
                    {
                        presentMultiSizeExport()
                    }
                    if ProcessInfo.processInfo.arguments.contains("--demo-embedded-project") {
                        await offerEmbeddedProjectDemo()
                    }
                #endif
            }
    }

    /// A side column canvas mode keeps alive but out of sight, input and VoiceOver.
    struct CollapsedColumn: ViewModifier {
        let isCollapsed: Bool
        let overflow: Alignment

        func body(content: Content) -> some View {
            content
                .frame(width: isCollapsed ? 0 : nil, alignment: overflow)
                .opacity(isCollapsed ? 0 : 1)
                .allowsHitTesting(!isCollapsed)
                .disabled(isCollapsed)
                .accessibilityHidden(isCollapsed)
        }
    }

    #if DEBUG
        static func carouselHookOpens(
            _ style: SnapshotConfig, hasRenderableContent: Bool, isUnlocked: Bool,
            arguments: [String]
        ) -> Bool {
            arguments.contains("--open-carousel-export")
                && carouselCanOpen(
                    style, hasRenderableContent: hasRenderableContent, isUnlocked: isUnlocked)
        }
    #endif

    /// The preset prompt, load errors, and the replace/append drop dialog.
    private func withDialogs(_ content: some View) -> some View {
        content
            // The Presets strip asks through its model, so the inspector takes no closure.
            .onChange(of: session.presetThumbnails.saveRequests) { promptToSavePreset() }
            .alert("Save Preset", isPresented: $showSavePresetPrompt) {
                TextField("Name", text: $savePresetName)
                    .accessibilityIdentifier("editor-save-preset-name-field")
                Button("Save") {
                    _ = presets.savePreset(named: savePresetName, from: settings.config)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Save the current style — theme, font, background, and the rest of your current layout — as a named preset."
                )
            }
            // No identifier on this root: the VStack is not an accessibility element,
            // so an identifier here would propagate down and *override* the nearest
            // descendant elements' identifiers (the preset strip would report the
            // root's name instead of `editor-preset-strip`), breaking accessibility and
            // UI tests. The window itself is tagged `editor-window`.
            // A rejected file (binary, too large, unreadable) explains why in plain
            // language rather than failing silently.
            .alert(
                "Can't Load That File",
                isPresented: Binding(
                    get: { dropError != nil },
                    set: { if !$0 { dropError = nil } })
            ) {
                Button("OK", role: .cancel) { dropError = nil }
            } message: {
                Text(dropError?.message ?? "")
            }
            .alert(
                "Can't Load That Image",
                isPresented: Binding(
                    get: { imageDropError != nil },
                    set: { if !$0 { imageDropError = nil } })
            ) {
                Button("OK", role: .cancel) { imageDropError = nil }
            } message: {
                Text(imageDropError?.message ?? "")
            }
            // When the editor already has code, a drop asks before clobbering it:
            // replace everything, or append to the end.
            .confirmationDialog(
                pendingDrop?.promptTitle ?? "",
                isPresented: Binding(
                    get: { pendingDrop != nil },
                    set: { if !$0 { pendingDrop = nil } }),
                titleVisibility: .visible
            ) {
                if pendingDrop?.startsLivingSnapshot == true {
                    Button("Replace & Watch", role: .destructive) {
                        applyDrop(replacing: true)
                    }
                } else if pendingDrop?.replacesImage == true {
                    Button("Replace Image", role: .destructive) { applyDrop(replacing: true) }
                } else {
                    // Replacing discards the entire current document, so it is marked
                    // destructive (red) to distinguish it from the safe Append — matching
                    // every other irreversible action in the app.
                    Button("Replace", role: .destructive) { applyDrop(replacing: true) }
                    Button("Append") { applyDrop(replacing: false) }
                }
                Button("Cancel", role: .cancel) { pendingDrop = nil }
            } message: {
                Text(pendingDrop?.promptMessage ?? "")
            }
            .confirmationDialog(
                "Open This Image as a Project?",
                isPresented: Binding(
                    get: { pendingProject != nil },
                    set: { if !$0 { pendingProject = nil } }),
                titleVisibility: .visible
            ) {
                Button("Use as Image") { resolvePendingProject(.image) }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("embedded-project-image-button")
                Button("Open Editable") { resolvePendingProject(.editable) }
                    .accessibilityIdentifier("embedded-project-open-button")
                Button("Don't Ask Again") { resolvePendingProject(.imageFromNowOn) }
                    .accessibilityIdentifier("embedded-project-dont-ask-button")
                Button("Cancel", role: .cancel) { pendingProject = nil }
            }
    }
}
