import Foundation
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

// The style/document surface lives in three hand-kept persistence surfaces —
// `SettingsCodec` (app defaults inherited by editor sessions), `EditorWindowState` (window
// restoration), and `StyleSnapshot` (named presets) — and nothing forced them to agree:
// `shadowRadius` shipped in the restoration blob but in neither of the other two, so
// "Shadow depth" silently reset to 20 in new windows, after relaunch, and through saved
// presets. `WindowStateTests.archiveCoversEverySeededDocumentKey` guards the restoration
// side; these suites guard the codec and preset sides.

@MainActor
@Suite("Style codec completeness")
struct StyleCodecCompletenessTests {
    private func freshDefaults() -> UserDefaults {
        testDefaults()
    }

    /// A config whose every *persisted* field is non-default, so a key that stops
    /// round-tripping shows up as a mismatch. Conditional keys are exercised on their
    /// written branch (`wrapColumns` non-nil, `annotations` non-empty).
    private func richConfig() -> SnapshotConfig {
        var config = SnapshotConfig()
        config.language = .python
        config.theme = .dracula
        config.fontName = "Fira Code"
        config.fontSize = 18
        config.fontLigatures = true
        config.padding = 48
        config.paddingMode = .balanced
        config.cornerRadius = 18
        config.shadowRadius = 40
        config.showChrome = false
        config.windowTitle = "Demo window"
        config.showShadow = false
        config.adaptiveShadow = true
        config.showLineNumbers = true
        config.wrapColumns = 72
        config.terminalPalette = .raw
        config.terminalCursor = .bar
        config.highlightedLineRanges = [1...1, 3...5]
        config.otherLines = .grey
        config.redactionCover = .bar
        config.diffDecorations = true
        config.showDiffStats = true
        config.diffContextLines = 2
        config.diffView = .split
        config.diffWordMarks = true
        config.diffHunks = [1, 3]
        config.diffLineNumbers = .old
        config.diffSource = DiffSource(kind: .staged, repository: "repo")
        config.annotations = [
            Annotation(
                kind: .counter, start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.25, y: 0.35),
                text: "step one", number: 1)
        ]
        config.background = .gradient(.sunset)
        config.metadata = SnapshotMetadata(
            filename: "main.py", title: "Demo", caption: "A caption", showLanguageBadge: true)
        // The deliberately unpersisted fields carry non-default values too. Resetting them
        // in `expected` below is only an assertion if they differ here: left at their
        // defaults, every one of those lines is a no-op and the exclusion goes untested.
        config.altText = try! SnapshotAltText.normalized("This document only")
        config.code = "print('hello')"
        config.redactedLineRanges = [2...3]
        config.terminalCrop = TerminalCrop(rows: 2...4)
        config.watermark = Watermark(text: "@vitrine")
        config.foregroundImage = ImageReference(fileName: "beautified.png")
        config.imageFrame = .macOSWindow
        config.imageFrameAppearance = .dark
        config.terminalColumns = 100
        config.firstLineNumber = 9
        config.slideCue = SlideCue(pageLabel: "2 / 4")
        config.shadowBackdrop = .gradient(.forest)
        config.picksDiffHunksInPlace = true
        config.focalPoint = CGPoint(x: 0.25, y: 0.75)
        config.presetFocalPoints = ["linkedin": CGPoint(x: 0.5, y: 0.1)]
        config.codeSteps = ["print('hi')", "print('hello')"]
        config.activeCodeStep = 1
        config.codeStepDurations = [1.2, 2]
        config.carouselBreaks = [2]
        return config
    }

    /// Wholesale round-trip: everything `persistStyle` writes must read back equal, and
    /// everything it deliberately excludes must read back as the default.
    ///
    /// This comparison only constrains fields `richConfig()` sets to a non-default value;
    /// a field left at its default matches on both sides whether or not anything persists
    /// it. `everySnapshotConfigFieldIsExercisedOrExcused` is what makes adding a field a
    /// decision rather than a silent omission.
    @Test func persistedStyleReadsBackWholesale() {
        let defaults = freshDefaults()
        let rich = richConfig()
        SettingsCodec.persistStyle(rich, to: defaults)
        #expect(SettingsCodec.readConfig(from: defaults) == persisted(rich))
    }

    /// `config` as it reads back after `persistStyle`.
    private func persisted(_ config: SnapshotConfig) -> SnapshotConfig {
        var expected = config
        // Deliberately unpersisted, each with its reason:
        expected.altText = nil  // authored document description, never style
        expected.code = ""  // document text, never style
        expected.redactedLineRanges = []  // secret marks on a specific document (see persistStyle)
        expected.terminalCrop = TerminalCrop()  // bound to one document, like redactions
        expected.diffHunks = nil  // positions in one patch, like redactions
        expected.diffSource = nil  // where one patch came from
        expected.watermark = nil  // Brand Kit owns its own persistence
        expected.foregroundImage = nil  // per-capture beautified image, not a default
        expected.imageFrame = .none  // frame of that image, travels with it
        expected.imageFrameAppearance = .auto
        expected.terminalColumns = nil  // measured from the capture, not a preference
        expected.firstLineNumber = 1  // derived per carousel slide at export
        expected.slideCue = nil  // derived per carousel slide at export
        expected.shadowBackdrop = nil  // set where a size or slide renders transparent
        expected.picksDiffHunksInPlace = false  // set only on the editor stage's canvas
        expected.focalPoint = nil  // chosen on the multi-size board for its export
        expected.presetFocalPoints = [:]  // likewise, a size's own crop
        expected.codeSteps = []  // states of one document's code, like its text
        expected.activeCodeStep = nil
        expected.codeStepDurations = []
        expected.carouselBreaks = []  // lines of one document, like its redactions
        return expected
    }

    /// Exercise all populated persisted fields through the actual factory, against the
    /// expected values rather than the reader the session itself uses.
    @Test func newEditorInheritsEveryPersistedStyleField() {
        let defaults = freshDefaults()
        let rich = richConfig()
        SettingsCodec.persistStyle(rich, to: defaults)
        let environment = AppEnvironment(
            defaults: defaults, entitlements: Entitlements(provider: FreeProvider()))
        let session = environment.makeEditorSessionSettings()
        defer { session.discardEphemeralStore() }
        #expect(session.config == persisted(rich))
    }

    /// The labels `richConfig()` actually changes from a default `SnapshotConfig`,
    /// derived by comparing the two through `Mirror` rather than by reading the source
    /// of `richConfig()`.
    private func labelsMutatedByRichConfig() -> Set<String> {
        let base = Array(Mirror(reflecting: SnapshotConfig()).children)
        let rich = Array(Mirror(reflecting: richConfig()).children)
        var mutated: Set<String> = []
        for (defaultChild, richChild) in zip(base, rich) {
            guard let label = defaultChild.label else { continue }
            if String(describing: defaultChild.value) != String(describing: richChild.value) {
                mutated.insert(label)
            }
        }
        return mutated
    }

    /// Anchors the round-trip guard to `SnapshotConfig` itself.
    ///
    /// `persistedStyleReadsBackWholesale` only proves something about a field that
    /// `richConfig()` sets to a non-default value: a field left at its default reads back
    /// as its default whether or not anything persists it, so the comparison passes
    /// either way. That made the suite's promise — that adding a field forces a decision
    /// — untrue, and a temporary `var` added to `SnapshotConfig` passed unnoticed.
    ///
    /// This guards *name* coverage, not values: every stored property must either be
    /// exercised by `richConfig()` or be excused here with the reason it carries no
    /// persisted style.
    @Test func everySnapshotConfigFieldIsExercisedOrExcused() {
        // Empty on purpose: every field is exercised by richConfig(), including the ones
        // persistStyle deliberately drops, whose exclusion the round-trip test asserts by
        // resetting them in `expected`. An entry here is the escape hatch for a future
        // field that genuinely cannot be given a non-default value.
        let excused: [String: String] = [:]

        let unaccounted = Mirror(reflecting: SnapshotConfig()).children
            .compactMap(\.label)
            .filter { labelsMutatedByRichConfig().contains($0) == false && excused[$0] == nil }

        #expect(
            unaccounted.isEmpty,
            """
            These SnapshotConfig fields are neither exercised by richConfig() nor excused, \
            so the round-trip guard says nothing about them: \
            \(unaccounted.sorted().joined(separator: ", ")). Set them in richConfig() so the \
            round trip covers them, or excuse them here with the reason they carry no \
            persisted style.
            """)
    }

    @Test(arguments: OtherLinesMode.allCases)
    func otherLinesRoundTripAndOlderBuildsReadTheFocusSwitch(mode: OtherLinesMode) {
        let defaults = freshDefaults()
        var config = SnapshotConfig()
        config.otherLines = mode
        SettingsCodec.persistStyle(config, to: defaults)
        #expect(SettingsCodec.readConfig(from: defaults).otherLines == mode)
        #expect(
            defaults.object(forKey: SettingsCodec.Keys.focusHighlightedLines) as? Bool
                == mode.focusesHighlighted)
    }

    @Test func aFocusSwitchSavedBeforeTheModesReadsAsDim() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: SettingsCodec.Keys.focusHighlightedLines)
        #expect(SettingsCodec.readConfig(from: defaults).otherLines == .dim)
        #expect(SettingsCodec.Keys.all.contains(SettingsCodec.Keys.otherLines))
    }

    @Test func aFocusSwitchTurnedOffElsewhereWinsOverAStaleMode() {
        let defaults = freshDefaults()
        var config = SnapshotConfig()
        config.otherLines = .blur
        SettingsCodec.persistStyle(config, to: defaults)
        // A build without the modes turns the switch off and leaves the mode behind.
        defaults.set(false, forKey: SettingsCodec.Keys.focusHighlightedLines)
        #expect(SettingsCodec.readConfig(from: defaults).otherLines == .normal)
    }

    @Test func shadowRadiusRoundTripsAndClampsThroughTheCodec() {
        let defaults = freshDefaults()

        #expect(SettingsCodec.Keys.all.contains(SettingsCodec.Keys.shadowRadius))

        var config = SnapshotConfig()
        config.shadowRadius = 40
        SettingsCodec.persistStyle(config, to: defaults)
        #expect(SettingsCodec.readConfig(from: defaults).shadowRadius == 40)

        // A hand-edited out-of-range value clamps instead of driving `.shadow(radius:)`
        // into a pathological blur, mirroring the window-restoration read.
        defaults.set(5000.0, forKey: SettingsCodec.Keys.shadowRadius)
        #expect(
            SettingsCodec.readConfig(from: defaults).shadowRadius
                <= SettingsDefaults.shadowRadiusRange.upperBound)
    }

    /// "Reset All Settings" clears by iterating `Keys.all`, so a preference written
    /// outside the codec must still be listed there. The safe-area toggle is written by
    /// the inspector's `@AppStorage` and was missing from the list, surviving every reset.
    @Test func resetListCoversTheSafeAreaGuidesPreference() {
        #expect(SettingsCodec.Keys.all.contains(SafeAreaGuide.storageKey))
    }

    @Test func resetListCoversThePresetThumbnailsDisclosure() {
        #expect(SettingsCodec.Keys.all.contains(PresetThumbnailModel.expandedStorageKey))
    }
}

@Suite("Style preset carries the shadow depth")
struct StyleSnapshotShadowRadiusTests {
    @Test func captureApplyRoundTripsShadowRadius() {
        var config = SnapshotConfig()
        config.shadowRadius = 34

        var target = SnapshotConfig()
        StyleSnapshot(capturing: config).apply(to: &target)
        #expect(target.shadowRadius == 34)
    }

    @Test func aPresetCarriesAChosenModeAndLeavesTheDocumentsOtherwise() {
        var focused = SnapshotConfig()
        focused.otherLines = .blur
        // Nothing highlighted draws nothing, so the look doesn't carry the mode.
        #expect(StyleSnapshot(capturing: focused).otherLines == nil)
        focused.highlightedLineRanges = [1...1]
        var target = SnapshotConfig()
        StyleSnapshot(capturing: focused).apply(to: &target)
        #expect(target.otherLines == .blur)

        // A look saved without a mode keeps the document's focus.
        StyleSnapshot(capturing: SnapshotConfig()).apply(to: &target)
        #expect(target.otherLines == .blur)
    }

    @Test func aPresetSavedBeforeTheFieldExistedAppliesItsOriginalLook() throws {
        // An older preset file has no `shadowRadius` key. It must decode to the type
        // default — the value every capture rendered with when the preset was saved —
        // not to zero or garbage.
        let legacyJSON = """
            {"themeID":"dracula","fontName":"JetBrains Mono","fontSize":14,
             "fontLigatures":false,"padding":32,"cornerRadius":8,"showChrome":true,
             "showShadow":true,"showLineNumbers":false,
             "background":{"kind":"gradient","preset":"Sunset"}}
            """
        let decoded = try JSONDecoder().decode(
            StyleSnapshot.self, from: Data(legacyJSON.utf8))
        #expect(decoded.shadowRadius == SnapshotConfig.defaultShadowRadius)
        // The fixture's background decodes as written — proof this exercises a real
        // legacy file, not the tolerant-decode fallback (which would yield aurora).
        #expect(decoded.background == .gradient(.sunset))
    }

    @Test func decodeClampsAnOutOfRangeShadowRadius() throws {
        // The rest of the fixture is a *valid* file on purpose: only `shadowRadius`
        // is hostile, so the clamp — not the tolerant whole-field fallback — is what
        // the assertion exercises. The background check proves the fixture decoded as
        // written rather than degrading to the aurora fallback.
        let hostile = """
            {"themeID":"dracula","shadowRadius":9999,
             "background":{"kind":"gradient","preset":"Sunset"}}
            """
        let decoded = try JSONDecoder().decode(StyleSnapshot.self, from: Data(hostile.utf8))
        #expect(decoded.shadowRadius <= SettingsDefaults.shadowRadiusRange.upperBound)
        #expect(decoded.background == .gradient(.sunset))
    }

    @Test func encodeDecodeRoundTripsTheField() throws {
        let snapshot = StyleSnapshot(
            themeID: "dracula", shadowRadius: 28, background: .gradient(.aurora))
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(StyleSnapshot.self, from: data)
        #expect(decoded.shadowRadius == 28)
        #expect(decoded == snapshot)
    }
}
