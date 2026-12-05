import AppKit
import Foundation
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

// — window restoration and multi-window editing.
//
// The documented behaviors these tests pin:
//   • the editor window remembers size/position across launches (frame-autosave
//     identity is stable per window, and a restored frame is recovered onto a
//     visible screen);
//   • users can open multiple editor windows, each with its own config — modeled by
//     independent per-window settings that do not clobber the global default;
//   • per-window config does not clobber global defaults; "make default" is explicit;
//   • behaves correctly across display changes (unplugged monitor) without
//     off-screen windows;
//   • the per-window draft round-trips through state restoration (encode/decode).

// MARK: - Per-window identity (frame autosave name)

@Suite("Editor window identity")
struct EditorWindowIdentityTests {
    @Test func primaryKeepsTheBareLegacyAutosaveName() {
        // The first window keeps the bare `editor` name so an upgrade from the prior
        // single-window build restores the frame it had saved.
        #expect(EditorWindowIdentity.primary.index == 1)
        #expect(EditorWindowIdentity.primary.frameAutosaveName == "editor")
    }

    @Test func additionalWindowsAppendTheirIndex() {
        #expect(EditorWindowIdentity(index: 2).frameAutosaveName == "editor-2")
        #expect(EditorWindowIdentity(index: 3).frameAutosaveName == "editor-3")
    }

    @Test func restorationIdentifierMirrorsAutosaveName() {
        #expect(EditorWindowIdentity(index: 1).restorationIdentifier.rawValue == "editor")
        #expect(EditorWindowIdentity(index: 4).restorationIdentifier.rawValue == "editor-4")
    }

    @Test func windowTitleDisambiguatesAdditionalWindows() {
        // The primary window reads simply "Vitrine Editor"; additional windows append
        // their index so several open editors are distinguishable in the Window menu
        // and Mission Control rather than all reading identically. The index
        // is the same suffix the autosave name and accessibility identifier use.
        #expect(EditorWindowIdentity.primary.windowTitle == "Vitrine Editor")
        #expect(EditorWindowIdentity(index: 2).windowTitle == "Vitrine Editor 2")
        #expect(EditorWindowIdentity(index: 3).windowTitle == "Vitrine Editor 3")
        // The bare base name has no trailing index, so it never collides with window 2.
        #expect(
            EditorWindowIdentity.primary.windowTitle != EditorWindowIdentity(index: 2).windowTitle)
    }

    @Test func aNonPositiveIndexClampsToThePrimarySlot() {
        // A stray non-positive index never mints an unusable autosave name.
        #expect(EditorWindowIdentity(index: 0).index == 1)
        #expect(EditorWindowIdentity(index: -5).frameAutosaveName == "editor")
    }

    @Test func nextAvailableIndexFillsTheLowestFreeSlot() {
        #expect(EditorWindowIdentity.nextAvailableIndex(notIn: []) == 1)
        #expect(EditorWindowIdentity.nextAvailableIndex(notIn: [1]) == 2)
        #expect(EditorWindowIdentity.nextAvailableIndex(notIn: [1, 2, 3]) == 4)
        // A freed middle slot is reused before a new, higher index is minted, so a
        // closed window's remembered frame is what the next window adopts.
        #expect(EditorWindowIdentity.nextAvailableIndex(notIn: [1, 3]) == 2)
        #expect(EditorWindowIdentity.nextAvailableIndex(notIn: [2, 3]) == 1)
    }

    @Test func identityIsValueEqualByIndex() {
        #expect(EditorWindowIdentity(index: 2) == EditorWindowIdentity(index: 2))
        #expect(EditorWindowIdentity(index: 2) != EditorWindowIdentity(index: 3))
        #expect(EditorWindowIdentity(index: 1) == .primary)
    }
}

// MARK: - Per-window draft config encode / decode

@MainActor
@Suite("Editor window state encode/decode")
struct EditorWindowStateTests {
    /// A config exercising every archived field with non-default values, so a lost or
    /// mistyped key surfaces as a round-trip mismatch.
    private func richConfig() -> SnapshotConfig {
        var config = SnapshotConfig()
        config.altText = try! SnapshotAltText.normalized("This document only")
        config.code = "let answer = 42\nprint(answer)"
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
        config.showShadow = false
        config.adaptiveShadow = true
        config.showLineNumbers = true
        config.highlightedLineRanges = [1...1, 3...5]
        config.redactedLineRanges = [2...2]
        config.redactionCover = .color
        config.background = .gradient(.sunset)
        config.metadata = SnapshotMetadata(
            filename: "main.py", title: "Demo", caption: "A caption", showLanguageBadge: true)
        config.windowTitle = "Demo window"
        config.wrapColumns = 72
        config.terminalPalette = .raw
        config.terminalCursor = .bar
        config.terminalCrop = TerminalCrop(rows: 2...9, columns: 3...40)
        config.otherLines = .grey
        config.diffDecorations = true
        config.showDiffStats = true
        config.diffContextLines = 2
        config.diffView = .split
        config.diffWordMarks = true
        config.diffHunks = [1, 3]
        config.diffLineNumbers = .old
        config.diffSource = DiffSource(kind: .range, range: "main...topic", repository: "repo")
        config.annotations = [
            Annotation(
                kind: .counter, start: CGPoint(x: 0.2, y: 0.3), end: CGPoint(x: 0.25, y: 0.35),
                text: "step one", number: 1)
        ]
        // The bridge carries all three of these (`foregroundImageFileName`, `imageFrameID`,
        // `imageFrameAppearanceID`), so the round trip should exercise them rather than
        // compare two type defaults.
        config.foregroundImage = ImageReference(fileName: "beautified.png")
        config.imageFrame = .macOSWindow
        config.imageFrameAppearance = .dark
        config.codeSteps = ["let answer = 41", "let answer = 42\nprint(answer)"]
        config.activeCodeStep = 0
        config.codeStepDurations = [1.2, 2]
        config.carouselBreaks = [2]
        // Not carried by the bridge. They hold non-default values so `expectedAfterRestore`
        // actually asserts the omission instead of comparing two type defaults.
        config.watermark = Watermark(text: "@vitrine")
        config.terminalColumns = 100
        config.firstLineNumber = 9
        config.slideCue = SlideCue(pageLabel: "2 / 4")
        config.shadowBackdrop = .gradient(.forest)
        config.picksDiffHunksInPlace = true
        config.focalPoint = CGPoint(x: 0.25, y: 0.75)
        config.presetFocalPoints = ["linkedin": CGPoint(x: 0.5, y: 0.1)]
        return config
    }

    /// `original` with the fields the bridge deliberately does not carry reset to the
    /// values a restored window will actually show. If the bridge ever starts or stops
    /// carrying one, the whole-config comparisons below fail instead of quietly agreeing.
    private func expectedAfterRestore(_ original: SnapshotConfig) -> SnapshotConfig {
        var expected = original
        expected.watermark = nil  // Brand Kit owns its own persistence
        expected.terminalColumns = nil  // measured from the capture, not restored state
        expected.firstLineNumber = 1  // derived per carousel slide at export
        expected.slideCue = nil  // derived per carousel slide at export
        expected.shadowBackdrop = nil  // set where a size or slide renders transparent
        expected.picksDiffHunksInPlace = false  // set only on the editor stage's canvas
        expected.focalPoint = nil  // chosen on the multi-size board for its export
        expected.presetFocalPoints = [:]  // likewise, a size's own crop
        return expected
    }

    @Test func roundTripsEveryFieldThroughTheStateBridge() {
        let original = richConfig()
        let restored = EditorWindowState(config: original).config()

        #expect(restored.code == original.code)
        #expect(restored.language == original.language)
        #expect(restored.theme.id == original.theme.id)
        #expect(restored.fontName == original.fontName)
        #expect(restored.fontSize == original.fontSize)
        #expect(restored.fontLigatures == original.fontLigatures)
        #expect(restored.padding == original.padding)
        #expect(restored.cornerRadius == original.cornerRadius)
        #expect(restored.shadowRadius == original.shadowRadius)
        #expect(restored.showChrome == original.showChrome)
        #expect(restored.showShadow == original.showShadow)
        #expect(restored.showLineNumbers == original.showLineNumbers)
        #expect(restored.highlightedLineRanges == original.highlightedLineRanges)
        #expect(restored.redactedLineRanges == original.redactedLineRanges)
        #expect(restored.redactionCover == .color)
        #expect(restored.background == original.background)
        #expect(restored.metadata == original.metadata)
        #expect(restored.windowTitle == original.windowTitle)
        #expect(restored.wrapColumns == original.wrapColumns)
        #expect(restored.otherLines == original.otherLines)
        #expect(restored.diffDecorations == original.diffDecorations)
        #expect(restored.showDiffStats == original.showDiffStats)
        #expect(restored.diffContextLines == original.diffContextLines)
        #expect(restored.diffView == original.diffView)
        #expect(restored.diffWordMarks == original.diffWordMarks)
        #expect(restored.diffHunks == original.diffHunks)
        #expect(restored.diffLineNumbers == original.diffLineNumbers)
        #expect(restored.annotations == original.annotations)
        #expect(restored.codeSteps == original.codeSteps)
        #expect(restored.activeCodeStep == original.activeCodeStep)
        #expect(restored.codeStepDurations == original.codeStepDurations)
        #expect(restored.carouselBreaks == original.carouselBreaks)
    }

    /// Restoration is wholesale — `config()` starts from a fresh `SnapshotConfig` — so a
    /// field the bridge omits is not merely un-restored, it *overwrites* the correctly
    /// seeded value with a type default. Comparing whole configs beats a field-by-field
    /// list, but only for fields `richConfig()` actually varies:
    /// `everySnapshotConfigFieldIsExercisedOrExcused` is what keeps that set complete.
    @Test func restoredConfigEqualsTheOriginalWholesale() {
        let original = richConfig()
        #expect(EditorWindowState(config: original).config() == expectedAfterRestore(original))
    }

    /// The labels `richConfig()` changes from a default `SnapshotConfig`, derived by
    /// comparing the two through `Mirror` rather than by reading its source.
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

    /// Anchors the wholesale comparison above to `SnapshotConfig` itself.
    ///
    /// `restoredConfigEqualsTheOriginalWholesale` only says something about a field
    /// `richConfig()` sets to a non-default value. A field left at its default is equal on
    /// both sides whether or not the bridge carries it, so the comparison passes either
    /// way — which is exactly the omission it claims to catch.
    ///
    /// This guards *name* coverage, not values: every stored property must be exercised by
    /// `richConfig()` or excused here with the reason it is not restorable document state.
    @Test func everySnapshotConfigFieldIsExercisedOrExcused() {
        // Empty on purpose: every field is exercised by richConfig(), including those the
        // bridge drops, whose omission `expectedAfterRestore` asserts. An entry here is the
        // escape hatch for a future field that cannot be given a non-default value.
        let excused: [String: String] = [:]

        let mutated = labelsMutatedByRichConfig()
        let unaccounted = Mirror(reflecting: SnapshotConfig()).children
            .compactMap(\.label)
            .filter { !mutated.contains($0) && excused[$0] == nil }

        #expect(
            unaccounted.isEmpty,
            """
            These SnapshotConfig fields are neither exercised by richConfig() nor excused, \
            so the restoration round trip says nothing about them and a window restoring \
            after relaunch could overwrite them with type defaults: \
            \(unaccounted.sorted().joined(separator: ", ")). Set them in richConfig(), or \
            excuse them here with the reason.
            """)
    }

    @Test func roundTripsThroughJSONData() throws {
        let original = richConfig()
        let data = try #require(EditorWindowState(config: original).encoded())
        let decoded = try #require(EditorWindowState.decoded(from: data))
        let restored = decoded.config()

        #expect(restored == expectedAfterRestore(original))
    }

    /// Persist, seed a real independent session, then archive and reopen it. Whole
    /// configuration equality catches missing fields without coupling two key lists.
    @Test func seededPreferencesSurviveWindowRestoration() throws {
        let defaults = testDefaults()
        SettingsCodec.persistStyle(richConfig(), to: defaults)
        let environment = AppEnvironment(
            defaults: defaults, entitlements: Entitlements(provider: FreeProvider()))
        let session = environment.makeEditorSessionSettings()
        defer { session.discardEphemeralStore() }
        let data = try #require(EditorWindowState(config: session.config).encoded())
        let state = try #require(EditorWindowState.decoded(from: data))
        #expect(state.config() == expectedAfterRestore(session.config))
    }

    @Test func destinationAndOutputSurviveWindowRestoration() throws {
        let environment = AppEnvironment(
            defaults: testDefaults(), entitlements: Entitlements(provider: FreeProvider()))
        let source = environment.makeEditorSessionSettings()
        defer { source.discardEphemeralStore() }
        let linkedIn = try #require(ExportPreset.preset(withID: "linkedin"))
        source.selectPreset(linkedIn)
        source.export.scale = 3
        source.export.colorProfile = .displayP3

        let data = try #require(EditorWindowState(settings: source).encoded())
        let state = try #require(EditorWindowState.decoded(from: data))
        let restored = environment.makeEditorSessionSettings()
        defer { restored.discardEphemeralStore() }
        restored.config = state.config()
        state.applyOutput(to: restored)

        #expect(restored.selectedPreset?.id == "linkedin")
        #expect(restored.export.scale == 3)
        #expect(restored.export.colorProfile == .displayP3)
    }

    @Test func defaultConfigRoundTripsToItself() {
        // The empty default draft must survive a round trip unchanged so a brand-new
        // window restores to exactly the factory configuration.
        let restored = EditorWindowState(config: SnapshotConfig()).config()
        #expect(restored == SnapshotConfig())
    }

    @Test func decodingCorruptOrMissingDataYieldsNil() {
        #expect(EditorWindowState.decoded(from: nil) == nil)
        #expect(EditorWindowState.decoded(from: Data("not json".utf8)) == nil)
        #expect(EditorWindowState.decoded(from: Data()) == nil)
    }

    @Test func legacyAndInvalidDescriptionsRestoreWithoutLeakingAcrossDocuments() throws {
        for input in [
            "{}", #"{"altText":42}"#, #"{"altText":"  "}"#,
            "{\"altText\":\"" + String(repeating: "a", count: 1025) + "\"}",
        ] {
            let state = try #require(EditorWindowState.decoded(from: Data(input.utf8)))
            #expect(state.config().altText == nil)
        }
    }

    @Test func anUnknownAnnotationKindDropsOnlyThatAnnotation() throws {
        let arrow = Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 1, y: 1))
        let known = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(arrow)) as? [String: Any])
        var future = known
        future["kind"] = "lasso"
        future["id"] = UUID().uuidString
        let payload: [String: Any] = ["code": "x = 1", "annotations": [known, future]]

        let state = try #require(
            EditorWindowState.decoded(from: JSONSerialization.data(withJSONObject: payload)))
        #expect(state.config().annotations == [arrow])
    }

    @Test func persistedAnnotationsDropOnlyAnUnknownKind() throws {
        let arrow = Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 1, y: 1))
        let known = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(arrow)) as? [String: Any])
        var future = known
        future["kind"] = "lasso"
        let defaults = testDefaults()
        defaults.set(
            try JSONSerialization.data(withJSONObject: [known, future]),
            forKey: SettingsCodec.Keys.annotations)
        #expect(SettingsCodec.readAnnotations(from: defaults) == [arrow])
    }

    @Test func aPartialPayloadDecodesToFieldDefaults() throws {
        // A truncated restoration blob (only `code` present) must still rebuild a
        // complete, valid draft: every absent field falls back to its `SnapshotConfig`
        // default rather than failing the decode (defensive posture).
        let partial = #"{"code":"x = 1"}"#
        let state = try #require(EditorWindowState.decoded(from: Data(partial.utf8)))
        let config = state.config()
        let fallback = SnapshotConfig()
        #expect(config.code == "x = 1")
        #expect(config.language == fallback.language)
        #expect(config.theme.id == fallback.theme.id)
        #expect(config.fontName == fallback.fontName)
        #expect(config.padding == fallback.padding)
        #expect(config.background == fallback.background)
        #expect(config.codeSteps.isEmpty)
    }

    @Test(arguments: OtherLinesMode.allCases)
    func otherLinesRestoreAndOlderBlobsStillFocus(mode: OtherLinesMode) throws {
        var config = SnapshotConfig()
        config.otherLines = mode
        let state = EditorWindowState(config: config)
        // Older builds read the focus switch, so blur and grey come back dimmed there.
        #expect(state.focusHighlightedLines == mode.focusesHighlighted)
        #expect(state.otherLines == (mode == .blur || mode == .grey ? mode : nil))
        #expect(state.config().otherLines == mode)

        let legacy = #"{"code":"x","focusHighlightedLines":true}"#
        let restored = try #require(EditorWindowState.decoded(from: Data(legacy.utf8)))
        #expect(restored.config().otherLines == .dim)
    }

    @Test func aMalformedStepListRestoresWithoutSteps() throws {
        let state = try #require(
            EditorWindowState.decoded(from: Data(#"{"code":"x","codeSteps":"x"}"#.utf8)))
        #expect(state.config().code == "x")
        #expect(state.config().codeSteps.isEmpty)
    }

    @Test func aMissingOrStaleActiveStepPicksTheStepTheTextCameFrom() {
        var config = SnapshotConfig(code: "b", language: .swift)
        config.codeSteps = ["a", "b", "c"]
        config.activeCodeStep = 7
        #expect(EditorWindowState(config: config).config().activeCodeStep == 1)
        config.code = "edited"
        config.activeCodeStep = nil
        #expect(EditorWindowState(config: config).config().activeCodeStep == 2)
    }

    @Test func anUnknownThemeIDFallsBackToTheDefaultTheme() {
        // A draft naming a theme this build does not know about resolves to One Dark
        // (the documented fallback) rather than producing an invalid theme.
        var state = EditorWindowState(config: SnapshotConfig())
        state.themeID = "no-such-theme-xyz"
        #expect(state.config().theme.id == Theme.oneDark.id)
    }

    @Test func aCustomThemeIDResolvesThroughTheProvidedStore() {
        // A window editing a *custom* theme restores it by resolving the id through a
        // custom-theme store, proving the bridge is not limited to built-ins.
        let store = CustomThemeStore(
            defaults: testDefaults())
        let custom = store.addTheme(
            named: "My Theme",
            palette: ThemePalette(
                background: HexColor("#101010")!, foreground: HexColor("#EEEEEE")!))

        var config = SnapshotConfig()
        config.theme = custom
        let restored = EditorWindowState(config: config).config(themes: store)
        #expect(restored.theme.id == custom.id)
        #expect(restored.theme.displayName == custom.displayName)
    }

    @Test func outOfRangeNumericFieldsAreClampedOnDecode() {
        // A hand-edited blob with absurd numbers can never drive the renderer out of
        // bounds: numeric fields are clamped to their documented ranges, mirroring
        // AppSettings' defensive reads.
        var state = EditorWindowState(config: SnapshotConfig())
        state.fontSize = 9999
        state.padding = -100
        let config = state.config()
        #expect(config.fontSize == SettingsDefaults.fontSizeRange.upperBound)
        #expect(config.padding == SettingsDefaults.paddingRange.lowerBound)
    }

    @Test func anUnknownFontNameFallsBackToTheDefaultFont() {
        var state = EditorWindowState(config: SnapshotConfig())
        state.fontName = "Definitely Not Installed 9000"
        #expect(state.config().fontName == SnapshotConfig().fontName)
    }
}

// MARK: - Off-screen recovery (frame geometry)

@Suite("Window frame off-screen recovery")
struct WindowFrameSolverTests {
    @Test func uiViewportRequestsUseTheActualFrameMinimumAndRejectClipping() {
        let minimum = CGSize(width: 940, height: 548)
        let available = CGSize(width: 1600, height: 806)
        #expect(
            WindowFrameSolver.requestedViewportSize(
                "minimum", minimum: minimum, available: available) == minimum)
        #expect(
            WindowFrameSolver.requestedViewportSize(
                "1280x800", minimum: minimum, available: available)
                == CGSize(width: 1280, height: 800))
        for invalid in ["940x520", "0x0", "-1x800", "1280x900", "minimumx", "1280", "1280x800x1"] {
            #expect(
                WindowFrameSolver.requestedViewportSize(
                    invalid, minimum: minimum, available: available) == nil)
        }
        #expect(
            WindowFrameSolver.requestedViewportSize(
                "minimum", minimum: minimum, available: CGSize(width: 800, height: 600)) == nil)
    }

    /// A single 1440×900 main screen at the origin (a common laptop layout).
    private let laptop = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @Test func anOnScreenFrameIsReturnedUnchanged() {
        let frame = CGRect(x: 100, y: 80, width: 800, height: 600)
        #expect(WindowFrameSolver.isReachable(frame, on: [laptop]))
        #expect(WindowFrameSolver.onScreenFrame(for: frame, visibleFrames: [laptop]) == frame)
    }

    @Test func aFullyOffScreenFrameIsPulledBackOntoTheScreen() {
        // A frame saved on a now-unplugged second monitor far to the right.
        let stranded = CGRect(x: 4000, y: 2000, width: 800, height: 600)
        #expect(!WindowFrameSolver.isReachable(stranded, on: [laptop]))

        let recovered = WindowFrameSolver.onScreenFrame(for: stranded, visibleFrames: [laptop])
        // Size is preserved and the recovered frame sits fully inside the screen.
        #expect(recovered.size == stranded.size)
        #expect(WindowFrameSolver.isReachable(recovered, on: [laptop]))
        #expect(laptop.contains(recovered))
    }

    @Test func aFrameHangingOffAnEdgeIsNudgedFullyOnScreen() {
        // Mostly on-screen but its title bar peeks past the right/top edges far enough
        // that too little remains grabbable.
        let hanging = CGRect(x: 1400, y: 870, width: 800, height: 600)
        let recovered = WindowFrameSolver.onScreenFrame(for: hanging, visibleFrames: [laptop])
        #expect(recovered.size == hanging.size)
        #expect(laptop.contains(recovered))
    }

    @Test func aWindowLargerThanTheScreenIsResizedToFitIt() {
        // A window taller and wider than the only screen cannot fit at its saved size;
        // it is shrunk to the screen so every control ends up reachable — an
        // overhanging window would leave its far-edge controls permanently off-screen
        // (the small-display failure mode seen on CI's 1024x768 virtual display).
        let huge = CGRect(x: 5000, y: 5000, width: 2000, height: 1400)
        let recovered = WindowFrameSolver.onScreenFrame(for: huge, visibleFrames: [laptop])
        #expect(recovered.size == laptop.size)
        #expect(laptop.contains(recovered))
    }

    @Test func aStrandedOversizedWindowShrinksOnlyTheOverflowingAxis() {
        // Only the width exceeds the screen: the height is preserved while the width
        // is brought down to fit, so recovery never shrinks more than it must.
        let wide = CGRect(x: 4000, y: 2000, width: 1600, height: 700)
        let recovered = WindowFrameSolver.onScreenFrame(for: wide, visibleFrames: [laptop])
        #expect(recovered.width == laptop.width)
        #expect(recovered.height == 700)
        #expect(laptop.contains(recovered))
    }

    @Test func withNoVisibleScreensTheFrameIsLeftToTheCallerFallback() {
        // No displays reported: the solver does not invent a frame; the caller owns
        // the "no displays" fallback (e.g. a headless test host).
        let frame = CGRect(x: 100, y: 100, width: 800, height: 600)
        #expect(!WindowFrameSolver.isReachable(frame, on: []))
        #expect(WindowFrameSolver.onScreenFrame(for: frame, visibleFrames: []) == frame)
    }

    @Test func aFrameReachableOnAnySecondScreenIsKept() {
        // Two displays side by side; a frame living on the right-hand screen is already
        // reachable and must not be dragged back to the primary.
        let left = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let right = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let onRight = CGRect(x: 1600, y: 100, width: 800, height: 600)
        #expect(WindowFrameSolver.isReachable(onRight, on: [left, right]))
        #expect(
            WindowFrameSolver.onScreenFrame(for: onRight, visibleFrames: [left, right]) == onRight)
    }

    @Test func recoveryPrefersTheScreenWithTheMostOverlap() {
        // A frame straddling two screens but with too little on either is moved onto
        // the screen it overlaps the most, preserving size.
        let left = CGRect(x: 0, y: 0, width: 1000, height: 900)
        let right = CGRect(x: 1000, y: 0, width: 2000, height: 1400)
        // Sits mostly off the top, overlapping the larger right screen more.
        let straddling = CGRect(x: 900, y: 1350, width: 600, height: 500)
        let recovered = WindowFrameSolver.onScreenFrame(
            for: straddling, visibleFrames: [left, right])
        #expect(recovered.size == straddling.size)
        #expect(right.contains(recovered))
    }

    @Test func aTinyWindowOnlyNeedsToBeFullyVisible() {
        // A window smaller than the minimum visible extent is only required to be
        // fully on screen (it cannot expose more than its own size).
        let tiny = CGRect(x: 1430, y: 0, width: 40, height: 40)
        let recovered = WindowFrameSolver.onScreenFrame(for: tiny, visibleFrames: [laptop])
        #expect(laptop.contains(recovered))
        #expect(recovered.size == tiny.size)
    }
}

// MARK: - Per-window sessions: independence and explicit "make default"

@MainActor
@Suite("Editor session independence")
struct EditorSessionIndependenceTests {
    private func freshDefaults() -> UserDefaults {
        testDefaults()
    }

    private func makeEnvironment(defaults: UserDefaults) -> AppEnvironment {
        AppEnvironment(defaults: defaults)
    }

    private func makeSession(
        defaults: UserDefaults,
        store: InMemoryUserDefaults
    ) -> AppSettings {
        let environment = makeEnvironment(defaults: defaults)
        return AppSettings.makeEditorSession(
            seededFrom: defaults,
            sharing: environment.appSettings.outputBehavior,
            store: store,
            brandKit: environment.brandKit,
            entitlements: environment.entitlements
        )
    }

    @Test func aSessionSeedsTheDefaultStyleFromTheSource() {
        // Opening a window starts from the user's default look: the seeded session
        // reflects the source store's persisted style.
        let defaults = freshDefaults()
        let source = AppSettings(defaults: defaults)
        source.config.theme = .monokai
        source.config.fontName = "Fira Code"
        source.config.padding = 56
        source.config.wrapColumns = 72
        source.export.scale = 3

        let session = makeEnvironment(defaults: defaults).makeEditorSessionSettings()
        #expect(session.config.theme.id == "monokai")
        #expect(session.config.fontName == "Fira Code")
        #expect(session.config.padding == 56)
        #expect(session.config.wrapColumns == 72)
        #expect(session.export.scale == 3)
    }

    @Test func editingASessionDoesNotClobberTheGlobalDefault() {
        // The core isolation guarantee: a window's edits never touch the app-wide default
        // store — only its own ephemeral memory store.
        let defaults = freshDefaults()
        let source = AppSettings(defaults: defaults)
        source.config.theme = .oneDark
        source.config.code = ""

        let session = makeEnvironment(defaults: defaults).makeEditorSessionSettings()
        session.config.theme = .dracula
        session.config.code = "print('only in this window')"
        session.config.padding = 12

        // Re-reading the source store sees none of the window's edits.
        let reloadedSource = AppSettings(defaults: defaults)
        #expect(reloadedSource.config.theme.id == Theme.oneDark.id)
        #expect(reloadedSource.config.code.isEmpty)
        #expect(reloadedSource.config.padding == SnapshotConfig().padding)
    }

    @Test func twoSessionsAreFullyIndependent() {
        // Two windows opened from the same default each edit their own config without
        // affecting the other (multi-window editing).
        let defaults = freshDefaults()
        _ = AppSettings(defaults: defaults)

        let environment = makeEnvironment(defaults: defaults)
        let a = environment.makeEditorSessionSettings()
        let b = environment.makeEditorSessionSettings()
        a.config.theme = .dracula
        a.config.code = "A"
        b.config.theme = .github
        b.config.code = "B"

        #expect(a.config.theme.id == "dracula")
        #expect(b.config.theme.id == "github")
        #expect(a.config.code == "A")
        #expect(b.config.code == "B")
    }

    @Test func makeDefaultExplicitlyPromotesAWindowStyleToTheAppDefault() {
        // "Make default" is the one explicit path from a window's config back into the
        // shared default — and it persists, so a reload sees it.
        let defaults = freshDefaults()
        let appDefault = AppSettings(defaults: defaults)
        appDefault.config.theme = .oneDark
        appDefault.export.scale = 1

        let session = makeEnvironment(defaults: defaults).makeEditorSessionSettings()
        session.config.theme = .dracula
        session.config.padding = 64
        session.export.scale = 3

        // Nothing changes until the explicit promotion.
        #expect(appDefault.config.theme.id == Theme.oneDark.id)
        appDefault.makeDefault(from: session)

        #expect(appDefault.config.theme.id == "dracula")
        #expect(appDefault.config.padding == 64)
        #expect(appDefault.export.scale == 3)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.config.theme.id == "dracula")
        #expect(reloaded.config.padding == 64)
        #expect(reloaded.export.scale == 3)
    }

    @Test func discardingAnEphemeralStoreLeavesTheSourceUntouched() {
        // Closing a window clears its memory store; the app-wide default store
        // is never affected by the teardown.
        let defaults = freshDefaults()
        let source = AppSettings(defaults: defaults)
        source.config.theme = .monokai

        let session = makeEnvironment(defaults: defaults).makeEditorSessionSettings()
        session.config.code = "scratch"
        session.discardEphemeralStore()

        let reloadedSource = AppSettings(defaults: defaults)
        #expect(reloadedSource.config.theme.id == "monokai")
    }

    @Test func theSharedInstanceHasNoEphemeralStoreToDiscard() {
        // A persistent (non-session) instance never reports an ephemeral store, so a
        // stray discard on it is a harmless no-op.
        let settings = AppSettings(defaults: freshDefaults())
        #expect(!settings.isEphemeralSession)
        settings.discardEphemeralStore()  // no crash, no effect
        #expect(!settings.isEphemeralSession)
    }

    /// A window can close while an async task it started is still running — the editor's
    /// image OCR/redaction pass can take seconds on a large screenshot. A late config
    /// write must still update the live model, but it must not repopulate the store whose
    /// draft objects teardown just released.
    @Test func writesAfterDiscardDoNotRepopulateTheEphemeralStore() {
        let defaults = freshDefaults()
        let store = InMemoryUserDefaults()
        let session = makeSession(defaults: defaults, store: store)
        #expect(session.isEphemeralSession)
        session.config.padding = 48
        #expect(store.storedValuesSnapshot[SettingsCodec.Keys.padding] as? Double == 48)

        session.discardEphemeralStore()
        #expect(!session.isEphemeralSession)
        #expect(store.storedValuesSnapshot.isEmpty)

        // The late write still lands in memory, so what is on screen stays correct…
        session.config.padding = 56
        session.export.scale = 3
        session.webCapture.waitSeconds = 2
        session.hotkeyAction = .openEditor
        session.socialCard.title = "late card update"
        #expect(session.config.padding == 56)
        #expect(session.export.scale == 3)
        #expect(session.webCapture.waitSeconds == 2)
        #expect(session.socialCard.title == "late card update")

        // …but neither direct nor nested settings can retain values in the discarded store.
        #expect(store.storedValuesSnapshot.isEmpty)
    }

    @Test func releasingASessionReleasesItsInMemoryStore() {
        weak var releasedSession: AppSettings?
        weak var releasedStore: InMemoryUserDefaults?

        do {
            let defaults = freshDefaults()
            let store = InMemoryUserDefaults()
            let session = makeSession(defaults: defaults, store: store)
            session.config.code = String(repeating: "draft", count: 10_000)
            releasedSession = session
            releasedStore = store
        }

        #expect(releasedSession == nil)
        #expect(releasedStore == nil)
    }

    /// Upgrading users may still have per-window suites created by older releases. The
    /// launch migration keeps the concurrency-age guard while current sessions create no
    /// such files.
    @Test func sweepCollectsOnlyStaleLegacyEditorSessionFiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-sweep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let now = Date()
        func plant(_ name: String, ageDays: Double) throws -> URL {
            let url = directory.appendingPathComponent(name)
            try Data("stub".utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: now.addingTimeInterval(-ageDays * 86_400)],
                ofItemAtPath: url.path)
            return url
        }

        let staleSession = try plant(
            "\(EditorSessionMigration.legacyEditorSessionSuitePrefix)AAAA.plist", ageDays: 30)
        let freshSession = try plant(
            "\(EditorSessionMigration.legacyEditorSessionSuitePrefix)BBBB.plist", ageDays: 0)
        let unrelated = try plant("com.johnny4young.vitrine.plist", ageDays: 30)
        let nonPlist = try plant(
            "\(EditorSessionMigration.legacyEditorSessionSuitePrefix)CCCC.backup", ageDays: 30)

        EditorSessionMigration.sweepStaleEditorSessionSuites(
            preferencesDirectory: directory, now: now)

        // Only the stale session file is collected: a fresh one may belong to a
        // concurrently running second instance, the app-wide store is untouchable, and
        // anything that is not a suite plist is not ours to delete.
        #expect(!FileManager.default.fileExists(atPath: staleSession.path))
        #expect(FileManager.default.fileExists(atPath: freshSession.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        #expect(FileManager.default.fileExists(atPath: nonPlist.path))
    }

    /// Launch runs the sweep off the main actor. The background entry point must collect
    /// exactly what the synchronous sweep does, and launch must not call the synchronous one.
    @Test func launchSweepsStaleSuitesOffTheMainActor() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-sweep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stale = directory.appendingPathComponent(
            "\(EditorSessionMigration.legacyEditorSessionSuitePrefix)DDDD.plist")
        try Data("stub".utf8).write(to: stale)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: stale.path)

        await EditorSessionMigration.sweepStaleEditorSessionSuitesInBackground(
            preferencesDirectory: directory)

        #expect(!FileManager.default.fileExists(atPath: stale.path))

        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let delegate = sourceCodeWithoutLineComments(
            try String(
                contentsOf: root.appendingPathComponent("Vitrine/App/AppDelegate.swift"),
                encoding: .utf8))
        #expect(
            delegate.contains(
                "await EditorSessionMigration.sweepStaleEditorSessionSuitesInBackground("))
        #expect(
            !delegate.contains("EditorSessionMigration.sweepStaleEditorSessionSuites("),
            "launch must not run the sweep on the main actor")
    }

    @Test func sweepToleratesAMissingDirectory() {
        // First launch on a clean container: the Preferences directory may not exist.
        EditorSessionMigration.sweepStaleEditorSessionSuites(
            preferencesDirectory: URL(fileURLWithPath: "/nonexistent/vitrine-sweep-test"))
    }

    @Test func discardingASessionNeverSilencesTheSharedStore() {
        // The latch must be scoped to ephemeral sessions: a stray discard on the shared
        // instance returns before latching, so app-wide settings keep persisting.
        let defaults = freshDefaults()
        let shared = AppSettings(defaults: defaults)
        shared.discardEphemeralStore()
        shared.config.padding = 52

        #expect(AppSettings(defaults: defaults).config.padding == 52)
    }
}

// MARK: - Secure state restoration stays enabled

@MainActor
@Suite("Secure state restoration")
struct SecureRestorationTests {
    @Test func theAppDelegateOptsIntoSecureRestorableState() {
        // Window restoration requires secure restoration to remain enabled. The delegate's opt-in
        // is asserted directly so a regression that disabled it would fail here.
        let delegate = AppDelegate()
        #expect(delegate.applicationSupportsSecureRestorableState(.shared))
    }

    @Test func pinnedBreaksRestoreOnlyOnLinesTheDocumentStillHas() throws {
        var config = SnapshotConfig()
        config.code = "a\nb\nc\n"
        config.carouselBreaks = [3, 2]
        #expect(EditorWindowState(config: config).config().carouselBreaks == [2, 3])

        let damaged = try #require(
            EditorWindowState.decoded(
                from: Data(#"{"code":"a\nb\nc","carouselBreaks":[1,3,9,3,-2]}"#.utf8)))
        #expect(damaged.config().carouselBreaks == [3])
        let wrongType = try #require(
            EditorWindowState.decoded(from: Data(#"{"code":"a\nb","carouselBreaks":"2"}"#.utf8)))
        #expect(wrongType.config().carouselBreaks.isEmpty)
    }

    @Test func aDocumentWithoutPinsArchivesNoPinField() throws {
        var config = SnapshotConfig()
        config.code = "a\nb"
        let data = try #require(EditorWindowState(config: config).encoded())
        #expect(!String(decoding: data, as: UTF8.self).contains("carouselBreaks"))
    }
}
