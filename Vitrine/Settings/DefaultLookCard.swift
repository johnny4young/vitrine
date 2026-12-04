import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The default style rendered small, shared by Settings › General and Settings › Style so
/// both show the same image.
enum DefaultLookPreview {
    /// Everything a render reads, so `.task(id:)` re-renders exactly when one changes.
    struct Inputs: Equatable {
        var config: SnapshotConfig
        var fixedSize: CGSize?
        var profile: ColorProfile
    }

    /// Stands in when there is no code yet, so the preview always has something to show.
    static let sampleCode = "func greet(_ name: String) {\n    print(\"Hello, \\(name)!\")\n}"

    /// The style with no annotations: those are drawn on one capture in the editor, not set
    /// in Settings. Header text, highlights and line numbers stay. `usesSampleCode` shows the
    /// sample even when the app holds a document; without it, the sample fills only an empty one.
    static func config(
        _ style: SnapshotConfig, watermark: Watermark?, usesSampleCode: Bool = false
    ) -> SnapshotConfig {
        var config = style
        if usesSampleCode || config.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            config.code = sampleCode
        }
        config.annotations = []
        config.watermark = watermark
        return config
    }

    static func inputs(
        _ settings: AppSettings, watermark: Watermark?, usesSampleCode: Bool = false
    ) -> Inputs {
        Inputs(
            config: config(settings.config, watermark: watermark, usesSampleCode: usesSampleCode),
            fixedSize: settings.effectiveFixedSize, profile: settings.export.colorProfile)
    }

    /// The last render, so a pane that reappears on unchanged inputs shows it at once.
    private static var last: (inputs: Inputs, image: NSImage)?

    /// A font that registers after a render would otherwise stay out of the cached image.
    private static let fontsChanged = NotificationCenter.default.addObserver(
        forName: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String),
        object: nil, queue: .main
    ) { _ in MainActor.assumeIsolated { last = nil } }

    static func cachedImage(for inputs: Inputs) -> NSImage? {
        _ = fontsChanged
        guard let last, last.inputs == inputs else { return nil }
        return last.image
    }

    /// Waits out a burst of edits, then renders on the main actor. The wait also lets a
    /// pane present before its first render, and still applies when no image is showing.
    /// A cancelled wait keeps `current`.
    static func image(for inputs: Inputs, replacing current: NSImage?) async -> NSImage? {
        if let cached = cachedImage(for: inputs) { return cached }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return current }
        let image = render(inputs)
        last = image.map { (inputs, $0) }
        return image
    }

    /// Lays out at the destination's logical size but rasterizes a thumbnail; real exports
    /// keep their own scale and exact dimensions.
    static func render(_ inputs: Inputs) -> NSImage? {
        ExportManager.renderNSImage(
            inputs.config, scale: scale(fixedSize: inputs.fixedSize), fixedSize: inputs.fixedSize,
            profile: inputs.profile, budget: .preview)
    }

    /// The previews are at most 300 pt across, so more pixels only burn main-thread time.
    static let maximumPixels: CGFloat = 600

    static func scale(fixedSize: CGSize?) -> CGFloat {
        guard let fixedSize else { return 1 }
        let longestSide = max(fixedSize.width, fixedSize.height)
        guard longestSide > 0 else { return 1 }
        return max(0.1, min(1, maximumPixels / longestSide))
    }
}

/// How new captures start, in words: "Aurora, One Dark", then font and padding, then the
/// destination and format.
struct DefaultLookSummary: Equatable {
    let title: String
    /// Font and padding, then destination and format; each line's parts join with " · ".
    let lines: [[String]]
    let accessibilityLabel: String

    static func make(
        style: SnapshotConfig, destination: ExportPreset?, format: ExportFormat, scale: Int,
        bundle: Bundle = .main
    ) -> DefaultLookSummary {
        let title = "\(style.background.localizedName(bundle: bundle)), \(style.theme.displayName)"
        let font = InspectorReadout.typography(fontName: style.fontName, fontSize: style.fontSize)
        let points =
            "\(String(localized: "Padding", bundle: bundle)) \(Int(style.padding.rounded()))"
        let padding = [points] + list(InspectorReadout.canvas(style.paddingMode, bundle: bundle))
        let format = ExportOutputLabel.format(format, scale: scale)
        let shown = list(destination.map(ExportOutputLabel.destination)) + [format]
        let spoken =
            list(destination.map { ExportOutputLabel.spokenDestination($0, bundle: bundle) })
            + [format]
        return DefaultLookSummary(
            title: title,
            lines: [[font] + padding, shown],
            accessibilityLabel: (["\(lead(bundle: bundle)) \(title)", font] + padding + spoken)
                .joined(separator: ", "))
    }

    private static func list(_ value: String?) -> [String] { value.map { [$0] } ?? [] }

    static func lead(bundle: Bundle = .main) -> String {
        String(localized: "New captures start as", bundle: bundle)
    }
}

/// The top of Settings › General: the default look on the lit wall, named beside it, with
/// a way into Style where it is edited.
struct DefaultLookCard: View {
    let settings: AppSettings

    @State private var image: NSImage?
    @State private var renderFailed = false

    static let previewSize = CGSize(width: 200, height: 136)
    private static let titleSize: CGFloat = 28

    var body: some View {
        HStack(spacing: 20) {
            preview
            details
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
        .litWallCard(radius: VitrineTokens.Radius.lg, coneStrength: 0.6)
        .task(id: inputs) {
            image = await DefaultLookPreview.image(for: inputs, replacing: image)
            if !Task.isCancelled { renderFailed = image == nil }
        }
    }

    private var inputs: DefaultLookPreview.Inputs {
        // The look, not the last document: new captures bring their own code.
        DefaultLookPreview.inputs(
            settings, watermark: settings.exportWatermark, usesSampleCode: true)
    }

    private var summary: DefaultLookSummary {
        DefaultLookSummary.make(
            style: settings.config, destination: settings.selectedPreset,
            format: settings.export.format, scale: settings.effectiveExportScale)
    }

    private var preview: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .brandShadow(Brand.Shadow.card)
                    .transition(.opacity)
            } else if renderFailed {
                Image(systemName: "doc.text")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
            }
        }
        .frame(width: Self.previewSize.width, height: Self.previewSize.height)
        .motionSensitiveAnimation(.easeOut(duration: 0.18), value: image != nil)
        .accessibilityHidden(true)
    }

    private var details: some View {
        let summary = summary
        return VStack(alignment: .leading, spacing: VitrineTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xxs) {
                TokenGroupLabel(title: Text(verbatim: DefaultLookSummary.lead()))
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    CaptionTitle(text: Text(verbatim: summary.title), size: Self.titleSize)
                    CaptionTitle(text: Text(verbatim: summary.title))
                    CaptionTitle(text: Text(verbatim: summary.title), lineLimit: 2)
                }
                VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xxs) {
                    ForEach(summary.lines, id: \.self) { parts in
                        // A line that does not fit breaks between its parts, not inside one.
                        ViewThatFits(in: .horizontal) {
                            measure(parts.joined(separator: " · "))
                            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xxs) {
                                ForEach(parts, id: \.self, content: measure)
                            }
                        }
                    }
                }
                .truncationMode(.middle)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: summary.accessibilityLabel))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("settings-default-look-summary")

            Button("Edit in Style") { SettingsTab.style.select() }
                .neutralBorderedButtonStyle()
                .accessibilityIdentifier("settings-default-look-edit-button")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func measure(_ text: String) -> some View {
        MeasureText(text: Text(verbatim: text), size: VitrineTokens.FontSize.caption)
    }
}
