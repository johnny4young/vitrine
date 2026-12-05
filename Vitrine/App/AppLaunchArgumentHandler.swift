import Foundation
import VitrineDomain
import VitrineRendering

#if DEBUG

    import AppKit
    import KeyboardShortcuts

    /// Handles explicit development and UI-automation launch arguments.
    ///
    /// Keeping these non-production entry points outside `AppDelegate` leaves the delegate
    /// focused on process lifecycle while still resolving every seeded setting and store from
    /// the same environment as the running app.
    final class AppLaunchArgumentHandler {
        let environment: AppEnvironment
        private let showMenuBarPanel: () -> Void
        private var memoryJourneyTask: Task<Void, Never>?

        isolated deinit {
            memoryJourneyTask?.cancel()
        }

        init(
            environment: AppEnvironment,
            showMenuBarPanel: @escaping () -> Void = {
                StatusItemController.shared.showPanelForAutomation()
            }
        ) {
            self.environment = environment
            self.showMenuBarPanel = showMenuBarPanel
        }

        /// Seeds fixtures the stores must read at construction, so it runs before the
        /// composition root builds them. Only an explicitly isolated UI-test suite is touched.
        static func seedPreLaunchFixtures(
            in defaults: UserDefaults,
            arguments: [String] = ProcessInfo.processInfo.arguments,
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) {
            guard environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false,
                arguments.contains("--history-recovery-demo"),
                !defaults.bool(forKey: "historyRecoveryFixtureSeeded")
            else { return }
            let capture = Capture(
                code: "Recovered sample", languageID: "swift", themeID: "one-dark")
            guard let entry = try? JSONEncoder().encode(capture) else { return }
            var archive = Data("[".utf8)
            archive.append(entry)
            archive.append(Data(", {\"unfinished\":".utf8))
            defaults.set(archive, forKey: "recentCaptures")
            defaults.set(true, forKey: "historyRecoveryFixtureSeeded")
        }

        private static func seedScenes(in draft: ComparisonBoardDraft) {
            let scenes: [(String, Int, ComparisonBoardViewport)] = [
                ("Before", 3, ComparisonBoardViewport(zoom: 2, center: CGPoint(x: 0.25, y: 0.5))),
                ("After", 3, ComparisonBoardViewport(zoom: 2, center: CGPoint(x: 0.75, y: 0.5))),
                ("Side by side", 5, .whole),
            ]
            for (name, seconds, viewport) in scenes {
                draft.camera = viewport
                draft.addSceneFromView()
                guard let id = draft.scenes.last?.id else { continue }
                draft.renameScene(id: id, to: name)
                draft.setSeconds(seconds, forScene: id)
            }
            draft.camera = .whole
        }

        /// Two saved presets, an opened Presets section, and the docs recipe as the folder
        /// recipe of the open document.
        private func seedPresetStripDemo() {
            var docsDark = SnapshotConfig()
            StyleSnapshot(themeID: Theme.nord.id, background: .gradient(.night))
                .apply(to: &docsDark)
            var releaseNotes = SnapshotConfig()
            StyleSnapshot(themeID: Theme.dracula.id, background: .gradient(.ocean))
                .apply(to: &releaseNotes)
            environment.presets.savePreset(named: "Docs dark", from: docsDark)
            environment.presets.savePreset(named: "Release notes", from: releaseNotes)
            RecipeGalleryModel.seedDemo(in: environment.workspaceRecipes)
            AppDefaults.current.set(true, forKey: PresetThumbnailModel.expandedStorageKey)
            let editor = EditorWindowController.shared
            editor.show()
            let session = editor.session(for: .primary)
            session.linkFolderRecipe(
                environment.workspaceRecipes.associations
                    .first { $0.recipeFilename == "documentation.vitrine-recipe.json" }?.id)
        }

        /// Development launch hooks (manual UI testing + the screenshot/UI-smoke tours);
        /// none of these run on a normal user launch. `--demo` preloads sample code;
        /// `--demo-large-document` preloads a source just above the interactive-highlighting ceiling;
        /// `--demo-html-format` preloads compact markup for the Format Code smoke test;
        /// `--demo-sql-format` does the same for a compact query;
        /// `--demo-secret` preloads a synthetic token, email and IP address for the pre-flight;
        /// `--demo-terminal` preloads a colored capture with a project and command header;
        /// `--demo-snap-guide` (Debug) draws a box snapped to the code rows with its guides up;
        /// `--brand-accent` (Debug) keeps the brand accent whatever the macOS accent is;
        /// `--demo-recent` seeds one local capture; `--demo-recents` seeds a varied set;
        /// `--demo-recents-wall` adds a diff, a terminal run and a longer file to that set;
        /// `--open-editor` / `--open-settings` / `--open-recents` open a window;
        /// `--open-card-url <link>` fills the social card from a `vitrine://card` link;
        /// `--open-menu-panel` opens the real panel at a deterministic automation anchor;
        /// `--demo-clipboard` points the panel at a private pasteboard holding sample code,
        /// read as under Always Allow, so its preview shows without the user's clipboard;
        /// `--copy-preview-stays` keeps the copy preview until it is dismissed, and
        /// `--demo-copy-preview` shows one of the current document without copying;
        /// `--demo-stage-preview` previews the Sunset preset on the stage as a hover would;
        /// `--demo-presets` saves two presets and gives the open document a folder recipe;
        /// `--demo-destination` makes X / Twitter the default destination, in an isolated suite;
        /// `--show-help` / `--show-welcome` force those windows open past their gates;
        /// `--seen-old-version` seeds an older last-seen version and then presents What's
        /// New through its real version gate; `--skip-onboarding` just marks the
        /// quick-start as seen; `--open-second-editor` drives the multi-window UI smoke; `--demo-brand-kit-free`
        /// seeds a PRO Brand Kit watermark in free-placement mode for UI smoke tests;
        /// `--demo-hotkey-conflict` stores a menu-taken hotkey, in an isolated suite only;
        /// `--demo-recipe-gallery` associates sample recipes and selects Library, likewise;
        /// `--web-snapshot-ui-test-renderer` keeps that strict UI journey deterministic
        /// when XCTest cannot launch WebKit's out-of-process renderer;
        /// the `--memory-*` hooks run bounded lifecycle evidence journeys and terminate
        /// after recording their live snapshots.
        ///
        /// - Returns: whether a hook opened a window, so the normal first-run surfaces
        ///   (`presentIfFirstRun` / `presentIfNewVersion`) are not stacked on top of one.
        func handle(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
            let settings = environment.appSettings
            var didOpenWindow = false
            if arguments.contains("--skip-onboarding") {
                settings.hasSeenWelcome = true
            }
            // Run as a regular app (Dock icon, owns the menu bar when active) so the
            // screenshot tour can realize and open the main menus; an accessory app's
            // menu-bar items stay zero-sized under synthetic activation.
            if arguments.contains("--standard-activation") {
                NSApp.setActivationPolicy(.regular)
            }
            // Pin the app to one appearance regardless of the system setting, so
            // visual checks can capture light and dark deterministically.
            if arguments.contains("--appearance-dark") {
                NSApp.appearance = NSAppearance(named: .darkAqua)
            }
            if arguments.contains("--appearance-light") {
                NSApp.appearance = NSAppearance(named: .aqua)
            }
            if arguments.contains("--demo") {
                settings.config.code = """
                    import SwiftUI

                    struct CounterView: View {
                        @State private var count = 0

                        var body: some View {
                            Button("Tapped \\(count) times") {
                                count += 1
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                    """
            }
            if arguments.contains("--demo-line-marks") {
                settings.style.highlightedLineRanges = [7...9]
                settings.style.redactedLineRanges = [4...4]
                settings.style.otherLines = .dim
            }
            if arguments.contains("--demo-adaptive-shadow") {
                settings.style.background = .gradient(.sunset)
                settings.style.shadowMode = .adaptive
            }
            if arguments.contains("--demo-terminal") {
                var demo = settings.config
                demo.code =
                    "\u{1B}[32m✓\u{1B}[0m 42 tests passed\n\u{1B}[33m!\u{1B}[0m 1 skipped\n\u{1B}[31m✗\u{1B}[0m 0 failed"
                demo.language = .terminal
                demo.metadata.filename = "weather-app · main"
                demo.metadata.title = "$ swift test --parallel"
                settings.config = demo
            }
            if arguments.contains("--demo-large-document") {
                let comment = String(repeating: "x", count: 480)
                let line = "let value = compute(42) // \(comment)\n"
                let repetitions = HighlightPolicy.maximumHighlightedByteCount / line.utf8.count + 1
                var demo = settings.config
                demo.code = String(repeating: line, count: repetitions)
                demo.language = .swift
                settings.config = demo
            }
            // A capture taller than the short destinations, for the multi-size focal point.
            if arguments.contains("--demo-focal-point") {
                settings.config.code = (1...40).map { "let value\($0) = compute(\($0))" }
                    .joined(separator: "\n")
                settings.config.language = .swift
            }
            if arguments.contains("--demo-html-format") {
                var demo = settings.config
                demo.code =
                    #"<!doctype html><main class="card"><h1>Vitrine</h1><p>Local by design.</p><img src="preview.png"></main>"#
                demo.language = .html
                settings.config = demo
            }
            if arguments.contains("--demo-sql-format") {
                var demo = settings.config
                demo.code =
                    "SELECT u.id,u.email,COUNT(o.id) AS orders FROM users u LEFT JOIN orders o ON o.user_id=u.id WHERE u.active=TRUE GROUP BY u.id,u.email ORDER BY orders DESC;"
                demo.language = .sql
                settings.config = demo
            }
            if arguments.contains("--demo-secret") {
                var demo = settings.config
                // Assembled here so no secret- or address-shaped literal sits in the source.
                demo.code = [
                    "let token = \"gh" + "p_" + String(repeating: "x", count: 36) + "\"",
                    "let support = \"ana" + "@" + "studio.dev\"",
                    "let host = \"10.0.12.7\"",
                ].joined(separator: "\n")
                demo.language = .swift
                settings.config = demo
            }
            if arguments.contains("--demo-recent") {
                environment.recents.add(
                    Capture(
                        code: """
                            struct DestinationCard: View {
                                let title: String

                                var body: some View {
                                    Text(title)
                                        .font(.title.bold())
                                }
                            }
                            """,
                        languageID: Language.swift.rawValue,
                        themeID: Theme.dracula.id))
            }
            if arguments.contains("--demo-recents") {
                var captures = [
                    Capture(
                        code: "func greet(name string) string { return \"Hello, \" + name }",
                        languageID: Language.go.rawValue,
                        themeID: Theme.github.id),
                    Capture(
                        code:
                            "def fibonacci(n):\n    return n if n < 2 else fibonacci(n - 1) + fibonacci(n - 2)",
                        languageID: Language.python.rawValue,
                        themeID: Theme.oneDark.id),
                    Capture(
                        code: "fn main() { println!(\"Hello from Rust\"); }",
                        languageID: Language.rust.rawValue,
                        themeID: Theme.dracula.id),
                ]
                // Distinct ages keep the newest-first panel order deterministic.
                let now = Date()
                for index in captures.indices {
                    captures[index].date = now.addingTimeInterval(
                        Double(index - captures.count + 1) * 120)
                }
                for capture in captures { environment.recents.add(capture) }
                environment.recents.updatePinned(id: captures[0].id, isPinned: true)
            }
            if arguments.contains("--demo-recents-wall") {
                for capture in DemoRecents.wall(before: Date().addingTimeInterval(-600)) {
                    environment.recents.add(capture)
                }
            }
            // A richer demo that exercises the window title, diff bands, and line numbers
            // at once — for screenshots / visual QA of the editor's newer styling.
            if arguments.contains("--demo-showcase") {
                var demo = settings.config
                demo.code = """
                    @@ -1,4 +1,5 @@
                     func greet(_ name: String) -> String {
                    -    return "Hello, " + name
                    +    let trimmed = name.trimmingCharacters(in: .whitespaces)
                    +    return "Hello, \\(trimmed)!"
                     }
                    """
                demo.language = .diff
                demo.windowTitle = "Greeter.swift"
                demo.diffDecorations = true
                demo.showDiffStats = true
                if arguments.contains("--demo-diff-split") { demo.diffView = .split }
                if arguments.contains("--demo-diff-light") { demo.theme = .github }
                if arguments.contains("--demo-diff-word-marks") { demo.diffWordMarks = true }
                if arguments.contains("--demo-diff-hunks") {
                    demo.code +=
                        "\n@@ -20,3 +21,3 @@\n struct Greeter {\n-    let name = \"World\"\n+    let name = \"Vitrine\"\n }"
                    if arguments.contains("--demo-diff-hunk-left-out") { demo.diffHunks = [1] }
                }
                if arguments.contains("--demo-diff-source") {
                    demo.diffSource = DiffSource(
                        kind: .range, range: "main...feature/greeting", repository: "greeter")
                }
                if arguments.contains("--demo-diff-blur") {
                    demo.annotations = [
                        Annotation(
                            kind: .blur, start: CGPoint(x: 0.2, y: 0.5),
                            end: CGPoint(x: 0.6, y: 0.6))
                    ]
                }
                if arguments.contains("--demo-diff-comment") {
                    demo.annotations.append(
                        Annotation(
                            kind: .text, start: CGPoint(x: 0.5, y: 0.5),
                            end: CGPoint(x: 0.5, y: 0.5), text: "Trim first", thickness: 3.5,
                            lineAnchor: DiffLineAnchor(row: 4, side: .new)))
                }
                demo.showLineNumbers = true
                demo.cornerRadius = 16
                settings.config = demo
                EditorWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--demo-marks") {
                settings.config = Self.marksDemo(settings.config)
                EditorWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--demo-brand-kit-free") {
                let store = environment.brandKit
                store.isEnabled = true
                store.brandKit = BrandKit(
                    handle: "@vitrine", project: "demo", placement: .free,
                    freePosition: CGPoint(x: 0.72, y: 0.78))
            }
            if arguments.contains("--open-editor") {
                EditorWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--demo-stage-preview") {
                let editor = EditorWindowController.shared
                editor.show()
                didOpenWindow = true
                editor.session(for: .primary).stagePreview.present(
                    StagePreviewLook(
                        preset: .sunset, themes: environment.customThemes, keeping: nil))
            }
            if arguments.contains("--demo-destination"),
                ProcessInfo.processInfo.environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false
            {
                settings.selectPreset(.twitter)
            }
            if arguments.contains("--demo-presets"),
                ProcessInfo.processInfo.environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false
            {
                seedPresetStripDemo()
                didOpenWindow = true
            }
            if arguments.contains("--copy-preview-stays") {
                CopyPreviewController.shared.holdsUntilDismissed = true
            }
            // Renders without touching the clipboard, for screenshots of the preview.
            if arguments.contains("--demo-copy-preview"),
                let image = try? ExportManager.renderCGImageChecked(settings.exportConfig),
                let png = ExportManager.pngData(from: image)
            {
                CopyPreviewController.shared.holdsUntilDismissed = true
                CopyPreviewController.shared.present(
                    CopyPreview.Item(png: png) { EditorWindowController.shared.show() })
            }
            if arguments.contains("--open-command-palette") {
                // The editor reads this same argument in its own `.task` and opens the
                // palette when it appears — robust to the window's bring-up timing (a
                // one-shot notification posted here could arrive before the editor
                // subscribed, which flaked on the slow CI runner).
                EditorWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--demo-beautify-image") {
                // Load the app icon as a foreground image so the editor opens in image mode
                // (the "beautify any image" panel), for the image-panel UI smoke tests.
                if let data = NSApp.applicationIconImage.tiffRepresentation,
                    let reference = try? BackgroundImageStore.foregroundContainer.importImage(
                        data: data, preferredExtension: "tiff")
                {
                    settings.config.foregroundImage = reference
                }
                EditorWindowController.shared.show()
                didOpenWindow = true
            }
            // The recorder refuses a menu shortcut, so only an older stored one can clash.
            if arguments.contains("--demo-hotkey-conflict"),
                ProcessInfo.processInfo.environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false
            {
                KeyboardShortcuts.setShortcut(
                    .init(.s, modifiers: [.command, .shift]), for: .quickCapture)
            }
            if arguments.contains("--demo-recipe-gallery"),
                ProcessInfo.processInfo.environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false
            {
                RecipeGalleryModel.seedDemo(in: environment.workspaceRecipes)
                SettingsTab.library.select()
            }
            if arguments.contains("--open-settings") {
                SettingsWindowManager.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--open-recents") {
                RecentsGalleryWindowController.shared.show()
                didOpenWindow = true
            }
            // Needs `--demo-recents`: a board of the two newest captures with three scenes;
            // `--demo-presenter` also opens them in the presenter.
            if arguments.contains("--demo-comparison-scenes"),
                case let captures = Array(environment.recents.captures.prefix(2)),
                captures.count == 2
            {
                let controller = ComparisonBoardWindowController.shared
                if let draft = try? controller.makeDraft(captures: captures) {
                    Self.seedScenes(in: draft)
                    controller.show(draft: draft)
                    if arguments.contains("--demo-presenter"),
                        let slides = try? ComparisonBoardPresenter.slides(
                            for: draft, profile: settings.export.colorProfile)
                    {
                        ComparisonBoardPresenterWindowController.shared.show(slides: slides)
                    }
                    didOpenWindow = true
                }
            }
            if arguments.contains("--history-consent-demo"),
                ProcessInfo.processInfo.environment["VITRINE_USER_DEFAULTS_SUITE"]?.isEmpty == false
            {
                // Synthetic UI fixture only: never read or overwrite the real clipboard.
                settings.outputBehavior.autoCopy = false
                settings.outputBehavior.alsoSaveToFile = false
                Task { @MainActor [environment] in
                    _ = QuickCapture.capture(
                        settings: environment.appSettings, recents: environment.recents,
                        clipboard: { "gh" + "p_" + String(repeating: "x", count: 36) },
                        historyConsent: HistoryConsentPrompt.resolve)
                    RecentsGalleryWindowController.shared.show()
                }
                didOpenWindow = true
            }
            if arguments.contains("--open-social-card") {
                SocialCardWindowController.shared.show()
                didOpenWindow = true
            }
            if let index = arguments.firstIndex(of: "--open-card-url"),
                arguments.indices.contains(index + 1), let url = URL(string: arguments[index + 1]),
                let fill = try? CardTemplateLink.fill(from: url)
            {
                SocialCardWindowController.shared.openLink(fill)
                didOpenWindow = true
            }
            if arguments.contains("--open-web-snapshot") {
                WebSnapshotWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--demo-clipboard") {
                let pasteboard = MenuBarPanelState.demoPasteboard
                pasteboard.clearContents()
                pasteboard.setString(
                    """
                    export function useDebounce<T>(value: T, delay = 400): T {
                      const [debounced, set] = useState(value);
                      useEffect(() => {
                        const id = setTimeout(() => set(value), delay);
                        return () => clearTimeout(id);
                      }, [value, delay]);
                      return debounced;
                    }
                    """, forType: .string)
            }
            if arguments.contains("--open-menu-panel") {
                showMenuBarPanel()
                didOpenWindow = true
            }
            if arguments.contains("--show-about") {
                AboutPanel.present()
                didOpenWindow = true
            }
            if arguments.contains("--show-help") {
                HelpWindowController.shared.show()
                didOpenWindow = true
            }
            if arguments.contains("--show-welcome") {
                WelcomeWindowController.shared.show(settings: settings)
                didOpenWindow = true
            }
            if arguments.contains("--seen-old-version") {
                settings.hasSeenWelcome = true
                settings.lastSeenWhatsNewVersion = "0.0.1"
                WhatsNewWindowController.shared.presentIfNewVersion(settings: settings)
                didOpenWindow = true
            }

            // Open two independent editor windows so the multi-window UI smoke can
            // assert both exist and that closing one leaves the other.
            if arguments.contains("--open-second-editor") {
                EditorWindowController.shared.show()
                EditorWindowController.shared.openNewWindow()
                didOpenWindow = true
            }

            if arguments.contains("--memory-image-cycle") {
                let editor = EditorWindowController.shared
                editor.show()
                didOpenWindow = true
                guard
                    let iterations = configuredMemoryIterationCount(
                        default: MemoryImageCycleJourney.defaultIterationCount,
                        failureMarker: "VITRINE_MEMORY_IMAGE_CYCLE_FAILED")
                else { return didOpenWindow }
                startMemoryImageCycle(
                    settings: editor.session(for: .primary).settings,
                    iterations: iterations)
            } else if arguments.contains("--memory-window-churn") {
                let editor = EditorWindowController.shared
                editor.show()
                didOpenWindow = true
                guard
                    let iterations = configuredMemoryIterationCount(
                        default: MemoryWindowChurnJourney.defaultIterationCount,
                        failureMarker: "VITRINE_MEMORY_WINDOW_CHURN_FAILED")
                else { return didOpenWindow }
                startMemoryWindowChurn(editor: editor, iterations: iterations)
            } else if arguments.contains("--memory-web-snapshot-cycle") {
                #if VITRINE_GUI
                    guard
                        let iterations = configuredMemoryIterationCount(
                            default: MemoryWebSnapshotCycleJourney.defaultIterationCount,
                            failureMarker: "VITRINE_MEMORY_WEB_SNAPSHOT_CYCLE_FAILED")
                    else { return didOpenWindow }
                    startMemoryWebSnapshotCycle(iterations: iterations)
                #else
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_WEB_SNAPSHOT_CYCLE_FAILED unavailable\n".utf8))
                    NSApp.terminate(nil)
                #endif
            } else if arguments.contains("--memory-large-document-cycle") {
                let editor = EditorWindowController.shared
                editor.show()
                didOpenWindow = true
                guard
                    let iterations = configuredMemoryIterationCount(
                        default: MemoryLargeDocumentCycleJourney.defaultIterationCount,
                        failureMarker: "VITRINE_MEMORY_LARGE_DOCUMENT_CYCLE_FAILED")
                else { return didOpenWindow }
                startMemoryLargeDocumentCycle(
                    settings: editor.session(for: .primary).settings,
                    iterations: iterations)
            } else if arguments.contains("--snapshot-loop") {
                guard
                    let iterations = configuredMemoryIterationCount(
                        default: 14,
                        failureMarker: "VITRINE_MEMORY_EDITOR_SNAPSHOT_FAILED")
                else { return didOpenWindow }
                memoryJourneyTask = Task {
                    defer { NSApp.terminate(nil) }
                    do {
                        for tick in 0..<iterations {
                            try await Task.sleep(for: .milliseconds(1500))
                            guard Self.snapshotOpenWindows(tag: tick) != nil else {
                                throw MemoryLargeDocumentCycleJourney.JourneyError
                                    .snapshotCaptureFailed
                            }
                            try await MemoryJourneyProbe.record(
                                journey: "editor-snapshot", completedIteration: tick + 1)
                        }
                        FileHandle.standardOutput.write(
                            Data(
                                "VITRINE_MEMORY_EDITOR_SNAPSHOT_COMPLETE iterations=\(iterations)\n"
                                    .utf8))
                    } catch {
                        FileHandle.standardError.write(
                            Data("VITRINE_MEMORY_EDITOR_SNAPSHOT_FAILED \(error)\n".utf8))
                    }
                }
            }

            return didOpenWindow
        }

        private func configuredMemoryIterationCount(
            default defaultCount: Int,
            failureMarker: String
        ) -> Int? {
            do {
                return try MemoryJourneyProbe.configuredIterationCount(default: defaultCount)
            } catch {
                FileHandle.standardError.write(Data("\(failureMarker) invalid-iterations\n".utf8))
                NSApp.terminate(nil)
                return nil
            }
        }

        /// Starts the dedicated image-import/decode evidence journey. The temporary root is
        /// available only when the Debug isolation contract is active; this prevents a
        /// release or accidental manual launch from writing synthetic images into the user's
        /// real Application Support container.
        private func startMemoryImageCycle(settings: AppSettings, iterations: Int) {
            memoryJourneyTask?.cancel()
            guard let isolationRoot = BackgroundImageStore.debugIsolatedContainerRoot() else {
                FileHandle.standardError.write(
                    Data("VITRINE_MEMORY_IMAGE_CYCLE_FAILED missing-isolation\n".utf8))
                NSApp.terminate(nil)
                return
            }

            let store = BackgroundImageStore.foregroundContainer
            let journey = MemoryImageCycleJourney(
                settings: settings,
                store: store,
                capture: { tick in
                    guard let fingerprint = Self.snapshotOpenWindows(tag: tick) else {
                        throw MemoryImageCycleJourney.JourneyError.snapshotCaptureFailed
                    }
                    return fingerprint
                },
                observe: { completedIteration in
                    try await MemoryJourneyProbe.record(
                        journey: MemoryImageCycleJourney.journeyID,
                        completedIteration: completedIteration)
                })
            memoryJourneyTask = Task {
                defer { NSApp.terminate(nil) }
                do {
                    let result = try await journey.run(iterations: iterations)
                    // A success marker also certifies that synthetic image files were
                    // removed. Failed/cancelled journeys still clean up best-effort below.
                    try FileManager.default.removeItem(at: isolationRoot)
                    let line =
                        "\(MemoryImageCycleJourney.completionMarker) "
                        + "iterations=\(result.completedIterations) "
                        + "unique-references=\(result.uniqueReferences) "
                        + "unique-snapshots=\(result.uniqueSnapshots)\n"
                    FileHandle.standardOutput.write(Data(line.utf8))
                } catch is CancellationError {
                    try? FileManager.default.removeItem(at: isolationRoot)
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_IMAGE_CYCLE_FAILED cancelled\n".utf8))
                } catch {
                    try? FileManager.default.removeItem(at: isolationRoot)
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_IMAGE_CYCLE_FAILED \(error)\n".utf8))
                }
            }
        }

        /// Repeatedly opens, renders, and closes an additional editor through the normal
        /// controller and delegate paths while the primary editor remains alive.
        private func startMemoryWindowChurn(editor: EditorWindowController, iterations: Int) {
            memoryJourneyTask?.cancel()
            let journey = MemoryWindowChurnJourney(
                liveWindowCount: { editor.liveWindowCountForMemoryJourney },
                openWindow: { editor.openWindowForMemoryJourney() },
                capture: { identity, tick in
                    guard let window = editor.windowForMemoryJourney(at: identity),
                        let fingerprint = Self.snapshot(window: window, tag: tick)
                    else { throw MemoryWindowChurnJourney.JourneyError.windowDidNotOpen }
                    return fingerprint
                },
                closeWindow: { editor.closeWindowForMemoryJourney(at: $0) },
                observe: { completedIteration in
                    try await MemoryJourneyProbe.record(
                        journey: MemoryWindowChurnJourney.journeyID,
                        completedIteration: completedIteration)
                })
            memoryJourneyTask = Task {
                defer { NSApp.terminate(nil) }
                do {
                    let result = try await journey.run(iterations: iterations)
                    let line =
                        "\(MemoryWindowChurnJourney.completionMarker) "
                        + "iterations=\(result.completedIterations) "
                        + "snapshots=\(result.capturedSnapshots)\n"
                    FileHandle.standardOutput.write(Data(line.utf8))
                } catch is CancellationError {
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_WINDOW_CHURN_FAILED cancelled\n".utf8))
                } catch {
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_WINDOW_CHURN_FAILED \(error)\n".utf8))
                }
            }
        }

        #if VITRINE_GUI
            /// Loads and snapshots ten distinct local HTML documents. Each render constructs
            /// and releases a real non-persistent WebKit session through `WebSnapshotView`.
            private func startMemoryWebSnapshotCycle(iterations: Int) {
                memoryJourneyTask?.cancel()
                let journey = MemoryWebSnapshotCycleJourney(
                    render: { tick in
                        let html = """
                            <!doctype html><meta charset="utf-8">
                            <style>body{font:32px system-ui;padding:48px;background:hsl(\(tick * 31) 62% 42%);color:white}</style>
                            <main>Vitrine WebKit memory cycle \(tick)</main>
                            """
                        let image = try await WebSnapshotView().snapshot(
                            of: .init(
                                html: html,
                                viewport: CGSize(width: 640, height: 360),
                                scale: 1,
                                localBaseURL: nil))
                        guard let png = ExportManager.pngData(from: image) else {
                            throw RenderError.renderFailed
                        }
                        return png.sha256Hex
                    },
                    observe: { completedIteration in
                        try await MemoryJourneyProbe.record(
                            journey: MemoryWebSnapshotCycleJourney.journeyID,
                            completedIteration: completedIteration)
                    }
                )
                memoryJourneyTask = Task {
                    defer { NSApp.terminate(nil) }
                    do {
                        let result = try await journey.run(iterations: iterations)
                        let line =
                            "\(MemoryWebSnapshotCycleJourney.completionMarker) "
                            + "iterations=\(result.completedIterations) "
                            + "unique-snapshots=\(result.uniqueSnapshots)\n"
                        FileHandle.standardOutput.write(Data(line.utf8))
                    } catch is CancellationError {
                        FileHandle.standardError.write(
                            Data("VITRINE_MEMORY_WEB_SNAPSHOT_CYCLE_FAILED cancelled\n".utf8))
                    } catch {
                        FileHandle.standardError.write(
                            Data("VITRINE_MEMORY_WEB_SNAPSHOT_CYCLE_FAILED \(error)\n".utf8))
                    }
                }
            }
        #endif

        /// Publishes and tears down distinct sources above the interactive-highlighting
        /// ceiling through the real editor before each settled footprint sample.
        private func startMemoryLargeDocumentCycle(settings: AppSettings, iterations: Int) {
            memoryJourneyTask?.cancel()
            let journey = MemoryLargeDocumentCycleJourney(
                settings: settings,
                capture: { tick in
                    guard let fingerprint = Self.snapshotOpenWindows(tag: tick) else {
                        throw MemoryLargeDocumentCycleJourney.JourneyError.snapshotCaptureFailed
                    }
                    return fingerprint
                },
                observe: { completedIteration in
                    try await MemoryJourneyProbe.record(
                        journey: MemoryLargeDocumentCycleJourney.journeyID,
                        completedIteration: completedIteration)
                })
            memoryJourneyTask = Task {
                defer { NSApp.terminate(nil) }
                do {
                    let result = try await journey.run(iterations: iterations)
                    let line =
                        "\(MemoryLargeDocumentCycleJourney.completionMarker) "
                        + "iterations=\(result.completedIterations) "
                        + "unique-snapshots=\(result.uniqueSnapshots)\n"
                    FileHandle.standardOutput.write(Data(line.utf8))
                } catch is CancellationError {
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_LARGE_DOCUMENT_CYCLE_FAILED cancelled\n".utf8))
                } catch {
                    FileHandle.standardError.write(
                        Data("VITRINE_MEMORY_LARGE_DOCUMENT_CYCLE_FAILED \(error)\n".utf8))
                }
            }
        }

        /// Dev/CI helper: periodically snapshots every open window's content view via
        /// `cacheDisplay` (the app draws itself — no screen-recording permission needed),
        /// so a UI can be captured while it is being driven (e.g. by AppleScript).
        @discardableResult
        private static func snapshotOpenWindows(tag: Int) -> String? {
            let dir = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("vitrine-ui", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var snapshotFingerprints: [String] = []
            for window in NSApp.windows {
                if let fingerprint = snapshot(window: window, tag: tag, directory: dir) {
                    snapshotFingerprints.append(fingerprint)
                }
            }
            guard !snapshotFingerprints.isEmpty else { return nil }
            return snapshotFingerprints.sorted().joined(separator: ":")
        }

        /// Captures one exact window for the churn journey instead of accepting any other
        /// visible app window as evidence that the newly-created editor rendered.
        private static func snapshot(window: NSWindow, tag: Int) -> String? {
            let directory = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("vitrine-ui", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            return snapshot(window: window, tag: tag, directory: directory)
        }

        private static func snapshot(window: NSWindow, tag: Int, directory: URL) -> String? {
            guard window.isVisible, let view = window.contentView, view.bounds.width > 40,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let png = flattenedPNG(rep, over: window) else { return nil }
            let safe = (window.title.isEmpty ? "window" : window.title)
                .replacingOccurrences(of: " ", with: "-")
            try? png.write(to: directory.appendingPathComponent("ui-\(safe)-\(tag).png"))
            return png.sha256Hex
        }

        /// Flattens a `cacheDisplay` capture over the window's background color.
        ///
        /// Material chrome (the editor's preset strip and inspector) is composited by
        /// the window server, so a raw `cacheDisplay` bitmap leaves those regions
        /// semi-transparent — image viewers then show an alpha checkerboard that the
        /// live window never has. Filling the window background underneath (resolved
        /// in the window's own appearance) yields an opaque PNG matching the on-screen
        /// look, minus the blur — still without Screen Recording permission, which
        /// this helper deliberately avoids.
        private static func flattenedPNG(_ rep: NSBitmapImageRep, over window: NSWindow) -> Data? {
            guard
                let canvas = NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: rep.pixelsWide,
                    pixelsHigh: rep.pixelsHigh,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .calibratedRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 0),
                let graphics = NSGraphicsContext(bitmapImageRep: canvas)
            else { return nil }

            let pixelRect = NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            window.effectiveAppearance.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                pixelRect.fill()
                // Explicit source-over: `NSImageRep.draw(in:)` composites with .copy,
                // which would replace the just-filled background — alpha included —
                // and leave the capture translucent again.
                rep.draw(
                    in: pixelRect, from: .zero, operation: .sourceOver, fraction: 1,
                    respectFlipped: false, hints: nil)
            }
            graphics.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return canvas.representation(using: .png, properties: [:])
        }

        /// The `--demo-marks` capture: a magnifier, an elbow arrow and a curved arrow over
        /// sample code, for screenshots of the expressive marks.
        static func marksDemo(_ base: SnapshotConfig) -> SnapshotConfig {
            var demo = base
            demo.code = """
                import Foundation

                struct WeatherService {
                    let client: HTTPClient

                    func current(in city: City) async throws -> Reading {
                        let request = Request(path: "/now/\\(city.id)")
                        let data = try await client.send(request)
                        return try JSONDecoder().decode(Reading.self, from: data)
                    }
                }
                """
            demo.language = .swift
            demo.windowTitle = "WeatherService.swift"
            demo.showLineNumbers = true
            demo.cornerRadius = 16
            var lens = Annotation(
                kind: .rectangle, start: CGPoint(x: 0.352, y: 0.55),
                end: CGPoint(x: 0.482, y: 0.76),
                color: RGBAColor(red: 1, green: 1, blue: 1, opacity: 1), thickness: 3)
            lens.isMagnifier = true
            lens.lens = CGPoint(x: 0.86, y: 0.79)
            var elbow = Annotation(
                kind: .arrow, start: CGPoint(x: 0.035, y: 0.9), end: CGPoint(x: 0.3, y: 0.52))
            elbow.arrowStyle = .elbow
            let curved = Annotation(
                kind: .curvedArrow, start: CGPoint(x: 0.9, y: 0.2), end: CGPoint(x: 0.7, y: 0.4),
                color: RGBAColor(hex: "#FFD166") ?? .fallbackBlack)
            demo.annotations = [lens, elbow, curved]
            return demo
        }
    }

    /// Captures of every shape Recents hangs: a diff, a terminal run and a longer file.
    private enum DemoRecents {
        static func wall(before date: Date) -> [Capture] {
            [
                Capture(
                    code: """
                        @@ -1,4 +1,5 @@
                         func greet(_ name: String) -> String {
                        -    "Hello, " + name
                        +    let trimmed = name.trimmingCharacters(in: .whitespaces)
                        +    return "Hello, \\(trimmed)!"
                         }
                        """,
                    languageID: Language.diff.rawValue, themeID: Theme.oneDark.id, date: date),
                Capture(
                    code: """
                        \u{1B}[1;32m$\u{1B}[0m swift test
                        Test Suite 'ForecastClientTests' started
                        \u{1B}[32m✓\u{1B}[0m hourly decodes 24 hours (0.012s)
                        \u{1B}[32m✓\u{1B}[0m today returns the first hour (0.004s)
                        Executed 42 tests, with 0 failures in 1.831s
                        """,
                    languageID: Language.terminal.rawValue, themeID: Theme.tokyoNight.id,
                    date: date.addingTimeInterval(-3_600)),
                Capture(
                    code: """
                        import Foundation

                        struct ForecastClient {
                            let session: URLSession
                            let endpoint: URL

                            func hourly(for city: City) async throws -> [Hour] {
                                let url = endpoint.appending(path: city.id)
                                let (data, _) = try await session.data(from: url)
                                return try decoder.decode([Hour].self, from: data)
                            }

                            func today(for city: City) async throws -> Hour? {
                                try await hourly(for: city).first
                            }

                            private var decoder: JSONDecoder {
                                let decoder = JSONDecoder()
                                decoder.dateDecodingStrategy = .iso8601
                                return decoder
                            }
                        }
                        """,
                    languageID: Language.swift.rawValue, themeID: Theme.oneDark.id,
                    date: date.addingTimeInterval(-7_200)),
            ]
        }
    }

#else

    /// Release ships no launch hooks.
    ///
    /// Everything this type does is development and release-QA scaffolding: seeding demo
    /// content, forcing windows open past their gates, pinning appearance, and — the one
    /// that matters most — swapping in a fake Web Snapshot renderer. A signed, notarized
    /// build responded to all of it, because the only condition guarding it was
    /// `VITRINE_GUI`, which Release defines.
    ///
    /// Every consumer is a Debug build: the UI suite and the screenshot tour build Debug,
    /// `run-memory-smoke.py` defaults to Debug, and the release QA script passes no launch
    /// arguments at all. So Release gets this stub, and `handle` reporting `false` means
    /// the normal first-run surfaces present exactly as they would for any user.
    ///
    /// The declaration mirrors the Debug one member for member — same kind, same
    /// initializer including its defaulted panel route, same `handle` signature — so a
    /// call site that compiles in one configuration compiles in the other. `make
    /// build-release` runs on every pull request and would reject a call the stub cannot
    /// satisfy, but only once such a call exists; keeping the surfaces identical means one
    /// never can.
    final class AppLaunchArgumentHandler {
        let environment: AppEnvironment

        init(
            environment: AppEnvironment,
            showMenuBarPanel: @escaping () -> Void = {
                StatusItemController.shared.showPanelForAutomation()
            }
        ) {
            self.environment = environment
        }

        func handle(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool { false }
    }

#endif
