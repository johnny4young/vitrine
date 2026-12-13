import AppKit
import VitrineDomain
import VitrineRendering

/// Routes editor actions to app-owned presentation surfaces without exposing their
/// lifecycles to the SwiftUI editor or command responder.
struct EditorPresentation {
    private let presentPin: (NSImage) -> Void
    private let presentShare: (NSImage, NSView) -> Void
    private let resolvePreflight: ExportPreflightPrompt.Resolver
    let batchExport: BatchExportPresentation

    init(
        presentPin: @escaping (NSImage) -> Void,
        presentShare: @escaping (NSImage, NSView) -> Void,
        batchExport: BatchExportPresentation,
        resolvePreflight: @escaping ExportPreflightPrompt.Resolver = { _, _, _ in .proceed }
    ) {
        self.presentPin = presentPin
        self.presentShare = presentShare
        self.batchExport = batchExport
        self.resolvePreflight = resolvePreflight
    }

    func pin(_ image: NSImage) {
        presentPin(image)
    }

    func share(_ image: NSImage, relativeTo view: NSView?) {
        guard let view else { return }
        presentShare(image, view)
    }

    /// Whether `action` may run on `settings`' document. A clean document never sees a
    /// dialog, and only an explicit choice can add redactions to the export.
    func clearsPreflight(
        of settings: AppSettings, for action: ExportPreflight.Action,
        delivering payload: ExportPreflight.Payload
    ) -> Bool {
        clears(settings, for: action) { ExportPreflight($0, payload: payload) }
    }

    /// Whether the steps export may open. The prompt covers what the sheet would let through;
    /// a credential in a step opens the sheet unasked, which names the step and refuses it.
    func clearsStepsPreflight(of settings: AppSettings) -> Bool {
        guard CodeStepFrameRenderer.secretStep(in: settings.config.codeStepsWithDraft) == nil
        else { return true }
        return clears(settings, for: .export, showing: Self.exportedStep) {
            ExportPreflight(steps: $0.codeStepsWithDraft, of: $0, payload: .image)
        }
    }

    /// The editor can hold a draft that belongs to no step, which the export leaves out.
    private static func exportedStep(_ config: SnapshotConfig) -> SnapshotConfig {
        let steps = config.codeStepsWithDraft
        let step = config.activeCodeStep.flatMap { steps.indices.contains($0) ? $0 : nil } ?? 0
        guard steps.indices.contains(step) else { return config }
        var shown = config
        shown.activeCodeStep = step
        shown.code = steps[step]
        return shown
    }

    private func clears(
        _ settings: AppSettings, for action: ExportPreflight.Action,
        showing shown: (SnapshotConfig) -> SnapshotConfig = { $0 },
        scan: (SnapshotConfig) -> ExportPreflight
    ) -> Bool {
        var report = scan(settings.config)
        while true {
            guard !report.isClean else { return true }
            let acknowledgement = report.acknowledgement(for: action)
            guard !settings.acknowledgedPreflights.contains(acknowledgement) else { return true }
            let choice = resolvePreflight(report, action, shown(settings.config))
            if choice == .cancel { return false }
            // A format finishing behind the dialog can move rows, and the answer only covers
            // what was shown, so a changed document is asked about again.
            let current = scan(settings.config)
            guard current.acknowledgement(for: action) == acknowledgement else {
                report = current
                continue
            }
            if case .redact(let lines, let cover) = choice {
                report.redact(&settings.style, lines: lines, cover: cover)
                // Rows switched off were reviewed, so the redacted document is not asked again.
                let rest = scan(settings.config)
                if !rest.isClean {
                    settings.acknowledgedPreflights.insert(rest.acknowledgement(for: action))
                }
            } else {
                settings.acknowledgedPreflights.insert(acknowledgement)
            }
            return true
        }
    }

    /// A file or pasteboard item with text riders exposes more than its pixels.
    static func copyPayload(of settings: AppSettings) -> ExportPreflight.Payload {
        settings.export.richClipboard || settings.export.textSidecar
            || (settings.outputBehavior.copiesAltText && settings.style.altText != nil)
            ? .text : .image
    }

    /// An embedded project is scanned separately by `EmbeddedProject.plan`, which withholds it.
    static func savePayload(of settings: AppSettings) -> ExportPreflight.Payload {
        .file(format: settings.export.format, altText: settings.style.altText)
    }

    static let live = EditorPresentation(
        presentPin: { PinnedSnapshotController.shared.pin($0) },
        presentShare: { image, view in
            ShareManager.share(
                image, relativeTo: view,
                concealed: AppEnvironment.shared.appSettings.outputBehavior.concealClipboard)
        },
        batchExport: .live,
        resolvePreflight: { ExportPreflightPrompt.resolve($0, action: $1, config: $2) })

    static let noOp = EditorPresentation(
        presentPin: { _ in },
        presentShare: { _, _ in },
        batchExport: .noOp)
}
