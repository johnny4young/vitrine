import AppKit
import Foundation
import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@MainActor
@Suite("Recipe applied bar")
struct RecipeAppliedBarTests {
    private func applied(_ settings: AppSettings) -> AppliedRecipe {
        AppliedRecipe(
            associationID: UUID(), name: "Docs", workspaceName: "docs",
            baseline: settings.style, documentGeneration: settings.documentGeneration)
    }

    @Test func highlightingALineIsNotAnOtherLinesChange() {
        var baseline = SnapshotConfig()
        baseline.otherLines = .blur
        let recipe = AppliedRecipe(
            associationID: UUID(), name: "Docs", workspaceName: "docs", baseline: baseline,
            documentGeneration: 0)
        var style = baseline
        style.highlightedLineRanges = [2...2]
        #expect(recipe.changes(in: style).isEmpty)
        style.otherLines = .grey
        #expect(recipe.changes(in: style).map(\.field) == [.otherLines])
    }

    /// Clicks along the bar's middle, where XCUITest clicks a button, until Revert answers.
    @Test func revertTakesAClickAtItsCenter() async throws {
        let environment = AppEnvironment(defaults: testDefaults())
        let settings = environment.makeEditorSessionSettings()
        defer { settings.discardEphemeralStore() }
        let session = EditorSession(
            identity: EditorWindowIdentity(index: 72), environment: environment,
            feedback: .noOp, presentation: .noOp, settings: settings)
        var recipe = applied(settings)
        recipe.baseline.showLineNumbers.toggle()
        session.appliedRecipe = recipe
        let host = NSHostingView(
            rootView: RecipeAppliedBar(session: session, settings: settings)
                .frame(width: 600, height: 80))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 80), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))

        // The close button is AppKit-backed, so it gives the row's middle and right end.
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let close = try #require(views(host).compactMap { $0 as? NSButton }.first)
        let middle = close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil)
        for x in stride(from: 12, to: middle.x - close.bounds.width, by: 4) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: x, y: middle.y), modifierFlags: [],
                        timestamp: 0, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            if recipe.changes(in: settings.style).isEmpty { break }
        }
        #expect(recipe.changes(in: settings.style).isEmpty)
        #expect(session.appliedRecipe != nil)
    }

    @Test func codeEditsAndLanguageSwitchesAreNotStyleChanges() {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .swift
        settings.config.terminalPalette = .raw
        let recipe = applied(settings)

        settings.config.code = "let typed = true"
        settings.config.highlightedLineRanges = [1...1]
        settings.config.language = .terminal
        #expect(recipe.changes(in: settings.style).isEmpty)

        settings.style.fontSize += 2
        settings.style.showChrome.toggle()
        #expect(recipe.changes(in: settings.style).map(\.field) == [.font, .windowChrome])
    }

    @Test func anImageBackgroundIsCountedAndRevertedAsItIs() {
        let settings = AppSettings(defaults: testDefaults())
        let image = VitrineDomain.BackgroundStyle.image(
            ImageBackground(reference: ImageReference(fileName: "team.png")))
        settings.style.background = image
        let recipe = applied(settings)
        #expect(recipe.changes(in: settings.style).isEmpty)

        settings.style.background = .gradient(.forest)
        #expect(
            recipe.changes(in: settings.style) == [
                .init(
                    field: .background, old: .background(image),
                    new: .background(.gradient(.forest)))
            ])
        AppliedRecipe.restore(
            AppliedRecipe.Look(recipe.baseline), to: settings, undoManager: nil)
        #expect(settings.style.background == image)
    }

    @Test func revertRestoresTheLookAndKeepsTheDocument() {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .terminal
        settings.config.terminalCursor = .block
        let recipe = applied(settings)

        settings.config.code = "echo hi"
        settings.config.highlightedLineRanges = [1...1]
        settings.style.theme = .dracula
        settings.style.padding = recipe.baseline.padding + 24
        settings.style.terminalCursor = .bar
        AppliedRecipe.restore(
            AppliedRecipe.Look(recipe.baseline), to: settings, undoManager: nil)

        #expect(recipe.changes(in: settings.style).isEmpty)
        #expect(settings.style.theme.id == recipe.baseline.theme.id)
        #expect(settings.style.terminalCursor == .block)
        #expect(settings.config.code == "echo hi")
        #expect(settings.config.highlightedLineRanges == [1...1])
    }

    @Test func undoingARevertKeepsARedactionAddedAfterIt() {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.code = "let token = 1\nlet other = 2"
        let recipe = applied(settings)
        let edited = recipe.baseline.padding + 24
        settings.style.padding = edited
        let undo = UndoManager()
        undo.groupsByEvent = false

        undo.beginUndoGrouping()
        AppliedRecipe.restore(
            AppliedRecipe.Look(recipe.baseline), to: settings, undoManager: undo)
        undo.endUndoGrouping()
        settings.style.redactedLineRanges = [1...1]

        undo.undo()
        #expect(settings.style.padding == edited)
        #expect(settings.style.redactedLineRanges == [1...1])
        undo.redo()
        #expect(settings.style.padding == recipe.baseline.padding)
        #expect(settings.style.redactedLineRanges == [1...1])
    }

    @Test func aLiveRefreshOfTheSameFileKeepsTheBar() {
        let environment = AppEnvironment(defaults: testDefaults())
        let settings = AppSettings(defaults: testDefaults())
        let session = EditorSession(
            identity: EditorWindowIdentity(index: 71), environment: environment,
            feedback: .noOp, presentation: .noOp, settings: settings)
        session.appliedRecipe = applied(settings)

        let refreshed = settings.documentGeneration
        settings.noteDocumentReplaced()
        session.livingSnapshot.onRefresh?(refreshed)
        #expect(session.appliedRecipe?.documentGeneration == settings.documentGeneration)

        // Another document replaced it first, so a later refresh doesn't bring the bar back.
        let replaced = settings.documentGeneration
        settings.noteDocumentReplaced()
        settings.noteDocumentReplaced()
        session.livingSnapshot.onRefresh?(settings.documentGeneration - 1)
        #expect(session.appliedRecipe?.documentGeneration == replaced)
    }

    @Test func theFolderRecipeBelongsToTheLoadedDocumentAndItsLiveRefreshes() {
        let environment = AppEnvironment(defaults: testDefaults())
        let settings = AppSettings(defaults: testDefaults())
        let session = EditorSession(
            identity: EditorWindowIdentity(index: 72), environment: environment,
            feedback: .noOp, presentation: .noOp, settings: settings)
        let id = UUID()
        session.folderRecipe = FolderRecipeLink(
            associationID: id, documentGeneration: settings.documentGeneration)
        #expect(session.folderRecipeID == id)

        let refreshed = settings.documentGeneration
        settings.noteDocumentReplaced()
        session.livingSnapshot.onRefresh?(refreshed)
        #expect(session.folderRecipeID == id)

        // Pasting or opening another document replaces the file the recipe styled.
        settings.noteDocumentReplaced()
        #expect(session.folderRecipeID == nil)
    }

    @Test func keptFieldsAreTheUnchangedOnesThisContentDraws() {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .swift
        let recipe = applied(settings)
        settings.style.padding += 8
        let changes = recipe.changes(in: settings.style)
        #expect(changes.map(\.field) == [.padding])

        let kept = recipe.keptFields(in: settings.style, changes: changes)
        #expect(!kept.contains(.padding))
        #expect(kept.contains(.theme) && kept.contains(.background))
        #expect(!kept.contains(.terminalCursor) && !kept.contains(.terminalPalette))

        settings.config.language = .terminal
        #expect(recipe.keptFields(in: settings.style, changes: changes).contains(.terminalCursor))
    }

    @Test func fieldsReadAsNamesAndValues() {
        let names = RecipeFieldText.ThemeNames(.nord, .dracula)
        #expect(RecipeFieldText.value(.theme(id: "nord"), themes: names) == "Nord")
        #expect(
            RecipeFieldText.value(.padding(32, balanced: true), themes: names) == "32 · Balanced")
        #expect(RecipeFieldText.value(.shadow(.off, depth: 0), themes: names) == "Off")
        #expect(RecipeFieldText.value(.shadow(.soft, depth: 20), themes: names) == "Soft · 20")
        #expect(
            RecipeFieldText.value(.shadow(.adaptive, depth: 12), themes: names) == "Adaptive · 12")
        #expect(RecipeFieldText.value(.wrap(columns: 80), themes: names) == "80 columns")
        #expect(
            RecipeFieldText.value(.background(.gradient(.forest)), themes: names) == "Forest")
        #expect(
            RecipeFieldText.chip(.theme, .theme(id: "dracula"), themes: names)
                == "Theme · Dracula")
        #expect(
            RecipeFieldText.chip(
                .font, .font(name: "JetBrains Mono", size: 14), themes: names)
                == "JetBrains Mono 14")
        #expect(
            RecipeFieldText.value(.font(name: "JetBrains Mono", size: 12.5), themes: names)
                == "JetBrains Mono 12.5")
        #expect(RecipeFieldText.count(1) == "1 field changed")
        #expect(RecipeFieldText.count(2) == "2 fields changed")
    }

    @Test func fieldsReadInSpanish() throws {
        let spanish = try #require(
            Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:)))
        let names = RecipeFieldText.ThemeNames(.nord)
        #expect(RecipeFieldText.count(2, bundle: spanish) == "2 campos cambiados")
        #expect(
            RecipeFieldText.chip(.lineNumbers, .toggle(false), themes: names, bundle: spanish)
                == "Números de línea · No")
        #expect(
            RecipeFieldText.value(.wrap(columns: 80), themes: names, bundle: spanish)
                == "80 columnas")
    }
}
