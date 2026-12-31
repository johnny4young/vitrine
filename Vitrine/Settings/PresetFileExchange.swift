import AppKit
import Foundation
import OSLog
import UniformTypeIdentifiers
import VitrineDomain

/// The user-initiated import/export of preset files.
///
/// Both directions use only the existing user-selected file-access entitlement —
/// the same one `DiagnosticsExporter` relies on — so no new entitlement is
/// required, nothing is uploaded, and the user explicitly chooses every file. The
/// panels are separated from `PresetStore` so the store stays free of AppKit and
/// remains unit-testable.
enum PresetFileExchange {
    /// The document type for a Vitrine preset file: plain JSON.
    static let contentType: UTType = .json
    static let maximumByteCount = 1_048_576

    /// Presents a save panel and writes the user's presets to the chosen file.
    @discardableResult
    static func exportWithSavePanel(store: PresetStore) -> FileExchangePanel.SaveOutcome {
        let data: Data
        do {
            data = try store.exportJSONData()
        } catch {
            Log.export.error("Failed to encode style presets for export")
            return .failed
        }
        return FileExchangePanel.save(
            data, contentType: contentType, suggestedFilename: "vitrine-presets.json",
            copy: FileExchangePanel.Copy(
                title: String(localized: "Export Presets"),
                message: String(
                    localized:
                        "Export your saved presets to a JSON file. Presets are saved only to the file you choose — nothing is sent anywhere."
                ),
                prompt: String(localized: "panel.prompt.export", defaultValue: "Export")),
            logLabel: "presets")
    }

    /// Presents an open panel and imports presets from the chosen file. Returns the
    /// number added on success, or throws the import error on an invalid file so the
    /// caller can show clear validation copy. Returns `0` if the user cancels.
    static func importWithOpenPanel(store: PresetStore) throws -> Int {
        let added = try FileExchangePanel.open(
            allowedContentTypes: [contentType],
            copy: FileExchangePanel.Copy(
                title: String(localized: "Import Presets"),
                message: String(
                    localized: "Choose a Vitrine preset file (.json) to add its presets."),
                prompt: String(localized: "Import")),
            logLabel: "preset"
        ) { url in
            try importFile(at: url, store: store)
        }
        return added?.count ?? 0
    }

    /// Imports a selected file after the caller has established any required
    /// security-scoped access. Kept separate from the panel so file-policy tests do
    /// not need to drive AppKit.
    static func importFile(at url: URL, store: PresetStore) throws -> [StylePreset] {
        let data: Data
        do {
            data = try BoundedFileReader.read(from: url, limit: maximumByteCount)
        } catch BoundedFileReader.ReadError.tooLarge {
            throw StylePresetDocument.ImportError.fileTooLarge
        } catch {
            throw StylePresetDocument.ImportError.notAPresetFile
        }
        return try store.importPresets(from: data)
    }
}
