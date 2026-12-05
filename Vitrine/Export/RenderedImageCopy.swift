import AppKit
import VitrineRendering

/// The one image-copy call for the copy commands. Output (scale, profile, rich text)
/// is per capture; clipboard privacy is the app-wide ``OutputBehavior``.
enum RenderedImageCopy {
    /// Copies at `settings`' geometry and output. An editor session's `outputBehavior`
    /// is the app-wide instance, so this is right for a session and the default alike.
    static func copy(
        _ config: SnapshotConfig, settings: AppSettings, pasteboard: NSPasteboard = .general,
        onCopied: (_ png: Data) -> Void = { _ in }
    ) -> ExportManager.CopyOutcome {
        copy(
            config, output: settings.export, behavior: settings.outputBehavior,
            scale: CGFloat(settings.effectiveExportScale), fixedSize: settings.effectiveFixedSize,
            pasteboard: pasteboard, onCopied: onCopied)
    }

    /// The PNG a copy would put on the clipboard, for drags that carry the image instead.
    static func png(_ config: SnapshotConfig, settings: AppSettings) -> Data? {
        guard
            let image = try? ExportManager.renderCGImageChecked(
                config, scale: CGFloat(settings.effectiveExportScale),
                fixedSize: settings.effectiveFixedSize, profile: settings.export.colorProfile)
        else { return nil }
        return ExportManager.pngData(
            from: image, metadata: settings.outputBehavior.copiedMetadata(for: config))
    }

    /// The same copy at explicit geometry, for one-off destination presets.
    static func copy(
        _ config: SnapshotConfig, output: ExportSettings, behavior: OutputBehavior,
        scale: CGFloat, fixedSize: CGSize?, pasteboard: NSPasteboard = .general,
        onCopied: (_ png: Data) -> Void = { _ in }
    ) -> ExportManager.CopyOutcome {
        ExportManager.copyToPasteboardOutcome(
            config, scale: scale, fixedSize: fixedSize, profile: output.colorProfile,
            richText: output.richClipboard, plainText: output.textSidecar,
            metadata: behavior.copiedMetadata(for: config),
            concealed: behavior.concealClipboard, pasteboard: pasteboard, onCopied: onCopied)
    }
}
