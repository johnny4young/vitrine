import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@MainActor @Suite("Content-bound alternative text editing")
struct AlternativeTextDraftTests {
    @Test func typingKeepsSpacesAndAnAcceptedDescriptionAcrossOrdinaryCodeEdits() throws {
        var draft = AlternativeTextDraft()
        let value = try draft.update("  Two words ")
        draft.synchronize(value)
        draft.contentChanged(value)
        #expect(draft.input == "  Two words ")
        #expect(value?.text == "Two words")
        #expect(!draft.rejected)
    }

    @Test func replacementClearsRejectedInputEvenWhenTheModelWasAlreadyNil() throws {
        var draft = AlternativeTextDraft()
        #expect(throws: SnapshotAltText.ValidationError.tooLong) {
            try draft.update(String(repeating: "x", count: 1_025))
        }
        #expect(draft.rejected)
        draft.contentChanged(nil)
        #expect(draft.input.isEmpty)
        #expect(!draft.rejected)
    }

    @Test func failedInputRestoresOnlyItsOwnLastAcceptedValue() throws {
        let accepted = try SnapshotAltText.normalized("This document")
        var draft = AlternativeTextDraft()
        draft.restore(accepted)
        #expect(throws: SnapshotAltText.ValidationError.tooLong) {
            try draft.update(String(repeating: "x", count: 1_025))
        }
        draft.contentChanged(accepted)
        #expect(draft.input == "This document")
        #expect(!draft.rejected)
        draft.synchronize(nil)
        #expect(draft.input.isEmpty)
    }

    @Test func draftsAreIndependentAndBlankInputDoesNotTravelToNewContent() throws {
        var first = AlternativeTextDraft()
        var second = AlternativeTextDraft()
        _ = try first.update("First window")
        _ = try second.update("  ")
        second.contentChanged(nil)
        #expect(second.input.isEmpty)
        #expect(first.input == "First window")
    }
}

@MainActor @Suite("Redrafting alternative text")
struct AlternativeTextRedraftTests {
    private func applyHeuristicDraft(in settings: AppSettings, undoManager: UndoManager?) {
        guard let next = AlternativeTextDrafter.draft(for: settings.config) else { return }
        AlternativeTextDrafter.applyDraft(next, in: settings, undoManager: undoManager)
    }

    @Test func redraftReplacesTypedTextAsOneUndoableAndRedoableEdit() throws {
        let settings = AppSettings(defaults: testDefaults())
        settings.documentCode = "let a = 1\nlet b = 2\n"
        let typed = try SnapshotAltText.normalized("Typed by hand")
        settings.style.altText = typed
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        applyHeuristicDraft(in: settings, undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(settings.style.altText == AlternativeTextDrafter.draft(for: settings.config))
        #expect(undoManager.undoActionName == String(localized: "Redraft Alternative Text"))

        undoManager.undo()
        #expect(settings.style.altText == typed)
        undoManager.redo()
        #expect(settings.style.altText == AlternativeTextDrafter.draft(for: settings.config))
    }

    @Test func draftingAnEmptyFieldIsNamedDraft() {
        let settings = AppSettings(defaults: testDefaults())
        settings.documentCode = "print(1)"
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        applyHeuristicDraft(in: settings, undoManager: undoManager)
        undoManager.endUndoGrouping()
        #expect(settings.style.altText != nil)
        #expect(undoManager.undoActionName == String(localized: "Draft Alternative Text"))
    }

    @Test func aDraftThatChangesNothingRecordsNoUndo() {
        let settings = AppSettings(defaults: testDefaults())
        settings.documentCode = "print(1)"
        settings.style.altText = AlternativeTextDrafter.draft(for: settings.config)
        let undoManager = UndoManager()
        applyHeuristicDraft(in: settings, undoManager: undoManager)
        #expect(!undoManager.canUndo)
    }
}

@MainActor @Suite("On-device model alternative text drafting")
struct AlternativeTextModelDrafterTests {
    private actor MockGenerator: AlternativeTextModelGenerator {
        nonisolated let isAvailable: Bool
        private let result: Result<String, Error>
        private(set) var prompts: [String] = []
        private(set) var instructions: [String] = []

        init(isAvailable: Bool, result: Result<String, Error>) {
            self.isAvailable = isAvailable
            self.result = result
        }

        func generate(instructions: String, prompt: String) async throws -> String {
            self.instructions.append(instructions)
            self.prompts.append(prompt)
            return try result.get()
        }

        func capturedPrompts() -> [String] { prompts }
    }

    @Test func availableModelDraftsWithinLimitAndRedactedLinesNeverReachTheModel() async throws {
        var config = SnapshotConfig()
        config.language = .swift
        let secretValue = "AK" + "IA" + String(repeating: "A", count: 16)
        config.code = "func connect() {\n    let key = \"\(secretValue)\"\n}"
        config.redactedLineRanges = [2...2]

        let generator = MockGenerator(
            isAvailable: true,
            result: .success("Swift function establishing a connection with a redacted credential.")
        )

        let drafted = try await AlternativeTextModelDrafter.draft(
            for: config, generator: generator, localeIdentifier: "en_US")
        #expect(
            drafted?.text == "Swift function establishing a connection with a redacted credential.")
        let prompts = await generator.capturedPrompts()
        #expect(prompts.count == 1)
        #expect(prompts[0].contains("[redacted]"))
        #expect(!prompts[0].contains(secretValue))
    }

    @Test func oversizedModelOutputIsBoundedToMaximumLength() async throws {
        var config = SnapshotConfig()
        config.language = .python
        config.code = "print('hello')"
        let longOutput = Array(repeating: "word", count: 400).joined(separator: " ")
        let generator = MockGenerator(isAvailable: true, result: .success(longOutput))

        let drafted = try await AlternativeTextModelDrafter.draft(for: config, generator: generator)
        let text = try #require(drafted?.text)
        #expect(text.count <= SnapshotAltText.maximumLength)
        #expect(text.count > 900)
    }

    @Test func modelOutputContainingSecretsOrPersonalDataFallsBackToHeuristic() async throws {
        var config = SnapshotConfig()
        config.language = .swift
        config.code = "let answer = 42"
        let expectedFallback = AlternativeTextDrafter.draft(for: config)

        let secretLeak = "Code containing " + "AK" + "IA" + String(repeating: "Z", count: 16)
        let secretGen = MockGenerator(isAvailable: true, result: .success(secretLeak))
        let afterSecret = try await AlternativeTextModelDrafter.draft(
            for: config, generator: secretGen)
        #expect(afterSecret == expectedFallback)

        let emailGen = MockGenerator(
            isAvailable: true, result: .success("Contact alice@company.dev for details."))
        let afterEmail = try await AlternativeTextModelDrafter.draft(
            for: config, generator: emailGen)
        #expect(afterEmail == expectedFallback)
    }

    @Test func unavailableModelAndBlurBoxesFallBackSilentlyWithoutCallingTheModel() async throws {
        var config = SnapshotConfig()
        config.language = .swift
        config.code = "let x = 1"
        let expectedFallback = AlternativeTextDrafter.draft(for: config)

        let unavailable = MockGenerator(
            isAvailable: false, result: .success("Should not be called"))
        let fromUnavailable = try await AlternativeTextModelDrafter.draft(
            for: config, generator: unavailable)
        #expect(fromUnavailable == expectedFallback)
        #expect(await unavailable.capturedPrompts().isEmpty)

        // Blur boxes cover canvas regions visually without editing source lines; the model
        // must never see the code when a blur box is present.
        config.annotations.append(
            Annotation(
                kind: .blur, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.5),
                text: "", color: Annotation.defaultColor, thickness: Annotation.defaultThickness))
        let available = MockGenerator(isAvailable: true, result: .success("Should not be called"))
        let fromBlurred = try await AlternativeTextModelDrafter.draft(
            for: config, generator: available)
        #expect(fromBlurred == expectedFallback)
        #expect(await available.capturedPrompts().isEmpty)
    }

    @Test func unredactedSecretsAndPersonalDataAreMaskedBeforeEnteringThePrompt() async throws {
        var config = SnapshotConfig()
        config.language = .swift
        let secretValue = "AK" + "IA" + String(repeating: "B", count: 16)
        config.code = "let key = \"\(secretValue)\"\nlet owner = \"alice@company.dev\"\nlet ok = 1"

        let generator = MockGenerator(
            isAvailable: true,
            result: .success("Swift snippet defining configuration values.")
        )
        let drafted = try await AlternativeTextModelDrafter.draft(
            for: config, generator: generator)
        #expect(drafted?.text == "Swift snippet defining configuration values.")
        let prompts = await generator.capturedPrompts()
        #expect(prompts.count == 1)
        #expect(!prompts[0].contains(secretValue))
        #expect(!prompts[0].contains("alice@company.dev"))
        #expect(prompts[0].contains("let ok = 1"))
    }

    @Test func secretStraddlingTruncationLimitInRawResponseIsRejected() {
        let padding = String(repeating: "a", count: SnapshotAltText.maximumLength - 6)
        let raw = padding + " AK" + "IA" + String(repeating: "Q", count: 16)
        #expect(AlternativeTextModelDrafter.validatedDraft(from: raw) == nil)
    }

    @Test func throwingGeneratorFallsBackToHeuristicSilently() async throws {
        struct SyntheticModelError: Error {}
        var config = SnapshotConfig()
        config.language = .swift
        config.code = "let x = 1"
        let expectedFallback = AlternativeTextDrafter.draft(for: config)

        let failing = MockGenerator(isAvailable: true, result: .failure(SyntheticModelError()))
        let drafted = try await AlternativeTextModelDrafter.draft(for: config, generator: failing)
        #expect(drafted == expectedFallback)
    }

    @Test func operationIgnoresStaleDraftWhenRedactionOrCodeChangesMidFlight() async throws {
        actor GateGenerator: AlternativeTextModelGenerator {
            nonisolated let isAvailable = true
            private var continuation: CheckedContinuation<String, Error>?

            func generate(instructions: String, prompt: String) async throws -> String {
                try await withCheckedThrowingContinuation { cont in
                    self.continuation = cont
                }
            }

            func finish(with text: String) async {
                while continuation == nil { await Task.yield() }
                continuation?.resume(returning: text)
                continuation = nil
            }
        }

        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .swift
        settings.config.code = "let answer = 42"
        let undoManager = UndoManager()
        let operation = AlternativeTextDraftOperation()
        let generator = GateGenerator()

        operation.start(
            settings: settings,
            initialInput: "",
            isRejected: { false },
            currentInput: { "" },
            undoManager: undoManager,
            generator: generator)
        #expect(operation.isDrafting)

        // Yield so the task suspends inside `generate`, then mutate redactions mid-flight.
        await Task.yield()
        await Task.yield()
        settings.style.redactedLineRanges = [1...1]
        await generator.finish(with: "Stale description from before redaction.")
        await operation.waitUntilIdle()

        #expect(!operation.isDrafting)
        #expect(settings.style.altText == nil)
        #expect(!undoManager.canUndo)
    }

    @Test func cancelAndRestartKeepsSecondRunActiveAndUndoable() async throws {
        actor SequencedGenerator: AlternativeTextModelGenerator {
            nonisolated let isAvailable = true
            private var continuations: [CheckedContinuation<String, Error>] = []

            func generate(instructions: String, prompt: String) async throws -> String {
                try await withCheckedThrowingContinuation { cont in
                    continuations.append(cont)
                }
            }

            func resolveFirst(with text: String) async {
                while continuations.isEmpty { await Task.yield() }
                continuations.removeFirst().resume(returning: text)
            }
        }

        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .swift
        settings.config.code = "let answer = 42"
        let undoManager = UndoManager()
        let operation = AlternativeTextDraftOperation()
        let generator = SequencedGenerator()

        operation.start(
            settings: settings,
            initialInput: "",
            isRejected: { false },
            currentInput: { "" },
            undoManager: undoManager,
            generator: generator)
        await Task.yield()

        // Cancel first run and start a second run before the first resumes.
        operation.cancel()
        operation.start(
            settings: settings,
            initialInput: "",
            isRejected: { false },
            currentInput: { "" },
            undoManager: undoManager,
            generator: generator)
        await Task.yield()

        // First task unwinds — must NOT clear `isDrafting` or write its stale result.
        await generator.resolveFirst(with: "First cancelled draft.")
        await Task.yield()
        #expect(operation.isDrafting)
        #expect(settings.style.altText == nil)

        // Second task completes and registers undo.
        await generator.resolveFirst(with: "Second active draft.")
        await operation.waitUntilIdle()
        #expect(!operation.isDrafting)
        #expect(settings.style.altText?.text == "Second active draft.")
        #expect(undoManager.canUndo)
        undoManager.undo()
        #expect(settings.style.altText == nil)
    }

    @Test func longCapturesSendTheirStartAndEndAndFoldedDiffsSendNothing() throws {
        var config = SnapshotConfig()
        config.language = .terminal
        config.code = "first\n" + String(repeating: "noise\n", count: 2_000) + "last"
        let prompt = try #require(AlternativeTextModelDrafter.promptInput(for: config)).prompt
        #expect(prompt.contains("first"))
        #expect(prompt.contains("2002 lines"))
        #expect(prompt.hasSuffix("last"))

        config.language = .diff
        config.code = "@@ -1 +1 @@\n-a\n+b\n"
        #expect(AlternativeTextModelDrafter.promptInput(for: config) != nil)
        config.diffHunks = [1]
        #expect(AlternativeTextModelDrafter.promptInput(for: config) == nil)
        config.diffHunks = nil
        config.diffContextLines = 0
        #expect(AlternativeTextModelDrafter.promptInput(for: config) == nil)
    }

    private func settingsWithModelDraft(_ text: String) async -> AppSettings {
        let settings = AppSettings(defaults: testDefaults())
        settings.config.language = .terminal
        settings.config.code = "deploy acme\nok"
        settings.style.metadata.title = "deploy --customer acme"
        let operation = AlternativeTextDraftOperation()
        operation.start(
            settings: settings, initialInput: "", isRejected: { false }, currentInput: { "" },
            undoManager: nil,
            generator: MockGenerator(isAvailable: true, result: .success(text)))
        await operation.waitUntilIdle()
        return settings
    }

    @Test func hidingMoreClearsAModelDraftButNotOtherText() async throws {
        let text = "A deployment for the customer Acme."
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.5),
            text: "", color: Annotation.defaultColor, thickness: Annotation.defaultThickness)
        let hidings: [(String, (inout SnapshotConfig) -> Void)] = [
            ("redaction", { $0.redactedLineRanges = [1...1] }),
            ("blur", { $0.annotations.append(blur) }),
            ("crop", { $0.terminalCrop = TerminalCrop(rows: 2...2) }),
            ("title", { $0.metadata.title = "deploy" }),
        ]
        for (name, hide) in hidings {
            let settings = await settingsWithModelDraft(text)
            #expect(settings.style.altText?.text == text)
            hide(&settings.style)
            #expect(settings.style.altText == nil, "\(name) keeps the model's description")
        }

        let settings = await settingsWithModelDraft(text)
        settings.style.padding += 1
        settings.style.metadata.caption = "Friday"
        #expect(settings.style.altText?.text == text)

        let typed = try SnapshotAltText.normalized("Typed by hand")
        settings.style.altText = typed
        settings.style.redactedLineRanges = [1...1]
        #expect(settings.style.altText == typed)
    }
}
