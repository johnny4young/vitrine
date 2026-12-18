import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The capture's one description, edited under its source; Output and the caption link here.
/// Style values arrive as inputs so a slider tick that leaves them alone skips this body.
struct AlternativeTextField: View {
    let settings: AppSettings
    let altText: SnapshotAltText?
    let usesImageContent: Bool
    let foregroundImage: ImageReference?
    let stageRegions: StageRegionModel
    @State private var draft = AlternativeTextDraft()
    @State private var draftOperation: AlternativeTextDraftOperation
    @FocusState private var isFocused: Bool
    @Environment(\.undoManager) private var undoManager

    init(
        settings: AppSettings,
        altText: SnapshotAltText?,
        usesImageContent: Bool,
        foregroundImage: ImageReference?,
        stageRegions: StageRegionModel,
        draftOperation: AlternativeTextDraftOperation = AlternativeTextDraftOperation()
    ) {
        self.settings = settings
        self.altText = altText
        self.usesImageContent = usesImageContent
        self.foregroundImage = foregroundImage
        self.stageRegions = stageRegions
        _draftOperation = State(initialValue: draftOperation)
    }

    private var isDrafting: Bool { draftOperation.isDrafting }

    var body: some View {
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                TokenGroupLabel(title: Text("Alternative text"))
                    .accessibilityHidden(true)
                Spacer(minLength: VitrineTokens.Spacing.sm)
                // An image's pixels say nothing to the drafter, so it offers no draft.
                if !usesImageContent {
                    draftButton
                }
            }
            TextField(
                "Alternative text",
                text: Binding(
                    get: { draft.input },
                    set: { input in
                        cancelDraftTask()
                        do {
                            settings.style.altText = try draft.update(input)
                        } catch {
                            // Keep the last accepted model value; feedback explains rejection.
                        }
                    }), prompt: Text(verbatim: ""), axis: .vertical
            )
            .textFieldStyle(.plain)
            .labelsHidden()
            .focused($isFocused)
            .lineLimit(2...4)
            .font(.system(size: VitrineTokens.FontSize.subhead))
            .foregroundStyle(VitrineTokens.Text.primary)
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .tokenFieldChrome(isFocused: isFocused, isInvalid: draft.rejected)
            .help("Describes this image in Markdown, HTML and saved files; not drawn on the image.")
            .accessibilityIdentifier("alternative-text-field")
            if draft.rejected {
                Text("Alternative text must contain at most 1024 characters.")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Accent.destructiveText)
                    .accessibilityIdentifier("alternative-text-feedback")
            }
        }
        .onAppear { draft.restore(altText) }
        .onDisappear { cancelDraftTask() }
        .onChange(of: altText) { _, value in
            cancelDraftTask()
            draft.synchronize(value)
        }
        // The generation, not the text, so typing never re-evaluates the column.
        .onChange(of: settings.documentGeneration) { _, _ in
            cancelDraftTask()
            draft.contentChanged(altText)
        }
        .onChange(of: foregroundImage) { _, _ in
            cancelDraftTask()
            draft.contentChanged(altText)
        }
        .onChange(of: draft.rejected) { _, rejected in
            guard rejected else { return }
            AccessibilityNotification.Announcement(
                String(localized: "Alternative text must contain at most 1024 characters.")
            ).post()
        }
        .onChange(of: stageRegions.reveal) { _, request in
            guard request?.target == .altText else { return }
            // A focus request in the same pass as the click that made it is dropped.
            Task {
                await Task.yield()
                isFocused = true
            }
        }
    }

    @ViewBuilder
    private var draftButton: some View {
        if isDrafting {
            HStack(spacing: VitrineTokens.Spacing.xs) {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityHidden(true)
                Text("Drafting…")
                    .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                Button("Cancel") {
                    cancelDraftTask()
                }
                .buttonStyle(.plain)
                .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
                .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                .foregroundStyle(VitrineTokens.Accent.systemText)
                .accessibilityLabel("Cancel drafting alternative text")
                .accessibilityIdentifier("alternative-text-cancel-draft-button")
            }
        } else {
            let redrafts = !draft.input.isEmpty
            Button {
                startDraft()
            } label: {
                Label {
                    redrafts ? Text("Redraft") : Text("Draft")
                } icon: {
                    Image(systemName: "wand.and.stars")
                }
                .font(.system(size: VitrineTokens.FontSize.caption, weight: .medium))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
            // Rejected input never reached the model, so undo could not bring it back.
            .disabled(settings.documentIsEmpty || draft.rejected)
            .help(
                redrafts
                    ? "Replace the text with a new draft from the code."
                    : "Describe the code. Everything stays on this Mac."
            )
            .accessibilityLabel(
                redrafts ? Text("Redraft Alternative Text") : Text("Draft Alternative Text")
            )
            .accessibilityIdentifier("alternative-text-draft-button")
        }
    }

    private func startDraft() {
        // Ending the edit first keeps the field's typing undo off the replaced text.
        // A draft can arrive after another window becomes key.
        let window = NSApp.keyWindow
        if isFocused { window?.makeFirstResponder(nil) }
        draftOperation.start(
            settings: settings,
            initialInput: draft.input,
            isRejected: { draft.rejected },
            currentInput: { draft.input },
            beforeApply: {
                if isFocused { window?.makeFirstResponder(nil) }
            },
            undoManager: undoManager)
    }

    private func cancelDraftTask() {
        draftOperation.cancel()
    }
}

/// A rejected, uncommitted input must not survive replacement when the model remains nil.
/// Accepted descriptions and spaces in an in-progress valid description survive ordinary edits.
struct AlternativeTextDraft {
    private(set) var input = ""
    private(set) var rejected = false

    mutating func update(_ input: String) throws -> SnapshotAltText? {
        self.input = input
        do {
            let value = try SnapshotAltText.normalized(input)
            rejected = false
            return value
        } catch {
            rejected = true
            throw error
        }
    }

    mutating func restore(_ value: SnapshotAltText?) {
        input = value?.text ?? ""
        rejected = false
    }

    mutating func synchronize(_ value: SnapshotAltText?) {
        if rejected || (try? SnapshotAltText.normalized(input)) != value { restore(value) }
    }

    mutating func contentChanged(_ value: SnapshotAltText?) {
        if rejected || (try? SnapshotAltText.normalized(input)) == nil { restore(value) }
    }
}

/// Heuristic fallback that describes a document from its metadata without calling any
/// external service. When the on-device system model is available, `AlternativeTextModelDrafter`
/// runs locally over already-redacted text and falls back here otherwise. An image's pixels say
/// nothing to either path, so images get no draft.
enum AlternativeTextDrafter {
    static func draft(for config: SnapshotConfig) -> SnapshotAltText? {
        guard !config.usesImageContent, !config.code.isEmpty else { return nil }
        var rows = config.sidecarText.components(separatedBy: "\n")
        if rows.count > 1, rows.last?.isEmpty == true { rows.removeLast() }
        let summary =
            "\(subject(for: config.language)), " + String(localized: "\(rows.count) lines")
        // Header text travels further once it is in a description, so flagged text stays out.
        let safe = { (text: String?) in
            text.flatMap { SecretScanner.scan($0, includingPersonalData: true).isEmpty ? $0 : nil }
        }
        var detailed = summary
        if let filename = safe(config.metadata.filename) { detailed += ", \(filename)" }
        if let title = safe(config.metadata.title) { detailed += ": \(title)" }
        // Long header text must not cost the description itself.
        return (try? SnapshotAltText.normalized(detailed))
            ?? (try? SnapshotAltText.normalized(summary))
    }

    /// Replaces the description with a fresh heuristic draft as one undoable edit, so a
    /// redraft never costs typed text for good.
    static func redraft(in settings: AppSettings, undoManager: UndoManager?) {
        guard let next = draft(for: settings.config) else { return }
        applyDraft(next, in: settings, undoManager: undoManager)
    }

    /// Applies a drafted description (heuristic or on-device model) as one undoable edit.
    static func applyDraft(
        _ next: SnapshotAltText, in settings: AppSettings, undoManager: UndoManager?
    ) {
        let current = settings.style.altText
        guard next != current else { return }
        let name =
            current == nil
            ? String(localized: "Draft Alternative Text")
            : String(localized: "Redraft Alternative Text")
        set(next, named: name, in: settings, undoManager: undoManager)
    }

    /// Registers its own inverse, so undo and redo both work.
    private static func set(
        _ value: SnapshotAltText?, named name: String, in settings: AppSettings,
        undoManager: UndoManager?
    ) {
        let current = settings.style.altText
        undoManager?.registerUndo(withTarget: settings) { [weak undoManager] settings in
            set(current, named: name, in: settings, undoManager: undoManager)
        }
        undoManager?.setActionName(name)
        settings.style.altText = value
    }

    private static func subject(for language: Language) -> String {
        switch language {
        case .terminal: String(localized: "Terminal output")
        case .diff: String(localized: "Diff")
        case .plaintext: String(localized: "Plain text")
        default: String(localized: "\(language.displayName) code")
        }
    }
}
