import Foundation
import OSLog
import VitrineDomain
import VitrineRendering

/// The persistence codec for `AppSettings`: it owns the `UserDefaults` key names and
/// the defensive (de)serialization between the store and the typed model.
///
/// `AppSettings` stays the observable state surface — the `@Observable` properties and
/// every `$settings.x` binding live there. Keeping this a plain, non-observable enum
/// lets the "how settings are read and written" concern be read, tested, and evolved
/// on its own, without widening the settings object.
///
/// Every read tolerates a missing or garbage value by falling back to a documented
/// default; nothing here renders or publishes.
enum SettingsCodec {
    enum Keys {
        static let themeID = "themeID"
        static let languageID = "languageID"
        static let fontSize = "fontSize"
        static let padding = "padding"
        static let paddingMode = "paddingMode"
        static let cornerRadius = "cornerRadius"
        /// The drop-shadow blur radius (the Depth slider). Added late:
        /// the slider shipped without a codec key, so the value silently reset to the
        /// default in new windows and after relaunch while every neighboring slider
        /// persisted — the window-restoration blob carried it all along.
        static let shadowRadius = "shadowRadius"
        static let showChrome = "showChrome"
        static let windowTitle = "windowTitle"
        static let showShadow = "showShadow"
        static let adaptiveShadow = "adaptiveShadow"
        static let showLineNumbers = "showLineNumbers"
        static let wrapColumns = "wrapColumns"
        static let terminalPalette = "terminalPalette"
        static let terminalCursor = "terminalCursor"
        static let highlightedLines = "highlightedLines"
        static let focusHighlightedLines = "focusHighlightedLines"
        /// Blur or grey; normal and dim live in `focusHighlightedLines` alone.
        static let otherLines = "otherLines"
        static let redactionCover = "redactionCover"
        static let diffDecorations = "diffDecorations"
        static let showDiffStats = "showDiffStats"
        static let diffContextLines = "diffContextLines"
        static let diffView = "diffView"
        static let diffWordMarks = "diffWordMarks"
        static let diffLineNumbers = "diffLineNumbers"
        /// Snapshot annotations, stored as a JSON-encoded `[Annotation]`.
        /// Part of the document/style, so it seeds new editor windows.
        static let annotations = "annotations"
        static let metadata = "metadata"
        static let gradientPreset = "gradientPreset"
        static let backgroundStyle = "backgroundStyle"
        static let autoCopy = "autoCopy"
        static let alsoSaveToFile = "alsoSaveToFile"
        static let closeAfterCopy = "closeAfterCopy"
        static let showsCopyPreview = "showsCopyPreview"
        static let exportScale = "exportScale"
        static let exportFormat = "exportFormat"
        static let colorProfile = "colorProfile"
        static let richClipboard = "richClipboard"
        static let concealClipboard = "concealClipboard"
        static let embedEditableProject = "embedEditableProject"
        static let askToOpenEmbeddedProjects = "askToOpenEmbeddedProjects"
        static let copyAltText = "copyAltText"
        static let textSidecar = "textSidecar"
        static let hotkeyAction = "hotkeyAction"
        static let acknowledgedMacOSHotkey = "acknowledgedMacOSHotkey"
        static let appLanguage = "appLanguage"
        static let surfaceAppearance = "surfaceAppearance"
        static let treatURLs = "treatURLsAsScreenshot"
        static let reindentOnPaste = "reindentOnPaste"
        /// Web URL-capture viewport/wait settings. All additive keys with
        /// documented defaults, so an older store simply reads the defaults.
        static let webViewportKind = "webViewportKind"
        static let webViewports = "webViewports"
        static let webCustomViewportWidth = "webCustomViewportWidth"
        static let webCustomViewportHeight = "webCustomViewportHeight"
        static let webCaptureMode = "webCaptureMode"
        static let webWaitKind = "webWaitKind"
        static let webWaitSeconds = "webWaitSeconds"
        /// Whether URL capture uses the persistent (cookie/logged-in) data store.
        /// Opt-in only; off by default.
        static let webUsesLoggedInSession = "webUsesLoggedInSession"
        /// Whether URL capture may reach this Mac's loopback interface. Default-off
        /// and intentionally narrower than local/private address access.
        static let webAllowsLoopbackCapture = "webAllowsLoopbackCapture"
        static let recentLanguages = "recentLanguages"
        static let fontName = "fontName"
        static let fontLigatures = "fontLigatures"
        static let selectedPreset = "selectedPreset"
        /// The last-edited social card, stored as a JSON-encoded
        /// `SocialCardModel`. App-global (there is one working card, like the
        /// working document), so it is not part of `EditorPreferencesSnapshot`.
        static let socialCard = "socialCard"
        /// The card a `vitrine://card` link replaced, kept until it is restored.
        static let replacedSocialCard = "replacedSocialCard"
        /// Whether the user has confirmed the first-use URL-capture privacy
        /// disclosure. Defaults false; URL capture shows the disclosure once
        /// until confirmed, and the Settings transparency row can revoke it.
        static let urlCaptureConsent = "urlCaptureConsentGiven"
        /// First-run quick-start completion flag.
        static let hasSeenWelcome = "hasSeenWelcome"
        /// Last app version whose "What's New" the user has seen.
        static let lastSeenWhatsNewVersion = "lastSeenWhatsNewVersion"
        /// Last app version that showed the hidden menu-bar icon alert.
        static let menuBarNoticeVersion = "menuBarNoticeVersion"
        /// Saved style presets. Owned by `PresetStore`, listed here so a
        /// "Reset all settings" clears the user's presets along with the rest of
        /// their data; the store reloads its in-memory copy afterward.
        static let userStylePresets = PresetStore.storageKey
        /// Custom themes. Owned by `CustomThemeStore`, listed here so a
        /// "Reset all settings" clears the user's themes along with the rest of their
        /// data; the store reloads its in-memory copy afterward.
        static let userCustomThemes = CustomThemeStore.storageKey
        /// Machine-local security-scoped folder-to-recipe bookmarks. Portable recipe
        /// files never contain these associations, but Reset All must remove them.
        static let workspaceRecipeAssociations = WorkspaceRecipeStore.storageKey
        /// Brand Kit. Owned by `BrandKitStore`, listed here so a
        /// "Reset all settings" clears the user's watermark identity and apply switch
        /// along with the rest of their preferences; the store reloads its in-memory
        /// copy afterward.
        static let brandKit = BrandKitStore.storageKey
        static let brandKitEnabled = BrandKitStore.enabledStorageKey

        /// Every key this app writes, used by `resetToDefaults()` to clear the
        /// store without an app reinstall. The schema version key is reset by
        /// the migration step that runs afterward.
        static let all = [
            themeID, languageID, fontSize, padding, paddingMode, cornerRadius, shadowRadius,
            showChrome,
            windowTitle,
            showShadow, adaptiveShadow, showLineNumbers, wrapColumns, terminalPalette,
            terminalCursor,
            highlightedLines, focusHighlightedLines, otherLines, redactionCover,
            diffDecorations, showDiffStats, diffContextLines, diffView, diffWordMarks,
            diffLineNumbers, annotations, metadata,
            gradientPreset,
            backgroundStyle, autoCopy, alsoSaveToFile, closeAfterCopy, showsCopyPreview,
            exportScale, exportFormat,
            colorProfile, richClipboard, textSidecar, concealClipboard, embedEditableProject,
            askToOpenEmbeddedProjects, copyAltText, hotkeyAction,
            acknowledgedMacOSHotkey, appLanguage, surfaceAppearance,
            treatURLs,
            reindentOnPaste,
            webViewportKind, webViewports, webCustomViewportWidth, webCustomViewportHeight,
            webCaptureMode, webWaitKind, webWaitSeconds, webUsesLoggedInSession,
            webAllowsLoopbackCapture, recentLanguages,
            fontName, fontLigatures, selectedPreset, socialCard, replacedSocialCard,
            urlCaptureConsent,
            hasSeenWelcome, lastSeenWhatsNewVersion, menuBarNoticeVersion, userStylePresets,
            userCustomThemes,
            workspaceRecipeAssociations, brandKit, brandKitEnabled,
            // Written by the inspector's @AppStorage toggle, not by this codec — listed so
            // "Reset All Settings" actually clears it.
            SafeAreaGuide.storageKey,
            PresetThumbnailModel.expandedStorageKey,
        ]
    }

    // MARK: - Defensive reads

    /// Builds a `SnapshotConfig` from `defaults`, tolerating any missing or
    /// wrongly-typed key. Each branch only overrides a default when a valid
    /// value is present; numeric values are clamped to their documented ranges.
    static func readConfig(from defaults: UserDefaults) -> SnapshotConfig {
        var config = SnapshotConfig()
        if let id = defaults.string(forKey: Keys.themeID) {
            // Resolve through a store bound to the same defaults so a persisted
            // *custom* theme is restored on relaunch, falling back to the
            // built-in lookup (and ultimately One Dark) for a built-in or unknown id.
            config.theme = CustomThemeStore(defaults: defaults).theme(withID: id)
        }
        if let id = defaults.string(forKey: Keys.languageID), let language = Language(rawValue: id)
        {
            config.language = language
        }
        if let value = defaults.object(forKey: Keys.fontSize) as? Double {
            config.fontSize = SettingsDefaults.clampFontSize(value)
        }
        if let value = defaults.string(forKey: Keys.fontName), CodeFont.isSupported(value) {
            config.fontName = value
        }
        if let value = defaults.object(forKey: Keys.fontLigatures) as? Bool {
            config.fontLigatures = value
        }
        if let value = defaults.object(forKey: Keys.padding) as? Double {
            config.padding = SettingsDefaults.clampPadding(value)
        }
        if let value = defaults.string(forKey: Keys.paddingMode).flatMap(
            PaddingMode.init(rawValue:))
        {
            config.paddingMode = value
        }
        if let value = defaults.object(forKey: Keys.cornerRadius) as? Double {
            config.cornerRadius = SettingsDefaults.clampCornerRadius(value)
        }
        if let value = defaults.object(forKey: Keys.shadowRadius) as? Double {
            config.shadowRadius = SettingsDefaults.clampShadowRadius(value)
        }
        if let value = defaults.object(forKey: Keys.showChrome) as? Bool {
            config.showChrome = value
        }
        // Window-title text is normalized on the way into the renderer, so an
        // all-whitespace stored value reads as "no title".
        if let value = defaults.string(forKey: Keys.windowTitle) {
            config.windowTitle = value
        }
        if let value = defaults.object(forKey: Keys.showShadow) as? Bool {
            config.showShadow = value
        }
        if let value = defaults.object(forKey: Keys.adaptiveShadow) as? Bool {
            config.adaptiveShadow = value
        }
        if let value = defaults.object(forKey: Keys.showLineNumbers) as? Bool {
            config.showLineNumbers = value
        }
        // Absent (the default) means no wrap; a stored value is clamped into the safe
        // column range so a hand-edited number cannot distort the card.
        if let value = defaults.object(forKey: Keys.wrapColumns) as? Int {
            config.wrapColumns = SettingsDefaults.clampWrapColumns(value)
        }
        if let value = defaults.string(forKey: Keys.terminalPalette)
            .flatMap(TerminalPaletteMode.init(rawValue:))
        {
            config.terminalPalette = value
        }
        if let value = defaults.string(forKey: Keys.terminalCursor)
            .flatMap(TerminalCursorStyle.init(rawValue:))
        {
            config.terminalCursor = value
        }
        let focus = defaults.object(forKey: Keys.focusHighlightedLines) as? Bool
        if let focus { config.otherLines = OtherLinesMode(focusesHighlighted: focus) }
        // A build without the modes leaves this key behind when it turns the switch off.
        if focus != false,
            let value = defaults.string(forKey: Keys.otherLines).flatMap(OtherLinesMode.init)
        {
            config.otherLines = value
        }
        if let value = defaults.string(forKey: Keys.redactionCover)
            .flatMap(RedactionCover.init(rawValue:))
        {
            config.redactionCover = value
        }
        if let value = defaults.object(forKey: Keys.diffDecorations) as? Bool {
            config.diffDecorations = value
        }
        if let value = defaults.object(forKey: Keys.showDiffStats) as? Bool {
            config.showDiffStats = value
        }
        if let value = defaults.object(forKey: Keys.diffContextLines) as? Int {
            config.diffContextLines = SettingsDefaults.clampDiffContextLines(value)
        }
        if let raw = defaults.string(forKey: Keys.diffView), let view = DiffViewMode(rawValue: raw)
        {
            config.diffView = view
        }
        if let value = defaults.object(forKey: Keys.diffWordMarks) as? Bool {
            config.diffWordMarks = value
        }
        if let raw = defaults.string(forKey: Keys.diffLineNumbers),
            let numbering = DiffLineNumbers(rawValue: raw)
        {
            config.diffLineNumbers = numbering
        }
        // Highlighted lines persist as the canonical spec string ("3, 7-9"); a
        // missing or malformed value parses to no highlight rather than trapping.
        if let spec = defaults.string(forKey: Keys.highlightedLines) {
            config.highlightedLineRanges = LineHighlight.parse(spec)
        }
        config.annotations = readAnnotations(from: defaults).cappingMagnifiers()
        if let metadata = readMetadata(from: defaults) {
            config.metadata = metadata
        }
        if let background = readBackground(from: defaults) {
            config.background = background
        }
        return config
    }

    /// Reads the persisted annotations as a JSON `[Annotation]`. A garbage blob yields no
    /// marks, and an unreadable element (an unknown kind from a newer build) drops only
    /// itself, like share links and restored windows.
    static func readAnnotations(from defaults: UserDefaults) -> [Annotation] {
        guard let data = defaults.data(forKey: Keys.annotations),
            let decoded = try? JSONDecoder().decode(
                [FailableDecodable<Annotation>].self, from: data)
        else { return [] }
        return decoded.compactMap(\.value)
    }

    /// Reads the persisted metadata header, tolerating a missing or corrupt value.
    /// Stored as a JSON-encoded `SnapshotMetadata`; a garbage
    /// blob simply yields `nil`, leaving the empty default (no header) in place.
    /// `SnapshotMetadata`'s decoder re-normalizes its text fields, so an empty or
    /// untrimmed persisted string can never reach the renderer.
    static func readMetadata(from defaults: UserDefaults) -> SnapshotMetadata? {
        guard let data = defaults.data(forKey: Keys.metadata),
            let decoded = try? JSONDecoder().decode(SnapshotMetadata.self, from: data)
        else { return nil }
        return decoded
    }

    /// Reads the persisted background, tolerating any missing or corrupt value.
    ///
    /// All background kinds — solid, gradient preset, custom gradient, image, and
    /// transparent — are stored as a single JSON-encoded `BackgroundStyle` under
    /// `backgroundStyle`. For installs that predate background schema version 3 and only wrote
    /// a `gradientPreset` name), a legacy preset name is honored as a fallback so
    /// the user's chosen gradient survives the upgrade. A garbage JSON blob or an
    /// unknown legacy name simply yields `nil`, leaving the default in place.
    static func readBackground(from defaults: UserDefaults) -> BackgroundStyle? {
        if let data = defaults.data(forKey: Keys.backgroundStyle),
            let decoded = try? JSONDecoder().decode(BackgroundStyle.self, from: data)
        {
            return decoded
        }
        if let raw = defaults.string(forKey: Keys.gradientPreset),
            let preset = GradientPreset(rawValue: raw)
        {
            return .gradient(preset)
        }
        return nil
    }

    /// Reads the persisted social card, tolerating a missing or corrupt value.
    /// Stored as a JSON-encoded `SocialCardModel`; a garbage
    /// blob yields a fresh default card. The model's decoder re-normalizes its
    /// text fields, re-truncates the excerpt, and re-clamps the font size, so an
    /// out-of-range or hand-edited value can never reach the renderer.
    static func readSocialCard(
        from defaults: UserDefaults, key: String = Keys.socialCard
    ) -> SocialCardModel {
        guard let data = defaults.data(forKey: key),
            var decoded = try? JSONDecoder().decode(SocialCardModel.self, from: data)
        else { return SocialCardModel() }
        // The model resolves only built-in themes; a custom one comes from the store.
        if let themeID = (try? JSONDecoder().decode(StoredThemeID.self, from: data))?.theme,
            !Theme.builtInIDs.contains(themeID)
        {
            decoded.theme = CustomThemeStore(defaults: defaults).theme(withID: themeID)
        }
        return decoded
    }

    private struct StoredThemeID: Decodable {
        var theme: String?
    }

    /// Reads the export scale, clamping a stored value into the supported set and
    /// falling back to the default for a missing or non-integer value.
    static func readExportScale(from defaults: UserDefaults) -> Int {
        guard let value = defaults.object(forKey: Keys.exportScale) as? Int else {
            return SettingsDefaults.exportScale
        }
        return SettingsDefaults.clampExportScale(value)
    }

    /// Reads the per-app chrome surface preference, falling back to `.glass` when absent or invalid.
    static func readSurfaceAppearance(from defaults: UserDefaults) -> SurfaceAppearance {
        SurfaceAppearance.resolve(defaults.string(forKey: Keys.surfaceAppearance))
    }

    // MARK: - Writes

    /// Persists every styled field of `config` into `defaults`, the write side of
    /// `readConfig`. The metadata header and background are JSON-encoded through their
    /// own helpers so every kind round-trips.
    static func persistStyle(_ config: SnapshotConfig, to defaults: UserDefaults) {
        defaults.set(config.theme.id, forKey: Keys.themeID)
        defaults.set(config.language.rawValue, forKey: Keys.languageID)
        defaults.set(config.fontName, forKey: Keys.fontName)
        defaults.set(config.fontLigatures, forKey: Keys.fontLigatures)
        defaults.set(config.fontSize, forKey: Keys.fontSize)
        defaults.set(config.padding, forKey: Keys.padding)
        defaults.set(config.paddingMode.rawValue, forKey: Keys.paddingMode)
        defaults.set(config.cornerRadius, forKey: Keys.cornerRadius)
        defaults.set(config.shadowRadius, forKey: Keys.shadowRadius)
        defaults.set(config.showChrome, forKey: Keys.showChrome)
        defaults.set(config.windowTitle, forKey: Keys.windowTitle)
        defaults.set(config.showShadow, forKey: Keys.showShadow)
        defaults.set(config.adaptiveShadow, forKey: Keys.adaptiveShadow)
        defaults.set(config.showLineNumbers, forKey: Keys.showLineNumbers)
        // `wrapColumns` is optional (nil = no wrap): clear the key when off so a later
        // read restores the default rather than a stale width.
        if let cols = config.wrapColumns {
            defaults.set(cols, forKey: Keys.wrapColumns)
        } else {
            defaults.removeObject(forKey: Keys.wrapColumns)
        }
        defaults.set(config.terminalPalette.rawValue, forKey: Keys.terminalPalette)
        defaults.set(config.terminalCursor.rawValue, forKey: Keys.terminalCursor)
        defaults.set(config.otherLines.focusesHighlighted, forKey: Keys.focusHighlightedLines)
        // Nil removes the key, so normal and dim live in the focus switch alone.
        defaults.set(config.otherLines.beyondFocus?.rawValue, forKey: Keys.otherLines)
        defaults.set(config.redactionCover.rawValue, forKey: Keys.redactionCover)
        defaults.set(config.diffDecorations, forKey: Keys.diffDecorations)
        defaults.set(config.showDiffStats, forKey: Keys.showDiffStats)
        if let lines = config.diffContextLines {
            defaults.set(lines, forKey: Keys.diffContextLines)
        } else {
            defaults.removeObject(forKey: Keys.diffContextLines)
        }
        defaults.set(config.diffView.rawValue, forKey: Keys.diffView)
        defaults.set(config.diffWordMarks, forKey: Keys.diffWordMarks)
        // The hunk pick belongs to one patch, so it never seeds the next capture.
        defaults.set(config.diffLineNumbers.rawValue, forKey: Keys.diffLineNumbers)
        defaults.set(
            LineHighlight.describe(config.highlightedLineRanges), forKey: Keys.highlightedLines)
        // `redactedLineRanges` is deliberately NOT persisted here: redactions hide secrets
        // at specific lines of a specific document, so seeding them into new windows would
        // blank arbitrary lines of unrelated code. They travel with the *document* —
        // window restoration (`EditorWindowState`) carries them — never with the style.
        persistAnnotations(config.annotations, to: defaults)
        persistMetadata(config.metadata, to: defaults)
        persistBackground(config.background, to: defaults)
    }

    /// Persists the annotations as a JSON-encoded `[Annotation]` so every mark's
    /// kind, normalized geometry, text, and color round-trip. An empty
    /// array clears the key so the store has no stale value and a later read
    /// restores the default (no marks); an unexpected encode failure also drops the
    /// key rather than leaving a stale blob behind.
    static func persistAnnotations(_ annotations: [Annotation], to defaults: UserDefaults) {
        guard !annotations.isEmpty, let data = try? JSONEncoder().encode(annotations) else {
            defaults.removeObject(forKey: Keys.annotations)
            return
        }
        defaults.set(data, forKey: Keys.annotations)
    }

    /// Persists the metadata header as a JSON-encoded `SnapshotMetadata` so its
    /// fields round-trip. An empty header clears the key so the store has
    /// no stale value and the default (no header) is what a later read restores;
    /// an unexpected encode failure also drops the key rather than leaving a stale
    /// blob behind.
    static func persistMetadata(_ metadata: SnapshotMetadata, to defaults: UserDefaults) {
        guard !metadata.isEmpty, let data = try? JSONEncoder().encode(metadata) else {
            defaults.removeObject(forKey: Keys.metadata)
            return
        }
        defaults.set(data, forKey: Keys.metadata)
    }

    /// Persists the background as a JSON-encoded `BackgroundStyle` so every kind
    /// (solid, gradient, custom gradient, image, transparent) round-trips.
    /// The legacy `gradientPreset` string key is cleared on write so the
    /// store has a single source of truth and a stale name can never shadow the
    /// new value on a later read.
    static func persistBackground(_ background: BackgroundStyle, to defaults: UserDefaults) {
        defaults.removeObject(forKey: Keys.gradientPreset)
        guard let data = try? JSONEncoder().encode(background) else {
            // Encoding a value type with fixed-shape members is not expected to
            // fail; if it ever does, drop the key so the default applies rather
            // than leaving a stale background behind.
            defaults.removeObject(forKey: Keys.backgroundStyle)
            Log.settings.error("Background encode failed; persisting default on next change")
            return
        }
        defaults.set(data, forKey: Keys.backgroundStyle)
    }

    /// Persists the social card as a JSON-encoded `SocialCardModel` so every field
    /// round-trips. An encode failure drops the key so a later read restores
    /// a fresh default card rather than leaving a stale blob behind.
    static func persistSocialCard(
        _ card: SocialCardModel?, to defaults: UserDefaults, key: String = Keys.socialCard
    ) {
        guard let card, let data = try? JSONEncoder().encode(card) else {
            defaults.removeObject(forKey: key)
            if card != nil {
                Log.settings.error("Social card encode failed; persisting default on next change")
            }
            return
        }
        defaults.set(data, forKey: key)
    }
}
