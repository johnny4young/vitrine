import SwiftUI
import VitrineDomain
import VitrineRendering

/// The caption under the piece on the stage: its name, plain facts, one check line, and
/// the size row with every destination. Stage chrome, so it never reaches an export.
///
/// It reads the card's measured size, so it is a view of its own and the editor's body
/// does not. See ``PreviewCardGeometry``.
struct StageCaption: View {
    let settings: AppSettings
    /// The staged preview config, so a keystroke does not re-evaluate the caption.
    let config: SnapshotConfig
    /// The live look while the stage previews another, so the facts strike what would go.
    var previewedOver: SnapshotConfig? = nil
    let geometry: PreviewCardGeometry
    let stageSize: CGSize
    let watchedFile: String?
    let stageRegions: StageRegionModel
    let isCanvasMode: Bool

    @State private var secrets: StageCaptionText.SecretScan?
    @State private var estimate: SizeEstimate?

    var body: some View {
        // ViewThatFits builds both layouts, so the words are worked out once here.
        let width = width
        let title = StageCaptionText.title(for: config, watchedFile: watchedFile)
        let content = config.usesImageContent ? nil : StageCaptionText.content(of: config)
        let estimateInput = estimateInput
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            if describesPiece {
                // A preview drops its struck words before the title stacks and the caption grows.
                ViewThatFits(in: .horizontal) {
                    if let previewedOver {
                        sideBySide(title, content, replacing: previewedOver)
                    }
                    sideBySide(title, content, replacing: nil)
                    VStack(alignment: .leading, spacing: 4) {
                        titleView(title, size: VitrineTokens.Typography.displayMinimumSize)
                        facts(content)
                        checks
                    }
                }
                Rectangle()
                    .fill(VitrineTokens.Line.separator)
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
            sizeRow(output(for: estimateInput.shape), width: width)
        }
        .frame(width: width, alignment: .leading)
        .padding(.top, VitrineTokens.Spacing.xs)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity)
        .offset(y: -lift)
        .motionSensitiveAnimation(.easeInOut(duration: 0.25), value: lift)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-stage-caption")
        .markToolbarAvoids()
        .task(id: scanInput) { [scanInput] in
            // The scan runs on the main actor; a larger document is still checked on export.
            guard config.code.utf8.count <= Self.maximumScannedBytes else {
                secrets = nil
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            secrets = .init(ExportPreflight(config, payload: scanInput.payload))
        }
        .task(id: estimateInput) { await measure(estimateInput) }
    }

    // MARK: - Layout

    /// About 50 ms of scanning, so a pause in typing never stalls the editor.
    private static let maximumScannedBytes = 128 * 1024

    /// The card's scaled width, so the caption lines up under the piece, but never so
    /// narrow that the stacked facts are cut or the destinations have to scroll.
    private var width: CGFloat {
        let available = max(stageSize.width - 48, 0)
        let card = StageLayout.cardFrame(card: geometry.size, in: stageSize)
        let destinations = StageDestinationLayout.minimumRowWidth()
        return min(available, max(card?.width ?? 0, 320, destinations))
    }

    /// From the card fitted to the stage's width only: the height fit depends on the
    /// caption's own height, and a taller title would shrink it back.
    private var titleSize: CGFloat {
        let card = geometry.size.width
        guard card > 0 else { return 30 }
        let widthFit = min(1, (stageSize.width - StageLayout.fitMargin.width) / card)
        return card * widthFit >= 560 ? 40 : 30
    }

    /// The card centers above the caption's reserved band; lifting the caption into the
    /// free height keeps it under the piece and its floor, so the two center together.
    private var lift: CGFloat {
        // Before the card is measured, a lift would park the caption mid-stage and slide it.
        guard stageSize.height > 0,
            let card = StageLayout.cardFrame(card: geometry.size, in: stageSize)
        else { return 0 }
        return max(0, stageSize.height - card.maxY - StageLayout.captionGap)
    }

    /// What the scan reads, so a style change does not run it again.
    private struct ScanInput: Equatable {
        let code: String
        let language: Language
        let terminalColumns: Int?
        let usesImageContent: Bool
        let labels: [String?]
        let redactions: [ClosedRange<Int>]
        let crop: TerminalCrop
        let payload: ExportPreflight.Payload
    }

    private var scanInput: ScanInput {
        ScanInput(
            code: config.code,
            language: config.language,
            terminalColumns: config.terminalColumns,
            usesImageContent: config.usesImageContent,
            labels: [
                config.windowTitle, config.metadata.filename, config.metadata.title,
                config.metadata.caption, config.altText?.text,
            ] + config.annotations.map { Optional($0.text) },
            redactions: config.redactedLineRanges,
            crop: config.activeTerminalCrop,
            payload: EditorPresentation.savePayload(of: settings))
    }

    /// An empty document previews a sample, which is not the user's piece to describe.
    private var describesPiece: Bool { config.usesImageContent || !settings.documentIsEmpty }

    // MARK: - Name, facts, check

    private func titleView(_ title: StageCaptionText.Title, size: CGFloat) -> some View {
        var fileExtension = AttributedString(title.fileExtension)
        fileExtension.foregroundColor = VitrineTokens.Text.tertiary
        return CaptionTitle(text: Text(AttributedString(title.name) + fileExtension), size: size)
            .accessibilityLabel(Text(verbatim: title.name + title.fileExtension))
            .accessibilityIdentifier("editor-caption-title")
    }

    private func sideBySide(
        _ title: StageCaptionText.Title, _ content: String?,
        replacing previewedOver: SnapshotConfig?
    ) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: VitrineTokens.Spacing.md) {
            titleView(title, size: titleSize)
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                facts(content, replacing: previewedOver)
                checks
            }
            .fixedSize()
        }
    }

    /// Drops the struck words of a preview before the facts would have to truncate.
    @ViewBuilder
    private func facts(_ content: String?) -> some View {
        if let previewedOver {
            ViewThatFits(in: .horizontal) {
                facts(content, replacing: previewedOver)
                facts(content, replacing: nil)
            }
        } else {
            facts(content, replacing: nil)
        }
    }

    private func facts(_ content: String?, replacing previewedOver: SnapshotConfig?) -> some View {
        HStack(spacing: 4) {
            if let content {
                Text(verbatim: content)
                Text(verbatim: "·").accessibilityHidden(true)
                replaced(previewedOver.map(\.theme.displayName), by: config.theme.displayName)
                CaptionLink(
                    text: config.theme.displayName, help: Text("Edit theme"),
                    spokenName: String(localized: "Theme"), identifier: "editor-caption-theme"
                ) { [stageRegions] in stageRegions.open(.pane(.theme)) }
            } else {
                Text("Image")
            }
            Text(StageCaptionText.backgroundJoiner).accessibilityHidden(true)
            replaced(
                previewedOver.map { StageCaptionText.background($0.background) },
                by: StageCaptionText.background(config.background))
            CaptionLink(
                text: StageCaptionText.background(config.background),
                help: Text("Edit background"), spokenName: String(localized: "Background"),
                identifier: "editor-caption-background"
            ) { [stageRegions] in stageRegions.open(.pane(.background)) }
        }
        .font(.system(size: VitrineTokens.FontSize.body))
        .foregroundStyle(VitrineTokens.Text.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-caption-facts")
    }

    /// The live value, struck through, before the previewed one that would replace it.
    @ViewBuilder
    private func replaced(_ live: String?, by previewed: String) -> some View {
        if let live, live != previewed {
            Text(verbatim: live)
                .strikethrough()
                .foregroundStyle(VitrineTokens.Text.tertiary)
                .accessibilityLabel(
                    Text(
                        "currently \(live)",
                        comment: "Stage caption, while previewing: the value in use."))
        }
    }

    /// One check when everything passed; otherwise a warning beside each fact that failed.
    private var checks: some View {
        let secretsClear = secrets?.count == 0
        let altTextClear = config.altText != nil
        return HStack(spacing: 4) {
            if secretsClear && altTextClear {
                CheckGlyph(passed: true)
            }
            if let secrets {
                if !secretsClear { CheckGlyph(passed: false) }
                CaptionLink(
                    text: StageCaptionText.secrets(secrets), help: Text("Review secrets"),
                    identifier: "editor-caption-secrets",
                    action: config.usesImageContent && secrets.target == .lines
                        ? nil : open(secrets.target))
                Text(verbatim: "·").accessibilityHidden(true)
            }
            if !altTextClear { CheckGlyph(passed: false) }
            CaptionLink(
                text: StageCaptionText.altText(config.altText),
                help: Text("Edit alt text"), identifier: "editor-caption-alt-text",
                action: open(.altText))
        }
        .font(.system(size: VitrineTokens.FontSize.subhead))
        .foregroundStyle(VitrineTokens.Text.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor-caption-check")
    }

    /// Opens a section, or `nil` where canvas mode hides it.
    private func open(_ target: InspectorReveal.Target) -> (() -> Void)? {
        target.isReachable(isCanvasMode: isCanvasMode)
            ? { [stageRegions] in stageRegions.open(target) } : nil
    }

    // MARK: - Size

    /// The format and file size on one line, then every destination as a miniature to pick from.
    private func sizeRow(_ output: (shown: String, spoken: String), width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: VitrineTokens.Spacing.xs) {
                    sizeLabel
                    Spacer(minLength: VitrineTokens.Spacing.xs)
                    measure(output)
                }
                VStack(alignment: .leading, spacing: 6) {
                    sizeLabel
                    measure(output)
                }
            }
            StageDestinationRow(
                settings: settings, config: config, cardSize: geometry.size, width: width)
        }
    }

    private var sizeLabel: some View {
        TokenGroupLabel(title: Text("Size"), isProminent: true)
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func measure(_ output: (shown: String, spoken: String)) -> some View {
        MeasureText(
            text: Text(verbatim: output.shown), size: VitrineTokens.FontSize.subhead
        )
        .fixedSize()
        .accessibilityLabel(Text(verbatim: output.spoken))
        .accessibilityIdentifier("editor-caption-output")
    }

    /// The format and scale; the stage's measures give the dimensions. An estimate counts
    /// only for the output it was measured for.
    private func output(for shape: EstimateInput.Shape) -> (shown: String, spoken: String) {
        let format = ExportOutputLabel.format(shape.format, scale: shape.scale)
        guard let estimate, estimate.shape == shape else { return (format, format) }
        let bytes = estimate.bytes
        return (
            format + " · " + ExportSizeEstimate.shown(bytes),
            format + ", " + ExportSizeEstimate.spoken(bytes)
        )
    }

    // MARK: - Estimate

    private struct EstimateInput: Equatable {
        struct Shape: Equatable {
            let fixedSize: CGSize?
            let scale: Int
            let format: ExportFormat
            let profile: ColorProfile
        }

        let config: SnapshotConfig?
        let shape: Shape
    }

    private struct SizeEstimate {
        let shape: EstimateInput.Shape
        let bytes: Int
    }

    private var estimateInput: EstimateInput {
        let fixedSize = settings.effectiveFixedSize
        let scale = settings.effectiveExportScale
        let size = fixedSize ?? geometry.size
        let pixels = size.width * size.height * CGFloat(scale * scale)
        let measurable =
            describesPiece
            && config.code.utf8.count <= PresetSizeEstimator.maximumMeasuredBytes
            && pixels <= PresetSizeEstimator.maximumMeasuredPixels
        return EstimateInput(
            config: measurable ? config : nil,
            shape: .init(
                fixedSize: fixedSize, scale: scale, format: settings.export.format,
                profile: settings.export.colorProfile))
    }

    /// Waits for typing and slider drags to settle, since the render runs on the main actor.
    private func measure(_ input: EstimateInput) async {
        guard let config = input.config else {
            estimate = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        let bytes = await ExportManager.estimatedBytes(
            config, fixedSize: input.shape.fixedSize, scale: CGFloat(input.shape.scale),
            format: input.shape.format, profile: input.shape.profile)
        guard !Task.isCancelled else { return }
        estimate = bytes.map { SizeEstimate(shape: input.shape, bytes: $0) }
    }
}

/// A fact that opens the section it describes; plain text where no section shows it.
struct CaptionLink: View {
    let text: String
    let help: Text
    /// Read before the value, as in "Theme, One Dark", where the row does not say it.
    var spokenName: String?
    let identifier: String
    var action: (() -> Void)?

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        if let action {
            let isLit = isHovered || isFocused
            Button(action: action) {
                Text(verbatim: text)
                    .underline(isLit)
                    .foregroundStyle(
                        isLit ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
                    )
                    .contentShape(Rectangle().inset(by: -4))
            }
            .buttonStyle(.plain)
            .focused($isFocused)
            .onHover { isHovered = $0 }
            .help(help)
            .accessibilityLabel(Text(verbatim: spokenName.map { "\($0), \(text)" } ?? text))
            .accessibilityInputLabels([Text(verbatim: text)])
            .accessibilityIdentifier(identifier)
        } else {
            Text(verbatim: text).accessibilityIdentifier(identifier)
        }
    }
}

/// Marks a check as passed, worth a look, or a plain note; the words beside it carry the
/// meaning.
struct CheckGlyph: View {
    enum Kind { case passed, warning, note }

    let kind: Kind

    init(kind: Kind) { self.kind = kind }
    init(passed: Bool) { kind = passed ? .passed : .warning }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: VitrineTokens.FontSize.caption, weight: .semibold))
            .foregroundStyle(color)
            .padding(.trailing, 2)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch kind {
        case .passed: "checkmark"
        case .warning: "exclamationmark.triangle"
        case .note: "info.circle"
        }
    }

    private var color: Color {
        switch kind {
        case .passed: VitrineTokens.Status.ok
        case .warning: VitrineTokens.Status.warning
        case .note: VitrineTokens.Text.tertiary
        }
    }
}

/// The caption's words, apart from the view so they can be tested.
enum StageCaptionText {
    struct Title: Equatable {
        let name: String
        /// Drawn quieter than the name, dot included; empty when there is none.
        let fileExtension: String
    }

    /// The watched file, then the file the code came from, then the card's own title.
    static func title(for config: SnapshotConfig, watchedFile: String?) -> Title {
        let name = [
            watchedFile, config.metadata.filename, config.windowTitle, config.metadata.title,
        ]
        .lazy
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first { !$0.isEmpty }
        guard let name else { return Title(name: String(localized: "Untitled"), fileExtension: "") }
        return split(name)
    }

    static func split(_ name: String) -> Title {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return Title(name: name, fileExtension: "")
        }
        let suffix = name[name.index(after: dot)...]
        guard (1...8).contains(suffix.count), suffix.allSatisfy({ $0.isLetter || $0.isNumber })
        else { return Title(name: name, fileExtension: "") }
        return Title(name: String(name[..<dot]), fileExtension: String(name[dot...]))
    }

    /// "Swift, 16 lines".
    static func content(of config: SnapshotConfig, bundle: Bundle = .main) -> String {
        let count = LineSplitter.lineCount(of: config.code)
        return "\(config.language.displayName), "
            + String(localized: "\(count) lines", bundle: bundle)
    }

    /// Joins the theme, or "Image", to the background: "One Dark on Aurora".
    static let backgroundJoiner = LocalizedStringResource(
        "on", comment: "Stage caption: joins the theme to the background, as in One Dark on Aurora."
    )

    static func background(
        _ background: VitrineDomain.BackgroundStyle, bundle: Bundle = .main
    ) -> String {
        switch background {
        case .gradient: InspectorReadout.background(background) ?? ""
        case .solid: String(localized: "a solid color", bundle: bundle)
        case .customGradient: String(localized: "a custom gradient", bundle: bundle)
        case .mesh: String(localized: "a mesh gradient", bundle: bundle)
        case .image: String(localized: "an image", bundle: bundle)
        case .transparent: String(localized: "transparent", bundle: bundle)
        }
    }

    /// How many likely secrets the image carries, and the section that can deal with them:
    /// rows are redacted in Lines, a title or header is edited in Header.
    struct SecretScan: Equatable {
        let count: Int
        /// An email or card number is private but no secret, so the count says so.
        let includesPersonalData: Bool
        let target: InspectorReveal.Target

        init(_ report: ExportPreflight) {
            let findings = report.findings
            count = findings.count
            includesPersonalData = report.includesPersonalData
            target =
                findings.contains { $0.location != .label } || findings.isEmpty ? .lines : .header
        }
    }

    static func secrets(_ scan: SecretScan, bundle: Bundle = .main) -> String {
        if scan.count == 0 { return String(localized: "No secrets found", bundle: bundle) }
        return scan.includesPersonalData
            ? String(localized: "\(scan.count) things look private", bundle: bundle)
            : String(localized: "\(scan.count) possible secrets", bundle: bundle)
    }

    static func altText(_ altText: SnapshotAltText?, bundle: Bundle = .main) -> String {
        altText == nil
            ? String(localized: "alt text missing", bundle: bundle)
            : String(localized: "alt text drafted", bundle: bundle)
    }

}
