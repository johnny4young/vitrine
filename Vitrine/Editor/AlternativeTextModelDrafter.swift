import Foundation
import VitrineDomain
import VitrineRendering

#if canImport(FoundationModels)
    import FoundationModels

    @Generable
    private nonisolated struct GeneratedAlternativeText {
        @Guide(description: "One or two plain sentences describing the code or terminal capture.")
        var text: String
    }
#endif

/// Abstraction over an on-device language model so drafting stays deterministic and
/// unit-testable without requiring Apple Intelligence hardware or runtime availability.
nonisolated protocol AlternativeTextModelGenerator: Sendable {
    var isAvailable: Bool { get }
    func generate(instructions: String, prompt: String) async throws -> String
}

/// Default on-device generator backed by macOS 26's `FoundationModels` framework.
/// Everything runs locally on the Mac — nothing is sent over the network.
nonisolated struct FoundationModelsAlternativeTextGenerator: AlternativeTextModelGenerator {
    var isAvailable: Bool {
        #if canImport(FoundationModels)
            let env = ProcessInfo.processInfo.environment
            if env["VITRINE_UI_TEST_EDITOR_VIEWPORT"] != nil
                || env["XCTestConfigurationFilePath"] != nil
            {
                return false
            }
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
            return false
        #else
            return false
        #endif
    }

    func generate(instructions: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(
                to: prompt, generating: GeneratedAlternativeText.self)
            return response.content.text
        #else
            throw CancellationError()
        #endif
    }
}

/// Drafts descriptive alternative text using the on-device system language model when
/// available, falling back silently to `AlternativeTextDrafter`'s metadata heuristic.
///
/// Privacy contract:
/// - Unredacted credentials and personal data are masked locally before reading `sidecarText`
///   so raw secrets, emails, IP addresses, or card numbers never enter the model prompt.
/// - Captures containing visual blur boxes skip the model entirely and use the heuristic.
/// - Header metadata is screened through `SecretScanner` (including personal data).
/// - Both the raw and normalized model outputs are checked with
///   `SecretScanner.scan(_:includingPersonalData: true)`; any flagged output falls back to
///   the heuristic.
enum AlternativeTextModelDrafter {
    /// Bound the prompt body so huge captures stay well inside the on-device context window.
    nonisolated static let maximumPromptBodyCharacters = 4_000

    /// Structured payload passed to the on-device model. `nil` when the capture should skip
    /// model generation (images, empty documents, or captures with blur boxes).
    struct PromptInput: Equatable, Sendable {
        let instructions: String
        let prompt: String
    }

    static func promptInput(
        for config: SnapshotConfig,
        localeIdentifier: String = Locale.current.identifier
    ) -> PromptInput? {
        guard !config.usesImageContent, !config.code.isEmpty else { return nil }
        // Blur boxes cover canvas regions visually without editing source rows; fall back
        // to the metadata heuristic rather than risking blurred text reaching the model.
        guard !config.annotations.contains(where: { $0.kind == .blur }) else { return nil }

        // Screen past existing redactions (mirroring ExportPreflight) so unredacted secrets,
        // personal data, and key bodies under a hand-redacted PEM banner are masked before
        // entering the prompt.
        var unredacted = config
        unredacted.redactedLineRanges = []
        let flaggedLines = SecretScanner.secretLines(
            in: unredacted.uncroppedSidecarText, includingPersonalData: true)
        var sanitized = config
        if !flaggedLines.isEmpty {
            sanitized.redactedLineRanges = LineHighlight.normalize(
                config.redactedLineRanges + flaggedLines.map { $0...$0 })
        }

        let body = String(sanitized.sidecarText.prefix(maximumPromptBodyCharacters))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        let safe = { (value: String?) -> String? in
            value.flatMap { text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty,
                    SecretScanner.scan(trimmed, includingPersonalData: true).isEmpty
                else { return nil }
                return trimmed
            }
        }

        var lines: [String] = []
        lines.append("Language: \(config.language.displayName)")
        if let filename = safe(config.metadata.filename) {
            lines.append("Filename: \(filename)")
        }
        if let title = safe(config.metadata.title) {
            lines.append("Title: \(title)")
        }
        lines.append("Content:")
        lines.append(body)

        let instructions = """
            Write concise alternative text (1 or 2 plain sentences) describing what this code or \
            terminal capture shows for someone using a screen reader. Do not copy raw literals, \
            secrets, emails, IP addresses, or code verbatim. Respond in locale \(localeIdentifier) \
            and stay within \(SnapshotAltText.maximumLength) characters.
            """

        return PromptInput(instructions: instructions, prompt: lines.joined(separator: "\n"))
    }

    /// Generates an alternative text draft on device when the system model is available,
    /// falling back silently to `AlternativeTextDrafter.draft(for:)`. Propagates task
    /// cancellation without mutating caller state.
    static func draft(
        for config: SnapshotConfig,
        generator: any AlternativeTextModelGenerator = FoundationModelsAlternativeTextGenerator(),
        localeIdentifier: String = Locale.current.identifier
    ) async throws -> SnapshotAltText? {
        let fallback = AlternativeTextDrafter.draft(for: config)
        guard generator.isAvailable,
            let input = promptInput(for: config, localeIdentifier: localeIdentifier)
        else {
            return fallback
        }

        let rawResponse: String
        do {
            rawResponse = try await generator.generate(
                instructions: input.instructions, prompt: input.prompt)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return fallback
        }

        try Task.checkCancellation()
        return validatedDraft(from: rawResponse) ?? fallback
    }

    /// Normalizes and bounds a raw model response and rejects anything flagged by
    /// `SecretScanner` (including personal data) both before and after truncation.
    static func validatedDraft(from rawResponse: String) -> SnapshotAltText? {
        guard SecretScanner.scan(rawResponse, includingPersonalData: true).isEmpty else {
            return nil
        }
        let collapsed =
            rawResponse
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }

        let bounded: String
        if collapsed.count <= SnapshotAltText.maximumLength {
            bounded = collapsed
        } else {
            let prefix = String(collapsed.prefix(SnapshotAltText.maximumLength))
            if let lastSpace = prefix.lastIndex(of: " "), lastSpace > prefix.startIndex {
                bounded = String(prefix[..<lastSpace])
            } else {
                bounded = prefix
            }
        }

        guard let normalized = try? SnapshotAltText.normalized(bounded) else { return nil }
        guard SecretScanner.scan(normalized.text, includingPersonalData: true).isEmpty else {
            return nil
        }
        return normalized
    }
}

/// Manages an in-flight asynchronous alt-text draft with per-run identity tokens so
/// cancellation, rapid cancel-and-restart, or document/redaction edits never publish stale
/// results over newer state.
@Observable
final class AlternativeTextDraftOperation {
    private(set) var isDrafting = false
    private var task: Task<Void, Never>?
    private var runID = UUID()

    func start(
        settings: AppSettings,
        initialInput: String,
        isRejected: @escaping () -> Bool,
        currentInput: @escaping () -> String,
        beforeApply: @escaping () -> Void = {},
        undoManager: UndoManager?,
        generator: any AlternativeTextModelGenerator = FoundationModelsAlternativeTextGenerator()
    ) {
        cancel()
        let id = UUID()
        runID = id
        isDrafting = true

        let generation = settings.documentGeneration
        let snapshot = settings.config
        let initialAltText = settings.style.altText

        task = Task { [weak self] in
            defer {
                if let self, self.runID == id {
                    self.task = nil
                    self.isDrafting = false
                }
            }
            let next = try? await AlternativeTextModelDrafter.draft(
                for: snapshot, generator: generator)
            let now = settings.config
            guard let self,
                !Task.isCancelled,
                self.runID == id,
                settings.documentGeneration == generation,
                !now.usesImageContent,
                !now.code.isEmpty,
                now.code == snapshot.code,
                now.language == snapshot.language,
                now.metadata == snapshot.metadata,
                now.redactedLineRanges == snapshot.redactedLineRanges,
                now.terminalCrop == snapshot.terminalCrop,
                now.annotations == snapshot.annotations,
                settings.style.altText == initialAltText,
                !isRejected(),
                currentInput() == initialInput,
                let next
            else { return }
            beforeApply()
            AlternativeTextDrafter.applyDraft(next, in: settings, undoManager: undoManager)
        }
    }

    func cancel() {
        runID = UUID()
        task?.cancel()
        task = nil
        isDrafting = false
    }

    /// Awaits the currently active draft task (for deterministic unit testing).
    func waitUntilIdle() async {
        await task?.value
    }
}
