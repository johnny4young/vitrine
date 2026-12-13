import AppKit
import XCTest

/// The strict visual evidence tour: walks every user-facing surface and retains
/// window-cropped PNGs in the `.xcresult` bundle. When the sandbox permits it, the
/// same images are also written to `VITRINE_SCREENSHOT_DIR` (passed through
/// `TEST_RUNNER_VITRINE_SCREENSHOT_DIR`). Each test launches into an isolated defaults
/// suite, so the tour never touches real app state. Missing states, obscured app focus,
/// or empty capture frames fail the tour instead of producing incomplete evidence.
final class ScreenshotTourUITests: XCTestCase {
    /// Opt-in only (mirrors the golden/gallery recorders): the tour runs solely when
    /// `VITRINE_SCREENSHOT_DIR` is provided. `make test-visual` supplies it and verifies
    /// the complete attachment set; ordinary `make test-ui` runs skip this class.
    override func setUpWithError() throws {
        continueAfterFailure = false
        let screenshotDirectory =
            ProcessInfo.processInfo.environment["VITRINE_SCREENSHOT_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try XCTSkipIf(
            screenshotDirectory?.isEmpty != false,
            "Visual tour is opt-in: set TEST_RUNNER_VITRINE_SCREENSHOT_DIR")
    }

    // MARK: - Surfaces

    @MainActor
    func testWelcomeTour() throws {
        let app = launch(arguments: [])
        defer { app.terminate() }

        let window = element("welcome-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        save(window, as: "01-welcome", note: "Onboarding quick-start (first run)")

        // Inline sample-capture feedback state. NOTE: performs a real sample capture,
        // which places a PNG on the system clipboard.
        element("welcome-sample-capture-button", in: app).click()
        if element("welcome-sample-status", in: app).waitForExistence(timeout: 6) {
            save(
                window, as: "02-welcome-sample-status",
                note: "Onboarding after running the sample capture (inline status)")
        } else {
            miss("02-welcome-sample-status", reason: "sample status never appeared")
        }
    }

    @MainActor
    func testEditorTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.editorTour)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)

        let window = editor.window
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(editor.previewStage.waitForExistence(timeout: 5))
        save(
            window, as: "10-editor",
            note: "Editor: glass toolbar, code pane, ambient-light stage, inspector")

        let output = element("inspector-disclosure-output", in: app)
        if output.waitForExistence(timeout: 3) {
            output.click()
            _ = element("editor-destination-preset-picker", in: app).waitForExistence(timeout: 3)
            save(
                window, as: "11-editor-inspector-output",
                note: "Editor inspector with the Output disclosure open")
        } else {
            miss("11-editor-inspector-output", reason: "Output disclosure not found")
        }
    }

    @MainActor
    func testEditorEmptyStateTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.emptyEditorTour)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)

        let window = editor.window
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        save(
            window, as: "12-editor-empty-state",
            note: "Editor empty state (no code loaded)")
    }

    @MainActor
    func testCanvasModeTour() throws {
        let app = launch(arguments: [
            "--skip-onboarding", "--demo", "--open-editor", "--canvas-mode",
            "--open-canvas-pane", "background",
        ])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(element("canvas-dock", in: app).waitForExistence(timeout: 5))
        if element("inspector-background-gradient-preset", in: app).waitForExistence(timeout: 5) {
            save(
                window, as: "13-editor-canvas-mode-dock",
                note: "Canvas mode: columns hidden, dock with the Background section open")
        } else {
            miss("13-editor-canvas-mode-dock", reason: "the Background popover never opened")
        }
    }

    @MainActor
    func testSettingsTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.settingsTour)
        defer { app.terminate() }
        let settings = SettingsRobot(testCase: self, app: app)

        XCTAssertTrue(settings.generalPane.waitForExistence(timeout: 8))
        let panes: [(nav: String, identifier: String, slug: String)] = [
            ("settings-nav-general", "settings-general-pane", "20-settings-general"),
            ("settings-nav-style", "settings-style-pane", "21-settings-style"),
            ("settings-nav-brandKit", "settings-brandkit-pane", "21-settings-brand-kit"),
            ("settings-nav-library", "settings-library-pane", "22-settings-library"),
            ("settings-nav-output", "settings-output-pane", "23-settings-output"),
            ("settings-nav-input", "settings-input-pane", "24-settings-input"),
            ("settings-nav-about", "settings-about-pane", "25-settings-about"),
        ]
        let window = app.windows.firstMatch
        for pane in panes {
            settings.navigation(pane.nav).click()
            guard settings.pane(pane.identifier).waitForExistence(timeout: 4) else {
                miss(pane.slug, reason: "pane \(pane.identifier) did not appear")
                continue
            }
            save(window, as: pane.slug, note: "Settings pane: \(pane.identifier)")
        }

        // The custom-theme editor sheet hangs off the Library pane.
        element("settings-nav-library", in: app).click()
        _ = element("settings-library-pane", in: app).waitForExistence(timeout: 4)
        let newTheme = element("new-custom-theme-button", in: app)
        if newTheme.waitForExistence(timeout: 3) {
            newTheme.click()
            if element("custom-theme-name-field", in: app).waitForExistence(timeout: 4) {
                save(
                    window, as: "26-settings-custom-theme-editor",
                    note: "Custom theme editor sheet (Library pane)")
                app.typeKey(.escape, modifierFlags: [])
            } else {
                miss("26-settings-custom-theme-editor", reason: "theme editor never appeared")
            }
        } else {
            miss("26-settings-custom-theme-editor", reason: "new-custom-theme-button not found")
        }

        // Reset is the only action that clears every settings-backed catalog at
        // once. Keep its full warning visible in the visual evidence so copy and
        // destructive-action hierarchy changes are reviewable.
        element("settings-nav-general", in: app).click()
        let generalPane = element("settings-general-pane", in: app)
        _ = generalPane.waitForExistence(timeout: 4)
        let resetAll = element("reset-all-settings-button", in: app)
        if resetAll.waitForExistence(timeout: 3), !resetAll.isHittable { generalPane.swipeUp() }
        if resetAll.waitForExistence(timeout: 3), resetAll.isHittable {
            resetAll.click()
            let resetConfirmation = app.sheets.firstMatch.buttons["Reset"].firstMatch
            if resetConfirmation.waitForExistence(timeout: 3) {
                save(
                    window, as: "27-settings-reset-confirmation",
                    note: "Reset All confirmation naming every cleared user catalog")
                app.sheets.firstMatch.buttons["Cancel"].firstMatch.click()
            } else {
                miss("27-settings-reset-confirmation", reason: "confirmation did not appear")
            }
        } else {
            miss("27-settings-reset-confirmation", reason: "reset action was not hittable")
        }
    }

    @MainActor
    func testRecentsGalleryTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.emptyRecents)
        defer { app.terminate() }
        let recents = RecentsRobot(testCase: self, app: app)

        let window = recents.window
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(recents.gallery.waitForExistence(timeout: 3))
        save(
            window, as: "30-recents-gallery-empty",
            note: "Recents gallery (branded empty state — fresh defaults suite)")
    }

    @MainActor
    func testRecentsPresetRerenderTour() throws {
        let app = launch(
            arguments: VitrineLaunchArguments.populatedRecent)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let picker = element("recents-preset-picker", in: app)
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        save(
            window, as: "31-recents-gallery-populated",
            note: "Recents gallery with one locally rendered capture and preset action")

        if picker.isHittable {
            picker.click()
            let openGraph = app.menuItems["OpenGraph 1200×630"]
            if openGraph.waitForExistence(timeout: 3),
                let visibleMenu = app.menus.allElementsBoundByIndex.first(where: {
                    !$0.frame.isEmpty
                })
            {
                save(
                    visibleMenu, as: "32-recents-destination-presets",
                    note: "One-off destination preset picker for a recent capture")
                app.typeKey(.escape, modifierFlags: [])
            } else {
                miss("32-recents-destination-presets", reason: "preset menu did not open")
            }
        } else {
            miss("32-recents-destination-presets", reason: "preset picker was not hittable")
        }
    }

    @MainActor
    func testRecentsSearchAndActionsTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let search = element("recents-search-field", in: app)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.click()
        search.typeText("Rust")
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: "recents-card").count, 1)
        save(
            window, as: "33-recents-search-filtered",
            note: "Recents filtered locally by source, language, or theme")

        if waitForHittableElement("recents-preset-picker", in: app, timeout: 3) {
            let actions = element("recents-preset-picker", in: app)
            actions.click()
            if app.menuItems["Delete Capture"].waitForExistence(timeout: 3),
                let visibleMenu = app.menus.allElementsBoundByIndex.first(where: {
                    !$0.frame.isEmpty
                })
            {
                save(
                    visibleMenu, as: "34-recents-capture-actions",
                    note: "Destination presets and individual deletion for a recent capture")
                app.typeKey(.escape, modifierFlags: [])
            } else {
                miss("34-recents-capture-actions", reason: "capture actions menu did not open")
            }
        } else {
            miss("34-recents-capture-actions", reason: "capture actions menu was not hittable")
        }
    }

    @MainActor
    func testComparisonBoardTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let recentsWindow = element("recents-window", in: app)
        XCTAssertTrue(recentsWindow.waitForExistence(timeout: 8))
        let compare = element("recents-compare-button", in: app)
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.click()

        let cards = app.descendants(matching: .any).matching(identifier: "recents-card")
        XCTAssertEqual(cards.count, 3)
        hittableRecentCard(containing: "Go", in: app).click()
        hittableRecentCard(containing: "Rust", in: app).click()
        save(
            recentsWindow, as: "35-recents-comparison-selection",
            note: "Ordered, session-only selection of two captures in Recents")

        element("recents-create-comparison-button", in: app).click()
        let boardWindow = element("comparison-board-window", in: app)
        guard boardWindow.waitForExistence(timeout: 8) else {
            miss("36-comparison-board", reason: "comparison board did not open")
            return
        }
        let preview = element("comparison-board-preview-stage", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        preview.click()
        save(
            boardWindow, as: "36-comparison-board",
            note: "Comparison board with editable captions, layout, reorder, copy, save, and share")

        let caption = element("comparison-board-caption-0", in: app)
        guard caption.waitForExistence(timeout: 5) else {
            miss("36-comparison-board-inline-caption", reason: "caption target did not appear")
            return
        }
        caption.click()
        XCTAssertTrue(
            element("comparison-board-inline-label-0", in: app).waitForExistence(timeout: 3))
        save(
            boardWindow, as: "36-comparison-board-inline-caption",
            note: "A caption being edited where it is drawn on the board")
    }

    @MainActor
    func testEditorSurpriseStyleTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--demo", "--open-editor"])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let stageMatches = app.descendants(matching: .any).matching(
            identifier: "editor-preview-stage")
        XCTAssertTrue(stageMatches.firstMatch.waitForExistence(timeout: 5))
        let stage = try XCTUnwrap(
            stageMatches.allElementsBoundByIndex.max {
                $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
            })
        app.activate()
        window.click()
        save(
            stage, as: "35-editor-before-surprise",
            note: "Editor before applying a curated style")
        XCTAssertTrue(waitForHittableElement("editor-style-preset-picker", in: app, timeout: 5))
        element("editor-style-preset-picker", in: app).click()
        chooseMenuItem("Surprise Me", in: app)
        let dracula = app.buttons["Dracula"].firstMatch
        XCTAssertTrue(dracula.waitForExistence(timeout: 3))
        let deadline = Date().addingTimeInterval(3)
        while !dracula.isSelected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(dracula.isSelected)
        app.activate()
        window.click()
        save(
            stage, as: "36-editor-surprise-style-applied",
            note: "Editor after applying the curated Sunset style without changing code")
    }

    @MainActor
    func testStickerToolTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--demo", "--open-editor"])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        revealToolbarAction(
            "annotation-tool-sticker", from: "annotation-tool-picker", in: app
        ).click()
        let swatch = element("annotation-sticker-swatch", in: app)
        XCTAssertTrue(swatch.waitForExistence(timeout: 3))
        save(
            window, as: "56-editor-sticker-tool-active",
            note: "Sticker tool active: glyph swatch + size slider, no color swatch")

        if swatch.isHittable {
            swatch.click()
            save(
                window, as: "57-editor-sticker-picker-open",
                note: "Curated sticker picker popover (👀 🔥 ✅ …)")
            app.typeKey(.escape, modifierFlags: [])
        } else {
            miss("57-editor-sticker-picker-open", reason: "sticker swatch was not hittable")
        }
    }

    @MainActor
    func testSafeAreaGuidesTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--demo", "--open-editor"])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        app.activate()
        window.click()
        // Open the Output disclosure, pick a fixed-size destination, flip the guides on.
        revealInspectorControl("inspector-disclosure-output", in: app)
        element("inspector-disclosure-output", in: app).click()
        let toggle = element("inspector-safe-area-toggle", in: app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        revealInspectorControl("inspector-safe-area-toggle", in: app)
        toggle.click()
        assertToggleIsOn(toggle, named: "Safe-area guides")
        save(
            window, as: "58-editor-safe-area-guides",
            note: "Safe-area guide toggle on: budget chip over the preview")
        toggle.click()  // leave the isolated defaults as found
    }

    @MainActor
    func testHTMLPrettyPrintTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--demo-html-format", "--open-editor"])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittableElement("format-button", in: app, timeout: 5))
        element("format-button", in: app).click()

        let editor = element("code-editor-text-view", in: app)
        let deadline = Date().addingTimeInterval(3)
        while !(editor.value as? String ?? "").contains("\n  <h1>"), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue((editor.value as? String ?? "").contains("\n  <h1>"))
        save(
            window, as: "59-editor-html-pretty-print",
            note: "Format Code expanded compact HTML into a readable element hierarchy")
    }

    @MainActor
    func testSQLPrettyPrintTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--demo-sql-format", "--open-editor"])
        defer { app.terminate() }

        let window = element("editor-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(waitForHittableElement("format-button", in: app, timeout: 5))
        element("format-button", in: app).click()

        let editor = element("code-editor-text-view", in: app)
        let deadline = Date().addingTimeInterval(3)
        while !(editor.value as? String ?? "").contains("\nLEFT JOIN orders"), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertTrue((editor.value as? String ?? "").contains("\nLEFT JOIN orders"))
        save(
            window, as: "60-editor-sql-pretty-print",
            note: "Format Code expanded compact SQL into select, join, and predicate lines")
    }

    @MainActor
    func testPinnedRecentsTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(element("recents-pinned-badge", in: app).waitForExistence(timeout: 5))
        save(
            window, as: "37-recents-pinned",
            note: "Pinned capture leading the local Recents gallery")

        let actions = app.descendants(matching: .any).matching(
            identifier: "recents-preset-picker"
        ).element(boundBy: 0)
        XCTAssertTrue(actions.waitForExistence(timeout: 3))
        XCTAssertTrue(actions.isHittable)
        actions.click()
        if app.menuItems["Unpin Capture"].waitForExistence(timeout: 3),
            let visibleMenu = app.menus.allElementsBoundByIndex.first(where: {
                !$0.frame.isEmpty
            })
        {
            save(
                visibleMenu, as: "38-recents-pinned-actions",
                note: "Pinned capture actions with a reversible Unpin command")
            app.typeKey(.escape, modifierFlags: [])
        } else {
            miss("38-recents-pinned-actions", reason: "pinned actions menu did not open")
        }
    }

    @MainActor
    func testPinnedRecentsFilterTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let pinnedFilter = element("recents-pinned-filter", in: app)
        XCTAssertTrue(pinnedFilter.waitForExistence(timeout: 5))
        XCTAssertTrue(pinnedFilter.isHittable)
        pinnedFilter.click()

        let cards = app.descendants(matching: .any).matching(identifier: "recents-card")
        let deadline = Date().addingTimeInterval(3)
        while cards.count != 1, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertEqual(cards.count, 1)
        save(
            window, as: "53-recents-pinned-filter",
            note: "Recents gallery filtered to the locally pinned captures")
    }

    @MainActor
    func testRecentSourceCopyActionTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.populatedRecent)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        app.activate()
        let actions = element("recents-preset-picker", in: app)
        XCTAssertTrue(actions.waitForExistence(timeout: 3))
        XCTAssertTrue(actions.isHittable)
        actions.click()

        let copySource = app.menuItems["Copy Source"]
        if copySource.waitForExistence(timeout: 3) {
            copySource.hover()
            if let visibleMenu = app.menus.allElementsBoundByIndex.first(where: {
                !$0.frame.isEmpty
            }) {
                save(
                    visibleMenu, as: "54-recents-copy-source-action",
                    note: "Copy Source highlighted immediately before exercising the action")
            } else {
                miss(
                    "54-recents-copy-source-action",
                    reason: "source-copy action menu had no visible accessibility frame")
            }

            chooseMenuItem(copySource)
            let feedback = element("capture-hud", in: app)
            if !feedback.waitForExistence(timeout: 3) {
                miss("54-recents-copy-source-action", reason: "source-copy feedback did not appear")
            }
        } else {
            miss("54-recents-copy-source-action", reason: "source-copy action menu did not open")
        }
    }

    @MainActor
    func testClearUnpinnedRecentsTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        let manage = element("recents-clear-button", in: app)
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        XCTAssertTrue(manage.isHittable)
        manage.click()

        // The item disappears as it presents the confirmation dialog, so click its center.
        chooseMenuItem("Clear Unpinned", in: app, clickingCenter: true)
        let confirmation = app.sheets.firstMatch.buttons["Clear Unpinned"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        save(
            window, as: "56-recents-clear-unpinned-confirmation",
            note: "Safe Recents cleanup confirmation that explicitly preserves pinned captures")
    }

    @MainActor
    func testRecentsSortTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }

        let window = element("recents-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        assertHittable(
            "recents-sort-picker", in: app,
            "Recents should expose its sort picker", timeout: 5)
        let sort = hittableElement("recents-sort-picker", in: app)
        sort.click()

        let oldestFirst = app.menuItems["Oldest First"]
        XCTAssertTrue(oldestFirst.waitForExistence(timeout: 3))
        if let visibleMenu = app.menus.allElementsBoundByIndex.first(where: { !$0.frame.isEmpty }) {
            save(
                visibleMenu, as: "57-recents-sort-options",
                note: "Local Recents ordering choices with newest first selected")
        }
        chooseMenuItem(oldestFirst)

        let cards = app.descendants(matching: .any).matching(identifier: "recents-card")
        let deadline = Date().addingTimeInterval(3)
        while !cards.element(boundBy: 1).label.contains("Python"), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Go"))
        XCTAssertTrue(cards.element(boundBy: 1).label.contains("Python"))
        save(
            window, as: "58-recents-oldest-first",
            note: "Recents sorted oldest-first within pinned and unpinned groups")
    }

    @MainActor
    func testHelpTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--show-help"])
        defer { app.terminate() }

        let window = element("help-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(element("help-view", in: app).waitForExistence(timeout: 3))
        save(window, as: "40-help", note: "In-app Help window (offline topics)")
    }

    @MainActor
    func testWhatsNewTour() throws {
        let app = launch(arguments: ["--seen-old-version"])
        defer { app.terminate() }

        let window = element("whats-new-window", in: app)
        XCTAssertTrue(window.waitForExistence(timeout: 8))
        XCTAssertTrue(element("whats-new-highlights", in: app).waitForExistence(timeout: 3))
        save(window, as: "41-whats-new", note: "What's New release-notes window")
    }

    @MainActor
    func testMainMenuTour() throws {
        // `--standard-activation` runs the app as a regular (non-accessory) app for
        // this tour only: an LSUIElement app's menu-bar items never realize under
        // synthetic activation, so the menus cannot otherwise be opened or shot.
        let app = launch(
            arguments: ["--skip-onboarding", "--demo", "--open-editor", "--standard-activation"])
        defer { app.terminate() }

        let editor = element("editor-window", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        makeFrontmostForMenuBarAccess(app, clicking: editor)
        let menuBar = app.menuBars.firstMatch
        XCTAssertTrue(menuBar.waitForExistence(timeout: 5))

        for (title, slug) in [
            ("Vitrine", "60-mainmenu-app"),
            ("File", "61-mainmenu-file"),
            ("Edit", "62-mainmenu-edit"),
            ("View", "63-mainmenu-view"),
            ("Window", "64-mainmenu-window"),
            ("Help", "65-mainmenu-help"),
        ] {
            let item = menuBar.menuBarItems[title]
            guard item.exists, item.isHittable else {
                miss(slug, reason: "menu-bar item \(title) not found or not hittable")
                continue
            }
            item.click()
            let menu = item.menus.firstMatch
            if menu.waitForExistence(timeout: 3) {
                save(menu, as: slug, note: "Main menu: \(title)")
            } else {
                miss(slug, reason: "menu \(title) did not open")
            }
            app.typeKey(.escape, modifierFlags: [])
        }
    }

    @MainActor
    func testMenuBarPanelTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.menuBar)
        defer { app.terminate() }

        let panel = openMenuBarPanel(in: app)
        if panel.exists {
            save(panel, as: "50-menubar-panel", note: "Menu-bar panel (.window)")

            let presetPicker = element("menu-capture-preset-picker", in: app)
            if presetPicker.isHittable {
                presetPicker.click()
                let openGraph = app.menuItems["OpenGraph 1200×630"]
                if openGraph.waitForExistence(timeout: 3) {
                    if let visibleMenu = app.menus.allElementsBoundByIndex.first(where: {
                        !$0.frame.isEmpty
                    }) {
                        save(
                            visibleMenu, as: "51-menubar-destination-presets",
                            note: "Menu-bar one-off destination preset picker")
                    } else {
                        miss(
                            "51-menubar-destination-presets",
                            reason: "preset menu had no visible accessibility frame")
                    }
                    app.typeKey(.escape, modifierFlags: [])
                } else {
                    miss("51-menubar-destination-presets", reason: "preset menu did not open")
                }
            } else {
                miss("51-menubar-destination-presets", reason: "preset picker was not hittable")
            }
        } else {
            miss("50-menubar-panel", reason: "status panel did not open")
        }

        // The standard About panel, branded with the Settings About pane's identity copy.
        let about = app.buttons["command-about"]
        if about.waitForExistence(timeout: 3) {
            about.click()
            let aboutWindow = app.dialogs.firstMatch
            if aboutWindow.waitForExistence(timeout: 4) {
                save(aboutWindow, as: "53-about-panel", note: "Standard About panel")
            } else {
                miss("53-about-panel", reason: "About panel did not appear")
            }
        } else {
            miss("53-about-panel", reason: "About command not reachable from status panel")
        }
    }

    @MainActor
    func testMenuBarSurpriseStyleTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.menuBar)
        defer { app.terminate() }

        let panel = openMenuBarPanel(in: app)
        guard panel.exists else {
            miss("52-menubar-surprise-style", reason: "status panel did not open")
            return
        }
        let surprise = element("menu-surprise-style-button", in: app)
        guard surprise.waitForExistence(timeout: 3), surprise.isHittable else {
            miss("52-menubar-surprise-style", reason: "curated style action was not hittable")
            return
        }
        surprise.click()
        let dracula = app.buttons["Dracula"].firstMatch
        let deadline = Date().addingTimeInterval(3)
        while !dracula.isSelected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(dracula.isSelected)
        save(
            panel, as: "52-menubar-surprise-style",
            note: "Menu-bar curated style action with the applied theme selected")
    }

    @MainActor
    func testMenuBarRecentSourceActionsTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.menuBarRecents)
        defer { app.terminate() }

        let panel = openMenuBarPanel(in: app)
        guard panel.exists else {
            miss("55-menubar-recent-copy-actions", reason: "status panel did not open")
            return
        }
        guard element("menu-recent-copy-source", in: app).waitForExistence(timeout: 3) else {
            miss("55-menubar-recent-copy-actions", reason: "source-copy action is missing")
            return
        }
        save(
            panel, as: "55-menubar-recent-copy-actions",
            note: "Menu-bar Recents rows with visible image and original-source copy actions")
    }

    @MainActor
    func testWebSnapshotTour() throws {
        let app = launch(arguments: VitrineLaunchArguments.webSnapshot)
        defer { app.terminate() }
        let web = WebSnapshotRobot(testCase: self, app: app)

        XCTAssertTrue(web.inspector.waitForExistence(timeout: 8))
        let window = app.windows.firstMatch
        // Builds without URL capture open on HTML, so pick the URL source explicitly.
        if web.urlMode.waitForExistence(timeout: 3) { web.urlMode.click() }
        save(
            window, as: "60-web-snapshot",
            note: "Web Snapshot: source picker, viewport chips, branded empty stage")

        // HTML mode swaps the input field and the empty-state copy.
        let html = web.htmlMode
        if html.waitForExistence(timeout: 3) {
            html.click()
            save(
                window, as: "61-web-snapshot-html",
                note: "Web Snapshot HTML mode (code field + branded empty state)")
        } else {
            miss("61-web-snapshot-html", reason: "HTML segment not found")
        }

        // URL capture options fold into a disclosure; HTML mode has none, so return to URL.
        if web.urlMode.waitForExistence(timeout: 3) { web.urlMode.click() }
        let advanced = element("web-advanced-disclosure", in: app)
        if advanced.waitForExistence(timeout: 3) {
            advanced.click()
            save(
                window, as: "62-web-snapshot-advanced",
                note: "Web Snapshot inspector with the Capture options disclosure open")
        } else {
            miss("62-web-snapshot-advanced", reason: "advanced disclosure not found")
        }
    }

    @MainActor
    func testSocialCardTour() throws {
        let app = launch(arguments: ["--skip-onboarding", "--open-social-card"])
        defer { app.terminate() }

        XCTAssertTrue(element("social-card-inspector", in: app).waitForExistence(timeout: 8))
        let window = app.windows.firstMatch
        save(
            window, as: "63-social-card",
            note: "Social Card: template, content, code, footer, theme; advanced collapsed")

        // Typography and Background fold into disclosures so the panel leads with content.
        let typography = element("social-card-typography-disclosure", in: app)
        if typography.waitForExistence(timeout: 3) {
            typography.click()
            save(
                window, as: "64-social-card-typography",
                note: "Social Card with the Typography disclosure open")
        } else {
            miss("64-social-card-typography", reason: "typography disclosure not found")
        }
    }

    /// Review-only evidence of the confidential-clipboard setting in both appearances.
    /// It stays out of the strict manifest; ci.yml exports it by name.
    @MainActor
    func testClipboardPrivacyTour() throws {
        for appearance in ["light", "dark"] {
            let app = launch(
                arguments: VitrineLaunchArguments.settingsTour + ["--appearance-\(appearance)"])
            defer { app.terminate() }
            XCTAssertTrue(element("settings-general-pane", in: app).waitForExistence(timeout: 8))
            element("settings-nav-output", in: app).click()
            let pane = element("settings-output-pane", in: app)
            XCTAssertTrue(pane.waitForExistence(timeout: 4))
            let toggle = element("conceal-clipboard-toggle", in: app)
            XCTAssertTrue(toggle.waitForExistence(timeout: 3))
            XCTAssertEqual(toggle.value as? Int, 0, "Clipboard privacy must be opt-in")
            attach(pane, as: "confidential-clipboard-en-\(appearance)")
            app.terminate()
        }
    }

    /// Review-only evidence of the stage caption: both appearances, Spanish, and the
    /// minimum and a wider window. It stays out of the manifest.
    @MainActor
    func testStageCaptionTour() throws {
        let variants:
            [(slug: String, appearance: String, locale: VitrineLocaleOverride, viewport: String)] =
                [
                    ("stage-caption-dark", "dark", .english, "1180x760"),
                    ("stage-caption-light", "light", .english, "1180x760"),
                    ("stage-caption-es", "dark", .spanish, "1180x760"),
                    ("stage-caption-min", "dark", .english, "minimum"),
                    ("stage-caption-mid", "dark", .english, "1060x700"),
                    ("stage-caption-es-mid", "dark", .spanish, "1060x700"),
                    ("stage-caption-wide", "dark", .english, "1420x900"),
                    ("stage-caption-wide-light", "light", .english, "1420x900"),
                ]
        for variant in variants {
            let app = VitrineAppRobot(testCase: self, suitePrefix: "VitrineScreenshotTour").launch(
                arguments: VitrineLaunchArguments.editorTour + [
                    "--appearance-\(variant.appearance)"
                ],
                locale: variant.locale,
                environment: ["VITRINE_UI_TEST_EDITOR_VIEWPORT": variant.viewport],
                requireForeground: true)
            defer { app.terminate() }
            XCTAssertTrue(element("editor-caption-secrets", in: app).waitForExistence(timeout: 8))
            attach(EditorRobot(testCase: self, app: app).window, as: variant.slug)
        }
    }

    @MainActor
    private func attach(_ element: XCUIElement, as slug: String) {
        guard assertVitrineIsFrontmost(for: slug) else { return }
        if !waitUntilStill(element, timeout: 2) { log("\(slug) — captured while still moving") }
        let attachment = XCTAttachment(screenshot: element.screenshot())
        attachment.name = slug
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Harness

    @MainActor
    private func launch(arguments: [String]) -> XCUIApplication {
        VitrineAppRobot(testCase: self, suitePrefix: "VitrineScreenshotTour").launch(
            arguments: arguments, requireForeground: true)
    }

    private var outputDirectory: URL {
        let path =
            ProcessInfo.processInfo.environment["VITRINE_SCREENSHOT_DIR"]
            ?? NSTemporaryDirectory().appending("vitrine-ui-screenshots")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    @MainActor
    private func save(
        _ element: XCUIElement, as slug: String, note: String,
        settleTimeout: TimeInterval = 2.0
    ) {
        guard assertVitrineIsFrontmost(for: slug) else { return }
        guard element.exists else {
            XCTFail("Required screenshot \(slug) has no accessibility element to capture")
            return
        }
        let frame = element.frame
        guard frame.width >= 64, frame.height >= 64 else {
            XCTFail("Required screenshot \(slug) has an invalid capture frame: \(frame)")
            return
        }
        if !waitUntilStill(element, timeout: settleTimeout) {
            log("\(slug) — captured while still moving after \(settleTimeout)s")
        }

        let screenshot = element.screenshot()
        persist(screenshot, as: slug, note: note)
    }

    /// Waits until `element` stops changing on screen, so a capture lands on a finished
    /// surface rather than mid-transition.
    ///
    /// Every capture used to follow a hand-tuned sleep, which is too long once the surface
    /// is already still and too short when a slower machine is still animating. The tour's
    /// product is the image, so the property worth waiting on is that the pixels stopped
    /// moving. Two consecutive screenshots are compared as coarse grayscale fingerprints.
    /// If the surface never settles — an ambient animation, a blinking element larger than
    /// the tolerance — the capture still happens once the budget runs out and the manifest
    /// records it, because evidence of a moving surface beats no evidence at all.
    @MainActor
    private func waitUntilStill(
        _ element: XCUIElement, timeout: TimeInterval, poll: TimeInterval = 0.12
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var previous = fingerprint(of: element)
        repeat {
            Thread.sleep(forTimeInterval: poll)
            let current = fingerprint(of: element)
            defer { previous = current }
            if let previous, let current, Self.isStill(previous, current) { return true }
        } while Date() < deadline
        return false
    }

    /// A coarse grayscale thumbnail of `element`, the unit the stillness check compares.
    /// Small enough that antialiasing and a caret cannot dominate a cell, large enough that
    /// a sheet or menu moving across the surface does.
    @MainActor
    private func fingerprint(of element: XCUIElement) -> [UInt8]? {
        guard element.exists else { return nil }
        let image = element.screenshot().image
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let width = 64
        let height = 40
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard
                let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// Whether two fingerprints show the same surface at rest.
    ///
    /// The average cell may drift by less than one step out of 255 and no single cell by
    /// more than a tenth of the range: a blinking caret moves one cell by a few steps, a
    /// transition moves many cells by far more.
    private static func isStill(_ before: [UInt8], _ after: [UInt8]) -> Bool {
        guard before.count == after.count, !before.isEmpty else { return false }
        var total = 0
        var peak = 0
        for (left, right) in zip(before, after) {
            let delta = abs(Int(left) - Int(right))
            total += delta
            peak = max(peak, delta)
        }
        return Double(total) / Double(before.count) < 1.0 && peak <= 24
    }

    @MainActor
    private func persist(_ screenshot: XCUIScreenshot, as slug: String, note: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = slug
        attachment.lifetime = .keepAlways
        add(attachment)

        let directory = outputDirectory
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("\(slug).png")
            try screenshot.pngRepresentation.write(to: file)
            log("\(slug).png — \(note)")
        } catch {
            log("\(slug) (attachment only — disk write failed: \(error.localizedDescription))")
        }
    }

    private func miss(_ slug: String, reason: String) {
        log("MISS \(slug) — \(reason)")
        XCTFail("Required screenshot \(slug) was not captured: \(reason)")
    }

    @MainActor
    private func assertVitrineIsFrontmost(for slug: String) -> Bool {
        let expectedBundleIdentifier = "com.johnny4young.vitrine"
        let deadline = Date().addingTimeInterval(2)
        var observedBundleIdentifier: String?
        repeat {
            observedBundleIdentifier =
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            if observedBundleIdentifier == expectedBundleIdentifier { return true }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline

        XCTFail(
            "Refusing contaminated screenshot \(slug): frontmost application is "
                + "\(observedBundleIdentifier ?? "unknown"), not \(expectedBundleIdentifier)")
        return false
    }

    @MainActor
    private func hittableRecentCard(
        containing labelFragment: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 3
    ) -> XCUIElement {
        let query = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier == %@ AND label CONTAINS[c] %@",
                "recents-card", labelFragment))
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let card = query.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                return card
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline

        XCTFail("Recent card containing \(labelFragment) did not become hittable")
        return query.firstMatch
    }

    @MainActor
    private func revealInspectorControl(_ identifier: String, in app: XCUIApplication) {
        revealInInspector(identifier, in: app)
        assertHittable(
            identifier, in: app,
            "Inspector control \(identifier) is not reachable after scrolling")
    }

    @MainActor
    private func assertToggleIsOn(_ toggle: XCUIElement, named name: String) {
        let value = toggle.value
        let numericValue = (value as? NSNumber)?.boolValue
        let stringValue = (value as? String)?.lowercased()
        let stringIsOn = stringValue.map { ["1", "on", "true"].contains($0) } ?? false
        XCTAssertTrue(
            numericValue == true || stringIsOn,
            "\(name) did not turn on (accessibility value: \(value ?? "nil"))")
    }

    /// Records one tour line in the run log and, where the sandbox allows writing, in the
    /// manifest beside the PNGs. CI keeps the job log but not that directory, so anything
    /// worth noticing later — a missing state, a surface still moving when its budget ran
    /// out — has to reach standard output to be visible there at all.
    private func log(_ line: String) {
        print("TOUR \(line)")
        let manifest = outputDirectory.appendingPathComponent("manifest.txt")
        let entry = line + "\n"
        if let handle = try? FileHandle(forWritingTo: manifest) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(entry.utf8))
        } else {
            try? FileManager.default.createDirectory(
                at: outputDirectory, withIntermediateDirectories: true)
            try? entry.write(to: manifest, atomically: true, encoding: .utf8)
        }
    }
}
