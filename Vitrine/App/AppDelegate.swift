import AppKit
import CoreServices
import KeyboardShortcuts
import OSLog
import VitrineDomain
import VitrineRendering

/// App lifecycle: configures the agent app and listens for the global hotkey.
///
/// The whole module defaults to `@MainActor` isolation (see `project.yml`), so this
/// delegate and the task it starts run on the main actor without extra annotations.
final class AppDelegate: NSObject, NSApplicationDelegate {
    enum HandoffRoute: Equatable {
        case edit
        case sharedSnapshot
        case cardTemplate
    }

    private var hotkeyTask: Task<Void, Never>?
    private var menuBarPresenceTask: Task<Void, Never>?
    private var isInDockFallback = false
    private var helperRetry = MenuBarHelperRetryPolicy()
    private var helperCrashPolicy = MenuBarHelperCrashPolicy()
    private var helperRetryTask: Task<Void, Never>?
    private var isTerminating = false
    private var hasFinishedLaunching = false
    private var pendingOpenFileURLs: [URL] = []
    private var pendingHandoffURLs: [URL] = []
    let environment: AppEnvironment
    let feedback: CaptureFeedbackPresenter
    let launchArguments: AppLaunchArgumentHandler
    let mainMenu: AppMenu
    private let loadEditor: @MainActor (SnapshotConfig) -> Void
    private let openCard: @MainActor (CardTemplate.Fill) -> Void

    override init() {
        let environment = AppEnvironment.shared
        let feedback = CaptureFeedbackPresenter.shared
        self.environment = environment
        self.feedback = feedback
        loadEditor = Self.presentEditor
        openCard = Self.presentCard
        launchArguments = AppLaunchArgumentHandler(environment: environment)
        mainMenu = AppMenu(
            environment: environment,
            feedback: feedback,
            editorPresentation: .live)
        super.init()
    }

    init(
        environment: AppEnvironment,
        feedback: CaptureFeedbackPresenter,
        editorPresentation: EditorPresentation,
        loadEditor: @escaping @MainActor (SnapshotConfig) -> Void = AppDelegate.presentEditor,
        openCard: @escaping @MainActor (CardTemplate.Fill) -> Void = AppDelegate.presentCard
    ) {
        self.environment = environment
        self.feedback = feedback
        self.loadEditor = loadEditor
        self.openCard = openCard
        launchArguments = AppLaunchArgumentHandler(environment: environment)
        mainMenu = AppMenu(
            environment: environment,
            feedback: feedback,
            editorPresentation: editorPresentation)
        super.init()
    }

    enum MenuBarOwner: Equatable {
        case disabled
        case inProcess
        case helper
    }

    /// Where the user reaches Vitrine once Control Center has had a chance to place icons.
    enum MenuBarPresence: Equatable {
        case helperItem
        case inProcessItem
        case dock
    }

    /// The Dock is the last resort: an agent app with no placed icon is unreachable.
    static func menuBarPresence(
        helperUnplaced: Bool, inProcessItemPlaced: Bool
    )
        -> MenuBarPresence
    {
        guard helperUnplaced else { return .helperItem }
        return inProcessItemPlaced ? .inProcessItem : .dock
    }

    /// Enforce a single running instance. A menu-bar agent must never stack a second
    /// status item, but launching the same bundle id from a different path — several
    /// Xcode DerivedData copies, or `open`-ing more than one built `.app` — starts a
    /// second process with the same identifier. If another Vitrine is already running
    /// when this one launches, hand activation back to it and exit *before*
    /// `StatusItemController` installs a duplicate icon. UI tests are unaffected:
    /// `XCUIApplication.launch()` terminates any prior instance before launching, so no
    /// other instance is ever present here under test.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // A purge launch only deletes a test suite, then idles until the harness quits it.
        guard !AppDefaults.isPurgeLaunchProcess else { return }
        // Handle `vitrine://edit` handoffs from the CLI (`--edit`). Register before the
        // single-instance guard and the SwiftUI scene so a URL that *cold-launches* the
        // app is still delivered once the AppleEvent queue drains. When an instance is
        // already running, the OS routes the open to it instead of spawning a new one.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL))

        // Never enforce single-instance under tests. The *unit*-test host launches this
        // app to host XCTest (`XCTestConfigurationFilePath` is set) even while a developer
        // instance is open; exiting here aborts the run with "test runner exited before
        // establishing connection". The *UI*-test host instead sets
        // `VITRINE_USER_DEFAULTS_SUITE` (also used for test isolation). Either signal
        // means "do not enforce".
        guard Self.shouldEnforceSingleInstance(ProcessInfo.processInfo.environment) else { return }
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        let candidates = running.map {
            RunningInstance(
                processID: $0.processIdentifier,
                isTerminated: $0.isTerminated,
                isHelper: $0.executableURL?.lastPathComponent
                    == MenuBarHelperLauncher.executableName)
        }
        if let existingID = Self.existingInstance(
            among: candidates,
            currentProcessID: ProcessInfo.processInfo.processIdentifier,
            predecessorProcessID: AppRelauncher.predecessorProcessID(in: CommandLine.arguments)),
            let existing = running.first(where: { $0.processIdentifier == existingID })
        {
            existing.activate()
            exit(0)
        }
    }

    /// The facts the single-instance guard needs about one running copy.
    struct RunningInstance: Equatable {
        let processID: pid_t
        let isTerminated: Bool
        let isHelper: Bool
    }

    /// The instance a new launch should defer to. A relaunch ignores the instance it
    /// replaces, which is still listed until it finishes quitting.
    static func existingInstance(
        among candidates: [RunningInstance],
        currentProcessID: pid_t,
        predecessorProcessID: pid_t?
    ) -> pid_t? {
        candidates.first {
            $0.processID != currentProcessID
                && $0.processID != predecessorProcessID
                && !$0.isTerminated
                && !$0.isHelper
        }?.processID
    }

    /// Whether to enforce the single-instance guard for a launch with this environment.
    /// Returns `false` under tests — the unit-test host sets `XCTestConfigurationFilePath`
    /// and the UI-test host sets `VITRINE_USER_DEFAULTS_SUITE` — so a test run is never
    /// killed by a developer instance that happens to be open. Pure + injectable so the
    /// rule is unit-testable.
    static func shouldEnforceSingleInstance(_ environment: [String: String]) -> Bool {
        environment["VITRINE_USER_DEFAULTS_SUITE"] == nil
            && environment["XCTestConfigurationFilePath"] == nil
    }

    /// Whether to start Sparkle's background update scheduler for a launch with this
    /// environment. Returns `false` under both test hosts, for the same reason the
    /// single-instance guard is exempt there.
    ///
    /// Sparkle asks once, in a modal window, whether to check for updates automatically,
    /// and it records the answer in the app's defaults. A UI-test run gets a fresh
    /// throwaway defaults suite every time, so that window would open on every launch and
    /// steal focus from the automation — which is exactly what it did the first time this
    /// scheduler was started unconditionally. Pure + injectable so the rule is testable.
    static func shouldStartUpdateScheduler(_ environment: [String: String]) -> Bool {
        environment["VITRINE_USER_DEFAULTS_SUITE"] == nil
            && environment["XCTestConfigurationFilePath"] == nil
    }

    /// Whether launch warms the highlighter: only when a global hotkey is set to quick
    /// capture, the one path that renders before the user has opened anything.
    static func prewarmsHighlighter(
        shortcut: KeyboardShortcuts.Shortcut?, action: HotkeyAction
    ) -> Bool {
        shortcut != nil && action == .quickCapture
    }

    /// Chooses the status-item owner without leaking helper processes into tests.
    /// Unit tests exercise `StatusItemController` explicitly, while UI tests keep the
    /// item in-process so XCUIAutomation can reach it through the launched app.
    static func menuBarOwner(for environment: [String: String]) -> MenuBarOwner {
        if environment["XCTestConfigurationFilePath"] != nil { return .disabled }
        // Manual runtime QA can combine an isolated defaults suite with the real helper
        // boundary, producing review evidence without reading a developer's recents.
        if environment["VITRINE_FORCE_MENU_BAR_HELPER"] == "1" { return .helper }
        if environment["VITRINE_USER_DEFAULTS_SUITE"] != nil { return .inProcess }
        return .helper
    }

    /// GetURL AppleEvent entry point: pulls the `vitrine://…` string out of the event
    /// and routes it through `receiveHandoffURL` (deferring until launch finishes on cold start).
    @objc private func handleGetURLEvent(
        _ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor
    ) {
        guard
            let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?
                .stringValue,
            let url = URL(string: urlString)
        else { return }
        receiveHandoffURL(url)
    }

    /// Defers `vitrine://…` URLs that arrive before `applicationDidFinishLaunching` completes
    /// so cold-launch CLI handoffs are not raced or covered by first-run windows.
    func receiveHandoffURL(_ url: URL) {
        if !hasFinishedLaunching {
            pendingHandoffURLs.append(url)
            return
        }
        openHandoff(url)
    }

    /// Whether a cold-launch file open or `vitrine://` handoff is queued for delivery.
    var hasPendingColdLaunchContent: Bool {
        !pendingOpenFileURLs.isEmpty || !pendingHandoffURLs.isEmpty
    }

    /// Marks launch complete and delivers any queued cold-launch files and `vitrine://` URLs.
    func drainPendingColdLaunchItems() {
        hasFinishedLaunching = true
        if !pendingOpenFileURLs.isEmpty {
            let queued = pendingOpenFileURLs
            pendingOpenFileURLs = []
            openTerminalCaptureFiles(queued)
        }
        if !pendingHandoffURLs.isEmpty {
            let queued = pendingHandoffURLs
            pendingHandoffURLs = []
            for url in queued { openHandoff(url) }
        }
    }

    /// Classifies a Vitrine URL using the case-insensitive scheme and host rules defined
    /// by URL standards. Keeping this pure prevents the AppleEvent route from drifting
    /// from the link decoders.
    static func handoffRoute(for url: URL) -> HandoffRoute? {
        guard url.scheme?.lowercased() == SnapshotShareLink.scheme else { return nil }
        switch url.host?.lowercased() {
        case EditorHandoff.editHost: return .edit
        case SnapshotShareLink.host: return .sharedSnapshot
        case CardTemplateLink.host: return .cardTemplate
        default: return nil
        }
    }

    /// Routes an incoming `vitrine://…` URL by host. Any unrecognized URL is ignored.
    func openHandoff(_ url: URL) {
        switch Self.handoffRoute(for: url) {
        case .edit: openEditHandoff(url)
        case .sharedSnapshot: openSharedSnapshot(url)
        case .cardTemplate: openCardTemplate(url)
        case nil: break
        }
    }

    /// Receives files opened via LaunchServices (`open -a Vitrine <file>`, "Open With",
    /// or `.vt`/`.ansi` files). Defers until launch finishes on a cold launch so the editor
    /// and settings graph are ready. Non-file `vitrine://` links route through `handleGetURLEvent`.
    func application(_ sender: NSApplication, open urls: [URL]) {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return }
        if !hasFinishedLaunching {
            pendingOpenFileURLs.append(contentsOf: fileURLs)
            return
        }
        openTerminalCaptureFiles(fileURLs)
    }

    /// Loads the first valid `.vt`, `.ansi`, or plain-text capture file from `urls` into the
    /// primary editor. `.vt`/`.ansi` always render in terminal mode; `.txt` relies on
    /// `FileInputLoader`'s ANSI detection so Ghostty's `screen.txt` dumps render as terminal.
    @discardableResult
    func openTerminalCaptureFiles(
        _ urls: [URL],
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil
    ) -> Bool {
        let style = environment.appSettings.config
        for url in urls {
            guard
                let config = Self.terminalCaptureConfig(
                    for: url, style: style, fileLoader: fileLoader)
            else { continue }
            loadEditor(config)
            Log.app.notice("Opened a capture file in the editor")
            return true
        }
        if !urls.isEmpty {
            Log.app.notice("Ignored opened file URLs: no supported non-empty text capture")
        }
        return false
    }

    /// Builds a snapshot config from an opened `.vt`, `.ansi`, or `.txt` file, keeping
    /// bounded text validation and security-scoped sandbox access.
    static func terminalCaptureConfig(
        for url: URL,
        style: SnapshotConfig,
        fileLoader: ((URL) throws -> FileInputLoader.LoadedFile)? = nil
    ) -> SnapshotConfig? {
        guard url.isFileURL else { return nil }
        let ext = url.pathExtension.lowercased()
        let isExplicitTerminal = ext == "vt" || ext == "ansi"
        guard isExplicitTerminal || ext == "txt" else { return nil }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let loaded: FileInputLoader.LoadedFile
        do {
            loaded =
                if let fileLoader {
                    try fileLoader(url)
                } else {
                    try FileInputLoader.load(from: url, allowTerminalNULPadding: true)
                }
        } catch {
            return nil
        }
        guard !loaded.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let language: Language = isExplicitTerminal ? .terminal : loaded.language
        var config = style.replacingContent(with: loaded.text, language: language)
        config.terminalColumns = nil
        config.diffSource = nil
        return config
    }

    /// Seeds the editor from a `vitrine://edit` handoff (the CLI's `--edit`): reads the
    /// staged content and optional language and terminal-width hints, then loads it into
    /// the primary editor replacing that window's document like quick capture and the Open-Code App
    /// Intent do, seeded on the user's current style. A no-op for an empty payload.
    private func openEditHandoff(_ url: URL) {
        guard let handoff = EditorHandoff.consume(url: url) else { return }
        loadEditor(Self.editorConfig(for: handoff, style: environment.appSettings.config))
        Log.app.notice("Opened a CLI --edit handoff in the editor")
    }

    static func editorConfig(
        for handoff: EditorHandoff.Payload, style: SnapshotConfig
    ) -> SnapshotConfig {
        let interpreted = LanguageDetector.interpret(handoff.content)
        var config = style.replacingContent(
            with: handoff.language == nil ? interpreted.code : handoff.content,
            language: handoff.language ?? interpreted.language)
        config.terminalColumns = handoff.columns
        config.diffSource = config.language == .diff ? handoff.diffSource : nil
        config.diffSource?.loadID = UUID()
        if let filename = handoff.filename { config.metadata.filename = filename }
        if let title = handoff.title { config.metadata.title = title }
        return config
    }

    /// Opens a shared-snapshot link (`vitrine://open`): decodes the untrusted
    /// payload into a `SharedSnapshot`, applies it onto a fresh config so the receiver
    /// sees exactly the sender's styled code (never a leftover foreground image), and
    /// loads it into the primary editor. A malformed or unsupported link is a silent
    /// no-op — the decoder already refused it — so a hostile URL can't disturb the
    /// current document.
    private func openSharedSnapshot(_ url: URL) {
        guard let snapshot = try? SnapshotShareLink.snapshot(from: url) else { return }
        var config = SnapshotConfig()
        snapshot.apply(to: &config)
        loadEditor(config)
        Log.app.notice("Opened a shared snapshot link in the editor")
    }

    /// Opens a card-template link (`vitrine://card`) in the Social Card window. A link
    /// the strict parser refuses is a no-op, like a malformed share link.
    private func openCardTemplate(_ url: URL) {
        let fill: CardTemplate.Fill
        do {
            fill = try CardTemplateLink.fill(from: url)
        } catch let error as CardTemplate.FillError {
            Log.app.notice("Ignored a card template link: \(error.logLabel, privacy: .public)")
            return
        } catch {
            return
        }
        openCard(fill)
        Log.app.notice("Opened a card template link")
    }

    static func presentCard(_ fill: CardTemplate.Fill) {
        SocialCardWindowController.shared.openLink(fill)
    }

    static func presentEditor(_ config: SnapshotConfig) {
        EditorWindowController.shared.loadIntoPrimary(config)
        AppActivation.bringForward()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppDefaults.isPurgeLaunchProcess else { return }
        Log.app.notice("Vitrine launched")
        // Agent app — no Dock icon (also declared via LSUIElement in Info.plist).
        NSApp.setActivationPolicy(.accessory)

        // Collect persistent per-window suites created by earlier releases. Current
        // sessions are process-local, but existing installs may still carry old files;
        // anything past the concurrent-instance age guard is safe to migrate away. The
        // sweep lists the Preferences directory and removes each stale suite, so it runs
        // off the launch path.
        Task(priority: .utility) {
            await EditorSessionMigration.sweepStaleEditorSessionSuitesInBackground(
                preferencesDirectory: EditorSessionMigration.preferencesDirectory)
        }

        // This is the app's only persistent affordance. A minimal child process owns the
        // icon in production because Control Center can block the main bundle's status
        // items while leaving the app alive. The main app still owns the real panel and
        // every command; the helper sends only a click location back here.
        establishMenuBarPresence()
        startMenuBarUITestCommandChannelIfEnabled()

        // Install the application main menu. An agent app with no `WindowGroup` gets no
        // designed menu bar from SwiftUI; assigning one
        // here gives the editor and settings windows a complete, keyboard-accessible
        // menu bar (App ▸, File ▸, Edit ▸, View ▸, Window ▸, Help ▸). SwiftUI's scene
        // bring-up overwrites this menu with its own default after this method
        // returns, so `applicationWillUpdate(_:)` below re-asserts it.
        mainMenu.install()

        // Global hotkey: consume the key-up event stream on the main actor
        // and dispatch to the user-chosen action.
        hotkeyTask = Task {
            for await _ in KeyboardShortcuts.events(.keyUp, for: .quickCapture) {
                handleHotkey()
            }
        }

        // Resolve the PRO entitlement at launch and — on the App Store build — observe
        // out-of-band StoreKit updates, so a refund or a purchase made on another device
        // re-locks/unlocks PRO without a relaunch.
        environment.entitlements.startLiveUpdates()

        // Services may arrive as soon as the provider is installed. Each request reads
        // this graph's current style and entitlement (cached until the first refresh).
        ServiceRegistration.register(provider: CodeImageService(environment: environment))

        // First-run surfaces on a normal launch: onboarding owns the
        // first launch; once it has been seen, What's New surfaces on a version
        // upgrade — never both. Skipped when a dev launch hook or cold-launch file/URL
        // handoff already owns the window so the handed-off editor is not covered.
        if !launchArguments.handle() && !hasPendingColdLaunchContent {
            let settings = environment.appSettings
            if !WelcomeWindowController.shared.presentIfFirstRun(settings: settings) {
                WhatsNewWindowController.shared.presentIfNewVersion(settings: settings)
            }
        }

        // Bring the updater up so its background scheduler runs. Sparkle is configured
        // to schedule checks as soon as its controller exists, but the controller lives
        // behind a lazy `shared`, so before this call it was created only when the user
        // opened "Check for Updates" — and a user who never opened that menu was never
        // offered an update.
        //
        // Deferred to a later turn rather than run inline: SwiftUI's scene bring-up
        // happens only after this method returns (see the menu note above), so anything
        // synchronous here is work done before the first frame. Nothing waits on the
        // updater, so it has no claim on that time. Never started under a test host,
        // whose throwaway defaults suite would reopen Sparkle's one-time consent window
        // on every launch (see `shouldStartUpdateScheduler`).
        if Self.shouldStartUpdateScheduler(ProcessInfo.processInfo.environment) {
            Task(priority: .utility) { SoftwareUpdater.startBackgroundScheduler() }
        }

        // A quick-capture hotkey can render before any window has, so pay the syntax
        // highlighter's JavaScriptCore cold start now when one is set. Without it the
        // engine stays unloaded, about 16 MB at rest, until the first render needs it.
        if Self.prewarmsHighlighter(
            shortcut: KeyboardShortcuts.getShortcut(for: .quickCapture),
            action: environment.appSettings.hotkeyAction)
        {
            Task(priority: .utility) { HighlightManager.shared.prewarm() }
        }

        // Decode the persisted background and foreground before anything draws them. The
        // canvas resolves an image reference synchronously inside its `body` — it has to,
        // because the same view renders an export, where an image that arrives later would
        // silently produce the fallback gradient instead of the user's photo. That leaves
        // the first pass after launch paying the decode on the main actor: 207 ms for a
        // 24 MB photo, measured. Warming the process-wide cache off the main actor first
        // turns that pass into a lookup. Nothing depends on it finishing: a miss simply
        // decodes the way it does today.
        // Warm persisted background/foreground images off the main actor.
        Task(priority: .utility) { await self.prewarmPersistedImages() }

        drainPendingColdLaunchItems()
    }

    /// Decodes the images the first canvas would otherwise resolve synchronously.
    private func prewarmPersistedImages() async {
        let config = environment.appSettings.config
        if case .image(let background) = config.background {
            _ = await BackgroundImageStore.container.preloadImage(for: background.reference)
        }
        if let foreground = config.foregroundImage {
            _ = await BackgroundImageStore.foregroundContainer.preloadImage(for: foreground)
        }
    }

    private func handleHotkey() {
        let action = environment.appSettings.hotkeyAction
        Log.app.info("Global hotkey fired (\(action.rawValue, privacy: .public))")
        switch action {
        case .quickCapture:
            QuickCapture.perform(environment: environment, feedback: feedback)
        case .openEditor:
            EditorWindowController.shared.show()
        }
    }

    // MARK: - Menu-bar presence

    private func establishMenuBarPresence() {
        switch Self.menuBarOwner(for: ProcessInfo.processInfo.environment) {
        case .disabled:
            return
        case .inProcess:
            StatusItemController.shared.attach()
        case .helper:
            guard MenuBarHelperLauncher.canLaunchInCurrentBundle else {
                // Ad-hoc source builds cannot satisfy App Sandbox inheritance because
                // neither executable has a real team identity. Keep them usable without
                // repeatedly crashing a child in libsecinit.
                StatusItemController.shared.attach()
                return
            }
            startMenuBarCommandChannel()
            startHelperPresenceLoop()
        }
    }

    private func startHelperPresenceLoop() {
        menuBarPresenceTask?.cancel()
        menuBarPresenceTask = Task {
            await ensureHelperPresence()
        }
    }

    /// Launches the menu-bar helper and relies on `Process.terminationHandler` instead of
    /// polling so an idle app performs zero periodic wakeups.
    private func ensureHelperPresence() async {
        while !Task.isCancelled && !isTerminating {
            if MenuBarHelperLauncher.helperReportedUnplaced {
                await fallBackFromUnplacedHelper()
                return
            }
            let launched = MenuBarHelperLauncher.launch { [weak self] in
                self?.handleHelperTermination()
            }
            if !launched {
                StatusItemController.shared.attach()
                guard helperCrashPolicy.takeFailureRetry() else {
                    Log.app.error(
                        "Menu-bar helper could not launch repeatedly; keeping in-process status item"
                    )
                    await keepInProcessStatusItem()
                    return
                }
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
                continue
            }

            // Process.run() returns before NSWorkspace registers the child.
            for _ in 0..<20 where !MenuBarHelperLauncher.isHelperRunning() {
                do {
                    try await Task.sleep(for: .milliseconds(100))
                } catch {
                    return
                }
            }

            if MenuBarHelperLauncher.isHelperRunning() {
                helperCrashPolicy.recordHealthy()
                StatusItemController.shared.detach()
                return
            }

            StatusItemController.shared.attach()
            guard helperCrashPolicy.takeFailureRetry() else {
                Log.app.error(
                    "Menu-bar helper did not stay running repeatedly; keeping in-process status item"
                )
                await keepInProcessStatusItem()
                return
            }
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
        }
    }

    private func handleHelperTermination() {
        guard !isTerminating else { return }
        menuBarPresenceTask?.cancel()
        menuBarPresenceTask = Task {
            if MenuBarHelperLauncher.helperReportedUnplaced {
                await fallBackFromUnplacedHelper()
                return
            }
            StatusItemController.shared.attach()
            guard helperCrashPolicy.takeFailureRetry() else {
                Log.app.error(
                    "Menu-bar helper exited repeatedly; keeping in-process status item")
                await keepInProcessStatusItem()
                return
            }
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
            await ensureHelperPresence()
        }
    }

    private func fallBackFromUnplacedHelper() async {
        Log.app.error("Control Center did not place the menu-bar helper's icon")
        MenuBarHelperLauncher.stop()
        await keepInProcessStatusItem()
    }

    /// Shows the in-process status item in place of the helper, retries the helper after the
    /// next wake or display change, and moves to the Dock if no icon is placed either.
    private func keepInProcessStatusItem() async {
        StatusItemController.shared.attach()
        scheduleHelperRetry()
        let presence = Self.menuBarPresence(
            helperUnplaced: true,
            inProcessItemPlaced: await StatusItemController.shared.waitUntilPlaced())
        guard presence == .dock, !Task.isCancelled, !isInDockFallback else { return }
        Log.app.error("Control Center placed no Vitrine icon; showing Vitrine in the Dock")
        presentMenuBarUnavailable()
    }

    private func scheduleHelperRetry() {
        guard helperRetry.takeRetry() else { return }
        helperRetryTask = Task {
            await Self.firstWakeOrDisplayChange()
            guard !Task.isCancelled else { return }
            Log.app.notice("Retrying the menu-bar helper after a wake or display change")
            helperCrashPolicy.reset()
            startHelperPresenceLoop()
            // The helper exits within its placement window unless Control Center hosts it.
            let placementWindow = MenuBarHelperContract.placementCheckDelays.reduce(.zero, +)
            do {
                try await Task.sleep(for: placementWindow + .seconds(2))
            } catch {
                return
            }
            guard MenuBarHelperLauncher.isHelperRunning(), isInDockFallback else { return }
            isInDockFallback = false
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private static func firstWakeOrDisplayChange() async {
        let wake = NSWorkspace.shared.notificationCenter.notifications(
            named: NSWorkspace.didWakeNotification)
        let displays = NotificationCenter.default.notifications(
            named: NSApplication.didChangeScreenParametersNotification)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in wake { return } }
            group.addTask { for await _ in displays { return } }
            await group.next()
            group.cancelAll()
        }
    }

    /// The alert shows once per version; the Dock fallback itself runs every time.
    static func shouldShowMenuBarNotice(
        lastShownVersion: String?, currentVersion: String?
    )
        -> Bool
    {
        guard let currentVersion else { return true }
        return lastShownVersion != currentVersion
    }

    private func presentMenuBarUnavailable() {
        isInDockFallback = true
        NSApp.setActivationPolicy(.regular)
        EditorWindowController.shared.show()
        let settings = environment.appSettings
        let version =
            Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard
            Self.shouldShowMenuBarNotice(
                lastShownVersion: settings.menuBarNoticeVersion, currentVersion: version)
        else { return }
        settings.menuBarNoticeVersion = version
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Vitrine Can't Show Its Menu-Bar Icon")
        alert.informativeText = String(
            localized:
                "macOS is hiding Vitrine's menu-bar icon. This can happen when macOS ties the icon to another app that is turned off in System Settings ▸ Menu Bar. Until the icon returns, Vitrine stays in the Dock."
        )
        alert.addButton(withTitle: String(localized: "Open Menu Bar Settings"))
        alert.addButton(withTitle: String(localized: "OK"))
        AppActivation.bringForward()
        if alert.runModal() == .alertFirstButtonReturn,
            let url = URL(
                string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")
        {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reopening Vitrine from Spotlight, Finder, Launchpad, or the Dock fallback opens
    /// the Editor whenever no window is visible. Debug `--standard-activation` keeps the
    /// no-window reopen inert for tests that request it without `--open-editor`.
    static func shouldOpenEditorOnReopen(
        hasVisibleWindows: Bool,
        isPurgeLaunch: Bool = false,
        isStandardActivationDebugLaunch: Bool = false
    )
        -> Bool
    {
        !hasVisibleWindows && !isPurgeLaunch && !isStandardActivationDebugLaunch
    }

    private static var isStandardActivationDebugLaunch: Bool {
        #if DEBUG
            return CommandLine.arguments.contains("--standard-activation")
        #else
            return false
        #endif
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication, hasVisibleWindows flag: Bool
    )
        -> Bool
    {
        if Self.shouldOpenEditorOnReopen(
            hasVisibleWindows: flag,
            isPurgeLaunch: AppDefaults.isPurgeLaunchProcess,
            isStandardActivationDebugLaunch: Self.isStandardActivationDebugLaunch)
        {
            EditorWindowController.shared.show()
        }
        return true
    }

    private func startMenuBarCommandChannel() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(receiveMenuBarToggle(_:)),
            name: MenuBarAnchor.notificationName,
            object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    /// Registers the deterministic menu-panel fallback only for an explicitly opted-in
    /// UI-test launch. The sender must also present this launch's random token, so a distributed
    /// notification cannot control a normal Vitrine instance or a neighboring test run.
    private func startMenuBarUITestCommandChannelIfEnabled() {
        guard MenuBarUITestControl.isEnabled() else { return }
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(receiveMenuBarUITestOpen(_:)),
            name: MenuBarUITestControl.notificationName,
            object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    @objc private func receiveMenuBarUITestOpen(_ notification: Notification) {
        guard
            MenuBarUITestControl.isEnabled(),
            MenuBarUITestControl.accepts(notification)
        else { return }

        StatusItemController.shared.showPanelForAutomation()
    }

    @objc private func receiveMenuBarToggle(_ notification: Notification) {
        guard
            let encoded = notification.object as? String,
            let anchor = MenuBarAnchor(encoded: encoded),
            MenuBarHelperLauncher.validates(anchor)
        else { return }

        StatusItemController.shared.togglePanel(
            at: anchor.clickLocation,
            helperProcessID: anchor.helperProcessID)
    }

    /// SwiftUI's scene bring-up installs its default main menu shortly after
    /// `applicationDidFinishLaunching` — by replacing the installed menu's items in
    /// place — wiping the designed menu installed above (File and Edit vanish from the
    /// menu bar, and main-menu key equivalents like ⌘E and ⌘S go dead). Re-assert the
    /// AppKit menu whenever it has been taken over; the pointer checks inside keep this
    /// effectively free on this hot every-event path.
    func applicationWillUpdate(_ notification: Notification) {
        guard !AppDefaults.isPurgeLaunchProcess else { return }
        mainMenu.reinstallIfDisplaced()
        StatusItemController.shared.restoreVisibilityIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        isTerminating = true
        Log.app.notice("Vitrine terminating")
        // The primary editor session survives window close by design, so clean shutdown
        // is its normal opportunity to clear ephemeral draft objects promptly.
        EditorWindowController.shared.discardAllSessions()
        CopyPreview.removeDragFiles(olderThan: 0)
        hotkeyTask?.cancel()
        menuBarPresenceTask?.cancel()
        helperRetryTask?.cancel()
        DistributedNotificationCenter.default().removeObserver(
            self, name: MenuBarAnchor.notificationName, object: nil)
        DistributedNotificationCenter.default().removeObserver(
            self, name: MenuBarUITestControl.notificationName, object: nil)
        MenuBarHelperLauncher.stop()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
