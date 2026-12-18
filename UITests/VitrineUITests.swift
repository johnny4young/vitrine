import AppKit
import ImageIO
import XCTest

final class VitrineUITests: XCTestCase {
    @MainActor
    func testVisualChromeFitsCompactAndDesktopEditors() throws {
        continueAfterFailure = false
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame.size
        try XCTSkipUnless(
            visible.width >= 960 && visible.height >= 600,
            "The primary display cannot hold the 960×600 editor viewport")
        // Appearance never changes geometry, so each size runs in one appearance. Launch at
        // each frame through the Debug-only hook rather than pointer drags at a display edge.
        for (size, dark) in [
            (CGSize(width: 960, height: 600), false),
            (CGSize(width: min(1280, visible.width), height: min(800, visible.height)), true),
        ] {
            // End each cohort before launching the next one. A defer in
            // this loop's outer scope leaves previous app windows alive.
            do {
                let app = launch(
                    arguments: VitrineLaunchArguments.editor + [
                        dark ? "--appearance-dark" : "--appearance-light"
                    ],
                    environment: [
                        "VITRINE_UI_TEST_EDITOR_VIEWPORT": "\(Int(size.width))x\(Int(size.height))"
                    ])
                defer { app.terminate() }
                let resizedWindow = element("editor-window", in: app)
                assertExists(resizedWindow, in: app, timeout: 8)
                XCTAssertEqual(resizedWindow.frame.width, size.width, accuracy: 2)
                XCTAssertEqual(resizedWindow.frame.height, size.height, accuracy: 2)
                // Accessory apps can lose the foreground to another process
                // between launches. Activate and click the editor before
                // checking real pointer reachability.
                app.activate()
                resizedWindow.click()
                let bounds = resizedWindow.frame.insetBy(dx: -1, dy: -1)
                for identifier in ["editor-toolbar", "editor-preview-stage", "editor-inspector"] {
                    // SwiftUI repeats a container identifier on its leaves; the first
                    // match is the container itself, so one frame read covers them.
                    let container = app.descendants(matching: .any)
                        .matching(identifier: identifier).firstMatch
                    assertExists(container, in: app, timeout: 3)
                    let frame = container.frame
                    XCTAssertTrue(
                        bounds.contains(frame),
                        "\(identifier) frame=\(frame) bounds=\(bounds) size=\(size)")
                }
                app.activate()
                assertHittable(
                    "copy-button", in: app, "The primary action must remain reachable")
                // XCUIElement screenshots read composited screen pixels;
                // another desktop app can cover this accessory window
                // after the hit test even while the AX frame is correct.
                app.activate()
                let attachment = XCTAttachment(screenshot: resizedWindow.screenshot())
                attachment.name =
                    "chrome-en-\(dark ? "dark" : "light")-\(Int(size.width))x\(Int(size.height))"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testPaletteExposesSelectedResultAndKeepsSearchEditable() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: ["--open-command-palette"])
        defer { app.terminate() }
        let field = element("command-palette-field", in: app)
        assertExists(field, in: app, timeout: 8)
        field.typeText("theme")
        let themes = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "command-palette-command-theme."))
        assertExists(themes.element(boundBy: 1), in: app, timeout: 3)
        let first = themes.element(boundBy: 0)
        let second = themes.element(boundBy: 1)
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertFalse(first.isSelected)
        app.typeKey(.upArrow, modifierFlags: [])
        XCTAssertTrue(first.wait(for: \.isSelected, toEqual: true, timeout: 3))
        // Send typing to the current responder, without clicking the search field again.
        app.typeText(" zzzz")
        assertExists(app.staticTexts["No matching commands"], in: app, timeout: 3)
        for _ in 0..<5 { app.typeKey(.delete, modifierFlags: []) }
        app.typeText(" dracula")
        let result = element("command-palette-command-theme.dracula", in: app)
        assertExists(result, in: app, timeout: 3)
        XCTAssertTrue(result.wait(for: \.isSelected, toEqual: true, timeout: 3))
        // Return runs the selected command and dismisses the palette.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(element("command-palette", in: app).waitForNonExistence(timeout: 3))
    }

    #if !VITRINE_DIRECT_DOWNLOAD
        @MainActor
        func testStorePaywallLoadsLocalizedPriceRetriesAndRestoresWithoutAnAccount() {
            continueAfterFailure = false
            let app = launch(
                arguments: VitrineLaunchArguments.settings,
                environment: ["VITRINE_MANAGED_STORE_UI_TEST": "price-retry"])
            defer { app.terminate() }
            assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
            element("settings-nav-brandKit", in: app).click()
            assertHittable(
                "brand-kit-restore-button", in: app, "The locked pane should offer Restore")
            app.buttons["Unlock Vitrine PRO"].click()
            assertExists(element("pro-price-unavailable", in: app), in: app, timeout: 5)
            XCTAssertFalse(element("pro-buy-button", in: app).isEnabled)
            XCTAssertTrue(element("pro-restore-button", in: app).isEnabled)
            element("pro-price-retry", in: app).click()
            let price = app.staticTexts["pro-display-price"]
            assertExists(price, in: app, timeout: 5)
            XCTAssertEqual(
                price.value as? String ?? price.label, "12,34 €",
                "Storefront text must be displayed verbatim")
            XCTAssertTrue(element("pro-buy-button", in: app).isEnabled)
            element("pro-restore-button", in: app).click()
            XCTAssertTrue(element("pro-paywall-sheet", in: app).waitForNonExistence(timeout: 5))
            assertExists(element("settings-brand-kit-controls", in: app), in: app)
        }
    #endif

    /// One more toolbar control past the condensed width silently collapses the tool row
    /// into a menu at the size new windows open at.
    @MainActor
    func testDefaultWindowKeepsTheWholeToolRow() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            NSScreen.screens.contains {
                $0.visibleFrame.width >= 1180 && $0.visibleFrame.height >= 680
            },
            "No display fits the default editor window")
        let app = launch(
            arguments: VitrineLaunchArguments.editor,
            environment: ["VITRINE_UI_TEST_EDITOR_VIEWPORT": "1180x680"])
        defer { app.terminate() }
        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        assertHittable("annotation-tool-arrow", in: app, "The tool row must fit the default window")
        XCTAssertFalse(element("annotation-tool-picker", in: app).exists)
    }

    /// The unlocked value and paywall routing are unit-tested (`EntitlementsTests`,
    /// `EditorExportSheetTests`); this proves the locked toolbar at both widths.
    @MainActor
    func testExportControlsAnnounceProRequirementsAndKeepAnEscapePath() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        #if VITRINE_DIRECT_DOWNLOAD
            var environment = ["VITRINE_MANAGED_LICENSE_UI_TEST": "activation-success"]
        #else
            var environment = ["VITRINE_MANAGED_STORE_UI_TEST": "price-available"]
        #endif
        for compact in [false, true] {
            if compact { environment["VITRINE_UI_TEST_EDITOR_VIEWPORT"] = "960x600" }
            let app = launch(arguments: VitrineLaunchArguments.editor, environment: environment)
            defer { app.terminate() }
            assertExists(element("editor-window", in: app), in: app, timeout: 8)
            if compact {
                let width = element("editor-window", in: app).frame.width
                XCTAssertLessThanOrEqual(width, 1000, "The compact pass must run compact")
                assertHittable(
                    "editor-actions-menu", in: app, "A compact editor must expose its toolbar menu")
            }
            let sizes = revealToolbarAction(
                "export-sizes-button", from: "editor-actions-menu", in: app)
            let titles = ["Export sizes", "Export carousel"]
            for (index, identifier) in ["export-sizes-button", "export-carousel-button"]
                .enumerated()
            {
                let button = hittableElement(identifier, in: app)
                if button.elementType == .menuItem {
                    XCTAssertEqual(button.title, titles[index] + " — Requires PRO")
                } else {
                    XCTAssertEqual(button.value as? String ?? "", "Requires PRO")
                }
            }
            sizes.click()
            assertExists(element("pro-paywall-sheet", in: app), in: app, timeout: 3)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(element("pro-paywall-sheet", in: app).waitForNonExistence(timeout: 3))
            XCTAssertTrue(
                revealToolbarAction(
                    "export-sizes-button", from: "editor-actions-menu", in: app
                ).isEnabled)
            app.terminate()
        }
    }

    @MainActor
    func testTerminalCaptureShowsPaletteAndContextChips() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.terminalEditor)
        defer { app.terminate() }

        assertExists(element("terminal-palette-picker", in: app), in: app, timeout: 8)
        assertExists(element("terminal-cursor-picker", in: app), in: app)
        assertExists(
            app.textFields.matching(identifier: "terminal-crop-columns-field").firstMatch, in: app)

        // Return commits the crop, which the field shows back as one canonical span.
        let rows = app.textFields.matching(identifier: "terminal-crop-rows-field").firstMatch
        assertExists(rows, in: app)
        if !rows.isHittable {
            element("editor-inspector", in: app).scroll(byDeltaX: 0, deltaY: -200)
        }
        rows.click()
        rows.typeText("3-1\r")
        let committed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "1-3"), object: rows)
        XCTAssertEqual(XCTWaiter().wait(for: [committed], timeout: 3), .completed)

        let header = element("inspector-disclosure-header", in: app)
        assertExists(header, in: app)
        // The Terminal section can push Header below the fold on a small display.
        if !header.isHittable {
            element("editor-inspector", in: app).scroll(byDeltaX: 0, deltaY: -800)
        }
        header.click()
        assertExists(element("terminal-context-label-0", in: app), in: app, timeout: 3)
        assertExists(element("terminal-context-label-1-remove", in: app), in: app)
        assertExists(element("terminal-context-command", in: app), in: app)
        assertExists(element("terminal-prompt-picker", in: app), in: app)

        let removeArguments = element("terminal-remove-arguments-button", in: app)
        assertExists(removeArguments, in: app)
        removeArguments.click()
        XCTAssertTrue(removeArguments.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testCanvasModeHidesColumnsAndRestoresThemByKeyboardAndPalette() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)
        assertExists(editor.codeTextView, in: app, timeout: 8)

        assertHittable("canvas-mode-button", in: app, "Canvas mode must be reachable")
        element("canvas-mode-button", in: app).click()
        XCTAssertTrue(element("editor-inspector", in: app).waitForNonExistence(timeout: 3))
        XCTAssertTrue(editor.codeTextView.waitForNonExistence(timeout: 3))
        for pane in ["theme", "typography", "background"] {
            assertExists(element("canvas-dock-\(pane)", in: app), in: app)
        }
        // The dock opens the inspector's own section, not a copy of its controls.
        assertHittable("canvas-dock-canvas", in: app, "The dock must be reachable")
        element("canvas-dock-canvas", in: app).click()
        assertExists(element("padding-slider", in: app), in: app, timeout: 3)
        assertExists(element("padding-balance-toggle", in: app), in: app)
        assertExists(element("canvas-frame-diagram", in: app), in: app)
        // Pressing the open pane's button closes it rather than reopening it.
        element("canvas-dock-canvas", in: app).click()
        XCTAssertTrue(element("padding-slider", in: app).waitForNonExistence(timeout: 3))

        app.typeKey("f", modifierFlags: [.command, .shift])
        assertExists(element("editor-inspector", in: app), in: app, timeout: 3)
        assertExists(editor.codeTextView, in: app)
        XCTAssertTrue(element("canvas-dock", in: app).waitForNonExistence(timeout: 3))

        app.typeKey("k", modifierFlags: .command)
        let field = element("command-palette-field", in: app)
        assertExists(field, in: app, timeout: 3)
        field.typeText("canvas")
        let command = element("command-palette-command-view.canvasMode", in: app)
        XCTAssertTrue(command.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.typeKey(.return, modifierFlags: [])
        assertExists(element("canvas-dock", in: app), in: app, timeout: 3)
        XCTAssertTrue(element("editor-inspector", in: app).waitForNonExistence(timeout: 3))
    }

    /// A click on the rendered code, which is selectable text, and one on the padding beside
    /// it open the dock's matching popovers.
    @MainActor
    func testStageRegionsOpenTheirDockSectionsInCanvasMode() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--canvas-mode"])
        defer { app.terminate() }
        assertExists(element("canvas-dock", in: app), in: app, timeout: 8)
        let code = renderedCode(in: app)
        assertExists(code, in: app, timeout: 3)
        let scale = previewScale(in: app)

        stageRegionPoint(.chrome, of: code, scale: scale).click()
        assertExists(element("padding-slider", in: app), in: app, timeout: 3)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("padding-slider", in: app).waitForNonExistence(timeout: 3))
        // A stage click right after a popover closes only closes it.
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        stageRegionPoint(.background, of: code, scale: scale).click()
        assertExists(
            element("inspector-background-gradient-preset", in: app), in: app, timeout: 3)
    }

    /// With the column scrolled to its end, a click on the window chrome brings the Canvas
    /// section back into view.
    @MainActor
    func testStageRegionScrollsTheInspectorToItsSection() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let code = renderedCode(in: app)
        assertExists(code, in: app, timeout: 8)
        // Opening the last section scrolls the column to its end, past the Canvas section.
        let disclosure = element("inspector-disclosure-presets", in: app)
        let inspector = element("editor-inspector", in: app)
        for _ in 0..<5 where !disclosure.isHittable {
            inspector.swipeUp()
        }
        disclosure.click()
        assertExists(element("inspector-preset-thumbnails", in: app), in: app, timeout: 3)
        let chromeToggle = element("window-chrome-toggle", in: app)
        for _ in 0..<5 where chromeToggle.isHittable {
            inspector.swipeUp()
        }
        try XCTSkipIf(chromeToggle.isHittable, "The whole inspector fits on this display")
        stageRegionPoint(.chrome, of: code, scale: previewScale(in: app)).click()
        assertHittable(
            "window-chrome-toggle", in: app, "The chrome opens the Canvas section", timeout: 3)
    }

    private enum StageRegionTarget { case chrome, background }

    @MainActor private func renderedCode(in app: XCUIApplication) -> XCUIElement {
        element("editor-preview-stage", in: app).staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
        ).firstMatch
    }

    /// The stage prints the fit percentage once the card is scaled down.
    @MainActor private func previewScale(in app: XCUIApplication) -> CGFloat {
        let fit = app.descendants(matching: .any)
            .matching(identifier: "editor-stage-fit").firstMatch
        guard fit.exists else { return 1 }
        // A plain Text exposes its words as the XCUI value on macOS; the label stays empty.
        let value = (fit.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? fit.label
        guard let match = value.firstMatch(of: /(\d+)\s?%/), let zoom = Double(match.1) else {
            return 1
        }
        return zoom / 100
    }

    /// The demo's text element spans the whole rendered canvas, so points are measured from its
    /// edges: the default 32 pt padding, then the card's 28 pt window chrome.
    @MainActor private func stageRegionPoint(
        _ target: StageRegionTarget, of canvas: XCUIElement, scale: CGFloat
    ) -> XCUICoordinate {
        let origin = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        switch target {
        case .chrome:
            return origin.withOffset(CGVector(dx: canvas.frame.width / 2, dy: 46 * scale))
        case .background:
            return origin.withOffset(CGVector(dx: 8 * scale, dy: canvas.frame.height / 2))
        }
    }

    @MainActor
    func testEditorLaunchesWithPrimaryControls() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)

        assertExists(editor.window, in: app, timeout: 8)
        assertExists(editor.codeTextView, in: app, timeout: 3)
        assertExists(element("language-picker", in: app), in: app)
        assertHittable("format-button", in: app, "Format Code action is not reachable")
        assertExists(element("living-snapshot-menu", in: app), in: app)
        // The editor advertises a drop target for source files / text. A real drag from
        // outside the app is not reliably automatable; FileInputLoaderTests covers loading.
        assertExists(element("editor-drop-target", in: app), in: app)
        // Standard focusable controls; hittability is the proxy for keyboard reachability.
        assertHittable(
            "editor-style-preset-picker", in: app, "Style preset picker is not reachable")
        assertHittable("editor-inspector", in: app, "Inspector is not reachable")
        assertHittable("copy-button", in: app, "Export toolbar copy action is not reachable")
        // Every destination is a miniature under the piece; clicking one applies it.
        assertExists(element("editor-caption-destinations", in: app), in: app)
        assertExists(element("editor-destination-docs", in: app), in: app)
        XCTAssertFalse(element("editor-destination-docs", in: app).isSelected)
        XCTAssertTrue(element("editor-destination-fits-content", in: app).isSelected)
        hittableElement("editor-destination-docs", in: app).click()
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "identifier == %@ AND selected == true", "editor-destination-docs")
            ).firstMatch.waitForExistence(timeout: 3),
            "Choosing a destination must apply it")
        let measures = element("editor-stage-measures", in: app)
        XCTAssertTrue(
            "\(measures.label) \(measures.value ?? "")".contains("by 800"),
            "The stage's measures follow the destination")
        hittableElement("editor-destination-fits-content", in: app).click()
        assertHittable(
            "command-palette-button", in: app, "The command palette button must be reachable")
        element("command-palette-button", in: app).click()
        assertExists(element("command-palette-field", in: app), in: app, timeout: 3)
        // The field takes focus when opened by mouse, so Escape reaches the palette.
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(element("command-palette", in: app).waitForNonExistence(timeout: 3))
        for readout in [
            "inspector-value-background", "inspector-value-theme", "inspector-value-typography",
        ] {
            assertExists(element(readout, in: app), in: app)
            XCTAssertNotEqual(element(readout, in: app).value as? String, "", readout)
        }
        assertExists(element("inspector-privacy-footer", in: app), in: app)

        // The caption names the piece and checks it; its alt-text state focuses the field.
        for part in [
            "editor-caption-title", "editor-caption-facts", "editor-caption-theme",
            "editor-caption-check", "editor-caption-output",
        ] {
            assertExists(element(part, in: app), in: app)
        }
        XCTAssertTrue(
            element("editor-caption-secrets", in: app).waitForExistence(timeout: 3),
            "The caption reports the secrets scan")
        assertHittable(
            "editor-caption-alt-text", in: app, "The alt-text state must open its field")
        hittableElement("editor-caption-alt-text", in: app).click()
        let altText = element("alternative-text-field", in: app)
        XCTAssertTrue(
            hasKeyboardFocus(altText),
            "The caption's alt-text state focuses the field under the code")
        // Output lists the description and links back to its one field.
        revealInInspector("inspector-disclosure-output", in: app)
        element("inspector-disclosure-output", in: app).click()
        assertExists(element("editor-destination-preset-picker", in: app), in: app, timeout: 3)
        XCTAssertFalse(
            element("editor-inspector", in: app).descendants(matching: .any)
                .matching(identifier: "alternative-text-field").firstMatch.exists,
            "Output must not hold a second alt-text editor")
        assertExists(element("inspector-resolution-picker", in: app), in: app)
        assertExists(element("inspector-format-picker", in: app), in: app)

        assertHittable(
            "copy-options-menu", in: app, "The alternate copy formats menu must be reachable")
        element("copy-options-menu", in: app).click()
        assertHittable(
            "copy-markdown-button", in: app,
            "Copy as Markdown must be exposed for source-based snapshots")
        assertExists(element("copy-share-link-button", in: app), in: app, timeout: 3)
        app.typeKey(.escape, modifierFlags: [])

        assertToolbarActionsReachable(
            [
                "save-button", "share-button", "copy-reproduction-command-button",
                "make-default-button",
            ],
            from: "editor-actions-menu", in: app)
        // The default window folds these into More, and an open menu swallows the next click.
        app.typeKey(.escape, modifierFlags: [])

        let original = try XCTUnwrap(editor.codeTextView.value as? String)
        let replacement = "struct CurrentPreview {\n    let answer = 42\n}"
        editor.codeTextView.click()
        editor.codeTextView.typeKey("a", modifierFlags: .command)
        editor.codeTextView.typeText(replacement)
        let preview = element("editor-preview-stage", in: app)
        func previewText(_ text: String) -> XCUIElement {
            preview.descendants(matching: .any).matching(
                NSPredicate(format: "value == %@ OR label == %@", text, text)
            ).firstMatch
        }
        XCTAssertTrue(
            previewText(replacement).waitForExistence(timeout: 5),
            "The preview must expose the current source to accessibility")
        XCTAssertTrue(
            previewText(original).waitForNonExistence(timeout: 5),
            "The preview must not retain an obsolete aggregate accessibility value")
    }

    @MainActor
    func testImageProcessingShowsProgressAndCanCancelOrRemoveItsSource() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: ["--demo-beautify-image"],
            environment: [
                "VITRINE_MANAGED_IMAGE_UI_TEST": "pending",
                "VITRINE_UI_TEST_EDITOR_VIEWPORT": "960x600",
            ])
        defer { app.terminate() }
        let copy = element("copy-image-text-button", in: app)
        let redact = element("redact-image-secrets-button", in: app)
        let status = element("image-processing-status", in: app)
        let cancel = element("cancel-image-processing-button", in: app)
        assertExists(copy, in: app, timeout: 8)
        let window = element("editor-window", in: app)
        // The Debug launch hook requests a real compact AppKit frame; assert the
        // resulting size so the test fails if the editor's minimum grows too large.
        XCTAssertLessThanOrEqual(window.frame.width, 980)
        XCTAssertLessThanOrEqual(window.frame.height, 620)
        copy.click()
        assertExists(status, in: app, timeout: 3)
        XCTAssertEqual(status.label, "Recognizing text…")
        XCTAssertFalse(copy.isEnabled)
        XCTAssertFalse(redact.isEnabled)
        XCTAssertTrue(cancel.isHittable)
        XCTAssertTrue(window.frame.contains(cancel.frame))
        let screenshot = XCTAttachment(screenshot: window.screenshot())
        screenshot.name = "image-processing"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        cancel.click()
        XCTAssertTrue(status.waitForNonExistence(timeout: 3))
        XCTAssertTrue(copy.isEnabled)
        XCTAssertTrue(redact.isEnabled)

        // Starting a different operation immediately must not let the cancelled
        // task clear its progress. Removal cancels the new job and restores code mode.
        redact.click()
        assertExists(status, in: app, timeout: 3)
        XCTAssertEqual(status.label, "Redacting secrets…")
        element("remove-image-button", in: app).click()
        assertExists(element("code-editor-text-view", in: app), in: app, timeout: 3)
        XCTAssertTrue(status.waitForNonExistence(timeout: 3))
        XCTAssertFalse(copy.exists)
    }

    @MainActor
    func testEmbeddedProjectIsOptInAndADroppedOneAsksBeforeOpening() throws {
        continueAfterFailure = false
        let settings = launch(arguments: VitrineLaunchArguments.settings)
        assertExists(element("settings-general-pane", in: settings), in: settings, timeout: 8)
        element("settings-nav-output", in: settings).click()
        let toggle = element("embed-project-toggle", in: settings)
        assertExists(toggle, in: settings, timeout: 3)
        XCTAssertEqual(toggle.value as? Int, 0, "Embedding the source must be opt-in")
        let ask = element("ask-embedded-project-toggle", in: settings)
        assertExists(ask, in: settings)
        XCTAssertEqual(ask.value as? Int, 1, "A dropped project asks by default")
        let copiesAltText = element("copy-alt-text-toggle", in: settings)
        assertExists(copiesAltText, in: settings)
        XCTAssertEqual(
            copiesAltText.value as? Int, 0, "Copies carry the alternative text only when chosen")
        settings.terminate()

        try skipUnlessADisplayFitsTheEditor()
        let asImage = launch(arguments: ["--open-editor", "--demo-embedded-project"])
        let useImage = element("embedded-project-image-button", in: asImage)
        assertExists(useImage, in: asImage, timeout: 8)
        assertExists(element("embedded-project-open-button", in: asImage), in: asImage)
        assertExists(element("embedded-project-dont-ask-button", in: asImage), in: asImage)
        useImage.click()
        assertExists(element("copy-image-text-button", in: asImage), in: asImage, timeout: 5)
        asImage.terminate()

        let editable = launch(arguments: ["--open-editor", "--demo-embedded-project"])
        defer { editable.terminate() }
        let open = element("embedded-project-open-button", in: editable)
        assertExists(open, in: editable, timeout: 8)
        open.click()
        let editor = element("code-editor-text-view", in: editable)
        assertExists(editor, in: editable, timeout: 5)
        let loaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "Hello, Vitrine"), object: editor)
        XCTAssertEqual(XCTWaiter().wait(for: [loaded], timeout: 5), .completed)
    }

    // MARK: - Multi-window editing and restoration

    @MainActor
    func testClosingOneEditorWindowLeavesTheOtherOpen() {
        continueAfterFailure = false
        // Closing one window must not lose the other's state. Close the second
        // window from the Window menu's window list and assert the primary survives.
        let app = launch(arguments: ["--demo", "--open-second-editor"])
        defer { app.terminate() }

        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        let second = element("editor-window-2", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 8), "Second editor window did not open")

        // `openNewWindow()` leaves the second editor key. Send the standard Close shortcut
        // to the app instead of clicking the window first; on a busy local desktop, other
        // apps can appear as XCUI "interrupting elements" even when Vitrine is active.
        app.activate()
        app.typeKey("w", modifierFlags: .command)

        // The primary window remains; only the second one closed.
        assertExists(element("editor-window", in: app), in: app, timeout: 3)
        XCTAssertTrue(
            element("editor-window-2", in: app).waitForNonExistence(timeout: 3),
            "The second editor window did not close")
    }

    @MainActor
    func testCodeStepsSwitchTheDocumentBetweenStates() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)
        assertExists(editor.codeTextView, in: app, timeout: 8)

        let first = try XCTUnwrap(editor.codeTextView.value as? String)
        assertHittable("code-step-add", in: app, "Add Step is not reachable")
        element("code-step-add", in: app).click()
        assertExists(element("code-steps", in: app), in: app, timeout: 3)

        // Add Step copies the active step and makes the copy active, so typing edits step 2.
        element("code-step-add", in: app).click()
        assertHittable("code-step-2", in: app, "The second step is not reachable")
        let second = "struct Step {\n    let answer = 42\n}"
        editor.codeTextView.click()
        editor.codeTextView.typeKey("a", modifierFlags: .command)
        editor.codeTextView.typeText(second)

        element("code-step-1", in: app).click()
        let deadline = Date().addingTimeInterval(3)
        while editor.codeTextView.value as? String != first, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertEqual(editor.codeTextView.value as? String, first)

        assertHittable("code-step-remove", in: app, "Remove Step is not reachable")
        element("code-step-remove", in: app).click()
        XCTAssertTrue(element("code-step-2", in: app).waitForNonExistence(timeout: 3))
        assertExists(element("code-step-1", in: app), in: app)
    }

    @MainActor
    func testCodeStepsExportSheetShowsTimelineAndOutputs() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)
        assertExists(editor.codeTextView, in: app, timeout: 8)

        assertHittable("code-step-add", in: app, "Add Step is not reachable")
        element("code-step-add", in: app).click()
        assertExists(element("code-steps", in: app), in: app, timeout: 3)
        XCTAssertFalse(element("code-steps-export", in: app).isEnabled)
        element("code-step-add", in: app).click()
        assertHittable("code-steps-export", in: app, "Export Steps is not reachable")
        element("code-steps-export", in: app).click()

        assertExists(element("steps-video-sheet", in: app), in: app, timeout: 5)
        assertExists(element("steps-video-step-2", in: app), in: app)
        assertExists(element("steps-video-summary", in: app), in: app, timeout: 8)
        assertExists(element("steps-video-export", in: app), in: app)
        assertHittable("steps-video-format-gif", in: app, "The GIF output is not reachable")
        element("steps-video-format-gif", in: app).click()
        assertExists(element("steps-video-duration", in: app), in: app)

        element("steps-video-cancel", in: app).click()
        XCTAssertTrue(element("steps-video-sheet", in: app).waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testCodeStepsExportAsksAboutPersonalDataBeforeOpening() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        let editor = EditorRobot(testCase: self, app: app)
        assertExists(editor.codeTextView, in: app, timeout: 8)

        assertHittable("code-step-add", in: app, "Add Step is not reachable")
        element("code-step-add", in: app).click()
        assertExists(element("code-steps", in: app), in: app, timeout: 3)
        element("code-step-add", in: app).click()
        assertHittable("code-step-2", in: app, "The second step is not reachable")
        editor.codeTextView.click()
        editor.codeTextView.typeKey("a", modifierFlags: .command)
        editor.codeTextView.typeText("// ana" + "@" + "studio.dev")

        assertHittable("code-steps-export", in: app, "Export Steps is not reachable")
        element("code-steps-export", in: app).click()
        let anyway = element("export-preflight-anyway", in: app)
        assertExists(anyway, in: app, timeout: 5)
        XCTAssertFalse(element("export-preflight-redact", in: app).exists)
        XCTAssertFalse(element("steps-video-sheet", in: app).exists)
        anyway.click()
        assertExists(element("steps-video-sheet", in: app), in: app, timeout: 5)
        element("steps-video-cancel", in: app).click()
        XCTAssertTrue(element("steps-video-sheet", in: app).waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testInspectorOffersDiffViewControlsForDiffContent() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-showcase"])
        defer { app.terminate() }

        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()

        assertExists(element("diff-stats-toggle", in: app), in: app, timeout: 3)
        assertExists(element("diff-context-slider", in: app), in: app)
        XCTAssertFalse(element("diff-view-locked-note", in: app).exists)
        let wordMarks = element("diff-word-marks-toggle", in: app)
        assertExists(wordMarks, in: app)
        XCTAssertTrue(wordMarks.isEnabled)

        assertExists(element("diff-view-picker", in: app), in: app)
        let split = element("diff-view-split", in: app)
        assertExists(split, in: app)
        split.click()
        XCTAssertTrue(split.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    @MainActor
    func testBlurBoxLocksDiffViewControls() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--demo-showcase", "--demo-diff-blur"])
        defer { app.terminate() }

        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()

        assertExists(element("diff-view-locked-note", in: app), in: app, timeout: 3)
        XCTAssertFalse(element("diff-context-slider", in: app).isEnabled)
        XCTAssertFalse(element("diff-stats-toggle", in: app).isEnabled)
        XCTAssertFalse(element("diff-view-split", in: app).isEnabled)
        XCTAssertFalse(element("diff-word-marks-toggle", in: app).isEnabled)
        XCTAssertFalse(element("diff-line-numbers-old", in: app).isEnabled)
    }

    @MainActor
    func testInspectorPicksDiffHunksAndNumbering() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--demo-showcase", "--demo-diff-hunks"])
        defer { app.terminate() }

        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()
        for _ in 0..<5 where !waitForHittableElement("diff-hunk-toggle-2", in: app, timeout: 1) {
            inspector.swipeUp()
        }

        assertExists(element("diff-line-numbers-picker", in: app), in: app)
        XCTAssertTrue(element("diff-line-numbers-rows", in: app).isSelected)
        let old = element("diff-line-numbers-old", in: app)
        assertExists(old, in: app)
        old.click()
        XCTAssertTrue(old.wait(for: \.isSelected, toEqual: true, timeout: 3))

        assertExists(element("diff-hunk-picker", in: app), in: app)
        // A diff with no CLI source shows no Source row.
        XCTAssertFalse(element("diff-source-chip", in: app).exists)
        let first = element("diff-hunk-toggle-1", in: app)
        let second = element("diff-hunk-toggle-2", in: app)
        assertExists(first, in: app)
        XCTAssertTrue(first.isEnabled)
        second.click()
        // The first hunk is now the only one shown, so it cannot be unchecked.
        XCTAssertTrue(first.wait(for: \.isEnabled, toEqual: false, timeout: 3))
    }

    @MainActor
    func testStageCheckboxPicksAHunkAndTheInspectorMirrorsIt() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--demo-showcase", "--demo-diff-hunks"])
        defer { app.terminate() }

        let stageFirst = element("diff-hunk-stage-toggle-1", in: app)
        let stageSecond = element("diff-hunk-stage-toggle-2", in: app)
        assertExists(stageSecond, in: app, timeout: 8)
        XCTAssertTrue(stageFirst.isEnabled)
        stageSecond.click()
        XCTAssertTrue(waitForCheckbox(stageSecond, toBe: 0))
        // The first hunk is now the only one shown, so neither list can uncheck it.
        XCTAssertTrue(stageFirst.wait(for: \.isEnabled, toEqual: false, timeout: 3))

        let inspector = element("editor-inspector", in: app)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()
        for _ in 0..<5 where !waitForHittableElement("diff-hunk-toggle-2", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        let inspectorSecond = element("diff-hunk-toggle-2", in: app)
        assertExists(inspectorSecond, in: app)
        XCTAssertEqual(inspectorSecond.value as? Int, 0)
        XCTAssertFalse(element("diff-hunk-toggle-1", in: app).isEnabled)

        inspectorSecond.click()
        XCTAssertTrue(waitForCheckbox(stageSecond, toBe: 1))
        XCTAssertTrue(stageFirst.wait(for: \.isEnabled, toEqual: true, timeout: 3))
    }

    @MainActor
    private func waitForCheckbox(_ checkbox: XCUIElement, toBe value: Int) -> Bool {
        let checked = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %d", value), object: checkbox)
        return XCTWaiter.wait(for: [checked], timeout: 3) == .completed
    }

    @MainActor
    func testDiffCommentOpensATextFieldForTheCaretLine() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-showcase"])
        defer { app.terminate() }

        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()
        for _ in 0..<5 where !waitForHittableElement("diff-comment-button", in: app, timeout: 1) {
            inspector.swipeUp()
        }

        let comment = element("diff-comment-button", in: app)
        assertExists(comment, in: app)
        XCTAssertTrue(comment.isEnabled)
        XCTAssertFalse(element("diff-detached-comment-count", in: app).exists)
        comment.click()
        let field = app.textFields.matching(identifier: "annotation-text-field").firstMatch
        assertExists(field, in: app, timeout: 3)
        field.typeText("Trim first")
        XCTAssertEqual(field.value as? String, "Trim first")
    }

    /// The stage text for a diff row and for the comment pinned to it.
    @MainActor
    private func stageText(_ prefix: String, in app: XCUIApplication) -> XCUIElement {
        element("editor-preview-stage", in: app).staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", prefix)
        ).firstMatch
    }

    /// A pinned comment sits beside or just below its row and never covers the row's text.
    @MainActor
    private func assertComment(
        _ comment: XCUIElement, isPinnedTo row: XCUIElement, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let reach = row.frame.height * 3
        XCTAssertFalse(comment.frame.intersects(row.frame), file: file, line: line)
        XCTAssertLessThan(comment.frame.minY, row.frame.maxY + reach, file: file, line: line)
        XCTAssertGreaterThan(comment.frame.maxY, row.frame.minY - reach, file: file, line: line)
    }

    @MainActor
    func testShiftCommandMPinsACommentToTheCaretRow() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-showcase"])
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        assertExists(editor, in: app, timeout: 8)
        editor.click()
        // Paragraph moves, so wrapped lines in the narrow code column don't count.
        app.typeKey(.upArrow, modifierFlags: .command)
        for _ in 0..<4 { app.typeKey(.downArrow, modifierFlags: .option) }
        app.typeKey("m", modifierFlags: [.command, .shift])
        let field = app.textFields.matching(identifier: "annotation-text-field").firstMatch
        assertExists(field, in: app, timeout: 3)
        field.typeText("Trim first\r")

        let row = stageText("+    let trimmed", in: app)
        let comment = stageText("Trim first", in: app)
        assertExists(row, in: app, timeout: 3)
        assertExists(comment, in: app, timeout: 3)
        assertComment(comment, isPinnedTo: row)
    }

    @MainActor
    func testAPinnedCommentStaysOnItsRowInSplit() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + [
                "--demo-showcase", "--demo-diff-split", "--demo-diff-comment",
            ])
        defer { app.terminate() }

        // Split diff cells omit the leading `+` marker (color and column convey additions).
        let row = stageText("    let trimmed", in: app)
        let comment = stageText("Trim first", in: app)
        assertExists(row, in: app, timeout: 8)
        assertExists(comment, in: app, timeout: 3)
        assertComment(comment, isPinnedTo: row)
        // The added line sits in the new column, so the comment does too.
        XCTAssertGreaterThanOrEqual(comment.frame.minX, row.frame.minX)
    }

    @MainActor
    func testInspectorShowsTheDiffSource() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--demo-showcase", "--demo-diff-source"])
        defer { app.terminate() }

        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()
        for _ in 0..<5
        where !waitForHittableElement("diff-source-share-toggle", in: app, timeout: 1) {
            inspector.swipeUp()
        }

        assertExists(element("diff-source-chip", in: app), in: app)
        assertExists(element("diff-source-summary", in: app), in: app)
        XCTAssertTrue(element("diff-source-copy-command-button", in: app).isEnabled)
        assertExists(element("diff-source-share-details", in: app), in: app)
        let share = element("diff-source-share-toggle", in: app)
        XCTAssertEqual(share.value as? Int, 0)
        share.click()
        XCTAssertEqual(share.value as? Int, 1)
    }

    @MainActor
    func testEditorPrettyPrintsCompactHTML() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: ["--demo-html-format", "--open-editor"])
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        assertExists(editor, in: app, timeout: 8)
        let compact =
            #"<!doctype html><main class="card"><h1>Vitrine</h1><p>Local by design.</p><img src="preview.png"></main>"#
        XCTAssertEqual(editor.value as? String, compact)

        assertHittable("format-button", in: app, "Format Code action is not reachable")
        element("format-button", in: app).click()

        let expected = """
            <!doctype html>
            <main class="card">
              <h1>Vitrine</h1>
              <p>Local by design.</p>
              <img src="preview.png">
            </main>
            """
        let deadline = Date().addingTimeInterval(3)
        while editor.value as? String != expected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertEqual(editor.value as? String, expected)
    }

    @MainActor
    func testEditorShowsToolbarInspectorAndPreviewStage() {
        continueAfterFailure = false
        let app = launch(
            arguments: ["--skip-onboarding", "--demo-large-document", "--open-editor"])
        defer { app.terminate() }

        let editor = element("editor-window", in: app)
        assertExists(editor, in: app, timeout: 8)

        // The glass toolbar leads the editor: the style-preset star and the
        // primary export actions live there.
        assertExists(element("editor-toolbar", in: app), in: app, timeout: 3)
        assertExists(element("editor-style-preset-picker", in: app), in: app)

        // The hero preview sits on its own ambient-lit stage so it reads as the
        // focus of the window, not a small settings thumbnail.
        assertExists(element("editor-preview-stage", in: app), in: app)

        // The focused inspector is present with its primary style controls surfaced
        // up front.
        assertExists(element("editor-inspector", in: app), in: app)
        assertExists(element("style-theme-picker", in: app), in: app)
        assertExists(element("style-font-picker", in: app), in: app)
        // Thirteen themes never fit the inspector, so the row offers its scroll button.
        assertExists(element("theme-chip-scroll-button", in: app), in: app)
        assertExists(element("font-chip-scroll-button", in: app), in: app)

        // The same launch pins the large-document mode without another app launch.
        assertExists(element("large-document-highlight-notice", in: app), in: app, timeout: 5)
        assertExists(element("code-editor-text-view", in: app), in: app, timeout: 3)
        assertExists(element("format-button", in: app), in: app)

        // Real evidence for the intentionally visible fallback. This attachment is not part of
        // the strict marketing screenshot tour, so adding the reliability state does not churn
        // the tracked 53-state contract.
        let attachment = XCTAttachment(screenshot: editor.screenshot())
        attachment.name = "large-document-mode"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testEditorShowsAnnotationToolbar() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }

        assertExists(element("editor-toolbar", in: app), in: app, timeout: 8)

        // The annotation tool palette lives in the title bar. At compact widths it
        // becomes a menu, but every tool remains addressable.
        let toolIdentifiers = [
            "select", "arrow", "curvedArrow", "rectangle", "highlighter", "counter", "sticker",
            "spotlight", "measure",
        ].map { "annotation-tool-\($0)" }
        assertToolbarActionsReachable(
            toolIdentifiers, from: "annotation-tool-picker", in: app)

        // Activating a draw tool reveals its options — the color swatch and the size
        // slider — which the Select pointer hides.
        revealToolbarAction(
            "annotation-tool-arrow", from: "annotation-tool-picker", in: app
        ).click()
        assertExists(element("annotation-color-swatch", in: app), in: app, timeout: 3)
        assertExists(element("annotation-thickness-slider", in: app), in: app)

        // The sticker tool swaps the color swatch (an emoji has its own colors) for the
        // sticker-glyph swatch, and keeps the size slider.
        revealToolbarAction(
            "annotation-tool-sticker", from: "annotation-tool-picker", in: app
        ).click()
        assertExists(element("annotation-sticker-swatch", in: app), in: app, timeout: 3)
        assertExists(element("annotation-thickness-slider", in: app), in: app)
        XCTAssertFalse(
            element("annotation-color-swatch", in: app).exists,
            "The sticker tool must hide the color swatch — an emoji has its own colors")

        revealToolbarAction(
            "annotation-tool-select", from: "annotation-tool-picker", in: app
        ).click()

        // Selection-only actions exist but stay disabled until a mark is selected; the
        // same gate keeps their shortcuts from firing while code has focus.
        let directDuplicate = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@", "annotation-duplicate"))
            .allElementsBoundByIndex
        if directDuplicate.isEmpty {
            assertHittable(
                "annotation-selection-actions-menu", in: app,
                "Compact mark actions must remain reachable")
            element("annotation-selection-actions-menu", in: app).click()
        }
        for identifier in [
            "annotation-duplicate", "annotation-bring-front", "annotation-send-back",
        ] {
            XCTAssertTrue(
                element(identifier, in: app).waitForExistence(timeout: 3),
                "\(identifier) did not materialize after opening the compact mark-actions menu")
            let matches = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier == %@", identifier))
                .allElementsBoundByIndex
            XCTAssertFalse(matches.isEmpty, "\(identifier) must exist in the mark toolbar")
            XCTAssertFalse(
                matches.contains { $0.isEnabled },
                "\(identifier) must be disabled with no mark selected")
        }
    }

    /// Real pointer and keyboard routing complements the pure canvas geometry tests.
    /// A fixed-size destination scales the same overlay without a second zoom transform.
    @MainActor
    func testAnnotationDrawingSelectionResizeAndKeyboardNudge() throws {
        continueAfterFailure = false
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame.size
        try XCTSkipUnless(
            visible.width >= 1024 && visible.height >= 680,
            "The primary display cannot hold the 1024×680 editor viewport")
        // A 15-point drag at XCTest's .slow (250 points/s) lasts only 60 ms.
        // Use deliberate pointer motion rather than a near-click on hosted displays.
        let dragVelocity = XCUIGestureVelocity(rawValue: 40)
        // A 1024-point window exercises the compact toolbar on any display.
        let app = launch(
            arguments: VitrineLaunchArguments.editor,
            environment: ["VITRINE_UI_TEST_EDITOR_VIEWPORT": "1024x680"])
        defer { app.terminate() }
        let window = element("editor-window", in: app)
        assertExists(window, in: app, timeout: 8)
        XCTAssertEqual(window.frame.width, 1024, accuracy: 2)
        let delete = app.buttons["Delete annotation"]
        for fixedCanvas in [false, true] {
            if fixedCanvas {
                revealInInspector("inspector-disclosure-output", in: app)
                element("inspector-disclosure-output", in: app).click()
                let destinations = element("editor-destination-preset-picker", in: app)
                assertExists(destinations, in: app, timeout: 3)
                destinations.buttons["OG"].click()
            }
            revealToolbarAction(
                "annotation-tool-arrow", from: "annotation-tool-picker", in: app
            ).click()
            // Target the synthetic demo's rendered code, not the stage caption.
            let stage = element("editor-preview-stage", in: app).staticTexts.matching(
                NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
            ).firstMatch
            assertExists(stage, in: app, timeout: 3)
            let center = stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.click()
            XCTAssertFalse(delete.exists, "A click must not create a zero-size arrow")
            let start = center.withOffset(CGVector(dx: -30, dy: -20))
            let end = center.withOffset(CGVector(dx: 30, dy: 20))
            // ⌘ bypasses snapping, so the drags land exactly where the test aims.
            XCUIElement.perform(withKeyModifiers: .command) {
                start.press(
                    forDuration: 0.1, thenDragTo: end, withVelocity: dragVelocity,
                    thenHoldForDuration: 0.15)
            }
            assertExists(delete, in: app)
            revealToolbarAction(
                "annotation-tool-select", from: "annotation-tool-picker", in: app
            ).click()
            center.withOffset(CGVector(dx: -30, dy: 35)).click()
            XCTAssertTrue(delete.waitForNonExistence(timeout: 3), "Empty canvas clears selection")
            center.click()
            assertExists(delete, in: app)

            let beforeMove = delete.frame
            let movedCenter = center.withOffset(CGVector(dx: 15, dy: 0))
            // ⌘ bypasses snapping, so the drags land exactly where the test aims.
            XCUIElement.perform(withKeyModifiers: .command) {
                center.press(
                    forDuration: 0.1, thenDragTo: movedCenter, withVelocity: dragVelocity,
                    thenHoldForDuration: 0.15)
            }
            XCTAssertEqual(delete.frame.minX - beforeMove.minX, 15, accuracy: 3)
            let beforeResize = delete.frame
            let movedEnd = end.withOffset(CGVector(dx: 15, dy: 0))
            // ⌘ bypasses snapping, so the drags land exactly where the test aims.
            XCUIElement.perform(withKeyModifiers: .command) {
                movedEnd.press(
                    forDuration: 0.1, thenDragTo: movedEnd.withOffset(CGVector(dx: 15, dy: 15)),
                    withVelocity: dragVelocity, thenHoldForDuration: 0.15)
            }
            XCTAssertEqual(delete.frame.minX - beforeResize.minX, 15, accuracy: 3)
            let beforeKey = delete.frame
            app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [.shift])
            XCTAssertGreaterThan(
                delete.frame.minX, beforeKey.minX, "The focused mark receives arrow keys")
            let attachment = XCTAttachment(screenshot: window.screenshot())
            attachment.name = fixedCanvas ? "annotation-fixed-canvas" : "annotation-natural-canvas"
            attachment.lifetime = .keepAlways
            add(attachment)
            delete.click()
            XCTAssertTrue(delete.waitForNonExistence(timeout: 3))
            if fixedCanvas { continue }

            // Text callouts: a drag moves, a click selects, a double click edits.
            revealToolbarAction(
                "annotation-tool-text", from: "annotation-tool-picker", in: app
            ).click()
            center.click()
            let field = app.textFields.matching(identifier: "annotation-text-field").firstMatch
            assertExists(field, in: app)
            // A new callout owns keyboard focus: type without clicking the field.
            field.typeText("Callout\r")
            XCTAssertTrue(field.waitForNonExistence(timeout: 3))
            revealToolbarAction(
                "annotation-tool-select", from: "annotation-tool-picker", in: app
            ).click()
            center.click()
            assertExists(delete, in: app)
            let beforeTextMove = delete.frame
            let textTarget = center.withOffset(CGVector(dx: 15, dy: 0))
            XCUIElement.perform(withKeyModifiers: .command) {
                center.press(
                    forDuration: 0.1, thenDragTo: textTarget, withVelocity: dragVelocity,
                    thenHoldForDuration: 0.15)
            }
            XCTAssertEqual(delete.frame.minX - beforeTextMove.minX, 15, accuracy: 3)
            XCTAssertFalse(field.exists, "A move must not reopen the text field")
            textTarget.doubleClick()
            assertExists(field, in: app)
            // Clear the canvas so the fixed-canvas pass starts from no marks.
            field.typeText("\r")
            XCTAssertTrue(field.waitForNonExistence(timeout: 3))
            textTarget.click()
            assertExists(delete, in: app, timeout: 3)
            delete.click()
            XCTAssertTrue(delete.waitForNonExistence(timeout: 3))
        }
    }

    /// A callout placed after choosing the Text tool by shortcut takes keyboard focus.
    @MainActor
    func testTextCalloutFromShortcutTakesKeyboardFocus() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        app.typeKey("5", modifierFlags: .command)
        let stage = element("editor-preview-stage", in: app).staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
        ).firstMatch
        assertExists(stage, in: app, timeout: 3)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let field = app.textFields.matching(identifier: "annotation-text-field").firstMatch
        assertExists(field, in: app, timeout: 3)
        field.typeText("Callout")
        XCTAssertEqual(field.value as? String, "Callout")
    }

    /// The toolbar offers the selected counter's legend field until the badge is gone.
    @MainActor
    func testSelectedCounterOffersItsLegendField() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        revealToolbarAction(
            "annotation-tool-counter", from: "annotation-tool-picker", in: app
        ).click()
        let stage = element("editor-preview-stage", in: app).staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
        ).firstMatch
        assertExists(stage, in: app, timeout: 3)
        stage.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        let field = app.textFields.matching(identifier: "annotation-legend-field").firstMatch
        assertExists(field, in: app, timeout: 3)
        XCTAssertFalse(
            element("editor-preview-stage", in: app).textFields["annotation-legend-field"].exists,
            "The field must not sit on the canvas, where the next counter is placed")
        field.click()
        field.typeText("the struct\r")
        XCTAssertEqual(field.value as? String, "the struct")
        let delete = app.buttons["Delete annotation"]
        assertExists(delete, in: app)
        delete.click()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }

    /// The code gutter and the selection actions both edit the marks the inspector shows.
    @MainActor
    func testCodeGutterAndSelectionActionsMarkLines() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        // The gutter is the text view's leading inset; line 1 sits just below the top inset.
        editor.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 20, dy: 20)).click()
        let highlight = app.menuItems["code-lane-highlight"]
        assertExists(highlight, in: app, timeout: 3)
        for id in ["code-lane-redact", "code-lane-clear", "code-lane-other-lines"] {
            assertExists(app.menuItems[id], in: app)
        }
        chooseMenuItem(highlight)

        editor.click()
        editor.typeKey("a", modifierFlags: .command)
        assertExists(element("code-selection-actions", in: app), in: app, timeout: 3)
        let redact = element("code-selection-redact", in: app)
        assertExists(redact, in: app)
        assertExists(element("code-selection-highlight", in: app), in: app)
        redact.click()

        element("inspector-disclosure-lines", in: app).click()
        let field = element("highlight-lines-field", in: app)
        assertExists(field, in: app, timeout: 3)
        XCTAssertEqual(field.value as? String, "1")
        // The demo capture has 12 lines, all selected.
        let clearRedactions = element("clear-redactions-button", in: app)
        assertExists(clearRedactions, in: app)
        XCTAssertEqual(clearRedactions.value as? String, "1-12")
    }

    /// A selected mark's toolbar sits beside it in Select mode, clear of its delete badge.
    @MainActor
    func testSelectedMarkToolbarSitsBesideTheMark() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        let stageGroup = element("editor-preview-stage", in: app)
        let code = stageGroup.staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
        ).firstMatch
        assertExists(code, in: app, timeout: 3)
        let center = code.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let toolbar = element("annotation-mark-toolbar", in: app)
        let delete = app.buttons["Delete annotation"]

        revealToolbarAction(
            "annotation-tool-rectangle", from: "annotation-tool-picker", in: app
        ).click()
        center.withOffset(CGVector(dx: -60, dy: -25)).press(
            forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 60, dy: 25)),
            withVelocity: XCUIGestureVelocity(rawValue: 40), thenHoldForDuration: 0.15)
        assertExists(delete, in: app, timeout: 3)
        XCTAssertFalse(toolbar.exists, "A draw tool keeps the canvas free for the next mark")

        revealToolbarAction(
            "annotation-tool-select", from: "annotation-tool-picker", in: app
        ).click()
        assertExists(toolbar, in: app, timeout: 3)
        assertExists(element("annotation-mark-toolbar-color", in: app), in: app)
        assertExists(element("annotation-mark-toolbar-size", in: app), in: app)
        XCTAssertFalse(toolbar.frame.intersects(delete.frame), "The toolbar covers the badge")
        XCTAssertTrue(stageGroup.frame.contains(toolbar.frame), "The toolbar left the stage")

        let marks = stageGroup.buttons.matching(NSPredicate(format: "label == %@", "Rectangle"))
        XCTAssertEqual(marks.count, 1)
        element("annotation-mark-toolbar-duplicate", in: app).click()
        XCTAssertTrue(
            marks.element(boundBy: 1).waitForExistence(timeout: 3), "Duplicate adds a mark")
        element("annotation-undo", in: app).click()
        XCTAssertTrue(
            marks.element(boundBy: 1).waitForNonExistence(timeout: 3),
            "Undo removes the copy in one step")
        XCTAssertEqual(marks.count, 1)
        XCTAssertTrue(toolbar.waitForNonExistence(timeout: 3))

        center.click()
        assertExists(toolbar, in: app, timeout: 3)
        // A box has a stroke style but no arrow shape.
        XCTAssertFalse(element("annotation-mark-toolbar-arrow-style", in: app).exists)
        let handDrawn = element("annotation-mark-toolbar-hand-drawn", in: app)
        handDrawn.click()
        XCTAssertTrue(handDrawn.wait(for: \.isSelected, toEqual: true, timeout: 3))
        let magnifier = element("annotation-mark-toolbar-magnifier", in: app)
        magnifier.click()
        XCTAssertTrue(magnifier.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        XCTAssertTrue(toolbar.waitForNonExistence(timeout: 3), "Escape drops the selection")

        // A blur box offers only Duplicate: nothing that weakens what it hides.
        revealToolbarAction(
            "annotation-tool-blur", from: "annotation-tool-picker", in: app
        ).click()
        center.withOffset(CGVector(dx: -60, dy: 45)).press(
            forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 60, dy: 85)),
            withVelocity: XCUIGestureVelocity(rawValue: 40), thenHoldForDuration: 0.15)
        revealToolbarAction(
            "annotation-tool-select", from: "annotation-tool-picker", in: app
        ).click()
        assertExists(toolbar, in: app, timeout: 3)
        assertExists(element("annotation-mark-toolbar-duplicate", in: app), in: app)
        XCTAssertFalse(element("annotation-mark-toolbar-color", in: app).exists)
        XCTAssertFalse(element("annotation-mark-toolbar-size", in: app).exists)
        XCTAssertFalse(element("annotation-mark-toolbar-stroke", in: app).exists)
        XCTAssertFalse(element("annotation-mark-toolbar-box-style", in: app).exists)

        // An arrow switches between its shapes and keeps its selection.
        revealToolbarAction(
            "annotation-tool-arrow", from: "annotation-tool-picker", in: app
        ).click()
        // A compact window draws the piece narrower than a fixed 180 pt arrow, and a drag
        // that starts off the canvas draws nothing.
        let reach = min(90, code.frame.width / 2 - 10)
        center.withOffset(CGVector(dx: -reach, dy: -55)).press(
            forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: reach, dy: -45)),
            withVelocity: XCUIGestureVelocity(rawValue: 40), thenHoldForDuration: 0.15)
        revealToolbarAction(
            "annotation-tool-select", from: "annotation-tool-picker", in: app
        ).click()
        assertExists(element("annotation-mark-toolbar-arrow-style", in: app), in: app, timeout: 3)
        XCTAssertTrue(element("annotation-mark-toolbar-straight", in: app).isSelected)
        for shape in ["elbow", "curved"] {
            let segment = element("annotation-mark-toolbar-\(shape)", in: app)
            segment.click()
            XCTAssertTrue(segment.wait(for: \.isSelected, toEqual: true, timeout: 3), shape)
            XCTAssertTrue(toolbar.exists, "Changing the shape keeps the arrow selected")
        }
    }

    @MainActor
    func testMagnifierLensMovesApartFromItsBox() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-marks"])
        defer { app.terminate() }

        let lens = element("annotation-lens", in: app)
        assertExists(lens, in: app, timeout: 8)
        let before = lens.frame
        let middle = lens.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(
            forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -40)),
            withVelocity: XCUIGestureVelocity(rawValue: 40), thenHoldForDuration: 0.15)
        XCTAssertTrue(lens.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertLessThan(lens.frame.midY, before.midY - 10, "The lens follows the drag")
        // Accessibility frames are scaled doubles, so a moved frame can differ in the last bits.
        XCTAssertEqual(
            lens.frame.width, before.width, accuracy: 0.5, "Moving the lens keeps its size")
        XCTAssertEqual(
            lens.frame.height, before.height, accuracy: 0.5, "Moving the lens keeps its size")
        assertExists(element("annotation-mark-toolbar", in: app), in: app, timeout: 3)
    }

    /// With keyboard navigation on, Tab reaches a selected mark's style pickers and the
    /// arrow keys pick a segment, without moving the mark.
    @MainActor
    func testMarkStylePickersAreReachableFromTheKeyboard() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        try skipUnlessKeyboardNavigationIsOn()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }
        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        let stageGroup = element("editor-preview-stage", in: app)
        let code = stageGroup.staticTexts.matching(
            NSPredicate(format: "value BEGINSWITH %@", "import SwiftUI")
        ).firstMatch
        assertExists(code, in: app, timeout: 3)
        let center = code.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))

        revealToolbarAction(
            "annotation-tool-rectangle", from: "annotation-tool-picker", in: app
        ).click()
        center.withOffset(CGVector(dx: -60, dy: -25)).press(
            forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 60, dy: 25)),
            withVelocity: XCUIGestureVelocity(rawValue: 40), thenHoldForDuration: 0.15)
        revealToolbarAction(
            "annotation-tool-select", from: "annotation-tool-picker", in: app
        ).click()
        let stroke = element("annotation-mark-toolbar-stroke", in: app)
        assertExists(stroke, in: app, timeout: 3)
        let mark = stageGroup.buttons.matching(NSPredicate(format: "label == %@", "Rectangle"))
            .firstMatch
        let markFrame = mark.frame

        var reached = false
        for _ in 0..<8 where !reached {
            app.typeKey(XCUIKeyboardKey.tab.rawValue, modifierFlags: [])
            reached = (stroke.value(forKey: "hasKeyboardFocus") as? Bool) == true
        }
        XCTAssertTrue(reached, "Tab reaches the stroke style picker")
        app.typeKey(XCUIKeyboardKey.rightArrow.rawValue, modifierFlags: [])
        let handDrawn = element("annotation-mark-toolbar-hand-drawn", in: app)
        XCTAssertTrue(handDrawn.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertEqual(mark.frame, markFrame, "The arrow key picks a segment, not a nudge")
    }

    /// A capture that is mostly dim text gets the contrast warning, whose fix switches theme.
    @MainActor
    func testLegibilityBadgeWarnsAndItsFixSwitchesTheTheme() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.emptyEditor)
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let badge = element("theme-legibility-badge", in: app)
        XCTAssertFalse(badge.exists, "An empty document has nothing to warn about")

        editor.click()
        editor.typeText("// a capture that holds nothing but a comment")
        assertExists(badge, in: app, timeout: 5)
        badge.click()
        assertExists(element("theme-legibility-details", in: app), in: app, timeout: 3)
        let fix = element("theme-legibility-fix-button", in: app)
        assertExists(fix, in: app, timeout: 3)
        assertExists(element("theme-legibility-dismiss-button", in: app), in: app)
        fix.click()
        XCTAssertTrue(badge.waitForNonExistence(timeout: 5))
    }

    /// The recipe bar lists what changed, reverts it, and closes without restyling.
    @MainActor
    func testRecipeBarRevertsAndCloses() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-recipe-bar"])
        defer { app.terminate() }

        let bar = element("recipe-applied-bar", in: app)
        assertExists(bar, in: app, timeout: 8)
        let summary = element("recipe-bar-summary", in: app)
        assertExists(summary, in: app)
        summary.click()
        let changed = element("recipe-change-background", in: app)
        assertExists(changed, in: app, timeout: 3)
        assertExists(element("recipe-change-padding", in: app), in: app)
        assertExists(element("recipe-kept-theme", in: app), in: app)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(changed.waitForNonExistence(timeout: 3))
        let revert = element("recipe-bar-revert", in: app)
        assertHittable("recipe-bar-revert", in: app, "Revert should be reachable on the stage")
        XCTAssertTrue(revert.isEnabled, "The demo baseline differs by two style fields")
        revert.click()
        let disabled = NSPredicate(format: "isEnabled == false")
        expectation(for: disabled, evaluatedWith: revert)
        waitForExpectations(timeout: 3)

        element("recipe-bar-close", in: app).click()
        XCTAssertTrue(bar.waitForNonExistence(timeout: 3))
    }

    /// Tool shortcuts are ⌘-digit, so plain letters always type in the code editor and
    /// never switch tools, while ⌘2 (Arrow) still selects its tool with code focused.
    @MainActor
    func testAnnotationShortcutsDoNotHijackCodeTyping() throws {
        continueAfterFailure = false
        // An empty editor keeps the typed text exact.
        let app = launch(arguments: VitrineLaunchArguments.emptyEditor)
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        editor.click()
        editor.typeText("abc")

        let value = (editor.value as? String) ?? ""
        XCTAssertTrue(
            value.contains("abc"),
            "Tool-shortcut letters typed in the code editor must reach the text. Got: '\(value)'")
        let swatch = element("annotation-color-swatch", in: app)
        XCTAssertFalse(swatch.exists, "Typing in the code editor must not activate a draw tool")
        app.typeKey("2", modifierFlags: .command)
        XCTAssertTrue(
            swatch.waitForExistence(timeout: 3),
            "⌘2 should select the Arrow tool and reveal its color swatch")
    }

    @MainActor
    func testMagicBackgroundAppliesAndShuffles() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }

        XCTAssertTrue(element("code-editor-text-view", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(element("inspector-background-magic-shuffle", in: app).exists)
        assertHittable(
            "inspector-background-magic", in: app, "The Magic swatch must be reachable")
        element("inspector-background-magic", in: app).click()
        let shuffle = element("inspector-background-magic-shuffle", in: app)
        assertExists(shuffle, in: app, timeout: 3)
        // Only a preset prints a readout, so it leaves once the derived gradient applies.
        XCTAssertTrue(
            element("inspector-value-background", in: app).waitForNonExistence(timeout: 3))
        // Every variant has its own angle, so the custom-gradient angle shows the change.
        let angle = element("custom-gradient-angle", in: app)
        assertExists(angle, in: app, timeout: 3)
        let before = angle.value as? String
        shuffle.click()
        let changed = NSPredicate(format: "value != %@", before ?? "")
        wait(for: [expectation(for: changed, evaluatedWith: angle)], timeout: 3)
        assertExists(shuffle, in: app)

        // The panel ends with the mesh; picking it swaps the gradient editor for the mesh one.
        assertExists(element("inspector-background-magic-variant-0", in: app), in: app)
        assertHittable(
            "inspector-background-magic-mesh", in: app, "The mesh tile must be reachable")
        element("inspector-background-magic-mesh", in: app).click()
        assertExists(element("inspector-background-mesh-editor", in: app), in: app, timeout: 3)
        XCTAssertTrue(angle.waitForNonExistence(timeout: 3))
        assertExists(shuffle, in: app)
    }

    @MainActor
    func testPresetStripAppliesTheFolderRecipeAndSavesTheCurrentStyle() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--demo-presets"])
        defer { app.terminate() }

        let recipe = element("preset-folder-recipe", in: app)
        let inspector = element("editor-inspector", in: app)
        assertExists(element("inspector-preset-thumbnails", in: app), in: app, timeout: 8)
        // The recipe tile appears only once its file loads, so wait instead of reading it.
        for _ in 0..<5
        where !waitForHittableElement("preset-folder-recipe", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        assertHittable("preset-folder-recipe", in: app, "The folder's recipe must be reachable")
        assertExists(element("preset-thumbnail-builtin.sunset", in: app), in: app)
        recipe.click()
        let theme = element("inspector-value-theme", in: app)
        let applied = NSPredicate(format: "value == %@", "Nord")
        wait(for: [expectation(for: applied, evaluatedWith: theme)], timeout: 3)

        assertHittable("preset-save-current", in: app, "Save current must be reachable")
        element("preset-save-current", in: app).click()
        // The alert is a sheet; its field doesn't carry the identifier through.
        let prompt = app.windows.firstMatch.sheets.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 3), "Save current opens the name prompt")
        prompt.buttons["Cancel"].click()
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testPresetThumbnailApplies() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.emptyEditor)
        defer { app.terminate() }

        let editor = element("code-editor-text-view", in: app)
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let disclosure = element("inspector-disclosure-presets", in: app)
        assertExists(disclosure, in: app)
        XCTAssertFalse(element("inspector-preset-thumbnails", in: app).exists)

        // The section sits last, so scroll to it before opening it.
        let inspector = element("editor-inspector", in: app)
        for _ in 0..<5 where !disclosure.isHittable {
            inspector.swipeUp()
        }
        disclosure.click()
        assertExists(element("inspector-preset-thumbnails", in: app), in: app, timeout: 3)
        assertHittable(
            "preset-thumbnail-builtin.sunset", in: app, "A preset tile must be reachable")
        let sunset = element("preset-thumbnail-builtin.sunset", in: app)
        let theme = element("inspector-value-theme", in: app)
        let themeBefore = theme.value as? String
        let preview = element("editor-stage-preview", in: app)

        // Resting on a tile previews it on the stage without applying it.
        sunset.hover()
        assertExists(preview, in: app, timeout: 3)
        XCTAssertEqual(theme.value as? String, themeBefore, "A hover must not change the style")
        editor.hover()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 3), "Moving away ends the preview")

        sunset.hover()
        assertExists(preview, in: app, timeout: 3)
        sunset.click()
        let applied = NSPredicate(format: "value == %@", "Dracula")
        wait(for: [expectation(for: applied, evaluatedWith: theme)], timeout: 3)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 3), "A click applies the preview")
    }

    @MainActor
    func testGeneralPaneOpensOnTheDefaultLook() {
        continueAfterFailure = false
        let app = launch(arguments: ["--demo-destination"] + VitrineLaunchArguments.settings)
        defer { app.terminate() }
        let settings = SettingsRobot(testCase: self, app: app)
        assertExists(settings.generalPane, in: app, timeout: 8)
        let summary = element("settings-default-look-summary", in: app)
        assertExists(summary, in: app, timeout: 3)
        let spoken = [summary.label, summary.value as? String ?? ""].joined(separator: " ")
        XCTAssertTrue(
            spoken.contains("New captures start as Aurora, One Dark"), "Got: \(spoken)")
        XCTAssertTrue(spoken.contains("X / Twitter") && spoken.contains("by 900"), "Got: \(spoken)")
        element("settings-default-look-edit-button", in: app).click()
        assertExists(element("settings-style-pane", in: app), in: app, timeout: 3)
    }

    @MainActor
    func testStylePaneShowsDestinationPresetPicker() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.settings)
        defer { app.terminate() }
        let settings = SettingsRobot(testCase: self, app: app)
        assertExists(settings.generalPane, in: app, timeout: 8)
        _ = settings.open(navigation: "settings-nav-style", pane: "settings-style-pane")
        assertExists(element("destination-preset-picker", in: app), in: app, timeout: 3)
        let scope = element("settings-style-scope", in: app)
        assertExists(scope, in: app)
        XCTAssertEqual(
            (scope.value as? String).flatMap { $0.isEmpty ? nil : $0 } ?? scope.label,
            "Defaults for new windows and captures. Open editors keep their own style.")
        for id in ["twitter", "linkedin", "opengraph", "keynote", "docs", "transparent-slide"] {
            assertHittable(
                "settings-destination-\(id)", in: app, "Every destination should be reachable")
        }
        let slide = element("settings-destination-transparent-slide", in: app)
        slide.click()
        XCTAssertTrue(slide.isSelected)
        _ = settings.open(navigation: "settings-nav-general", pane: "settings-general-pane")
        _ = settings.open(navigation: "settings-nav-style", pane: "settings-style-pane")
        XCTAssertTrue(element("settings-destination-transparent-slide", in: app).isSelected)
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = "style-defaults"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Choosing a gallery card selects that association for the Manage actions.
    @MainActor
    func testRecipeGalleryCardSelectsTheAssociation() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.settings + ["--demo-recipe-gallery"])
        defer { app.terminate() }
        let settings = SettingsRobot(testCase: self, app: app)
        settings.open(navigation: "settings-nav-library", pane: "settings-library-pane")
        assertExists(element("workspace-recipe-gallery", in: app), in: app, timeout: 5)
        assertExists(element("workspace-recipe-card-2", in: app), in: app, timeout: 3)
        let apply = element("apply-workspace-recipe-button", in: app)
        XCTAssertFalse(apply.isEnabled, "Nothing is selected before a card is chosen")

        assertHittable("workspace-recipe-card-0", in: app, "A gallery card should be reachable")
        element("workspace-recipe-card-0", in: app).click()
        let enabled = expectation(
            for: NSPredicate(format: "isEnabled == true"), evaluatedWith: apply)
        let pickerShowsCard = expectation(
            for: NSPredicate(format: "value CONTAINS %@", "pr-review.vitrine-recipe.json"),
            evaluatedWith: element("workspace-recipe-picker", in: app))
        wait(for: [enabled, pickerShowsCard], timeout: 3)
    }

    /// Deletion, default replacement and reload are unit-tested in `LibraryDeletionTests`;
    /// this proves the named confirmations keep Cancel as the safe default.
    @MainActor
    func testLibraryDeletionRequiresNamedConfirmation() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.settings)
        defer { app.terminate() }
        let settings = SettingsRobot(testCase: self, app: app)
        assertExists(settings.generalPane, in: app, timeout: 8)
        settings.open(navigation: "settings-nav-library", pane: "settings-library-pane")
        assertExists(element("workspace-recipe-picker", in: app), in: app, timeout: 3)
        assertHittable(
            "add-workspace-recipe-button", in: app,
            "The workspace association action should be reachable")
        assertHittable(
            "export-workspace-recipe-button", in: app,
            "The portable recipe export action should be reachable")
        for command in ["validate-0", "render-0", "override-0", "multiSize-0", "terminal-2"] {
            assertExists(element("recipe-command-\(command)", in: app), in: app, timeout: 3)
        }
        assertExists(element("recipe-precedence-ladder", in: app), in: app, timeout: 3)
        assertExists(element("recipe-command-shell-integration-link", in: app), in: app, timeout: 3)

        element("save-style-preset-button", in: app).click()
        let presetName = app.windows.firstMatch.sheets.textFields.firstMatch
        assertExists(presetName, in: app, timeout: 3)
        presetName.click()
        presetName.typeKey("a", modifierFlags: .command)
        presetName.typeText("Deletion example")
        app.windows.firstMatch.sheets.buttons["Save"].click()
        let presetActions = element("style-preset-actions-menu", in: app)
        presetActions.click()
        chooseMenuItem("Apply", in: app)
        // Delete… disappears as it presents the dialog, so click its center.
        presetActions.click()
        chooseMenuItem("Delete…", in: app, clickingCenter: true)
        let presetSheet = app.windows.firstMatch.sheets.firstMatch
        XCTAssertTrue(presetSheet.waitForExistence(timeout: 3))
        XCTAssertTrue(
            presetSheet.staticTexts.matching(
                NSPredicate(
                    format: "value CONTAINS %@ OR label CONTAINS %@", "Deletion example",
                    "Deletion example")
            ).firstMatch.exists)
        // Return is deliberately the safe choice, not implicit deletion.
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(presetSheet.waitForNonExistence(timeout: 3))
        let presetPicker = element("style-preset-picker", in: app)
        XCTAssertEqual(presetPicker.value as? String, "Deletion example")
        presetActions.click()
        chooseMenuItem("Delete…", in: app, clickingCenter: true)
        XCTAssertTrue(presetSheet.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertEqual(presetPicker.value as? String, "Deletion example")
        // Return holds Cancel's key equivalent, so Escape leaves the dialog up.
        if presetSheet.exists { presetSheet.buttons["Cancel"].click() }
        XCTAssertTrue(presetSheet.waitForNonExistence(timeout: 3))
        presetActions.click()
        chooseMenuItem("Delete…", in: app, clickingCenter: true)
        app.windows.firstMatch.sheets.buttons["Delete Preset"].click()
        // With nothing selected the menu still opens, its preset actions disabled.
        presetActions.click()
        XCTAssertTrue(app.menuItems["Delete…"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.menuItems["Delete…"].isEnabled)
        app.typeKey(.escape, modifierFlags: [])
        presetPicker.click()
        XCTAssertTrue(presetPicker.menuItems.firstMatch.waitForExistence(timeout: 3))
        XCTAssertFalse(presetPicker.menuItems["Deletion example"].exists)
        app.typeKey(.escape, modifierFlags: [])

        element("new-custom-theme-button", in: app).click()
        let themeName = element("custom-theme-name-field", in: app)
        assertExists(themeName, in: app, timeout: 3)
        themeName.click()
        themeName.typeKey("a", modifierFlags: .command)
        themeName.typeText("Theme deletion example")
        app.windows.firstMatch.sheets.buttons["Save"].click()
        element("delete-custom-theme-button", in: app).click()
        let themeSheet = app.windows.firstMatch.sheets.firstMatch
        XCTAssertTrue(themeSheet.waitForExistence(timeout: 3))
        XCTAssertTrue(
            themeSheet.staticTexts.matching(
                NSPredicate(
                    format: "value CONTAINS %@ OR label CONTAINS %@", "Theme deletion example",
                    "Theme deletion example")
            ).firstMatch.exists)
        themeSheet.buttons["Cancel"].click()
        XCTAssertEqual(
            element("custom-theme-picker", in: app).value as? String, "Theme deletion example")
        element("delete-custom-theme-button", in: app).click()
        app.windows.firstMatch.sheets.buttons["Delete Theme"].click()
        XCTAssertTrue(element("custom-theme-picker", in: app).waitForNonExistence(timeout: 3))
        settings.open(navigation: "settings-nav-style", pane: "settings-style-pane")
        XCTAssertTrue(app.buttons["One Dark"].isSelected)
    }

    @MainActor
    func testBrandKitPaneAndFreePlacementDragHandle() {
        continueAfterFailure = false
        let app = launch(
            arguments: ["--demo-brand-kit-free", "--open-settings"],
            environment: ["VITRINE_PRO_UNLOCK": "1"])
        defer { app.terminate() }

        // Brand Kit (PRO) is its own sidebar pane, but free placement is dragged on the
        // Style pane's live preview, which must expose a real drag target.
        assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
        element("settings-nav-brandKit", in: app).click()
        assertExists(element("settings-brandkit-pane", in: app), in: app, timeout: 3)
        assertExists(element("settings-brand-kit-controls", in: app), in: app, timeout: 3)
        element("settings-nav-style", in: app).click()
        assertExists(element("settings-style-pane", in: app), in: app, timeout: 3)
        assertHittable(
            "brand-kit-free-drag-handle", in: app,
            "Free Brand Kit placement should expose a reachable preview drag handle")
    }

    @MainActor
    func testCarouselSheetShowsSplitCueAndOutputControls() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--open-carousel-export"],
            environment: ["VITRINE_PRO_UNLOCK": "1"])
        defer { app.terminate() }

        assertExists(element("carousel-export-sheet", in: app), in: app, timeout: 8)
        for identifier in [
            "carousel-prefer-blank-lines", "carousel-line-numbers", "carousel-page-badge",
            "carousel-continuation-cue", "carousel-folder-path", "carousel-folder-change",
            "carousel-output-summary", "carousel-filmstrip", "carousel-slide-tile-0",
            "carousel-show-dividers", "carousel-slide-size", "carousel-output-format",
            "carousel-caption-field", "carousel-caption-count", "carousel-cover-toggle",
            "carousel-outro-toggle",
        ] {
            assertExists(element(identifier, in: app), in: app, timeout: 3)
        }
        // The demo fits one slide; fewer lines per slide put a break between two.
        XCTAssertFalse(element("carousel-break-0", in: app).exists)
        let fewerLines = element("carousel-lines-stepper", in: app).decrementArrows.firstMatch
        // At 7 lines the blank-line break leaves a slide short; at 6 the warning goes.
        for _ in 0..<5 { fewerLines.click() }
        let shortWarning = element("carousel-short-warning", in: app)
        assertExists(shortWarning, in: app, timeout: 3)
        fewerLines.click()
        XCTAssertTrue(shortWarning.waitForNonExistence(timeout: 3))
        assertExists(element("carousel-break-0", in: app), in: app, timeout: 3)
        assertExists(element("carousel-break-hint", in: app), in: app, timeout: 3)
        XCTAssertFalse(element("carousel-cover-tile", in: app).exists)
        element("carousel-cover-toggle", in: app).click()
        assertExists(element("carousel-cover-tile", in: app), in: app, timeout: 3)
        let summary = element("carousel-output-summary", in: app)
        XCTAssertTrue(
            (summary.value as? String ?? summary.label).hasPrefix("carousel-01.png"),
            "The sheet must name the files it will write")
        let badge = element("carousel-page-badge", in: app)
        badge.click()
        let switchedOff = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == 0"), object: badge)
        XCTAssertEqual(XCTWaiter.wait(for: [switchedOff], timeout: 3), .completed)
        element("carousel-cancel", in: app).click()
        XCTAssertTrue(element("carousel-export-sheet", in: app).waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testCarouselSheetStatesTheRuleOnARefusedCapture() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.terminalEditor + ["--open-carousel-export"],
            environment: ["VITRINE_PRO_UNLOCK": "1"])
        defer { app.terminate() }

        assertExists(element("carousel-rule", in: app), in: app, timeout: 8)
        XCTAssertFalse(element("carousel-export-confirm", in: app).exists)
        XCTAssertFalse(element("carousel-filmstrip", in: app).exists)
        element("carousel-cancel", in: app).click()
        XCTAssertTrue(element("carousel-export-sheet", in: app).waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testMultiSizeSheetEstimatesTheSelectedSizes() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--open-multi-size-export"],
            environment: ["VITRINE_PRO_UNLOCK": "1"])
        defer { app.terminate() }
        assertExists(element("multi-size-export-sheet", in: app), in: app, timeout: 8)

        // A static text exposes what VoiceOver reads as its value, once every size is measured.
        let estimate = element("multi-size-size-estimate", in: app)
        let measured = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "about"), object: estimate)
        XCTAssertEqual(
            XCTWaiter().wait(for: [measured], timeout: 20), .completed,
            "It reads \(String(describing: estimate.value))")

        // A click on a rendered tile sets the focal point every size shares; Clear removes it.
        assertExists(element("multi-size-board", in: app), in: app, timeout: 3)
        let clearFocalPoint = element("multi-size-focal-clear", in: app)
        XCTAssertFalse(clearFocalPoint.exists)
        let tile = element("multi-size-tile-linkedin", in: app)
        assertExists(tile, in: app, timeout: 20)
        tile.click()
        assertExists(clearFocalPoint, in: app, timeout: 3)
        let placed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value CONTAINS %@", "across"), object: tile)
        XCTAssertEqual(
            XCTWaiter().wait(for: [placed], timeout: 3), .completed,
            "It reads \(String(describing: tile.value))")
        clearFocalPoint.click()
        XCTAssertTrue(clearFocalPoint.waitForNonExistence(timeout: 3))

        // Option-click crops one size on its own, leaving the shared point unset; its tag resets it.
        let openGraph = element("multi-size-tile-opengraph", in: app)
        assertExists(openGraph, in: app, timeout: 20)
        XCUIElement.perform(withKeyModifiers: .option) { openGraph.click() }
        let ownCrop = element("multi-size-own-crop-opengraph", in: app)
        assertExists(ownCrop, in: app, timeout: 3)
        XCTAssertFalse(element("multi-size-focal-value", in: app).exists)
        let own = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value BEGINSWITH %@", "Own crop"), object: openGraph)
        XCTAssertEqual(
            XCTWaiter().wait(for: [own], timeout: 3), .completed,
            "It reads \(String(describing: openGraph.value))")
        ownCrop.click()
        XCTAssertTrue(ownCrop.waitForNonExistence(timeout: 3))

        // With nothing selected there is nothing to estimate or export.
        element("multi-size-select-none", in: app).click()
        let cleared = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "NOT (value CONTAINS %@)", "about"), object: estimate)
        XCTAssertEqual(XCTWaiter().wait(for: [cleared], timeout: 3), .completed)
        assertExists(element("multi-size-select-all", in: app), in: app, timeout: 3)
        XCTAssertFalse(element("multi-size-export-confirm", in: app).isEnabled)
    }

    /// One license round trip: activation dismisses the paywall and unlocks Brand Kit,
    /// then deactivation relocks it in the same running app without a network. The
    /// partial-activation failure is unit-tested in `EntitlementsTests`.
    @MainActor
    func testLicenseActivationAndDeactivationUpdateProInPlace() {
        continueAfterFailure = false
        let app = launch(
            arguments: VitrineLaunchArguments.settings,
            environment: ["VITRINE_MANAGED_LICENSE_UI_TEST": "activation-success"])
        defer { app.terminate() }
        assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
        element("settings-nav-brandKit", in: app).click()
        let unlock = app.buttons["Unlock Vitrine PRO"]
        assertExists(unlock, in: app, timeout: 3)
        unlock.click()
        let field = app.secureTextFields["pro-license-field"]
        assertExists(field, in: app, timeout: 3)
        field.click()
        field.typeText("vitrine-ui-test-key")
        element("pro-activate-button", in: app).click()
        XCTAssertTrue(element("pro-paywall-sheet", in: app).waitForNonExistence(timeout: 3))
        assertExists(element("settings-brand-kit-controls", in: app), in: app, timeout: 3)

        element("settings-nav-about", in: app).click()
        let aboutPane = element("settings-about-pane", in: app)
        assertExists(aboutPane, in: app, timeout: 3)
        let licenseSection = element("license-management-section", in: app)
        assertExists(licenseSection, in: app, timeout: 3)
        assertExists(
            app.staticTexts["Vitrine PRO is active on this Mac."], in: app, timeout: 3)
        assertHittable(
            "deactivate-license-button",
            in: app,
            "An active managed license must expose its deactivation action")
        let activeAttachment = XCTAttachment(screenshot: aboutPane.screenshot())
        activeAttachment.name = "managed-license-active"
        activeAttachment.lifetime = .keepAlways
        add(activeAttachment)

        element("deactivate-license-button", in: app).click()
        // macOS mirrors confirmation actions into the Touch Bar accessibility tree.
        // Scope to the visible sheet so automation never chooses that non-clickable duplicate.
        let confirm = app.sheets.buttons["Deactivate This Mac"].firstMatch
        assertExists(confirm, in: app, timeout: 3)
        confirm.click()

        let success = app.staticTexts["Vitrine PRO was deactivated on this Mac."].firstMatch
        assertExists(success, in: app, timeout: 5)
        let resultSheet = app.sheets.firstMatch
        assertExists(resultSheet, in: app, timeout: 3)
        let resultAttachment = XCTAttachment(screenshot: resultSheet.screenshot())
        resultAttachment.name = "managed-license-deactivated"
        resultAttachment.lifetime = .keepAlways
        add(resultAttachment)

        let acknowledge = app.sheets.buttons["OK"].firstMatch
        assertExists(acknowledge, in: app, timeout: 3)
        acknowledge.click()
        XCTAssertTrue(
            licenseSection.waitForNonExistence(timeout: 3),
            "A deactivated managed license must disappear from About")

        element("settings-nav-brandKit", in: app).click()
        let brandKitPane = element("settings-brandkit-pane", in: app)
        assertExists(brandKitPane, in: app, timeout: 3)
        assertExists(element("settings-brand-kit-upsell", in: app), in: app, timeout: 3)
        assertExists(element("brand-kit-locked-preview", in: app), in: app, timeout: 3)
        assertHittable(
            "brand-kit-unlock-button", in: app, "The locked pane should offer the unlock")
        XCTAssertTrue(
            element("settings-brand-kit-controls", in: app).waitForNonExistence(timeout: 2),
            "Deactivation must re-lock Brand Kit in the same running app")
        let relockedAttachment = XCTAttachment(screenshot: brandKitPane.screenshot())
        relockedAttachment.name = "managed-license-brand-kit-relocked"
        relockedAttachment.lifetime = .keepAlways
        add(relockedAttachment)
    }

    @MainActor
    func testGeneralAndInputPanesExposeTheirDefaults() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.settings)
        defer { app.terminate() }

        assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
        assertExists(app.staticTexts["Global hotkey"], in: app, timeout: 3)
        assertExists(app.staticTexts["Hotkey runs"], in: app, timeout: 3)
        assertExists(element("launch-at-login-toggle", in: app), in: app)
        // The Input pane carries the editor's tidy-on-paste switch and the opt-in
        // loopback capture, which must start off.
        element("settings-nav-input", in: app).click()
        assertExists(element("settings-input-pane", in: app), in: app, timeout: 3)
        assertExists(element("reindent-on-paste-toggle", in: app), in: app, timeout: 3)
        let loopback = element("web-allow-loopback-toggle", in: app)
        assertExists(loopback, in: app, timeout: 3)
        XCTAssertEqual(loopback.value as? Int, 0, "Loopback capture must default to off")
    }

    /// Keyboard focus and arrow keys are covered with real AppKit events in
    /// `SegmentedPickerFocusTests`; this checks the selection semantics and the
    /// metadata controls behind the "Lines & header" segment.
    @MainActor
    func testStylePaneExposesAccessibleMetadataControls() {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.settings)
        defer { app.terminate() }

        assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
        element("settings-nav-style", in: app).click()
        assertExists(element("settings-style-pane", in: app), in: app, timeout: 3)
        let appearance = element("style-subtab-appearance", in: app)
        let lines = element("style-subtab-lines", in: app)
        let background = element("style-subtab-background", in: app)
        assertExists(appearance, in: app, timeout: 3)
        assertExists(element("settings-terminal-palette-picker", in: app), in: app)
        assertExists(element("settings-terminal-cursor-picker", in: app), in: app)
        assertExists(element("settings-padding-balance-toggle", in: app), in: app)
        lines.click()
        XCTAssertTrue(lines.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertFalse(appearance.isSelected)
        assertExists(element("metadata-filename-field", in: app), in: app, timeout: 3)
        assertExists(element("metadata-title-field", in: app), in: app)
        assertExists(element("metadata-caption-field", in: app), in: app)
        assertExists(element("metadata-language-badge-toggle", in: app), in: app)
        background.click()
        XCTAssertTrue(background.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertFalse(lines.isSelected)
        assertExists(element("background-kind-picker", in: app), in: app, timeout: 3)
        appearance.click()
        XCTAssertTrue(appearance.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    // MARK: - Web Snapshot

    @MainActor
    func testWebSnapshotRendersAndCopiesMultipleLocalHTMLViewports() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let app = launch(arguments: VitrineLaunchArguments.deterministicWebSnapshot)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }
        let web = WebSnapshotRobot(testCase: self, app: app)

        let window = web.window
        assertExists(window, in: app, timeout: 8)
        assertExists(web.inspector, in: app, timeout: 3)
        assertExists(web.previewStage, in: app, timeout: 3)

        let htmlMode = web.htmlMode
        assertExists(htmlMode, in: app, timeout: 3)
        htmlMode.click()

        // SwiftUI exposes both the placeholder StaticText and the editable TextView
        // with this identifier. Resolve the typed control so actions never face an
        // ambiguous any-element query.
        let editor = web.htmlEditor
        assertExists(editor, in: app, timeout: 3)
        editor.click()
        let html = """
            <!doctype html><html><head><meta name="viewport" content="width=device-width">
            <style>
            *{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;
            background:#0b1020;color:#f8fafc;font-family:-apple-system}main{text-align:center;
            padding:48px}h1{margin:0 0 12px;font-size:64px}p{margin:0;color:#a7f3d0;font-size:24px}
            @media(max-width:600px){h1{font-size:38px}p{font-size:18px}}
            </style></head><body><main><h1>Vitrine Web Journey</h1><p>Rendered locally.</p>
            </main></body></html>
            """
        XCTAssertTrue(pasteboard.setString(html, forType: .string))
        editor.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(
            (editor.value as? String)?.contains("Vitrine Web Journey") == true,
            "The local HTML fixture must reach the editable source field")

        let social = web.viewport("openGraph")
        let desktop = web.viewport("desktop")
        let mobile = web.viewport("mobile")
        for chip in [social, desktop, mobile] {
            assertExists(chip, in: app, timeout: 3)
        }
        XCTAssertTrue(social.isSelected, "The default Social viewport must remain selected")
        desktop.click()
        mobile.click()
        XCTAssertTrue(desktop.isSelected, "Desktop must join the capture set")
        XCTAssertTrue(mobile.isSelected, "Mobile must join the capture set")

        assertHittable(
            "web-snapshot-capture-button", in: app,
            "Local HTML should enable the Web Snapshot render action")
        web.captureButton.click()

        let results = web.results
        assertExists(results, in: app, timeout: 20)
        for identifier in [
            "web-snapshot-result-board", "web-snapshot-result-openGraph",
            "web-snapshot-result-desktop", "web-snapshot-result-mobile",
        ] {
            assertHittable(
                identifier, in: app,
                "A successful multi-viewport render must expose result \(identifier)",
                timeout: 5)
        }
        XCTAssertTrue(
            element("web-snapshot-result-board", in: app).isSelected,
            "The responsive board must be the default multi-viewport result")

        for identifier in [
            "web-snapshot-export-all-button", "web-snapshot-save-button",
            "web-snapshot-share-button", "web-snapshot-copy-button",
        ] {
            assertHittable(
                identifier, in: app,
                "Rendered Web Snapshot action \(identifier) must be enabled",
                timeout: 5)
        }

        let mobileResult = web.result("mobile")
        mobileResult.click()
        let selectedDeadline = Date().addingTimeInterval(3)
        while !mobileResult.isSelected, Date() < selectedDeadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(mobileResult.isSelected, "Selecting Mobile must update the export target")

        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "web-snapshot-multi-viewport-render"
        attachment.lifetime = .keepAlways
        add(attachment)

        web.exportAction("copy").click()
        assertExists(element("capture-hud", in: app), in: app, timeout: 3)

        let copyDeadline = Date().addingTimeInterval(6)
        var copiedImage: NSBitmapImageRep?
        repeat {
            if let data = pasteboard.data(forType: .png) {
                copiedImage = NSBitmapImageRep(data: data)
            }
            if copiedImage != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < copyDeadline

        let copied = try XCTUnwrap(copiedImage, "Copy image did not place a PNG on the pasteboard")
        XCTAssertEqual(copied.pixelsWide, 780)
        XCTAssertEqual(copied.pixelsHigh, 1688)
    }

    // MARK: - Social Card

    @MainActor
    func testSocialCardEditsTemplateAndCopiesRenderedPNG() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()

        let app = launch(arguments: ["--skip-onboarding", "--open-social-card"])
        defer {
            app.terminate()
            pasteboard.clearContents()
        }

        let window = element("social-card-window", in: app)
        assertExists(window, in: app, timeout: 8)
        assertExists(element("social-card-inspector", in: app), in: app, timeout: 3)
        assertExists(element("social-card-preview-stage", in: app), in: app, timeout: 3)
        assertExists(element("social-card-size-capsule", in: app), in: app, timeout: 3)
        assertExists(app.buttons["social-card-use-editor-code"], in: app, timeout: 3)

        let copyButton = app.buttons["social-card-copy-button"]
        let saveButton = app.buttons["social-card-save-button"]
        let shareButton = app.buttons["social-card-share-button"]
        for button in [copyButton, saveButton, shareButton] {
            assertExists(button, in: app, timeout: 3)
            XCTAssertFalse(button.isEnabled, "An empty card must not enable image export")
        }

        let title = app.textFields["social-card-title-field"]
        let subtitle = app.textFields["social-card-subtitle-field"]
        assertExists(title, in: app, timeout: 3)
        assertExists(subtitle, in: app, timeout: 3)
        title.click()
        title.typeText("Ship reliable macOS visuals")
        subtitle.click()
        subtitle.typeText("Local, deterministic, and ready to share")

        // The shared inspector code field exposes a real AppKit TextView. Paste the
        // multiline fixture in one operation so keyboard-layout differences cannot
        // alter braces, punctuation, or indentation under automation.
        let excerpt = app.textViews["social-card-excerpt-editor"]
        assertExists(excerpt, in: app, timeout: 3)
        let code = """
            struct ReleaseGate {
                let platform = "macOS"
                let testsAreGreen = true
            }
            """
        XCTAssertTrue(pasteboard.setString(code, forType: .string))
        excerpt.click()
        excerpt.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(
            (excerpt.value as? String)?.contains("ReleaseGate") == true,
            "The code fixture must reach the Social Card excerpt editor")

        let standard = app.buttons["social-card-template-standard"]
        let codeFocus = app.buttons["social-card-template-codeFocus"]
        assertExists(standard, in: app, timeout: 3)
        assertExists(codeFocus, in: app, timeout: 3)
        XCTAssertTrue(standard.isSelected, "A fresh Social Card must start on Standard")
        codeFocus.click()
        XCTAssertTrue(codeFocus.isSelected, "Selecting Code focus must update the working card")

        for identifier in [
            "social-card-copy-button", "social-card-save-button", "social-card-share-button",
        ] {
            assertHittable(
                identifier, in: app,
                "A renderable Social Card must enable action \(identifier)", timeout: 5)
        }

        let attachment = XCTAttachment(screenshot: window.screenshot())
        attachment.name = "social-card-code-focus-render"
        attachment.lifetime = .keepAlways
        add(attachment)

        copyButton.click()
        assertExists(element("capture-hud", in: app), in: app, timeout: 3)

        let copyDeadline = Date().addingTimeInterval(6)
        var copiedImage: NSBitmapImageRep?
        repeat {
            if let data = pasteboard.data(forType: .png) {
                copiedImage = NSBitmapImageRep(data: data)
            }
            if copiedImage != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < copyDeadline

        let copied = try XCTUnwrap(copiedImage, "Copy card did not place a PNG on the pasteboard")
        XCTAssertEqual(copied.pixelsWide, 2400)
        XCTAssertEqual(copied.pixelsHigh, 1260)
    }

    @MainActor
    func testCardLinkFillsTheSocialCardTemplate() {
        continueAfterFailure = false
        let app = launch(arguments: [
            "--skip-onboarding", "--open-card-url",
            "vitrine://card?template=announcement&title=Vitrine%201.3.0&handle=%40jane",
        ])
        defer { app.terminate() }
        assertExists(element("social-card-window", in: app), in: app, timeout: 8)
        let title = app.textFields["social-card-title-field"]
        assertExists(title, in: app, timeout: 3)
        XCTAssertEqual(title.value as? String, "Vitrine 1.3.0")
        XCTAssertEqual(app.textFields["social-card-author-field"].value as? String, "@jane")
        XCTAssertTrue(app.buttons["social-card-template-headline"].isSelected)

        // The replaced card is kept, so the toolbar can put it back.
        let restore = app.buttons["social-card-restore-button"]
        assertExists(restore, in: app, timeout: 3)
        restore.click()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 3))
        XCTAssertNotEqual(title.value as? String, "Vitrine 1.3.0")
        XCTAssertTrue(app.buttons["social-card-template-standard"].isSelected)
    }

    @MainActor
    func testPaletteOpensASocialCardFromATemplate() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--open-command-palette"])
        defer { app.terminate() }
        let field = element("command-palette-field", in: app)
        assertExists(field, in: app, timeout: 8)
        field.typeText("card snippet")
        let command = element("command-palette-command-card.snippet", in: app)
        XCTAssertTrue(command.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.typeKey(.return, modifierFlags: [])
        assertExists(element("social-card-window", in: app), in: app, timeout: 5)
        let codeFocus = app.buttons["social-card-template-codeFocus"]
        assertExists(codeFocus, in: app, timeout: 3)
        XCTAssertTrue(codeFocus.isSelected, "The Snippet template draws with Code focus")
        XCTAssertFalse(
            (app.textViews["social-card-excerpt-editor"].value as? String ?? "").isEmpty,
            "The palette fills the card with the editor's code")
    }

    @MainActor
    func testMainMenuExposesPrimaryCommands() {
        continueAfterFailure = false
        let app = launch(arguments: ["--demo", "--open-editor", "--standard-activation"])
        defer { app.terminate() }

        // The editor window makes the app active, so its agent-app main menu bar
        // is shown. Assert the standard top-level menus exist.
        let editor = element("editor-window", in: app)
        assertExists(editor, in: app, timeout: 8)
        makeFrontmostForMenuBarAccess(app, clicking: editor)
        let menuBar = app.menuBars.firstMatch
        XCTAssertTrue(menuBar.waitForExistence(timeout: 5), "Main menu bar is missing")

        for title in ["File", "Edit", "View", "Window", "Help"] {
            XCTAssertTrue(
                menuBar.menuBarItems[title].exists, "Missing top-level menu: \(title)")
        }

        // The File menu carries the capture/editor/export commands that mirror the
        // editor toolbar — the heart of 's "menu command parity".
        menuBar.menuBarItems["File"].click()
        let fileMenu = menuBar.menuBarItems["File"].menus.firstMatch
        XCTAssertTrue(fileMenu.waitForExistence(timeout: 3))
        for title in [
            "New Capture from Clipboard", "Open Editor", "Copy Image", "Save Image…",
            "Share Image…",
        ] {
            XCTAssertTrue(
                fileMenu.menuItems[title].exists, "Missing File-menu command: \(title)")
        }
        // Close the menu without invoking anything.
        menuBar.menuBarItems["File"].click()

        menuBar.menuBarItems["Help"].click()
        let helpMenu = menuBar.menuBarItems["Help"].menus.firstMatch
        XCTAssertTrue(helpMenu.waitForExistence(timeout: 3))
        for title in ["Vitrine Help", "What's New"] {
            XCTAssertTrue(
                helpMenu.menuItems[title].exists, "Missing Help-menu command: \(title)")
        }
        menuBar.menuBarItems["Help"].click()
    }

    @MainActor
    func testRecentsCopiesSourceAndRendersWithDestinationPreset() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("sentinel", forType: .string))

        let app = launch(arguments: VitrineLaunchArguments.populatedRecent)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }

        assertExists(element("recents-card", in: app), in: app, timeout: 8)
        assertHittable(
            "recents-preset-picker", in: app,
            "A recent capture should expose its actions menu")
        element("recents-preset-picker", in: app).click()
        chooseMenuItem("Copy Source", in: app)

        let sourceDeadline = Date().addingTimeInterval(3)
        while pasteboard.string(forType: .string) == "sentinel", Date() < sourceDeadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        let copied = pasteboard.string(forType: .string)
        XCTAssertTrue(copied?.contains("struct DestinationCard: View") == true)
        XCTAssertTrue(copied?.contains("Text(title)") == true)
        XCTAssertNil(pasteboard.data(forType: .png))

        element("recents-preset-picker", in: app).click()
        chooseMenuItem("OpenGraph 1200×630", in: app)

        let deadline = Date().addingTimeInterval(6)
        var representation: NSBitmapImageRep?
        repeat {
            if let data = pasteboard.data(forType: .png) {
                representation = NSBitmapImageRep(data: data)
            }
            if representation != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline

        let rendered = try XCTUnwrap(representation, "Recent preset did not copy a PNG")
        XCTAssertEqual(rendered.pixelsWide, 1200)
        XCTAssertEqual(rendered.pixelsHigh, 630)
    }

    @MainActor
    func testRecentsCreatesAnEditableComparisonBoard() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let app = launch(
            arguments: VitrineLaunchArguments.recents,
            environment: ["VITRINE_RECENTS_TEST_MAX_WIDTH": "560"])
        defer {
            app.terminate()
            pasteboard.clearContents()
        }

        let cards = app.descendants(matching: .any).matching(identifier: "recents-card")
        XCTAssertEqual(cards.count, 3)
        assertHittable(
            "recents-compare-button", in: app,
            "Recents should expose the explicit comparison selection mode")
        let search = element("recents-search-field", in: app)
        search.click()
        search.typeText("Rust")
        hittableElement("recents-compare-button", in: app).click()
        XCTAssertEqual(search.value as? String, "Rust")
        XCTAssertFalse(search.isEnabled)
        element("recents-compare-cancel", in: app).click()
        XCTAssertEqual(search.value as? String, "Rust")
        search.click()
        search.typeKey("a", modifierFlags: .command)
        search.typeKey(.delete, modifierFlags: [])
        hittableElement("recents-compare-button", in: app).click()

        cards.element(boundBy: 0).click()
        cards.element(boundBy: 1).click()
        XCTAssertEqual(
            app.descendants(matching: .any).matching(
                identifier: "recents-comparison-selection"
            ).count, 2)

        assertHittable(
            "recents-create-comparison-button", in: app,
            "Two selected captures should enable board creation")
        element("recents-create-comparison-button", in: app).click()

        assertExists(element("comparison-board-window", in: app), in: app, timeout: 8)
        assertExists(element("comparison-board-preview-stage", in: app), in: app, timeout: 5)
        assertExists(element("comparison-board-inspector", in: app), in: app)
        assertHittable(
            "comparison-board-copy-button", in: app,
            "A valid board should expose its primary copy action")

        let firstLabel = element("comparison-board-label-0", in: app)
        assertExists(firstLabel, in: app)
        firstLabel.click()
        firstLabel.typeKey("a", modifierFlags: .command)
        firstLabel.typeText("Original")
        XCTAssertEqual(firstLabel.value as? String, "Original")

        // The caption on the board and the inspector row edit the same string.
        assertHittable(
            "comparison-board-caption-0", in: app,
            "The rendered caption should be clickable once the preview draws")
        element("comparison-board-caption-0", in: app).click()
        let inlineLabel = element("comparison-board-inline-label-0", in: app)
        assertExists(inlineLabel, in: app, timeout: 3)
        assertExists(element("comparison-board-inline-detail-0", in: app), in: app)
        inlineLabel.click()
        inlineLabel.typeKey("a", modifierFlags: .command)
        inlineLabel.typeText("On the board")
        assertValue("On the board", of: firstLabel)
        inlineLabel.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(inlineLabel.waitForNonExistence(timeout: 3))

        // Moving directly to another caption keeps each capture's text.
        let secondLabel = element("comparison-board-label-1", in: app)
        let secondValue = try XCTUnwrap(secondLabel.value as? String)
        element("comparison-board-caption-0", in: app).click()
        assertExists(inlineLabel, in: app, timeout: 3)
        inlineLabel.click()
        inlineLabel.typeKey("a", modifierFlags: .command)
        inlineLabel.typeText("First caption")
        assertValue("First caption", of: firstLabel)
        element("comparison-board-caption-1", in: app).click()
        let secondInline = element("comparison-board-inline-label-1", in: app)
        assertExists(secondInline, in: app, timeout: 3)
        XCTAssertTrue(inlineLabel.waitForNonExistence(timeout: 3))
        assertValue("First caption", of: firstLabel)
        assertValue(secondValue, of: secondLabel)

        secondInline.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(secondInline.waitForNonExistence(timeout: 3), "Escape closes the field")

        element("comparison-board-caption-0", in: app).click()
        assertExists(inlineLabel, in: app, timeout: 3)
        element("comparison-board-preview-stage", in: app)
            .coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.04)).click()
        XCTAssertTrue(inlineLabel.waitForNonExistence(timeout: 3), "A stage click closes the field")

        element("comparison-board-caption-0", in: app).click()
        assertExists(inlineLabel, in: app, timeout: 3)
        secondLabel.click()
        XCTAssertTrue(
            inlineLabel.waitForNonExistence(timeout: 3), "An inspector field takes over the edit")

        for control in [
            "comparison-board-summary", "comparison-board-size-picker",
            "comparison-board-gap-slider", "comparison-board-footer-toggle",
            "comparison-board-background-vitrine", "comparison-board-background-card",
            "comparison-board-background-aurora", "comparison-board-background-transparent",
        ] {
            assertExists(element(control, in: app), in: app)
        }
        element("comparison-board-background-aurora", in: app).click()
        XCTAssertTrue(
            element("comparison-board-background-aurora", in: app)
                .wait(for: \.isSelected, toEqual: true, timeout: 3),
            "The chosen board background should read as selected")
        let footer = element("comparison-board-footer-toggle", in: app)
        footer.click()
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [
                    XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "value == 1 OR value == '1'"),
                        object: footer)
                ],
                timeout: 3),
            .completed, "The footer switch should turn on")

        element("comparison-board-copy-button", in: app).click()
        let copyDeadline = Date().addingTimeInterval(6)
        var copied: NSBitmapImageRep?
        repeat {
            if let data = pasteboard.data(forType: .png) {
                copied = NSBitmapImageRep(data: data)
            }
            if copied != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < copyDeadline
        let board = try XCTUnwrap(copied, "Comparison board did not copy a PNG")
        XCTAssertGreaterThan(board.pixelsWide, 1_000)
        XCTAssertGreaterThan(board.pixelsHigh, 500)

        // Scenes stay collapsed until needed, then save/list/export views and remove cleanly.
        hittableElement("comparison-board-disclosure-scenes", in: app).click()
        for control in [
            "comparison-board-view-zoom-slider", "comparison-board-view-x-slider",
            "comparison-board-view-y-slider", "comparison-board-export-scenes-png",
        ] {
            assertExists(element(control, in: app), in: app, timeout: 3)
        }
        let scenePDF = element("comparison-board-export-scenes-pdf", in: app)
        XCTAssertFalse(scenePDF.isEnabled, "Nothing to export before a scene exists")
        hittableElement("comparison-board-add-scene-button", in: app).click()
        hittableElement("comparison-board-add-scene-button", in: app).click()
        let secondScene = element("comparison-board-scene-name-1", in: app)
        assertExists(secondScene, in: app, timeout: 3)
        for control in [
            "comparison-board-scene-name-0", "comparison-board-scene-duration-0",
            "comparison-board-scene-down-0", "comparison-board-scene-up-1",
        ] {
            assertExists(element(control, in: app), in: app)
        }
        XCTAssertTrue(
            scenePDF.wait(for: \.isEnabled, toEqual: true, timeout: 3),
            "A saved scene can be exported")

        // The presenter steps through the saved scenes and Escape closes it.
        hittableElement("comparison-board-present-button", in: app).click()
        let presenter = element("comparison-presenter-window", in: app)
        assertExists(presenter, in: app, timeout: 5)
        for control in [
            "comparison-presenter-scene", "comparison-presenter-clock",
            "comparison-presenter-play", "comparison-presenter-previous",
        ] {
            assertExists(element(control, in: app), in: app)
        }
        let status = element("comparison-presenter-status", in: app)
        func statusReads(_ text: String) -> Bool {
            XCTWaiter.wait(
                for: [
                    XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "value == %@", text), object: status)
                ],
                timeout: 3) == .completed
        }
        XCTAssertTrue(
            statusReads("Scene 1 of 2 · Paused"), "The presenter opens paused on the first scene")
        hittableElement("comparison-presenter-next", in: app).click()
        XCTAssertTrue(
            statusReads("Scene 2 of 2"), "Next shows the last scene, which has no countdown")
        XCTAssertFalse(element("comparison-presenter-next", in: app).isEnabled)
        presenter.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(presenter.waitForNonExistence(timeout: 3), "Escape closes the presenter")

        hittableElement("comparison-board-scene-remove-1", in: app).click()
        XCTAssertTrue(secondScene.waitForNonExistence(timeout: 3))

        // Two captures offer the slider: its divider has a real value and captions still open.
        element("comparison-board-layout-slider", in: app).click()
        let divider = element("comparison-board-divider", in: app)
        assertExists(divider, in: app, timeout: 5)
        let dividerSlider = element("comparison-board-divider-slider", in: app)
        assertExists(dividerSlider, in: app)
        func position() -> String { String(describing: dividerSlider.value) }
        let centered = position()
        XCTAssertFalse(element("comparison-board-gap-slider", in: app).exists)
        divider.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        XCTAssertEqual(position(), centered, "A plain click should not move it")
        dividerSlider.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)).click()
        XCTAssertNotEqual(position(), centered, "The inspector slider should move the divider")

        assertHittable(
            "comparison-board-caption-1", in: app, "A slider caption should stay clickable",
            timeout: 5)
        element("comparison-board-caption-1", in: app).click()
        let sliderCaption = element("comparison-board-inline-label-1", in: app)
        assertExists(sliderCaption, in: app, timeout: 3)
        let settled = position()
        divider.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).click()
        XCTAssertTrue(sliderCaption.waitForNonExistence(timeout: 3))
        XCTAssertEqual(position(), settled, "That click only closes the caption")
    }

    @MainActor
    func testRecentsMakesThemeVariantsFromOneCapture() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(
            arguments: VitrineLaunchArguments.recents,
            environment: ["VITRINE_RECENTS_TEST_MAX_WIDTH": "560"])
        defer { app.terminate() }

        hittableElement("recents-compare-button", in: app).click()
        XCTAssertFalse(
            element("recents-theme-variants-button", in: app).exists,
            "Theme variants start from exactly one capture")
        let cards = app.descendants(matching: .any).matching(identifier: "recents-card")
        cards.element(boundBy: 0).click()
        assertHittable(
            "recents-theme-variants-button", in: app, "One selected capture offers its variants")
        XCTAssertFalse(element("recents-create-comparison-button", in: app).exists)
        cards.element(boundBy: 1).click()
        assertHittable(
            "recents-create-comparison-button", in: app, "Two captures make a board again")
        cards.element(boundBy: 1).click()
        hittableElement("recents-theme-variants-button", in: app).click()

        assertExists(element("comparison-board-window", in: app), in: app, timeout: 10)
        assertExists(element("comparison-board-variants", in: app), in: app, timeout: 5)
        // Every seeded capture uses a theme from the variant list, so it adds none of its own.
        let chips = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'comparison-board-variant-'"
                    + " AND identifier != 'comparison-board-variants'"))
        XCTAssertEqual(chips.count, 5)
        assertExists(element("comparison-board-variant-github", in: app), in: app)
        assertExists(element("comparison-board-label-3", in: app), in: app)

        // One Light is always among the first four, GitHub Dark never is.
        let githubDark = element("comparison-board-variant-github-dark", in: app)
        XCTAssertFalse(githubDark.isEnabled, "A full board takes no fifth capture")
        element("comparison-board-variant-one-light", in: app).click()
        XCTAssertTrue(element("comparison-board-label-3", in: app).waitForNonExistence(timeout: 3))
        assertHittable(
            "comparison-board-variant-github-dark", in: app, "Removing a theme frees a place")
        githubDark.click()
        let added = element("comparison-board-label-3", in: app)
        assertExists(added, in: app, timeout: 3)
        assertValue("GitHub Dark", of: added)
        XCTAssertTrue(
            githubDark.wait(for: \.isSelected, toEqual: true, timeout: 3),
            "A theme on the board reads as selected")
    }

    @MainActor
    private func assertValue(_ value: String, of field: XCUIElement) {
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [
                    XCTNSPredicateExpectation(
                        predicate: NSPredicate(format: "value == %@", value), object: field)
                ],
                timeout: 3),
            .completed, "Expected \(value.debugDescription): \(field.debugDescription)")
    }

    @MainActor
    func testRecentsSearchesAndDeletesOneCapture() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.recents)
        defer { app.terminate() }
        let recents = RecentsRobot(testCase: self, app: app)

        XCTAssertEqual(
            recents.cards.count, 3)
        let search = recents.searchField
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.click()
        search.typeText("Rust")
        XCTAssertEqual(
            recents.cards.count, 1)

        assertHittable(
            "recents-preset-picker", in: app,
            "The filtered recent should keep its actions menu")
        element("recents-preset-picker", in: app).click()
        chooseMenuItem("Delete Capture", in: app)
        let confirmation = app.sheets.firstMatch.buttons["Delete Capture"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.click()

        XCTAssertTrue(element("recents-no-search-results", in: app).waitForExistence(timeout: 3))
    }

    /// One journey through the gallery's organizing actions; the ordering and storage
    /// rules are unit-tested in `RecentsStoreTests` and `FeatureTests`. Clearing runs
    /// last because it removes captures.
    @MainActor
    func testRecentsPinFilterSortAndClearUnpinned() {
        continueAfterFailure = false
        let app = launch(
            arguments: VitrineLaunchArguments.recents,
            environment: ["VITRINE_RECENTS_TEST_MAX_WIDTH": "560"])
        defer { app.terminate() }
        let recents = RecentsRobot(testCase: self, app: app)
        let cards = recents.cards

        XCTAssertTrue(recents.gallery.waitForExistence(timeout: 8))
        XCTAssertEqual(cards.count, 3)
        // On a slow runner the adaptive grid's cards can exist a beat before their
        // labels reflect the settled layout.
        waitForLabel(of: cards.element(boundBy: 1), toContain: "Rust")
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Go"))
        XCTAssertEqual(recents.pinnedBadges.count, 1)

        // Pinned captures lead the gallery, so the leading card shows that a pin change
        // landed. The badge count is then read once instead of polled.
        recents.presetPickers.element(boundBy: 0).click()
        chooseMenuItem("Unpin Capture", in: app)
        waitForLabel(of: cards.element(boundBy: 0), toContain: "Rust")
        XCTAssertEqual(recents.pinnedBadges.count, 0)
        recents.presetPickers.element(boundBy: 2).click()
        chooseMenuItem("Pin Capture", in: app)
        waitForLabel(of: cards.element(boundBy: 0), toContain: "Go")
        XCTAssertEqual(recents.pinnedBadges.count, 1)

        assertHittable(
            "recents-pinned-filter", in: app, "Recents should expose the pinned-only filter")
        hittableElement("recents-pinned-filter", in: app).click()
        waitForCount(of: cards, toEqual: 1)
        XCTAssertTrue(cards.firstMatch.label.contains("Go"))
        XCTAssertTrue(element("recents-pinned-badge", in: app).exists)
        // The adaptive action bar can rebuild its compact branch after filtering;
        // resolve the toggle again instead of reusing the pre-update AX handle.
        hittableElement("recents-pinned-filter", in: app).click()
        waitForCount(of: cards, toEqual: 3)

        assertHittable("recents-sort-picker", in: app, "Recents should expose its sort picker")
        hittableElement("recents-sort-picker", in: app).click()
        chooseMenuItem("Oldest First", in: app)
        waitForLabel(of: cards.element(boundBy: 1), toContain: "Python")
        XCTAssertTrue(cards.element(boundBy: 0).label.contains("Go"))
        XCTAssertTrue(cards.element(boundBy: 2).label.contains("Rust"))

        assertHittable(
            "recents-clear-button", in: app, "Recents should expose capture cleanup actions")
        hittableElement("recents-clear-button", in: app).click()
        // The menu item intentionally disappears as soon as it presents the dialog, so
        // click its center: an element click would resolve the defunct item mid-click.
        chooseMenuItem("Clear Unpinned", in: app, clickingCenter: true)
        let confirmation = app.sheets.firstMatch.buttons["Clear Unpinned"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.click()
        waitForCount(of: cards, toEqual: 1)
        XCTAssertTrue(cards.firstMatch.label.contains("Go"))
        XCTAssertTrue(element("recents-pinned-badge", in: app).exists)
    }

    @MainActor
    func testMenuBarSummarizesACopiedImage() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png))

        let app = launch(arguments: VitrineLaunchArguments.menuBar)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }
        openMenuBarPanel(in: app)

        // Types alone identify an image, so this holds under any pasteboard access behavior.
        let summary = element("menu-capture-summary", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 3), "A copied image should be summarized")
        XCTAssertEqual(summary.label, "Image")
    }

    /// The demo pasteboard is read as under Always Allow, so the panel renders the next capture
    /// without the user's clipboard.
    @MainActor
    func testMenuBarPreviewsTheNextCapture() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.menuBar + ["--demo-clipboard"])
        defer { app.terminate() }
        openMenuBarPanel(in: app)

        assertExists(element("menu-capture-preview", in: app), in: app, timeout: 3)
        let image = element("menu-capture-preview-image", in: app)
        assertExists(image, in: app, timeout: 5)
        XCTAssertEqual(image.label, "Preview of the next capture")
        XCTAssertTrue(element("menu-capture-summary", in: app).label.contains("8 lines"))
    }

    /// UI tests run with the app at the default clipboard access, so the contents stay
    /// unread. A Mac that granted the build Always Allow would fail this.
    @MainActor
    func testEmptyEditorMakesNoClaimUnderDefaultClipboardAccess() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("let answer = 42", forType: .string))

        let app = launch(arguments: VitrineLaunchArguments.emptyEditorTour)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }
        assertExists(element("empty-state", in: app), in: app, timeout: 8)
        // The row is reserved and hidden while unread; some macOS builds still expose it, so
        // check what it says rather than whether it exists.
        let line = element("empty-stage-clipboard", in: app)
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(
            line.exists && line.label.contains("Clipboard holds"),
            "Default access must not name the clipboard's contents")
    }

    @MainActor
    func testMenuBarRendersClipboardWithDestinationPreset() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("let answer = 42", forType: .string))

        let app = launch(arguments: VitrineLaunchArguments.menuBar)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }

        // Preserve an end-to-end check through the painted status item. Opening the
        // panel after launch also keeps the XCTest automation handshake ahead of AppKit.
        openMenuBarPanel(in: app)

        assertHittable(
            "menu-capture-preset-picker", in: app,
            "The destination preset picker should be reachable from the menu-bar panel")
        element("menu-capture-preset-picker", in: app).click()

        chooseMenuItem("OpenGraph 1200×630", in: app)

        let deadline = Date().addingTimeInterval(6)
        var representation: NSBitmapImageRep?
        repeat {
            if let data = pasteboard.data(forType: .png) {
                representation = NSBitmapImageRep(data: data)
            }
            if representation != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline

        let rendered = try XCTUnwrap(representation, "Preset capture did not copy a PNG")
        XCTAssertEqual(rendered.pixelsWide, 1200)
        XCTAssertEqual(rendered.pixelsHigh, 630)
    }

    @MainActor
    func testMenuBarRecentCanCopyOriginalSource() throws {
        continueAfterFailure = false
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("sentinel", forType: .string))

        let app = launch(arguments: VitrineLaunchArguments.menuBarRecents)
        defer {
            app.terminate()
            pasteboard.clearContents()
        }

        openMenuBarPanel(in: app)
        let row = app.descendants(matching: .any).matching(identifier: "menu-recent-row")
            .firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3))
        let sourceActions = app.descendants(matching: .any).matching(
            identifier: "menu-recent-copy-source")
        let actionDeadline = Date().addingTimeInterval(3)
        var copySource: XCUIElement?
        repeat {
            copySource = sourceActions.allElementsBoundByIndex.first(where: \.isHittable)
            if copySource != nil { break }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < actionDeadline
        try XCTUnwrap(copySource, "The menu-bar source-copy action is not reachable").click()

        let deadline = Date().addingTimeInterval(3)
        while pasteboard.string(forType: .string) == "sentinel", Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        // The panel lists captures newest first, so the last demo capture leads.
        XCTAssertEqual(
            pasteboard.string(forType: .string), "fn main() { println!(\"Hello from Rust\"); }")
        XCTAssertNil(pasteboard.data(forType: .png))
    }

    @MainActor
    func testMenuBarSurpriseStyleUpdatesThemeWithoutClosingThePanel() throws {
        continueAfterFailure = false
        let app = launch(arguments: VitrineLaunchArguments.menuBar)
        defer { app.terminate() }

        let panel = openMenuBarPanel(in: app)
        assertHittable(
            "menu-surprise-style-button", in: app,
            "The curated style action should be reachable from the menu-bar panel")
        let dracula = app.buttons["Dracula"].firstMatch
        XCTAssertTrue(dracula.waitForExistence(timeout: 3))
        XCTAssertFalse(dracula.isSelected)

        element("menu-surprise-style-button", in: app).click()
        let deadline = Date().addingTimeInterval(3)
        while !dracula.isSelected, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }

        XCTAssertTrue(dracula.isSelected)
        XCTAssertTrue(panel.exists, "Applying a curated style should keep the panel open")

        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(
            panel.waitForNonExistence(timeout: 3), "Escape should close the menu-bar panel")
    }

    @MainActor
    func testFirstRunShowsQuickStartWithPrivacyAndSampleCapture() {
        continueAfterFailure = false
        // A fresh defaults suite is a first run, so the quick-start appears on
        // launch with no extra hook.
        let app = launch(arguments: [])
        defer { app.terminate() }

        assertExists(element("welcome-window", in: app), in: app, timeout: 8)
        assertExists(element("welcome-view", in: app), in: app, timeout: 3)
        // Local-only privacy copy is visible before any capture.
        assertExists(element("welcome-privacy-badge", in: app), in: app)
        // The user can run a sample capture without external clipboard content,
        // and the hotkey/launch-at-login setup is offered.
        assertExists(element("welcome-sample-capture-button", in: app), in: app)
        assertExists(element("welcome-launch-at-login-toggle", in: app), in: app)
        // A clear way out is present.
        assertExists(element("welcome-skip-button", in: app), in: app)
        assertExists(element("welcome-get-started-button", in: app), in: app)
        // Onboarding owns the first launch: What's New never pre-empts it.
        XCTAssertFalse(element("whats-new-window", in: app).exists)

        // Running the sample capture needs no clipboard setup and reports inline.
        // Poll for hittability first: the welcome window can still be settling into
        // place when the button already exists, so an immediate click flakes with
        // "is not hittable" on the hosted CI runner.
        revealWelcomeControl("welcome-sample-capture-button", in: app)
        element("welcome-sample-capture-button", in: app).click()
        assertExists(element("welcome-sample-status", in: app), in: app, timeout: 5)
    }

    @MainActor
    func testQuickStartKeepsPrimaryActionsReachableAtCompactHeight() {
        continueAfterFailure = false
        let app = launch(
            arguments: [],
            environment: [
                "VITRINE_WELCOME_TEST_MAX_HEIGHT": "520",
                "VITRINE_WELCOME_TEST_MAX_WIDTH": "560",
            ])
        defer { app.terminate() }

        let window = element("welcome-window", in: app)
        assertExists(window, in: app, timeout: 8)
        XCTAssertLessThanOrEqual(
            window.frame.height, 521,
            "The deterministic compact-height seam did not constrain the Welcome window")
        XCTAssertLessThanOrEqual(
            window.frame.width, 561,
            "The deterministic compact-width seam did not constrain the Welcome window")
        assertExists(app.scrollViews["welcome-view"], in: app, timeout: 3)

        revealWelcomeControl("welcome-get-started-button", in: app)
        element("welcome-get-started-button", in: app).click()
        XCTAssertTrue(
            window.waitForNonExistence(timeout: 3),
            "Get Started should dismiss Welcome after scrolling to the compact footer")
    }

    @MainActor
    func testForcedQuickStartCanBeSkippedToReachTheEditor() {
        continueAfterFailure = false
        // Force the quick-start open and also open the editor: skipping the
        // quick-start must not gate access to the rest of the app.
        let app = launch(arguments: ["--show-welcome", "--demo", "--open-editor"])
        defer { app.terminate() }

        assertExists(element("welcome-window", in: app), in: app, timeout: 8)
        revealWelcomeControl("welcome-skip-button", in: app)
        element("welcome-skip-button", in: app).click()

        // After skipping, the editor window is available. This launch deliberately
        // opens Welcome and the editor at
        // the same time, so AppKit can briefly reorder windows while Welcome closes;
        // assert the editor surface itself instead of a specific toolbar item whose
        // nested AX node may not realize immediately.
        let editor = element("editor-window", in: app)
        assertExists(editor, in: app, timeout: 8)
        app.activate()
        if editor.isHittable { editor.click() }
        assertExists(element("code-editor-text-view", in: app), in: app, timeout: 8)
    }

    @MainActor
    func testWhatsNewAppearsForANewerVersionAndIsSkippable() {
        continueAfterFailure = false
        // `--seen-old-version` records an older last-seen version (and marks
        // onboarding done), so the version gate auto-presents the bundled notes for
        // the newer shipped version on launch.
        let app = launch(arguments: ["--seen-old-version"])
        defer { app.terminate() }

        assertExists(element("whats-new-window", in: app), in: app, timeout: 8)
        assertExists(element("whats-new-view", in: app), in: app, timeout: 3)
        assertExists(element("whats-new-highlights", in: app), in: app)
        // A clear "Continue" dismisses it.
        assertExists(element("whats-new-continue-button", in: app), in: app)
        element("whats-new-continue-button", in: app).click()
        XCTAssertTrue(
            element("whats-new-window", in: app).waitForNonExistence(timeout: 3),
            "What's New did not dismiss after Continue")
    }

    @MainActor
    func testHistoryRecoveryAndPurgeRequireExplicitConfirmation() {
        continueAfterFailure = false
        let app = launch(
            arguments: VitrineLaunchArguments.emptyRecents + ["--history-recovery-demo"])
        defer { app.terminate() }
        let recents = RecentsRobot(testCase: self, app: app)
        let recover = element("history-recover", in: app)
        assertExists(recover, in: app, timeout: 8)
        XCTAssertGreaterThan(recents.cards.count, 0)
        recover.click()
        let cancel = recents.window.sheets.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.click()
        XCTAssertTrue(recover.exists)
        recover.click()
        let confirmRecovery = recents.window.sheets.buttons["Recover Valid Captures"]
        assertExists(confirmRecovery, in: app, timeout: 3)
        confirmRecovery.click()
        XCTAssertFalse(recover.exists)
        XCTAssertGreaterThan(recents.cards.count, 0)
        let purge = element("history-purge", in: app)
        purge.click()
        XCTAssertTrue(cancel.waitForExistence(timeout: 3))
        cancel.click()
        XCTAssertGreaterThan(recents.cards.count, 0)
        purge.click()
        let confirmPurge = recents.window.sheets.buttons["Delete All History"]
        assertExists(confirmPurge, in: app, timeout: 3)
        confirmPurge.click()
        XCTAssertEqual(recents.cards.count, 0)
    }

    @MainActor
    func testHistoryConsentEscapeNeverCreatesARecord() {
        continueAfterFailure = false
        let app = launch(
            arguments: VitrineLaunchArguments.emptyRecents + ["--history-consent-demo"])
        defer { app.terminate() }
        assertExists(element("history-consent-no-save", in: app), in: app, timeout: 8)
        app.typeKey(.escape, modifierFlags: [])
        let recents = RecentsRobot(testCase: self, app: app)
        assertExists(recents.gallery, in: app, timeout: 5)
        XCTAssertEqual(recents.cards.count, 0)
    }

    /// The launch flag holds the preview until it is dismissed, so no step races its lifetime.
    @MainActor
    func testCopyPreviewReopensTheEditorAndDismisses() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor + ["--copy-preview-stays"])
        defer { app.terminate() }
        assertHittable("copy-button", in: app, "Copy image is not reachable")

        element("copy-button", in: app).click()
        let preview = element("copy-preview-image", in: app)
        assertExists(preview, in: app, timeout: 5)
        assertExists(element("copy-preview-window", in: app), in: app)
        // Close-after-copy is on by default, so the click has a closed editor to bring back.
        preview.click()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 3), "Opening must hide the preview")
        assertHittable("copy-button", in: app, "The preview must reopen the editor", timeout: 5)

        element("copy-button", in: app).click()
        assertExists(preview, in: app, timeout: 5)
        element("copy-preview-dismiss", in: app).click()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 3), "Dismiss must hide the preview")
    }

    @MainActor
    func testTurningTheCopyPreviewOffSkipsItOnTheNextCopy() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let app = launch(
            arguments: VitrineLaunchArguments.editor + ["--open-settings", "--copy-preview-stays"])
        defer {
            app.terminate()
            pasteboard.clearContents()
        }
        assertExists(element("settings-general-pane", in: app), in: app, timeout: 8)
        element("settings-nav-output", in: app).click()
        let toggle = element("copy-preview-toggle", in: app)
        assertExists(toggle, in: app, timeout: 3)
        XCTAssertEqual(toggle.value as? Int, 1, "The copy preview must start on")
        toggle.click()
        XCTAssertEqual(toggle.value as? Int, 0)
        app.typeKey("w", modifierFlags: .command)

        assertHittable("copy-button", in: app, "Copy image is not reachable", timeout: 5)
        element("copy-button", in: app).click()
        let copied = NSPredicate { _, _ in pasteboard.data(forType: .png) != nil }
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: copied, object: nil)], timeout: 5),
            .completed, "Copy image did not place a PNG on the pasteboard")
        XCTAssertFalse(
            element("copy-preview-image", in: app).waitForExistence(timeout: 2),
            "A disabled preview must not appear")
    }

    @MainActor
    func testExportPreflightAsksBeforeCopyingAndCanCancelOrRedact() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: ["--demo-secret", "--open-editor", "--copy-preview-stays"])
        defer { app.terminate() }
        assertExists(element("code-editor-text-view", in: app), in: app, timeout: 8)
        assertHittable("copy-button", in: app, "Copy image is not reachable")

        element("copy-button", in: app).click()
        let redact = element("export-preflight-redact", in: app)
        assertExists(redact, in: app, timeout: 5)
        assertExists(element("export-preflight-anyway", in: app), in: app)
        assertExists(element("export-preflight-cancel", in: app), in: app)

        app.typeKey(.escape, modifierFlags: [])
        assertExists(element("code-editor-text-view", in: app), in: app, timeout: 3)
        XCTAssertTrue(redact.waitForNonExistence(timeout: 3), "Cancel must dismiss the check")

        element("copy-button", in: app).click()
        assertExists(redact, in: app, timeout: 5)
        // Each flagged row has its own switch, and the cover is picked in the sheet.
        for row in 0..<3 {
            assertExists(element("export-preflight-row-\(row)", in: app), in: app)
        }
        let bar = element("export-preflight-cover-bar", in: app)
        assertExists(bar, in: app)
        bar.click()
        redact.click()
        XCTAssertTrue(redact.waitForNonExistence(timeout: 5), "Redact must dismiss the check")

        // The copy closed the editor, so its preview brings it back to read the cover.
        let preview = element("copy-preview-image", in: app)
        assertExists(preview, in: app, timeout: 5)
        preview.click()
        let inspector = element("editor-inspector", in: app)
        assertExists(inspector, in: app, timeout: 8)
        for _ in 0..<5
        where !waitForHittableElement("inspector-disclosure-lines", in: app, timeout: 1) {
            inspector.swipeUp()
        }
        element("inspector-disclosure-lines", in: app).click()
        let cover = element("redaction-cover-bar", in: app)
        assertExists(cover, in: app, timeout: 3)
        XCTAssertTrue(cover.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    @MainActor
    func testAlternativeTextDraftsUnderTheCodeAndOutputLinksToIt() throws {
        continueAfterFailure = false
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: VitrineLaunchArguments.editor)
        defer { app.terminate() }

        let draft = element("alternative-text-draft-button", in: app)
        assertExists(draft, in: app, timeout: 8)
        XCTAssertTrue(draft.label.hasPrefix("Draft"), draft.label)
        draft.click()
        let field = element("alternative-text-field", in: app)
        let filled = NSPredicate { _, _ in !((field.value as? String) ?? "").isEmpty }
        XCTAssertEqual(
            XCTWaiter.wait(
                for: [XCTNSPredicateExpectation(predicate: filled, object: nil)], timeout: 3),
            .completed)
        waitForLabel(of: draft, toContain: "Redraft")

        revealInInspector("inspector-output-alt-text-link", in: app)
        assertHittable(
            "inspector-output-alt-text-link", in: app, "Output must link to the alt-text field")
        hittableElement("inspector-output-alt-text-link", in: app).click()
        XCTAssertTrue(
            hasKeyboardFocus(field),
            "The Output link focuses the one alt-text field")

        // Text over the limit never reaches the model, so a draft must not replace it.
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        defer { pasteboard.clearContents() }
        pasteboard.setString(String(repeating: "x", count: 1_025), forType: .string)
        app.typeKey("a", modifierFlags: [.command])
        app.typeKey("v", modifierFlags: [.command])
        assertExists(element("alternative-text-feedback", in: app), in: app, timeout: 3)
        XCTAssertFalse(draft.isEnabled, "A rejected description can't be replaced by a draft")
    }

    // MARK: - Localization smoke

    @MainActor
    func testSettingsPanesSurviveAccentedPseudolocale() {
        continueAfterFailure = false
        // The accented, lengthened pseudolocale (`en-XA`) is longer than any shipped
        // translation. If a Settings pane truncated or clipped under it, its controls
        // would no longer resolve, so each pane's key control must stay hittable.
        let app = launch(arguments: VitrineLaunchArguments.settings, locale: .accentedPseudo)
        defer { app.terminate() }

        let generalPane = element("settings-general-pane", in: app)
        assertExists(generalPane, in: app, timeout: 8)
        assertHittable(
            "settings-default-look-edit-button", in: app,
            "The default look opens the General pane under en-XA")
        // Reset sits below the default-look card, so scrolling to it is expected;
        // clipping is not.
        if !element("reset-all-settings-button", in: app).isHittable { generalPane.swipeUp() }
        assertHittable(
            "reset-all-settings-button", in: app,
            "General pane control is clipped or unreachable under en-XA")

        // The sidebar row titles pseudo-localize too, so rows are selected by their
        // stable `settings-nav-*` identifiers rather than by visible title.
        for identifier in [
            "settings-nav-general", "settings-nav-style", "settings-nav-output",
            "settings-nav-about",
        ] {
            assertHittable(identifier, in: app, "Sidebar row \(identifier) is clipped under en-XA")
        }
        for (navIdentifier, paneIdentifier, control) in [
            ("settings-nav-style", "settings-style-pane", "style-theme-picker"),
            ("settings-nav-library", "settings-library-pane", "style-preset-picker"),
            ("settings-nav-output", "settings-output-pane", "output-format-picker"),
            ("settings-nav-about", "settings-about-pane", "export-diagnostics-button"),
        ] {
            element(navIdentifier, in: app).click()
            let pane = element(paneIdentifier, in: app)
            assertExists(pane, in: app, timeout: 3)
            XCTAssertTrue(
                element(control, in: app).waitForExistence(timeout: 3),
                "Pane \(paneIdentifier) is missing \(control) under en-XA")
            XCTAssertTrue(
                element(control, in: app).isHittable,
                "Control \(control) is clipped or unreachable under en-XA")
            if paneIdentifier == "settings-style-pane" {
                // Typography sits below a deliberately scrollable preview, so scrolling
                // to it is expected; clipping is not.
                if !element("style-font-picker", in: app).isHittable { pane.swipeUp() }
                assertHittable(
                    "style-font-picker", in: app,
                    "The font picker must be reachable after scrolling under en-XA")
            }
        }
    }

    @MainActor
    func testEditorLayoutIsSaneUnderRightToLeftPseudolocale() {
        continueAfterFailure = false
        // Under the right-to-left pseudolocale (`ar`, forced RTL) the editor should
        // still lay out and expose every primary control — mirrored, but never
        // dropped or stranded. Reachability of the toolbar, preview stage,
        // inspector, and export actions is the automatable proxy for "layout is sane
        // under RTL, mirrored where appropriate" .
        let app = launch(arguments: VitrineLaunchArguments.editor, locale: .rightToLeftPseudo)
        defer { app.terminate() }

        assertExists(element("editor-window", in: app), in: app, timeout: 8)
        for identifier in [
            "editor-toolbar", "editor-preview-stage", "editor-inspector", "copy-button",
        ] {
            XCTAssertTrue(
                element(identifier, in: app).waitForExistence(timeout: 3),
                "Editor control \(identifier) is missing under the RTL pseudolocale")
            // Through assertHittable because the toolbar ids can resolve to nested
            // wrapper+button pairs — a single-element `.isHittable` read would raise
            // "multiple matching elements" (see matches(_:in:)).
            assertHittable(
                identifier, in: app,
                "Editor control \(identifier) is clipped or unreachable under RTL")
        }
        assertToolbarActionsReachable(
            ["save-button", "share-button"], from: "editor-actions-menu", in: app)
    }

    @MainActor
    private func waitForCount(
        of query: XCUIElementQuery, toEqual count: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(3)
        while query.count != count, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertEqual(query.count, count, file: file, line: line)
    }

    @MainActor
    func testHelpTopicsOpenWhatTheyDescribe() throws {
        let app = launch(arguments: ["--skip-onboarding", "--show-help"])
        defer { app.terminate() }
        assertExists(element("help-view", in: app), in: app, timeout: 8)
        for identifier in [
            "help-topic-hotkey-settings-general", "help-topic-quick-capture-open-editor",
            "help-topic-editor-open-editor", "help-topic-presets-settings-library",
            "help-topic-presets-settings-style", "help-topic-privacy-settings-input",
        ] {
            assertExists(element(identifier, in: app), in: app)
        }
        clickHelpAction("help-topic-editor-open-editor", in: app)
        assertExists(element("editor-toolbar", in: app), in: app, timeout: 5)
    }

    /// General is the default pane, so this starts elsewhere to prove the move happens.
    @MainActor
    func testHelpMovesAnOpenSettingsWindowToTheTopicsPane() throws {
        let app = launch(arguments: ["--skip-onboarding", "--open-settings", "--show-help"])
        defer { app.terminate() }
        assertExists(element("help-view", in: app), in: app, timeout: 8)

        // Help covers most of Settings, so click the part of the row that sticks out.
        element("settings-nav-input", in: app)
            .coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).click()
        assertExists(element("settings-input-pane", in: app), in: app, timeout: 5)

        // That raised Settings over Help, so click a corner of Help that it doesn't cover.
        // This window shows no menu bar of its own to reopen Help from.
        let help = element("help-view", in: app)
        let settings = app.windows.firstMatch.frame
        let corner = [
            CGVector(dx: 0.02, dy: 0.02), CGVector(dx: 0.98, dy: 0.02),
            CGVector(dx: 0.02, dy: 0.98), CGVector(dx: 0.98, dy: 0.98),
        ].first { offset in
            !settings.contains(
                CGPoint(
                    x: help.frame.minX + help.frame.width * offset.dx,
                    y: help.frame.minY + help.frame.height * offset.dy))
        }
        help.coordinate(withNormalizedOffset: try XCTUnwrap(corner)).click()
        clickHelpAction("help-topic-hotkey-settings-general", in: app)

        assertExists(element("settings-general-pane", in: app), in: app, timeout: 5)
        XCTAssertFalse(element("settings-input-pane", in: app).exists)
    }

    @MainActor
    func testHelpQuickCaptureOpensTheEditorAndLeavesTheDraftAlone() throws {
        // Two fenced blocks are what a capture would load into the editor.
        let clipboard = "```swift\nlet a = 1\n```\n\n```swift\nlet b = 2\n```"
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString(clipboard, forType: .string))

        let app = launch(arguments: ["--skip-onboarding", "--demo", "--open-editor", "--show-help"])
        defer {
            app.terminate()
            pasteboard.clearContents()
        }
        let editor = element("code-editor-text-view", in: app)
        assertExists(editor, in: app, timeout: 8)
        let draft = editor.value as? String
        XCTAssertFalse(draft?.isEmpty ?? true)

        clickHelpAction("help-topic-quick-capture-open-editor", in: app)

        assertExists(element("editor-toolbar", in: app), in: app, timeout: 5)
        XCTAssertEqual(element("code-editor-text-view", in: app).value as? String, draft)
        XCTAssertEqual(pasteboard.string(forType: .string), clipboard)
    }

    @MainActor
    func testChipRowPageButtonStillMovesAfterAPointerScroll() throws {
        try skipUnlessADisplayFitsTheEditor()
        let app = launch(arguments: ["--demo", "--open-editor"])
        defer { app.terminate() }
        let row = element("style-theme-picker", in: app)
        assertExists(row, in: app, timeout: 8)
        let chip = row.buttons["Dracula"]
        assertExists(chip, in: app, timeout: 3)

        func moved(from x: CGFloat) -> Bool {
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                if abs(chip.frame.minX - x) > 1 { return true }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            return false
        }

        // The sign of a horizontal delta follows the system's scroll direction. Wheel events
        // go where the pointer is, so bring it over the row first.
        let start = chip.frame.minX
        row.hover()
        row.scroll(byDeltaX: -120, deltaY: 0)
        if !moved(from: start) { row.scroll(byDeltaX: 120, deltaY: 0) }
        XCTAssertTrue(moved(from: start), "A pointer scroll did not move the row")

        let scrolled = chip.frame.minX
        element("theme-chip-scroll-button", in: app).click()
        XCTAssertTrue(moved(from: scrolled), "The page button did not move the row")
    }

    /// Help scrolls in a fixed-size window, so a lower card's button may start below the fold.
    @MainActor
    private func clickHelpAction(_ identifier: String, in app: XCUIApplication) {
        for _ in 0..<5 where !waitForHittableElement(identifier, in: app, timeout: 1) {
            element("help-view", in: app).swipeUp()
        }
        element(identifier, in: app).click()
    }

    @MainActor
    private func launch(
        arguments: [String],
        locale: VitrineLocaleOverride = .english,
        environment: [String: String] = [:]
    ) -> XCUIApplication {
        VitrineAppRobot(testCase: self, suitePrefix: "VitrineUITests").launch(
            arguments: arguments, locale: locale, environment: environment)
    }

    @MainActor
    private func assertExists(
        _ element: XCUIElement,
        in app: XCUIApplication,
        timeout: TimeInterval = 0,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let exists = timeout > 0 ? element.waitForExistence(timeout: timeout) : element.exists
        if !exists {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Accessibility hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTFail("Missing UI element: \(element)", file: file, line: line)
        }
    }

}
