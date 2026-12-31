import AppKit
import OSLog
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The folder association whose recipe styled a loaded file, tied to that document.
struct FolderRecipeLink: Equatable {
    let associationID: UUID
    var documentGeneration: Int
}

/// A `.cast` recording loaded into the editor, bound to the document generation it opened.
struct LoadedCastRecording: Equatable {
    let recording: AsciinemaCast.Recording
    let filename: String
    /// The text the editor showed for it, to tell whether the document was edited since.
    let text: String
    let documentGeneration: Int
}

/// One editor window's per-window state: a stable identity, an independent
/// settings instance seeded from the app-wide defaults, and the live config the
/// window's `EditorView` edits.
///
/// Each session owns an *ephemeral* `AppSettings` so a window edits its own document and
/// style without disturbing the global default; "Make Default" is the explicit action
/// that promotes a session's look back into the shared settings. The session also
/// produces the ``EditorWindowState`` archived for state restoration and adopts a
/// restored draft on relaunch.
@Observable
final class EditorSession {
    /// This window's identity (and therefore its frame-autosave / restoration name).
    let identity: EditorWindowIdentity

    /// The window's independent settings, seeded from the app-wide defaults but backed
    /// by a throwaway store, so its edits never clobber the global default.
    let settings: AppSettings
    /// The explicit source file connected to this window, if any. Its access and
    /// polling lifetime end with the visible editor session and are never restored.
    let livingSnapshot: LivingSnapshotSession
    let environment: AppEnvironment
    let feedback: FeedbackDisplay
    let presentation: EditorPresentation
    /// The window's Format Code work, retained so a large format is not cancelled early.
    let codeFormat: CodeFormatOperation
    let copyConfirmation = CopyConfirmation()
    /// The association whose recipe styled the loaded file, and the document it styled.
    var folderRecipe: FolderRecipeLink?
    /// The `.cast` recording that produced the active document, if any.
    var loadedCastRecording: LoadedCastRecording?
    /// What the recipe bar shows. Closing the bar clears it and keeps the style.
    var appliedRecipe: AppliedRecipe?
    /// This window's preset thumbnails, fed from the same debounced code as the preview.
    let presetThumbnails = PresetThumbnailModel()
    /// The preset or theme the pointer rests on, shown on this window's stage only.
    let stagePreview = StagePreviewModel()
    let magicBackground = MagicBackgroundModel()
    let carouselSplit = CarouselSplitModel()
    /// Hides the code and inspector columns for this window only; never persisted.
    var isCanvasMode = false

    /// Creates a session for `identity` with its own ephemeral settings.
    ///
    /// The **primary** window adopts the app's live working document — the
    /// environment's app-wide config, including any code a quick capture, App Intent, or
    /// `--demo` just loaded — so "Open Editor" always surfaces the current document,
    /// exactly as the single-window app did. **Additional** windows seed only
    /// the default *style* and open with an empty editor, so "New Editor Window" is a
    /// fresh canvas in the user's default look. A test can inject `settings` directly
    /// while retaining an isolated environment for app-wide actions.
    init(
        identity: EditorWindowIdentity,
        environment: AppEnvironment,
        feedback: FeedbackDisplay,
        presentation: EditorPresentation,
        settings: AppSettings? = nil
    ) {
        self.identity = identity
        self.environment = environment
        self.feedback = feedback
        self.presentation = presentation
        codeFormat = CodeFormatOperation(feedback: feedback)
        let resolvedSettings: AppSettings
        if let settings {
            resolvedSettings = settings
        } else {
            let sessionSettings = environment.makeEditorSessionSettings()
            if identity == .primary {
                // Mirror the live working document into the primary window's session so
                // the editor shows the current code/style, not just the persisted style.
                sessionSettings.config = environment.appSettings.config
            }
            resolvedSettings = sessionSettings
        }
        self.settings = resolvedSettings
        livingSnapshot = LivingSnapshotSession(settings: resolvedSettings)
        livingSnapshot.onRefresh = { [weak self] previous in
            guard let self else { return }
            carryAppliedRecipe(from: previous)
            if let file = livingSnapshot.refreshedFile {
                linkCastRecording(file.castRecording, filename: file.filename)
            }
            carouselSplit.carryCaptions(from: previous, to: self.settings.documentGeneration)
        }
    }

    /// The recipe of the open document's folder, for Copy Command and the Presets strip.
    /// A document that replaced the loaded file no longer comes from that folder.
    var folderRecipeID: UUID? {
        guard let folderRecipe, folderRecipe.documentGeneration == settings.documentGeneration
        else { return nil }
        return folderRecipe.associationID
    }

    /// The `.cast` recording backing the current document, or `nil` after replacement.
    var activeCastRecording: LoadedCastRecording? {
        guard let loadedCastRecording,
            loadedCastRecording.documentGeneration == settings.documentGeneration
        else { return nil }
        return loadedCastRecording
    }

    func linkCastRecording(_ recording: AsciinemaCast.Recording?, filename: String) {
        loadedCastRecording = recording.map {
            LoadedCastRecording(
                recording: $0, filename: filename, text: settings.documentCode,
                documentGeneration: settings.documentGeneration)
        }
    }

    /// Ties `associationID`, the recipe that styled the file just loaded, to that document.
    func linkFolderRecipe(_ associationID: UUID?) {
        folderRecipe = associationID.map {
            FolderRecipeLink(associationID: $0, documentGeneration: settings.documentGeneration)
        }
    }

    /// A refresh of the watched file is the same source, so its recipe bar and folder recipe stay.
    func carryAppliedRecipe(from previousGeneration: Int) {
        if folderRecipe?.documentGeneration == previousGeneration {
            folderRecipe?.documentGeneration = settings.documentGeneration
        }
        guard appliedRecipe?.documentGeneration == previousGeneration else { return }
        appliedRecipe?.documentGeneration = settings.documentGeneration
    }

    /// A restoration snapshot of the window's current draft document/style.
    var windowState: EditorWindowState { EditorWindowState(settings: settings) }

    /// Adopts a restored draft as this window's live config, used when a relaunch
    /// rebuilds the window from its archived state.
    func restore(_ state: EditorWindowState) {
        livingSnapshot.stop()
        settings.config = state.config(themes: environment.customThemes)
        state.applyOutput(to: settings)
    }

    /// Promotes this window's current look to the app-wide default so future
    /// captures and new windows start from it.
    ///
    /// Because the acting window already displays that style, the promotion changes
    /// nothing on screen — so it confirms with a brief in-app HUD ("Set as the
    /// default style") to give the explicit action explicit, visible feedback,
    /// consistent with the rest of the app's microinteractions. The same shared HUD
    /// backs routine capture confirmations, so this never posts a
    /// Notification Center banner. Both the editor toolbar's star and the File-menu
    /// "Make This Window the Default" route through here, so a single call site
    /// covers both.
    func makeDefault() {
        environment.appSettings.makeDefault(from: settings)
        feedback(
            Notifier.confirmation(String(localized: "Set as the default style")))
    }

    /// Renders and copies the image for the toolbar button, the command palette and the
    /// File menu, reporting the outcome through the HUD and the button. A successful copy
    /// closes `window` on a later turn when the app-wide preference is on, and returns
    /// that task.
    @discardableResult
    func copyImage(
        closing window: NSWindow?, pasteboard: NSPasteboard = .general
    ) -> Task<Void, Never>? {
        guard
            presentation.clearsPreflight(
                of: settings, for: .copy, delivering: EditorPresentation.copyPayload(of: settings))
        else { return nil }
        var png: Data?
        let outcome = RenderedImageCopy.copy(
            settings.exportConfig, settings: settings, pasteboard: pasteboard
        ) { png = $0 }
        feedback(ExportFeedback.copyOutcome(outcome, pngBytes: png?.count))
        feedback.preview(png, behavior: settings.outputBehavior) { [weak self] in
            EditorWindowController.shared.reopen(self)
        }
        copyConfirmation.record(outcome)
        guard
            EditorView.shouldCloseAfterCopy(
                copied: outcome == .copied,
                preferenceEnabled: settings.outputBehavior.closeAfterCopy),
            let window
        else { return nil }
        return Task { window.close() }
    }

    /// Clears the ephemeral backing store when the window closes so draft objects are
    /// released promptly.
    func discard() {
        livingSnapshot.stop()
        magicBackground.cancel()
        settings.discardEphemeralStore()
    }
}

/// Owns the app's editor windows (hosted SwiftUI), opened from the menu, the global
/// hotkey, or App Intents without a SwiftUI `openWindow` environment.
///
/// ## Multi-window editing and restoration
///
/// Vitrine behaves like a native multi-window Mac app: the user can open more than one
/// editor at a time, each with its own ``EditorSession`` (and therefore its own
/// `SnapshotConfig`), and every window remembers its size and position across launches.
/// The controller:
///
/// - Assigns each window a stable ``EditorWindowIdentity`` (lowest free index first),
///   whose `frameAutosaveName` drives AppKit's built-in frame persistence — so a
///   window reopens where the user left it.
/// - Marks each window restorable with a `restorationClass`, and encodes the window's
///   draft config into its restorable state, so secure state restoration can rebuild
///   the exact document a window held (`applicationSupportsSecureRestorableState`
///   stays true).
/// - Pulls any restored frame back onto a currently-visible screen via
///   ``WindowFrameSolver`` when displays change, so a window saved on an
///   now-unplugged monitor never opens off-screen.
///
/// Editor windows use the shared `TitleBarAlignedWindow` so the traffic lights stay
/// centered on the tall glass toolbar, the same as the Web Snapshot and Social
/// Card composers.
///
/// `EditorWindowController` is a `NSObject` so it can serve as each window's delegate
/// (to clean up on close) and observe screen-arrangement changes.
final class EditorWindowController: NSObject {
    static let shared = EditorWindowController(
        environment: .shared,
        feedback: .live,
        presentation: .live)

    /// The long-lived data graph supplied to every session and SwiftUI editor rooted
    /// by this controller. Per-window document settings remain independent.
    let environment: AppEnvironment
    /// The transient feedback operation shared by every editor session.
    let feedback: FeedbackDisplay
    /// The app-owned presentation routes shared by every editor session.
    let presentation: EditorPresentation

    /// The live editor windows, keyed by their window-index. Closing a window removes
    /// and tears down its hosting tree; reopening builds a fresh tree while the primary
    /// session can still preserve its in-process draft.
    private var windows: [Int: NSWindow] = [:]

    /// The session backing each live window, keyed by the same index, so the key
    /// window's document/style can be resolved for the menu commands and "Make Default".
    private var sessions: [Int: EditorSession] = [:]

    /// The live generation of each window's restorable-state observation, keyed by window
    /// index. `withObservationTracking` fires once and is re-armed by hand (see
    /// `trackRestorableState`), so a monotonically increasing generation lets a stale
    /// re-arm — left over from a closed or reopened window — detect that it is no longer
    /// current and stop, in place of the cancellable the Combine subscription used to hold.
    private var restorableStateGeneration: [Int: Int] = [:]

    /// The opening content size for a brand-new editor window. Wide enough for the
    /// preset strip plus the code / preview / inspector columns of the current designed
    /// editor; the minimum measured from the SwiftUI root (``pinMinimumContentSize(of:)``)
    /// applies below this. A window restored from a saved frame overrides this.
    private static let defaultContentSize = NSSize(width: 1180, height: 680)

    init(
        environment: AppEnvironment,
        feedback: FeedbackDisplay,
        presentation: EditorPresentation
    ) {
        self.environment = environment
        self.feedback = feedback
        self.presentation = presentation
        super.init()
        // Recover any window that ends up off-screen after the display arrangement
        // changes (a monitor unplugged or rearranged), so a restored frame is never
        // stranded where it cannot be reached.
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenArrangementChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: - Opening windows

    /// Shows the primary editor window, creating it if needed, and focuses it. This is
    /// the entry the menu's "Open Editor", the global hotkey, and App Intents use, so
    /// they reuse the single primary window rather than stacking duplicates.
    func show() {
        showWindow(for: .primary)
    }

    /// Opens an *additional* editor window with its own independent session (
    /// "users can open multiple editor windows"). The new window takes the lowest free
    /// index, so a closed window's slot — and its remembered frame — is reused first.
    func openNewWindow() {
        let index = EditorWindowIdentity.nextAvailableIndex(notIn: Set(windows.keys))
        showWindow(for: EditorWindowIdentity(index: index))
    }

    #if DEBUG
        /// Opens one additional editor for the opt-in dynamic-memory journey and returns
        /// its stable index so the exact window can be rendered and closed again.
        func openWindowForMemoryJourney() -> Int {
            let index = EditorWindowIdentity.nextAvailableIndex(notIn: Set(windows.keys))
            showWindow(for: EditorWindowIdentity(index: index))
            return index
        }

        /// The exact additional editor created by the dynamic-memory journey.
        func windowForMemoryJourney(at index: Int) -> NSWindow? {
            windows[index]
        }

        /// Closes one dynamic-memory editor through the normal delegate teardown path.
        func closeWindowForMemoryJourney(at index: Int) {
            windows[index]?.close()
        }

        /// Current controller-owned editor count, used to prove each churn iteration
        /// returned to its baseline rather than merely hiding a window.
        var liveWindowCountForMemoryJourney: Int { windows.count }
    #endif

    /// Shows the editor preloaded with the onboarding sample snippet when the primary
    /// window has no code yet, so a first-run user can explore the flow without external
    /// clipboard content.
    func showWithSample() {
        let session = session(for: .primary)
        if EditorPreview.isEffectivelyEmpty(session.settings.config.code) {
            session.settings.config.code = EditorPreview.sampleCode
        }
        show()
    }

    /// Loads `config` into the **primary** editor window and shows it, used by the
    /// "hand this off to the editor" paths — quick capture deferring several code
    /// blocks and the Open-Code-in-Editor App Intent. Unlike a plain
    /// `show()` (which only focuses the existing window so it never clobbers an
    /// in-progress document), this is an explicit load: it replaces the primary
    /// window's document with `config`, creating the window if needed.
    func loadIntoPrimary(_ config: SnapshotConfig) {
        let session = session(for: .primary)
        session.livingSnapshot.stop()
        session.settings.config = config
        session.settings.noteDocumentReplaced()
        // The window may be closed, so its view can't react to the replacement.
        session.copyConfirmation.clear()
        show()
    }

    /// Brings back the window that made a copy. A closed extra window's draft is gone, so
    /// the primary editor is shown instead, never loaded over.
    func reopen(_ session: EditorSession?) {
        guard let session, sessions[session.identity.index] === session else { return show() }
        showWindow(for: session.identity)
    }

    /// The session for `identity`'s window, creating it (and caching it) if absent, so
    /// a window and its session are always made together.
    @discardableResult
    func session(for identity: EditorWindowIdentity) -> EditorSession {
        if let existing = sessions[identity.index] { return existing }
        let session = EditorSession(
            identity: identity,
            environment: environment,
            feedback: feedback,
            presentation: presentation)
        sessions[identity.index] = session
        return session
    }

    /// The document of the frontmost open editor, for surfaces that borrow its code. With
    /// every editor closed it is the primary draft, then the app-wide working document.
    var frontmostDocument: AppSettings {
        let frontmost = NSApp.orderedWindows.lazy.compactMap { window in
            self.windows.first { $0.value === window }?.key
        }.first
        return sessions[frontmost ?? EditorWindowIdentity.primary.index]?.settings
            ?? environment.appSettings
    }

    /// Shows (creating if needed) and focuses the window for `identity`.
    private func showWindow(for identity: EditorWindowIdentity) {
        let window = windows[identity.index] ?? makeWindow(for: identity)
        windows[identity.index] = window
        recoverIfOffScreen(window)
        window.makeKeyAndOrderFront(nil)
        #if DEBUG
            Self.applyRequestedViewportForUITesting(to: window)
        #endif
        AppActivation.bringForward()
    }

    /// Builds the AppKit window hosting an `EditorView` bound to `identity`'s session,
    /// wired for frame autosave and secure state restoration.
    private func makeWindow(for identity: EditorWindowIdentity) -> NSWindow {
        let session = session(for: identity)
        let hosting = Self.makeHostingController(environment: environment, session: session)
        let window = TitleBarAlignedWindow(contentViewController: hosting)
        window.title = identity.windowTitle
        window.styleMask = [
            .titled, .closable, .miniaturizable, .resizable, .fullSizeContentView,
        ]
        // The current design merges the title bar into the editor's glass toolbar:
        // the traffic lights float over its leading edge.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.setContentSize(Self.defaultContentSize)
        Self.pinMinimumContentSize(of: window)
        window.isReleasedWhenClosed = false

        // Vitrine is not a tabbed-document app: each editor is its own independent
        // window with its own session. Disallow tabs so that, on a Mac whose
        // "Prefer tabs when opening documents" is set to Always, "New Editor Window"
        // always opens a separate window rather than folding into the key window's tab
        // group — keeping the multi-window behavior (and its UI smoke test) reliable.
        window.tabbingMode = .disallowed

        // The primary window keeps the legacy accessibility identifier so existing UI
        // tests and the editor-command validation keep matching it; additional windows
        // get an index-suffixed identifier so a specific one can be addressed.
        window.setAccessibilityIdentifier(Self.accessibilityIdentifier(for: identity))

        // Frame persistence + secure state restoration. The autosave name
        // restores size/position across launches; the restoration class + encoded
        // draft let secure restoration rebuild the document this window held.
        window.identifier = identity.restorationIdentifier
        window.isRestorable = true
        window.restorationClass = EditorWindowRestoration.self
        window.delegate = self

        // Mark the window's restorable state dirty on every config change so the draft
        // AppKit archives on quit is the user's latest edit, not the initial document.
        trackRestorableState(ofSessionAt: identity.index)

        // A freshly-minted (never-before-saved) window has no autosaved frame to
        // restore. Cap the default size to the screen it opens on — the 1180-point
        // default is wider than a small display (e.g. 1024x768), and a window that
        // overhangs the screen edge leaves its trailing toolbar actions unreachable
        // — then center it. The pinned minimum still applies, so
        // the cap never squeezes the editor below its supported layout. One with a
        // saved frame keeps the restored position and only needs the off-screen
        // recovery pass in `showWindow(for:)`.
        WindowPlacement.placeNew(window, autosaveName: identity.frameAutosaveName)
        return window
    }

    /// Begins (or restarts) observing the session's document so the window at `index` keeps
    /// its restorable state current. Bumps the generation first, so any earlier
    /// re-arm for this index — from a window that closed or was reopened — sees itself as
    /// stale and stops, leaving exactly one live observation per index.
    private func trackRestorableState(ofSessionAt index: Int) {
        let generation = (restorableStateGeneration[index] ?? 0) + 1
        restorableStateGeneration[index] = generation
        armRestorableStateObservation(index: index, generation: generation)
    }

    /// Arms a single `withObservationTracking` pass over the session's `config` and re-arms
    /// itself on change (the API fires once). The `onChange` closure is `@Sendable`, so it
    /// captures only `Sendable` values — `weak self` (this type is `@MainActor`, hence
    /// `Sendable`) and the `Int` index/generation — and hops back to the main actor to touch
    /// the window. A re-arm whose generation is no longer current (window closed or
    /// reopened) returns without re-arming, which is how the chain terminates.
    private func armRestorableStateObservation(index: Int, generation: Int) {
        guard restorableStateGeneration[index] == generation,
            let settings = sessions[index]?.settings
        else { return }
        withObservationTracking {
            _ = settings.config
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.restorableStateGeneration[index] == generation else {
                    return
                }
                self.windows[index]?.invalidateRestorableState()
                self.armRestorableStateObservation(index: index, generation: generation)
            }
        }
    }

    /// The accessibility identifier for a window: the stable `editor-window` for the
    /// primary, and an index-suffixed form for the rest.
    static func accessibilityIdentifier(for identity: EditorWindowIdentity) -> String {
        identity.index == 1 ? "editor-window" : "editor-window-\(identity.index)"
    }

    // MARK: - Key-window session (menu command target)

    /// The window a menu command acts on. A popover or panel can be key without becoming
    /// main, so commands then act on the main window behind it, such as the editor.
    static func commandTarget(key: NSWindow?, main: NSWindow?) -> NSWindow? {
        guard let key, key.canBecomeMain else { return main }
        return key
    }

    static var commandTargetWindow: NSWindow? {
        commandTarget(key: NSApp.keyWindow, main: NSApp.mainWindow)
    }

    /// The session of the key (or, failing that, the main) editor window, so a Copy /
    /// Save / Share / Make Default initiated from the menu acts on the visible editor.
    /// `nil` when no editor window is key, which is how the editor commands
    /// stay disabled outside an editor.
    var keyWindowSession: EditorSession? {
        guard let target = Self.commandTargetWindow
        else { return nil }
        for (index, window) in windows where window === target {
            return sessions[index]
        }
        return nil
    }

    // MARK: - Off-screen recovery

    /// When the display arrangement changes, nudge any now-off-screen editor window
    /// back onto a visible screen so a window saved on an unplugged monitor is never
    /// stranded.
    @objc private func screenArrangementChanged() {
        for window in windows.values { recoverIfOffScreen(window) }
    }

    /// Moves `window` back onto a visible screen if its current frame would leave it
    /// unreachable, preserving its size. Uses the pure ``WindowFrameSolver`` against the
    /// live screens' visible frames; a window already on screen is left untouched.
    private func recoverIfOffScreen(_ window: NSWindow) {
        if WindowPlacement.recoverIfOffScreen(window) {
            Log.app.notice("Recovered an off-screen editor window onto a visible display")
        }
    }

    #if DEBUG
        /// Strands the primary editor window beyond every display without recovering it,
        /// so a test can drive the display-change pass itself.
        func movePrimaryEditorOffScreenForTesting() -> NSWindow? {
            guard let window = windows[EditorWindowIdentity.primary.index] else { return nil }
            window.setFrameOrigin(NSPoint(x: 12000, y: 9000))
            return window
        }
    #endif
}

// MARK: - NSWindowDelegate (lifecycle cleanup)

extension EditorWindowController: NSWindowDelegate {
    /// Drops the closed window and tears down its ephemeral session store, so closing
    /// one window never disturbs the others' state or leaves its draft in memory. The
    /// primary window's session is kept so reopening it
    /// preserves the user's in-progress document within the same launch; additional
    /// windows are released entirely.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
            let index = windows.first(where: { $0.value === window })?.key
        else { return }
        windows[index] = nil
        sessions[index]?.livingSnapshot.stop()
        sessions[index]?.copyConfirmation.clear()
        // Retire this index's restorable-state observation: the next re-arm finds its
        // generation cleared and stops (the primary session persists, so without this its
        // chain would keep firing after the window closed).
        restorableStateGeneration[index] = nil
        if index != EditorWindowIdentity.primary.index {
            sessions[index]?.discard()
            sessions[index] = nil
        }
        if windows.isEmpty {
            HighlightManager.shared.releaseOversizedDerivedCaches()
        }
    }

    /// Tears down every session's ephemeral store, including the primary's.
    ///
    /// `windowWillClose` deliberately keeps the primary session so a closed-and-reopened
    /// editor resumes its draft, which means app termination is its normal teardown.
    /// Session storage is process-local, so a force-quit also releases it without
    /// leaving a persistent domain. Called from `applicationWillTerminate` to clear
    /// values promptly during a clean shutdown.
    func discardAllSessions() {
        for (index, session) in sessions {
            session.discard()
            sessions[index] = nil
        }
        HighlightManager.shared.releaseOversizedDerivedCaches()
    }

    /// Archives the window's current draft config into its restorable state, so secure
    /// restoration can rebuild the document on the next launch. AppKit calls
    /// this delegate hook from the window's `encodeRestorableState(with:)`. The matching
    /// decode happens in `EditorWindowRestoration` when the window is recreated.
    func window(_ window: NSWindow, willEncodeRestorableState state: NSCoder) {
        guard let index = windows.first(where: { $0.value === window })?.key,
            let session = sessions[index],
            let data = session.windowState.encoded()
        else { return }
        state.encode(data as NSData, forKey: Self.restorationStateKey)
    }

    /// Measures the editor's minimum again as a resize begins, just before the user can
    /// run into it. The content's minimum can change while the window is open: the
    /// annotation toolbar shows its color and thickness controls only for some tools.
    func windowWillStartLiveResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        Self.pinMinimumContentSize(of: window)
    }
}

// MARK: - Sizing

extension EditorWindowController {
    /// Hosts the editor for `session` without the size constraints a hosting controller
    /// derives from its content by default.
    ///
    /// With the default `sizingOptions`, every update re-measures the whole SwiftUI
    /// hierarchy to refresh the window's minimum, intrinsic, and maximum sizes. The
    /// editor's root updates on every keystroke, so that measurement ran on every
    /// keystroke too, and it was most of the cost: typing into a 60-line document took
    /// 79 ms a key with it and 13 ms without it in an optimized build. The window pins
    /// its minimum from the content instead (``pinMinimumContentSize(of:)``).
    static func makeHostingController(
        environment: AppEnvironment, session: EditorSession
    ) -> NSHostingController<some View> {
        let hosting = NSHostingController(
            rootView: EditorView(environment: environment)
                .environment(session.settings)
                .environment(session)
                .environment(session.stagePreview))
        hosting.sizingOptions = []
        return hosting
    }

    #if DEBUG
        /// Resolve the fixture against the controller-owned, attached window. AppKit
        /// can update the content minimum when its hosting tree first joins a window;
        /// measuring before that transition must not turn "minimum" into a zero size.
        static func applyRequestedViewportForUITesting(
            to window: NSWindow,
            requested: String? = ProcessInfo.processInfo.environment[
                "VITRINE_UI_TEST_EDITOR_VIEWPORT"]
        ) {
            guard let requested,
                let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            else { return }
            window.layoutIfNeeded()
            pinMinimumContentSize(of: window)
            let contentMinimum = window.frameRect(
                forContentRect: NSRect(origin: .zero, size: window.contentMinSize)
            ).size
            let minimum = CGSize(
                width: max(window.minSize.width, contentMinimum.width),
                height: max(window.minSize.height, contentMinimum.height))
            guard
                let size = WindowFrameSolver.requestedViewportSize(
                    requested, minimum: minimum, available: visible.size)
            else {
                Log.app.error(
                    "Rejected UI viewport \(requested, privacy: .public); minimum \(String(describing: minimum), privacy: .public), available \(String(describing: visible.size), privacy: .public)"
                )
                return
            }
            window.setFrame(
                NSRect(
                    x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                    width: size.width, height: size.height), display: true)
            window.layoutIfNeeded()
            Log.app.notice(
                "Applied UI viewport \(requested, privacy: .public); minimum \(String(describing: minimum), privacy: .public), resulting frame \(String(describing: window.frame), privacy: .public)"
            )
        }
    #endif

    /// Holds `window` to the smallest content size its editor supports.
    ///
    /// The minimum is measured once here and applied the way the hosting controller
    /// applied it: required width and height constraints on the content view, which grow
    /// a frame set in code below them back on the next layout pass. `contentMinSize` is
    /// set too, but it is not enough by itself: on macOS 15 it limits user resizing and
    /// not a frame set in code.
    static func pinMinimumContentSize(of window: NSWindow) {
        guard let controller = window.contentViewController,
            let content = controller as? any MinimumContentSizing
        else { return }
        let minimum = content.minimumContentSize
        window.contentMinSize = minimum
        let view = controller.view
        let dimensions = [
            (minimumWidthIdentifier, view.widthAnchor, minimum.width),
            (minimumHeightIdentifier, view.heightAnchor, minimum.height),
        ]
        for (identifier, dimension, constant) in dimensions {
            if let existing = view.constraints.first(where: { $0.identifier == identifier }) {
                existing.constant = constant
            } else {
                let constraint = dimension.constraint(greaterThanOrEqualToConstant: constant)
                constraint.identifier = identifier
                constraint.isActive = true
            }
        }
    }

    /// Identifies the minimum-size constraints, so a later measurement updates them.
    static let minimumWidthIdentifier = "editor-window-minimum-width"
    static let minimumHeightIdentifier = "editor-window-minimum-height"
}

/// A content controller that can measure the smallest size its content supports.
protocol MinimumContentSizing {
    var minimumContentSize: NSSize { get }
}

extension NSHostingController: MinimumContentSizing {
    /// The size the SwiftUI content takes under a zero proposal, which is its minimum.
    var minimumContentSize: NSSize { sizeThatFits(in: .zero) }
}

// MARK: - State restoration

/// Restores editor windows during secure state restoration.
///
/// When AppKit replays a previous session it asks this class to recreate a window for a
/// saved restoration identifier. The window is rebuilt through `EditorWindowController`
/// (so it gets the same session wiring, frame autosave, and delegate), and its archived
/// draft — encoded in `window(_:willEncodeRestorableState:)` — is decoded back into the
/// window's session so the exact document is restored.
///
/// The protocol entry point is main-actor-isolated (AppKit annotates it
/// `NS_SWIFT_UI_ACTOR`), so the rebuild and the completion handler run on the main actor
/// without any explicit hop.
final class EditorWindowRestoration: NSObject, NSWindowRestoration {
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier,
        state: NSCoder,
        completionHandler: @escaping (NSWindow?, Error?) -> Void
    ) {
        let window = EditorWindowController.shared.restoreWindow(
            identifier: identifier, state: state)
        completionHandler(window, nil)
    }
}

extension EditorWindowController {
    /// The `NSCoder` key under which a window's draft config JSON is archived.
    fileprivate static let restorationStateKey = "vitrine.editor.windowState"

    /// Recreates the window for a saved restoration `identifier` and re-applies its
    /// archived draft, returning the window for AppKit to finish restoring. An
    /// unrecognized identifier (a stale or non-editor record) yields `nil` so AppKit
    /// discards it cleanly.
    func restoreWindow(identifier: NSUserInterfaceItemIdentifier, state: NSCoder) -> NSWindow? {
        guard let index = Self.windowIndex(from: identifier) else { return nil }
        let identity = EditorWindowIdentity(index: index)
        let window = windows[index] ?? makeWindow(for: identity)
        windows[index] = window

        // Re-apply the archived draft so the window restores the exact document it
        // held; a missing or corrupt blob leaves the seeded default in place.
        if let data = state.decodeObject(of: NSData.self, forKey: Self.restorationStateKey)
            as Data?,
            let restored = EditorWindowState.decoded(from: data)
        {
            session(for: identity).restore(restored)
        }
        recoverIfOffScreen(window)
        return window
    }

    /// The window index encoded in a restoration identifier, or `nil` when it is not an
    /// editor window identifier. The primary window restores from the bare `editor`
    /// name; additional windows from the `editor-N` suffix.
    private static func windowIndex(from identifier: NSUserInterfaceItemIdentifier) -> Int? {
        let raw = identifier.rawValue
        if raw == EditorWindowIdentity.autosaveBase { return EditorWindowIdentity.primary.index }
        let prefix = "\(EditorWindowIdentity.autosaveBase)-"
        guard raw.hasPrefix(prefix), let index = Int(raw.dropFirst(prefix.count)), index >= 1
        else { return nil }
        return index
    }
}
