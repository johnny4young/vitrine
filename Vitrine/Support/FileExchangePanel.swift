import AppKit
import OSLog
import UniformTypeIdentifiers

/// The save-panel flow shared by every exchange file (presets, themes, recipes,
/// diagnostics) and image saves, with one write policy.
enum FileExchangePanel {
    /// The localized wording of one save panel.
    struct Copy {
        var title: String
        var message: String
        var prompt: String
        var nameFieldLabel = String(localized: "Save as:")
    }

    enum SaveOutcome: Equatable {
        case saved(URL)
        case cancelled
        case failed
    }

    /// Presents a save panel and writes `data` to the chosen file. Paths and error
    /// descriptions are never logged; only the label and the error domain/code are.
    static func save(
        _ data: Data, contentType: UTType, suggestedFilename: String, copy: Copy,
        logLabel: String
    ) -> SaveOutcome {
        guard
            let url = chooseDestination(
                contentType: contentType, suggestedFilename: suggestedFilename, copy: copy,
                logLabel: logLabel)
        else { return .cancelled }
        do {
            try write(data, to: url)
            Log.export.notice(
                "Wrote \(logLabel, privacy: .public) (\(data.count, privacy: .public) bytes)")
            return .saved(url)
        } catch {
            let nsError = error as NSError
            Log.export.error(
                "Failed to write \(logLabel, privacy: .public) (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))"
            )
            return .failed
        }
    }

    /// Asks where a file goes; `nil` when the user cancels.
    static func chooseDestination(
        contentType: UTType, suggestedFilename: String, copy: Copy, logLabel: String
    ) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [contentType]
        panel.nameFieldStringValue = suggestedFilename
        // Modern macOS largely ignores `title`, so the orienting wording lives in
        // `message`, which always shows.
        panel.title = copy.title
        panel.nameFieldLabel = copy.nameFieldLabel
        panel.message = copy.message
        panel.prompt = copy.prompt
        guard panel.runModal() == .OK, let url = panel.url else {
            Log.export.info("\(logLabel, privacy: .public) save cancelled")
            return nil
        }
        return url
    }

    /// Presents a single-file open panel, acquires security-scoped access for the chosen
    /// file, and runs `perform`. Returns `nil` when the user cancels.
    static func open<Result>(
        allowedContentTypes: [UTType], copy: Copy, logLabel: String,
        perform: (URL) throws -> Result
    ) throws -> Result? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = allowedContentTypes
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = copy.title
        panel.prompt = copy.prompt
        panel.message = copy.message

        Log.export.info("Presenting \(logLabel, privacy: .public) import open panel")
        guard panel.runModal() == .OK, let url = panel.url else {
            Log.export.info("\(logLabel, privacy: .public) import cancelled")
            return nil
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        return try perform(url)
    }

    /// Writes atomically so a failed write never leaves a truncated file. The sandbox
    /// grants the chosen file, not its folder; where the volume refuses the sibling
    /// temporary file, the write falls back to replacing the file in place.
    static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch let error as CocoaError
            where error.code == .fileWriteNoPermission
        {
            Log.export.info("Atomic write refused; writing the chosen file in place")
            try data.write(to: url)
        }
    }
}
