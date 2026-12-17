import KeyboardShortcuts
import OSLog
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The app's persisted settings and the live `SnapshotConfig`, shared across the
/// UI, the quick-capture path, and the exporter. `UserDefaults` is
/// injectable so persistence can be unit-tested.
///
/// Reads are deliberately defensive: the schema is versioned and
/// migrated on init, and every typed read tolerates a missing or garbage value
/// by falling back to a documented default (see `SettingsDefaults`). Loading
/// from empty, partial, or corrupt defaults never traps and always yields a
/// valid configuration.
@Observable
final class AppSettings {
    /// The app-wide settings, constructed by the composition root (``AppEnvironment``)
    /// and reached here as a thin forwarder so existing call sites are unchanged.
    static var shared: AppSettings { AppEnvironment.shared.appSettings }

    /// The high-frequency document text, observed independently from the remaining
    /// render configuration.
    ///
    /// A code editor can change this value on every keystroke without invalidating
    /// views that only read ``renderConfiguration``. The public ``config`` facade
    /// below keeps callers that need an atomic `SnapshotConfig` unchanged.
    var documentCode: String {
        didSet {
            let isEmpty = documentCode.isEmpty
            if documentIsEmpty != isEmpty { documentIsEmpty = isEmpty }
            // A pick names hunks by position, which a different hunk count no longer means.
            if renderConfiguration.diffHunks != nil,
                DiffLayoutCache.shared.hunks(in: oldValue).count
                    != DiffLayoutCache.shared.hunks(in: documentCode).count
            {
                renderConfiguration.diffHunks = nil
            }
            guard oldValue != documentCode else { return }
            // An edited patch no longer matches the range it came from.
            if renderConfiguration.diffSource != nil {
                renderConfiguration.diffSource = nil
            }
            // Parsed only when a pinned comment, here or in undo, has to follow the edit.
            var edit: DiffLineAnchor.Edit?
            func lineEdit() -> DiffLineAnchor.Edit {
                if let edit { return edit }
                let parsed = DiffLineAnchor.Edit(from: oldValue, to: documentCode)
                edit = parsed
                return parsed
            }
            // A `config` write then replaces these with the marks it brings.
            if DiffLineAnchor.follows(renderConfiguration.annotations) {
                let annotations = lineEdit().apply(to: renderConfiguration.annotations)
                if annotations != renderConfiguration.annotations {
                    renderConfiguration.annotations = annotations
                }
            }
            lineEditObserver?(lineEdit)
        }
    }

    /// Receives each document edit, so the editor's annotation undo keeps its pinned
    /// comments on the same lines as the live ones.
    @ObservationIgnored var lineEditObserver: ((() -> DiffLineAnchor.Edit) -> Void)?

    /// Bumped whenever new content replaces the document, so editor-only state tied to
    /// the old content (annotation undo, selection) can reset.
    private(set) var documentGeneration = 0

    /// Records that new content replaced the document.
    func noteDocumentReplaced() { documentGeneration &+= 1 }

    /// Whether ``documentCode`` is empty, observed separately from the text itself.
    ///
    /// It changes only when the answer does, so a view that needs just this (an action
    /// disabled until there is code, the empty state) is not invalidated by a keystroke.
    private(set) var documentIsEmpty: Bool

    /// Every render input except the high-frequency document text.
    ///
    /// `code` is always normalized to an empty string. Keeping this as a distinct
    /// observable property lets the live preview subscribe to presentation and
    /// content-mark changes without also subscribing to each raw keystroke.
    private(set) var renderConfiguration: SnapshotConfig {
        didSet {
            guard renderConfiguration != oldValue else { return }
            if let drafted = modelAlternativeText, renderConfiguration.altText == drafted.text,
                !drafted.hidesNothingMore(in: renderConfiguration)
            {
                renderConfiguration.altText = nil
            }
            // In-memory state still updates so a late task cannot corrupt what is on
            // screen; only the write-back is suppressed once the session's store is gone
            // (see `isDiscarded`).
            guard !isDiscarded else { return }
            SettingsCodec.persistStyle(renderConfiguration, to: defaults)
            dropPresetIfStyleDiverged()
        }
    }

    /// The last description the on-device model wrote, so hiding content clears it.
    @ObservationIgnored var modelAlternativeText: ModelAlternativeText?

    /// The complete render configuration used by exporters and compatibility call
    /// sites. Reads merge the independently observed document text with the stable
    /// render inputs; writes split them again.
    var config: SnapshotConfig {
        get {
            var resolved = renderConfiguration
            resolved.code = documentCode
            return resolved
        }
        set {
            let previousPick = renderConfiguration.diffHunks
            let previousSource = renderConfiguration.diffSource
            if documentCode != newValue.code {
                documentCode = newValue.code
            }
            var normalized = newValue
            normalized.code = ""
            // The new text reset the pick; a write that only carried the old one forward drops it.
            if previousPick != nil, renderConfiguration.diffHunks == nil,
                normalized.diffHunks == previousPick
            {
                normalized.diffHunks = nil
            }
            // A new load brings a new `loadID`; the same one means an edit carried it forward.
            if let previousSource, renderConfiguration.diffSource == nil,
                let carried = normalized.diffSource, carried.loadID == previousSource.loadID
            {
                normalized.diffSource = nil
            }
            if renderConfiguration != normalized {
                renderConfiguration = normalized
            }
        }
    }

    /// The render inputs without the document text, for views and bindings.
    ///
    /// Reading any field through ``config`` also reads ``documentCode``, which ties the
    /// reading view to every keystroke. A view that needs only presentation or content
    /// marks reads and writes through `style` instead. Its `code` is always empty, and
    /// setting it never touches the document.
    var style: SnapshotConfig {
        get { renderConfiguration }
        set {
            var normalized = newValue
            normalized.code = ""
            if renderConfiguration != normalized {
                renderConfiguration = normalized
            }
        }
    }

    /// Whether there is something to render: an image, or any document text. Unlike
    /// `config.hasRenderableContent`, it reads ``documentIsEmpty``, so it changes only
    /// when the answer does.
    var hasRenderableContent: Bool {
        renderConfiguration.usesImageContent || !documentIsEmpty
    }

    /// The working social card: the document of the social-card editor,
    /// persisted like `config` so the user's card survives across launches. It is
    /// app-global — there is one working card — so it is shared rather than seeded
    /// per editor window.
    var socialCard: SocialCardModel {
        didSet { SettingsCodec.persistSocialCard(socialCard, to: defaults) }
    }

    /// The card a `vitrine://card` link last replaced, persisted so the replacement can
    /// be undone after a relaunch. One level only.
    var replacedSocialCard: SocialCardModel? {
        didSet {
            SettingsCodec.persistSocialCard(
                replacedSocialCard, to: defaults, key: SettingsCodec.Keys.replacedSocialCard)
        }
    }

    func restoreReplacedSocialCard() {
        guard let replacedSocialCard else { return }
        socialCard = replacedSocialCard
        self.replacedSocialCard = nil
    }

    /// The per-capture image-output settings (scale, format, color profile, rich
    /// clipboard, and text sidecar), extracted into a focused sub-store
    /// rather than as members of this object. Access them through `export`,
    /// e.g. `settings.export.scale`. Both objects are `@Observable`, so a SwiftUI surface
    /// that reads `settings.export.<field>` observes the nested store directly. Backed by
    /// the same defaults suite, so an older store loads unchanged.
    ///
    /// Declared `var` (never reassigned after `init`) only so a `$settings.export.field`
    /// SwiftUI binding resolves — a `let` class property forms a read-only key path.
    var export: ExportSettings

    /// App-wide clipboard and save behavior. An editor session references the app-wide
    /// instance instead of seeding its own, so it can never read a stale default.
    let outputBehavior: OutputBehavior

    /// Only the app-wide instance resets the shared behavior.
    private let ownsOutputBehavior: Bool

    /// What the global hotkey does.
    var hotkeyAction: HotkeyAction {
        didSet { defaults.set(hotkeyAction.rawValue, forKey: Keys.hotkeyAction) }
    }

    /// The app's UI language. `.system` follows the system language order; the
    /// other cases pin a shipped locale. Persisted, and written into `AppleLanguages` so
    /// macOS loads the chosen localization on the next launch (the Settings picker says so).
    var appLanguage: AppLanguage {
        didSet {
            defaults.set(appLanguage.rawValue, forKey: Keys.appLanguage)
            applyLanguageOverride()
        }
    }

    /// Per-app chrome surface appearance (`.glass` or `.solid`).
    var surfaceAppearance: SurfaceAppearance {
        didSet { defaults.set(surfaceAppearance.rawValue, forKey: Keys.surfaceAppearance) }
    }

    /// The UI language this process actually launched with — the effective
    /// localization macOS resolved at launch. It never changes during the process's
    /// life; `appLanguage` may diverge from it once the user picks a new language that
    /// only takes effect on the next launch.
    let launchLanguage: AppLanguage

    /// The macOS-taken hotkey the user chose to keep, which Settings stops warning about.
    private(set) var acknowledgedMacOSHotkey: KeyboardShortcuts.Shortcut? {
        didSet {
            defaults.set(
                acknowledgedMacOSHotkey.flatMap { try? JSONEncoder().encode($0) },
                forKey: Keys.acknowledgedMacOSHotkey)
        }
    }

    /// Call with what a recorder saved. It saves a macOS-taken shortcut only after the
    /// user picks Use Anyway in its alert, so saving one is the acknowledgement.
    func noteRecordedHotkey(
        _ shortcut: KeyboardShortcuts.Shortcut?,
        systemShortcuts: [KeyboardShortcuts.Shortcut] = HotkeyConflict.enabledSystemShortcuts
    ) {
        acknowledgedMacOSHotkey = shortcut.flatMap { systemShortcuts.contains($0) ? $0 : nil }
    }

    /// Whether the selected `appLanguage` differs from the language the running process
    /// was launched with, so a relaunch would change the visible UI language. Drives
    /// the Settings "Relaunch to Apply" affordance.
    var languageChangePendingRelaunch: Bool { appLanguage != launchLanguage }

    /// The id of the last selected destination preset, or `nil` for "Custom"
    /// (no preset, the user's own settings). Persisted so the last choice is
    /// restored on relaunch.
    private(set) var selectedPresetID: String? {
        didSet { defaults.set(selectedPresetID, forKey: Keys.selectedPreset) }
    }

    /// Treat clipboard URLs as a screenshot target (Input). web capture.
    var treatURLsAsScreenshot: Bool {
        didSet { defaults.set(treatURLsAsScreenshot, forKey: Keys.treatURLs) }
    }

    /// Re-indent pasted code automatically (Input). When on, a paste into the
    /// editor is tidied through ``CodeFormatter/tidy(_:language:)`` — brace/JSX languages
    /// are re-indented, whitespace-significant ones only dedented — so a snippet copied
    /// with broken indentation lands clean. The edit is undoable (⌘Z), and the same tidy
    /// is always available on demand via ⌥⌘F. Read globally (it is a behavior preference,
    /// not a per-window style), so it applies in every editor window.
    var reindentOnPaste: Bool {
        didSet { defaults.set(reindentOnPaste, forKey: Keys.reindentOnPaste) }
    }

    /// The web URL-capture viewport, capture-mode, wait, and consent settings,
    /// in their own focused sub-store rather than as members of this object,
    /// "AppSettings is a god object"). Access them through `webCapture`, e.g.
    /// `settings.webCapture.viewportKind`. Both objects are `@Observable`, so a SwiftUI
    /// surface that reads `settings.webCapture.<field>` observes the nested store directly
    /// and refreshes on a web-capture edit — no manual change-forwarding needed. Backed by
    /// the same defaults suite, so its settings persist alongside the rest and an older
    /// store loads unchanged.
    ///
    /// Declared `var` (never reassigned after `init`) only so a `$settings.webCapture.field`
    /// SwiftUI binding resolves: a `let` class property forms a read-only key path, which
    /// would break the writable-binding chain the Settings controls rely on.
    var webCapture: WebCaptureSettings

    /// Recently used languages, most-recent first.
    private(set) var recentLanguages: [Language] {
        didSet { defaults.set(recentLanguages.map(\.rawValue), forKey: Keys.recentLanguages) }
    }

    /// Whether the first-run quick-start has been shown for this defaults suite.
    /// It is written `true` the first time the welcome flow appears so the
    /// app never reshows it, and cleared by `resetToDefaults()` so a "Reset all
    /// settings" returns the user to a first-run experience. Persisting it in the
    /// app's defaults store (which UI tests isolate via `VITRINE_USER_DEFAULTS_SUITE`)
    /// is what lets a test reset the onboarding state without touching real app data.
    var hasSeenWelcome: Bool {
        didSet { defaults.set(hasSeenWelcome, forKey: Keys.hasSeenWelcome) }
    }

    /// The app version whose "What's New" the user has most recently seen,
    /// or `nil` when none has been recorded yet. The version-gated What's New surface
    /// appears only when the newest bundled release notes are strictly newer than
    /// this value, and never on a clean first run (`nil`), which onboarding owns.
    ///
    /// It is written the first time the notes for a version are dismissed, and on a
    /// clean first run the launch path stamps it with the current version so What's
    /// New starts surfacing only from the next upgrade onward. A full reset clears it
    /// so a "Reset all settings" returns the user to the same fresh-install behavior.
    /// Storing it in the app's defaults store (which UI tests isolate via
    /// `VITRINE_USER_DEFAULTS_SUITE`) lets a test drive the gate without touching real
    /// app data.
    var lastSeenWhatsNewVersion: String? {
        didSet { defaults.set(lastSeenWhatsNewVersion, forKey: Keys.lastSeenWhatsNewVersion) }
    }

    /// Last app version that explained a hidden menu-bar icon, so the alert shows once
    /// per version while the Dock fallback itself still runs on every affected launch.
    var menuBarNoticeVersion: String? {
        didSet { defaults.set(menuBarNoticeVersion, forKey: Keys.menuBarNoticeVersion) }
    }

    /// Exports this window was told to run anyway, so an unchanged document is asked once
    /// per destination. Session memory only: never persisted.
    @ObservationIgnored var acknowledgedPreflights: Set<Int> = []

    private let defaults: UserDefaults

    /// The Brand Kit and entitlement that resolve the export watermark, injected so
    /// `exportConfig` is unit-testable without the app-global singletons.
    /// Default to the shared instances, so production and every existing call site keep
    /// the single app-wide brand identity; a test passes its own.
    private let brandKit: BrandKitStore
    private let entitlements: Entitlements

    /// Guards the `config` observer from clearing the selected preset while we are
    /// applying that very preset. Without it, the style writes inside
    /// `selectPreset(_:)` would momentarily look like a user edit.
    private var isApplyingPreset = false

    private typealias Keys = SettingsCodec.Keys

    convenience init(
        defaults: UserDefaults,
        brandKit: BrandKitStore,
        entitlements: Entitlements
    ) {
        self.init(
            defaults: defaults, sharedBehavior: nil, brandKit: brandKit,
            entitlements: entitlements)
    }

    /// `sharedBehavior` is the app-wide instance an editor session references; `nil`
    /// builds the app-wide instance, which owns its behavior.
    private init(
        defaults: UserDefaults,
        sharedBehavior: OutputBehavior?,
        brandKit: BrandKitStore,
        entitlements: Entitlements
    ) {
        self.defaults = defaults
        self.brandKit = brandKit
        self.entitlements = entitlements

        // Bring the persisted layout up to the current schema before any typed
        // read runs, so migrations see the raw on-disk shape.
        let migratedFrom = SettingsSchema.migrateToCurrent(defaults)
        Log.settings.info(
            "Loaded settings (schema \(migratedFrom, privacy: .public) → \(SettingsSchema.current, privacy: .public))"
        )

        // Image-output settings (Output) live in their own focused sub-store,
        // read defensively from the same defaults suite.
        export = ExportSettings(defaults: defaults)
        outputBehavior = sharedBehavior ?? OutputBehavior(defaults: defaults)
        ownsOutputBehavior = sharedBehavior == nil
        hotkeyAction = HotkeyAction.resolve(defaults.string(forKey: Keys.hotkeyAction))
        acknowledgedMacOSHotkey = defaults.data(forKey: Keys.acknowledgedMacOSHotkey).flatMap {
            try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: $0)
        }
        let resolvedLanguage = AppLanguage.resolve(defaults.string(forKey: Keys.appLanguage))
        appLanguage = resolvedLanguage
        // Capture the launch-time language so the Settings pane can tell when a change
        // needs a relaunch to take effect.
        launchLanguage = resolvedLanguage
        surfaceAppearance = SettingsCodec.readSurfaceAppearance(from: defaults)
        // A persisted preset id that no longer maps to a known preset resolves to
        // "Custom" (nil) rather than trapping (documented fallback).
        selectedPresetID =
            ExportPreset.preset(withID: defaults.string(forKey: Keys.selectedPreset))?
            .id
        treatURLsAsScreenshot = defaults.object(forKey: Keys.treatURLs) as? Bool ?? false
        // Default on: a fresh install tidies pastes by default, the behavior the
        // editor's "paste a snippet to screenshot it" flow expects; the toggle opts out.
        reindentOnPaste = defaults.object(forKey: Keys.reindentOnPaste) as? Bool ?? true
        // Web URL-capture viewport/wait/consent settings live in their own
        // focused sub-store, read defensively from the same defaults suite
        // so a missing or garbage value falls back to the documented default.
        webCapture = WebCaptureSettings(defaults: defaults)
        recentLanguages =
            (defaults.array(forKey: Keys.recentLanguages) as? [String] ?? [])
            .compactMap(Language.init(rawValue:))
        // Absent (a fresh suite) reads as `false`, so a brand-new install is treated
        // as first-run and the quick-start is offered once.
        hasSeenWelcome = defaults.object(forKey: Keys.hasSeenWelcome) as? Bool ?? false
        // Absent on a fresh suite, which the What's New gate reads as a clean first
        // run. A non-string (hand-edited/corrupt) value also resolves to nil
        // rather than trapping, so the gate falls back safely (defensive posture).
        lastSeenWhatsNewVersion = defaults.string(forKey: Keys.lastSeenWhatsNewVersion)
        menuBarNoticeVersion = defaults.string(forKey: Keys.menuBarNoticeVersion)

        // The working social card, read defensively: a missing or corrupt
        // blob yields a fresh default card, and the model re-validates every field.
        socialCard = SettingsCodec.readSocialCard(from: defaults)
        replacedSocialCard =
            defaults.data(forKey: Keys.replacedSocialCard) == nil
            ? nil : SettingsCodec.readSocialCard(from: defaults, key: Keys.replacedSocialCard)

        let loadedConfig = SettingsCodec.readConfig(from: defaults)
        documentCode = loadedConfig.code
        documentIsEmpty = loadedConfig.code.isEmpty
        var normalizedConfig = loadedConfig
        normalizedConfig.code = ""
        renderConfiguration = normalizedConfig
    }

    // MARK: - Per-window editor sessions

    /// Builds an independent settings instance for one editor window, seeded from the
    /// app-wide defaults but backed by its own **ephemeral in-memory** store, so the window
    /// edits its own document/style without clobbering the global default. Edits in the
    /// returned instance live only for this process; the user adopts a window's look as
    /// the new default explicitly via ``makeDefault(from:)``.
    ///
    /// Resolve the complete configuration against the real defaults before crossing the
    /// session boundary. Only value preferences travel; shared theme/preset catalogs and
    /// app-global behavior never enter the ephemeral store. The session references
    /// `outputBehavior`, the app-wide instance, rather than copying it.
    static func makeEditorSession(
        seededFrom source: UserDefaults,
        sharing outputBehavior: OutputBehavior,
        store: InMemoryUserDefaults = InMemoryUserDefaults(),
        brandKit: BrandKitStore,
        entitlements: Entitlements
    )
        -> AppSettings
    {
        let preferences = EditorPreferencesSnapshot(defaults: source)
        // A discarded store cannot be reused: late writes from its old owner must never
        // enter another window. Production supplies a fresh exclusive store each time.
        store.removeAllValues()
        let session = AppSettings(
            defaults: store, ephemeralStore: store, sharedBehavior: outputBehavior,
            brandKit: brandKit, entitlements: entitlements)
        session.applyEditorPreferences(preferences)
        return session
    }

    /// Convenience initializer for an ephemeral per-window session that retains the
    /// memory store so its values can be cleared deterministically on window close.
    private convenience init(
        defaults: InMemoryUserDefaults,
        ephemeralStore: InMemoryUserDefaults,
        sharedBehavior: OutputBehavior,
        brandKit: BrandKitStore,
        entitlements: Entitlements
    ) {
        self.init(
            defaults: defaults, sharedBehavior: sharedBehavior, brandKit: brandKit,
            entitlements: entitlements)
        self.ephemeralStore = ephemeralStore
        isEphemeralSession = true
    }

    /// The in-memory store backing a per-window session. It is intentionally ignored by
    /// Observation because teardown is lifecycle state, not a UI input.
    @ObservationIgnored private var ephemeralStore: InMemoryUserDefaults?

    /// Whether this instance owns a live ephemeral editor store rather than the shared,
    /// persistent app domain.
    private(set) var isEphemeralSession = false

    /// Whether this session's store has been torn down, so later writes stop persisting.
    ///
    /// A window can close while an async task it started is still in flight. That task
    /// may still assign `settings.config`; the live value is allowed to update, but its
    /// write-back stays suppressed after teardown so cleared objects are not retained.
    ///
    /// Latched only for an ephemeral session (the guard below returns first for the shared
    /// persistent instance), so the app-wide store is never silenced.
    private var isDiscarded = false

    /// Clears this session's ephemeral backing store, if any. Called when an editor
    /// window closes so draft objects are released promptly. A no-op
    /// for the shared, persistent instance.
    func discardEphemeralStore() {
        guard let ephemeralStore else { return }
        ephemeralStore.discard()
        self.ephemeralStore = nil
        isEphemeralSession = false
        isDiscarded = true
    }

    /// Adopts the presentational parts of `session.config` (and the accompanying output
    /// settings) as the new app-wide default. Called
    /// on the shared instance from a window's "Make Default" action so a per-window look
    /// becomes the starting point for future captures and new windows, persisting through
    /// the normal `config` observer. Working content is stripped first: code, annotations,
    /// line marks, and a beautified foreground image are document-specific, not defaults.
    func makeDefault(from session: AppSettings) {
        var preferences = EditorPreferencesSnapshot(settings: session)
        preferences.configuration.code = ""
        preferences.configuration.resetForNewContent()
        applyEditorPreferences(preferences)
        Log.settings.info("Adopted an editor window's configuration as the app default")
    }

    /// Commits an explicitly confirmed library deletion. Only a deleted active
    /// default needs replacement; unrelated styles and editor sessions remain intact.
    @discardableResult
    func deleteCustomTheme(id: String, from themes: CustomThemeStore) -> Bool {
        guard themes.delete(id: id) else { return false }
        if style.theme.id == id { style.theme = themes.theme(withID: id) }
        return true
    }

    /// Saves the custom-theme editor's result. An edit keeps the theme's id, and the
    /// default follows it only when it already used that theme; a new theme becomes the
    /// default so the editor's preview matches the canvas.
    @discardableResult
    func saveCustomTheme(
        editingID: String?, name: String, palette: ThemePalette, in themes: CustomThemeStore
    ) -> Theme {
        if let editingID, let updated = themes.update(id: editingID, name: name, palette: palette) {
            if style.theme.id == editingID { style.theme = updated }
            return updated
        }
        let added = themes.addTheme(named: name, palette: palette)
        style.theme = added
        return added
    }

    /// Apply through existing observable properties: typing remains independent from
    /// style, and output controls continue observing individual fields rather than a
    /// new aggregate store. Set the destination last so intermediate style writes cannot
    /// clear a valid selection.
    private func applyEditorPreferences(_ preferences: EditorPreferencesSnapshot) {
        config = preferences.configuration
        preferences.output.apply(to: export)
        selectedPresetID = preferences.destinationID
    }

    /// Sets the default theme (used by the "Theme" submenu).
    func selectTheme(_ theme: Theme) { config.theme = theme }

    // MARK: - Destination presets

    /// The currently selected destination preset, or `nil` for "Custom".
    var selectedPreset: ExportPreset? { ExportPreset.preset(withID: selectedPresetID) }

    /// Applies a destination preset: writes its presentation guidance into the
    /// live `config`, adopts its recommended export scale, and records the
    /// selection so it persists across launches. The preset touches
    /// only presentation/output fields — the code and language are untouched.
    func selectPreset(_ preset: ExportPreset) {
        isApplyingPreset = true
        preset.apply(to: &config)
        isApplyingPreset = false
        export.scale = SettingsDefaults.clampExportScale(preset.scale)
        selectedPresetID = preset.id
    }

    /// Re-selects a restored window's destination without re-applying its style, which
    /// the restored document already carries.
    func restoreDestination(_ preset: ExportPreset) { selectedPresetID = preset.id }

    /// Drops back to "Custom": no preset is applied and none is persisted. The
    /// current style is left exactly as-is.
    func clearPreset() { selectedPresetID = nil }

    /// The destination as an optional preset id, shared by every surface that picks one.
    /// `nil` is "Custom".
    var destinationSelection: Binding<String?> {
        Binding(
            get: { self.selectedPresetID },
            set: { id in
                if let preset = ExportPreset.preset(withID: id) {
                    self.selectPreset(preset)
                } else {
                    self.clearPreset()
                }
            }
        )
    }

    // MARK: - Style presets

    /// Applies a saved style preset to the live config, writing only presentation
    /// fields and never the code or language.
    ///
    /// A style preset is independent of the destination preset: applying
    /// one may move the style away from an active destination preset, in which case
    /// the existing "diverged from preset" check naturally drops that selection to
    /// "Custom". The user's source is untouched.
    func applyStylePreset(_ preset: StylePreset, themes: CustomThemeStore) {
        preset.style.apply(to: &config, resolvingThemeWith: themes.theme(withID:))
        Log.settings.info("Applied a style preset")
    }

    // MARK: - Workspace recipes

    /// Captures the current portable presentation and output defaults without source
    /// text, paths, annotations, or other document-specific state.
    func workspaceRecipe(named name: String) -> WorkspaceRecipe {
        WorkspaceRecipe(
            name: name,
            style: StyleSnapshot(capturing: config),
            customTheme: StoredCustomTheme(config.theme),
            metadata: WorkspaceRecipe.Metadata(
                windowTitle: config.windowTitle, header: config.metadata),
            output: WorkspaceRecipe.Output(
                destinationPresetID: selectedPresetID,
                scale: export.scale,
                format: export.format,
                colorProfile: export.colorProfile))
    }

    /// Applies every app-representable recipe value while preserving the current
    /// source, language, and content-bound marks. Exact custom canvas dimensions are
    /// intentionally CLI-only until the app has a first-class custom-canvas model.
    ///
    /// - Returns: `true` when the recipe carried a custom canvas size that the app
    ///   could not adopt. Callers can surface that boundary instead of silently
    ///   implying full parity.
    @discardableResult
    func applyWorkspaceRecipe(_ recipe: WorkspaceRecipe, themes: CustomThemeStore) -> Bool {
        isApplyingPreset = true
        defer { isApplyingPreset = false }

        var updated = config
        let destination = recipe.output.destinationPresetID.flatMap(ExportPreset.preset(withID:))
        destination?.apply(to: &updated)
        recipe.style.apply(to: &updated, resolvingThemeWith: Self.recipeThemes(recipe, themes))
        if let windowTitle = recipe.metadata.windowTitle {
            updated.windowTitle = windowTitle
        }
        updated.metadata = recipe.metadata.header
        config = updated
        selectedPresetID = destination?.id

        if let scale = recipe.output.scale ?? destination?.scale { export.scale = scale }
        if let format = recipe.output.format { export.format = format.availableOrFallback }
        if let profile = recipe.output.colorProfile { export.colorProfile = profile }
        Log.settings.info("Applied a workspace recipe")
        return recipe.output.canvasSize != nil
    }

    /// Applies only the recipe's look, as a preset does: size, format and header stay.
    func applyRecipeStyle(_ recipe: WorkspaceRecipe, themes: CustomThemeStore) {
        recipe.style.apply(to: &config, resolvingThemeWith: Self.recipeThemes(recipe, themes))
        Log.settings.info("Applied a workspace recipe's style")
    }

    /// Adopts the recipe's embedded theme into the user's themes before resolving it.
    private static func recipeThemes(
        _ recipe: WorkspaceRecipe, _ themes: CustomThemeStore
    ) -> (String) -> Theme {
        { id in
            if let embedded = recipe.customTheme, embedded.id == id,
                let adopted = themes.adopt(embedded)
            {
                return adopted
            }
            return recipe.theme(withID: id)
        }
    }

    /// Applies the next curated built-in look without altering document content.
    /// Returning the chosen preset keeps feedback and automation deterministic.
    @discardableResult
    func applySurpriseStyle() -> StylePreset {
        let preset = StylePreset.surprise(after: config)
        // Surprise always selects an immutable built-in style, so the portable
        // resolver is sufficient and no user catalog dependency is needed.
        preset.style.apply(to: &config)
        Log.settings.info("Applied a style preset")
        return preset
    }

    /// The export scale a render should use.
    ///
    /// Selecting a preset *seeds* `exportScale` with the preset's recommended
    /// value (e.g. OpenGraph → 1, so logical and pixel sizes match), but the
    /// Resolution control stays authoritative afterward: a later override is
    /// honored ("OpenGraph exports 1200×630 at 1× unless overridden"). So the
    /// effective scale is simply the current `export.scale`.
    var effectiveExportScale: Int { export.scale }

    /// The exact logical canvas size to render, when the active preset pins one
    /// (e.g. OpenGraph 1200×630); `nil` lets the canvas hug its content.
    var effectiveFixedSize: CGSize? { selectedPreset?.sizing.fixedSize }

    /// The Brand Kit watermark resolved from this settings instance's injected stores.
    /// Export paths that build a one-off config use this value instead of reaching back
    /// into process-global Brand Kit or entitlement state.
    var exportWatermark: Watermark? {
        brandKit.resolvedWatermark(isPro: entitlements.isPro)
    }

    /// The live `config` with the PRO Brand Kit watermark applied — what every image
    /// export surface renders.
    ///
    /// The watermark lives only on this derived value, never on the stored `config`:
    /// so persistence, the "diverged from preset" bookkeeping, per-window sessions,
    /// and the golden suite (which builds its own `SnapshotConfig`) all stay
    /// byte-for-byte unchanged — the brand mark exists purely on the rendered output.
    /// It is resolved from the injected `BrandKitStore` and entitlement (the shared
    /// instances by default), so every window and the quick-capture path share one brand
    /// identity, and it appears only when the user enabled it *and* PRO is unlocked.
    var exportConfig: SnapshotConfig {
        var resolved = config
        resolved.watermark = exportWatermark
        return resolved
    }

    /// An explicit pick from the language picker. Choosing Diff turns on the +/−
    /// bands and the gutter they read best with; loaded documents keep their own.
    func selectLanguageFromUser(_ language: Language) {
        style.language = language
        if language == .diff {
            style.diffDecorations = true
            style.showLineNumbers = true
        }
    }

    /// Records a language as recently used (MRU, capped at 6).
    func noteLanguageUsed(_ language: Language) {
        var list = recentLanguages.filter { $0 != language }
        list.insert(language, at: 0)
        recentLanguages = Array(list.prefix(6))
    }

    /// Languages ordered recent-first, then the rest of the catalog.
    var orderedLanguages: [Language] {
        recentLanguages + Language.allCases.filter { !recentLanguages.contains($0) }
    }

    /// A privacy-safe snapshot of the current settings for diagnostics.
    ///
    /// Deliberately copies only behavioral knobs — never `config.code` or any
    /// other free-form user input — so a diagnostics bundle built from this can
    /// never echo the code being edited. The number of recent languages is
    /// reported as a count, not a list.
    var diagnosticsSnapshot: DiagnosticsSettingsSnapshot {
        DiagnosticsSettingsSnapshot(
            themeID: config.theme.id,
            languageID: config.language.rawValue,
            fontName: config.fontName,
            fontLigatures: config.fontLigatures,
            fontSize: config.fontSize,
            padding: config.padding,
            cornerRadius: config.cornerRadius,
            showChrome: config.showChrome,
            shadowMode: config.shadowMode,
            backgroundKind: config.background.diagnosticsKind,
            autoCopy: outputBehavior.autoCopy,
            alsoSaveToFile: outputBehavior.alsoSaveToFile,
            exportScale: export.scale,
            exportFormat: export.format.rawValue,
            colorProfile: export.colorProfile.rawValue,
            richClipboard: export.richClipboard,
            textSidecar: export.textSidecar,
            hotkeyAction: hotkeyAction.rawValue,
            treatURLsAsScreenshot: treatURLsAsScreenshot,
            recentLanguageCount: recentLanguages.count,
            schemaVersion: SettingsSchema.storedVersion(in: defaults),
            surfaceAppearance: surfaceAppearance.rawValue
        )
    }

    /// Writes the chosen UI language into `AppleLanguages` (or removes the override for
    /// `.system`) in this instance's defaults domain — `.standard` for the shared app, an
    /// isolated suite under test — so macOS loads the selected localization on the next
    /// launch.
    private func applyLanguageOverride() {
        if let code = appLanguage.localeCode {
            defaults.set([code], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }

    /// Restores every setting to its factory default without an app reinstall.
    /// Clears the persisted keys, re-stamps the current schema
    /// version, and resets the live published state so the UI updates at once.
    func resetToDefaults() {
        Log.settings.notice("Resetting all settings to defaults")
        for key in Keys.all { defaults.removeObject(forKey: key) }
        defaults.removeObject(forKey: SettingsSchema.versionKey)
        SettingsSchema.migrateToCurrent(defaults)

        // The output sub-store resets its own published state; its persisted
        // keys were cleared by the `Keys.all` sweep above.
        export.resetToDefaults()
        if ownsOutputBehavior { outputBehavior.resetToDefaults() }
        hotkeyAction = .fallback
        acknowledgedMacOSHotkey = nil
        appLanguage = .system
        surfaceAppearance = .fallback
        treatURLsAsScreenshot = false
        reindentOnPaste = true
        // The web-capture sub-store resets its own published state; its
        // persisted keys were cleared by the `Keys.all` sweep above. This includes
        // returning consent to the pre-disclosure state, re-arming the disclosure.
        webCapture.resetToDefaults()
        recentLanguages = []
        selectedPresetID = nil
        // Returns the user to a first-run experience after a full reset.
        hasSeenWelcome = false
        // Clearing this restores the clean-install What's New behavior: the
        // next launch stamps the current version as seen rather than showing notes.
        lastSeenWhatsNewVersion = nil
        menuBarNoticeVersion = nil
        socialCard = SocialCardModel()
        replacedSocialCard = nil
        config = SnapshotConfig()
    }

    /// Falls back to "Custom" once the user edits the style away from the active
    /// preset, so the picker never claims a preset that no longer describes the
    /// canvas. Skipped while a preset is being applied.
    private func dropPresetIfStyleDiverged() {
        guard !isApplyingPreset, let preset = selectedPreset else { return }
        if !preset.matches(config) { selectedPresetID = nil }
    }
}

// MARK: - Line-wrap control bindings

extension AppSettings {
    /// Binding for the "Wrap long lines" toggle, driving the optional `config.wrapColumns`:
    /// on adopts the default wrap width, off clears it (no wrap). Lives here so the editor
    /// inspector and the Settings pane drive the same field identically rather than each
    /// re-deriving the optional-to-Bool mapping.
    var wrapsLongLines: Binding<Bool> {
        Binding(
            get: { self.style.wrapsLongLines },
            set: { self.style.wrapColumns = $0 ? SettingsDefaults.wrapColumns : nil }
        )
    }

    /// Binding for the wrap-width slider as a `Double`, clamped into the safe range on
    /// write. Only meaningful while wrapping is on.
    var wrapColumnsValue: Binding<Double> {
        Binding(
            get: { Double(self.style.wrapColumns ?? SettingsDefaults.wrapColumns) },
            set: { self.style.wrapColumns = SettingsDefaults.clampWrapColumns(Int($0)) }
        )
    }

    var diffStatsEnabled: Binding<Bool> {
        Binding(
            get: { self.style.showDiffStats },
            set: { value in
                guard !self.style.diffLayoutIsLocked else { return }
                self.style.showDiffStats = value
            }
        )
    }

    var diffWordMarksEnabled: Binding<Bool> {
        Binding(
            get: { self.style.diffWordMarks },
            set: { value in
                guard !self.style.diffLayoutIsLocked else { return }
                self.style.diffWordMarks = value
            }
        )
    }

    var diffViewSelection: Binding<DiffViewMode> {
        Binding(
            get: { self.style.diffView },
            set: { value in
                guard !self.style.diffLayoutIsLocked else { return }
                self.style.diffView = value
            }
        )
    }

    var diffLineNumbersSelection: Binding<DiffLineNumbers> {
        Binding(
            get: { self.style.diffLineNumbers },
            set: { value in
                guard !self.style.diffLayoutIsLocked else { return }
                self.style.diffLineNumbers = value
            }
        )
    }

    /// Whether hunk `position` of `count` shows. Checking every hunk again clears the pick.
    func diffHunkShown(_ position: Int, of count: Int) -> Binding<Bool> {
        Binding(
            get: { self.style.diffShownHunks(count: count)?.contains(position) ?? true },
            set: { shown in
                guard !self.style.diffLayoutIsLocked, count > 0 else { return }
                var kept = Set(self.style.diffShownHunks(count: count) ?? Array(1...count))
                if shown { kept.insert(position) } else { kept.remove(position) }
                // One hunk always shows, so the card never folds to counts alone.
                guard !kept.isDisjoint(with: 1...count) else { return }
                self.style.diffHunks =
                    Set(1...count).isSubset(of: kept)
                    ? nil : SettingsDefaults.normalizeDiffHunks(Array(kept))
            }
        )
    }

    /// Whether hunk `position`'s checkbox is locked: the diff layout is, or the hunk is the
    /// only one still shown.
    func diffHunkPickIsLocked(_ position: Int, of count: Int) -> Bool {
        guard !style.diffLayoutIsLocked else { return true }
        return style.diffShownHunks(count: count) == [position]
    }

    /// The context-lines slider's stops: each count, then one past the range for "All".
    static var diffContextSliderRange: ClosedRange<Double> {
        let range = SettingsDefaults.diffContextLinesRange
        return Double(range.lowerBound)...Double(range.upperBound + 1)
    }

    var diffContextSliderValue: Binding<Double> {
        Binding(
            get: {
                self.style.diffContextLines.map(Double.init)
                    ?? Self.diffContextSliderRange.upperBound
            },
            set: { value in
                guard !self.style.diffLayoutIsLocked else { return }
                let lines = Int(value.rounded())
                self.style.diffContextLines =
                    SettingsDefaults.diffContextLinesRange.contains(lines) ? lines : nil
            }
        )
    }
}
