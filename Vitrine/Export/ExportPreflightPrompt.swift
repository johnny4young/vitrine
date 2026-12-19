import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// Asks what to do when an export would carry flagged text. It names rows and kinds but
/// never quotes the match, and its thumbnail shows only rows the user chose to keep.
enum ExportPreflightPrompt {
    enum Choice: Equatable {
        case cancel
        /// Redact these flagged rows with this cover, then go ahead.
        case redact(lines: [Int], cover: RedactionCover)
        case proceed
    }

    typealias Resolver = (ExportPreflight, ExportPreflight.Action, SnapshotConfig) -> Choice

    static let width: CGFloat = 640

    static func resolve(
        _ report: ExportPreflight, action: ExportPreflight.Action, config: SnapshotConfig
    ) -> Choice {
        let model = ExportPreflightModel(report: report, action: action, config: config)
        let panel = makePanel(model)
        model.onFinish = { NSApp.stopModal() }
        // A global hotkey runs this with another app frontmost, so open above it. The caller
        // returns focus once every prompt and save panel of the capture is done.
        AppActivation.bringForward()
        panel.center()
        NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return model.choice
    }

    /// Runs `work` once the SwiftUI action that asked for it has returned. A sheet opened
    /// from inside a button action gets no clicks on its SwiftUI controls until then.
    static func afterAction(_ work: @escaping () -> Void) {
        Task { work() }
    }

    /// Runs `ExportPreflight` over a re-exported Recents capture, returning the config
    /// (possibly redacted per the user's choice) or `nil` when cancelled.
    static func prepareRecentsExport(
        _ config: SnapshotConfig,
        payload: ExportPreflight.Payload,
        action: ExportPreflight.Action = .copy,
        resolve: Resolver = { ExportPreflightPrompt.resolve($0, action: $1, config: $2) }
    ) -> SnapshotConfig? {
        let report = ExportPreflight(config, payload: payload)
        guard !report.isClean else { return config }
        switch resolve(report, action, config) {
        case .cancel:
            return nil
        case .proceed:
            return config
        case .redact(let lines, let cover):
            var redacted = config
            report.redact(&redacted, lines: lines, cover: cover)
            return redacted
        }
    }

    /// Runs `ExportPreflight` over a Recents Copy Source and returns the text to copy, or `nil`
    /// when cancelled. Unredacted, it copies the source verbatim, so a terminal capture's whole
    /// transcript is checked, not just its final screen.
    static func prepareRecentsSource(
        _ config: SnapshotConfig,
        resolve: Resolver = { ExportPreflightPrompt.resolve($0, action: $1, config: $2) }
    ) -> String? {
        guard
            let prepared = prepareRecentsExport(
                config, payload: .transcript, action: .copy, resolve: resolve)
        else { return nil }
        return prepared.redactedLineRanges.isEmpty ? config.code : prepared.sidecarText
    }

    static func makePanel(
        _ model: ExportPreflightModel,
        surfaceAppearance: SurfaceAppearance = AppEnvironment.shared.appSettings.surfaceAppearance
    ) -> NSPanel {
        let hosting = NSHostingController(
            rootView: ExportPreflightView(model: model, surfaceAppearance: surfaceAppearance))
        // Sized once below; the default options re-measure on every update.
        hosting.sizingOptions = []
        let panel = Panel(
            contentRect: .zero, styleMask: [.titled, .fullSizeContentView],
            backing: .buffered, defer: false)
        panel.onCancel = { model.finish(.cancel) }
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .modalPanel
        // Like an alert, it stays up while another app is frontmost; the modal run waits on it.
        panel.hidesOnDeactivate = false
        panel.title = String(localized: "Before this leaves your Mac")
        panel.contentViewController = hosting
        let size = hosting.sizeThatFits(
            in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude))
        panel.setContentSize(NSSize(width: width, height: size.height))
        return panel
    }

    /// Escape cancels whichever control has focus, as it did on the alert. The sheet opens
    /// with a row switch focused, which swallows Escape before the Cancel shortcut sees it.
    final class Panel: NSPanel {
        var onCancel: (() -> Void)?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.isPlainEscape {
                onCancel?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            onCancel?()
        }
    }

    /// A finding as one row of the sheet.
    struct Row: Identifiable, Equatable {
        let id: Int
        let place: String
        let kind: String
        let location: ExportPreflight.Location

        /// Only a rendered row can be covered.
        var isRedactable: Bool {
            if case .lines = location { true } else { false }
        }
    }

    static func rows(for report: ExportPreflight) -> [Row] {
        report.findings.enumerated().map { index, finding in
            let place: String
            switch finding.location {
            case .lines(let range):
                place = linesName(range)
            case .stepLines(let step, let range):
                place = String(localized: "Step \(step + 1)") + " · " + linesName(range)
            case .terminalTranscript:
                place = String(localized: "Transcript")
            case .label:
                place = String(localized: "Header")
            }
            return Row(
                id: index, place: place, kind: kindName(finding.kind), location: finding.location)
        }
    }

    private static func linesName(_ range: ClosedRange<Int>) -> String {
        range.count == 1
            ? String(localized: "Line \(range.lowerBound)")
            : String(localized: "Lines \(LineHighlight.label(range))")
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "aws-access-key": String(localized: "AWS access key")
        case "github-token": String(localized: "GitHub token")
        case "gitlab-token": String(localized: "GitLab token")
        case "huggingface-token": String(localized: "Hugging Face token")
        case "npm-token": String(localized: "npm token")
        case "slack-token": String(localized: "Slack token")
        case "slack-app-token": String(localized: "Slack app token")
        case "pypi-token": String(localized: "PyPI token")
        case "sendgrid-key": String(localized: "SendGrid API key")
        case "digitalocean-token": String(localized: "DigitalOcean token")
        case "onepassword-token": String(localized: "1Password token")
        case "google-api-key": String(localized: "Google API key")
        case "stripe-key": String(localized: "Stripe key")
        case "openai-key": String(localized: "OpenAI key")
        case "jwt": String(localized: "JSON Web Token")
        case "private-key": String(localized: "Private key")
        case "bearer-token": String(localized: "Bearer token")
        case "url-credentials": String(localized: "Password in a URL")
        case "webhook-url": String(localized: "Webhook URL")
        case "email-address": String(localized: "Email address")
        case "ip-address": String(localized: "IP address")
        case "card-number": String(localized: "Card number")
        default: String(localized: "Possible secret")
        }
    }

    static func redactTitle(count: Int, action: ExportPreflight.Action) -> String {
        switch action {
        case .copy: String(localized: "Redact \(count) and copy")
        case .save: String(localized: "Redact \(count) and save")
        case .copyAndSave: String(localized: "Redact \(count), copy and save")
        case .share: String(localized: "Redact \(count) and share")
        case .export: String(localized: "Redact \(count) and export")
        }
    }

    static func anywayTitle(for action: ExportPreflight.Action) -> String {
        switch action {
        case .copy: String(localized: "Copy anyway")
        case .save: String(localized: "Save anyway")
        case .copyAndSave: String(localized: "Copy and save anyway")
        case .share: String(localized: "Share anyway")
        case .export: String(localized: "Export anyway")
        }
    }
}

/// The sheet's state: which flagged rows to redact and how to cover them.
@Observable
final class ExportPreflightModel {
    let report: ExportPreflight
    let action: ExportPreflight.Action
    let rows: [ExportPreflightPrompt.Row]
    /// Rows the redaction keeps, by finding index. Every redactable row starts in.
    var redacted: Set<Int> {
        didSet { if redacted != oldValue { renderThumbnail() } }
    }
    var cover: RedactionCover {
        didSet { if cover != oldValue { renderThumbnail() } }
    }
    /// The capture as the redaction would leave it, rendered small. Rendered in place rather
    /// than in a task: the sheet runs a modal loop that main-actor jobs may not get into.
    private(set) var thumbnail: NSImage?
    private(set) var choice: ExportPreflightPrompt.Choice = .cancel
    @ObservationIgnored var onFinish: (() -> Void)?
    @ObservationIgnored private let config: SnapshotConfig

    init(report: ExportPreflight, action: ExportPreflight.Action, config: SnapshotConfig) {
        self.report = report
        self.action = action
        self.config = config
        rows = ExportPreflightPrompt.rows(for: report)
        redacted = Set(rows.filter(\.isRedactable).map(\.id))
        cover = config.redactionCover
        renderThumbnail()
    }

    private func renderThumbnail() {
        // Half scale is still about twice the tile's pixels for a typical capture.
        thumbnail = ExportManager.renderNSImage(preview, scale: 0.5, budget: .preview)
    }

    var canRedact: Bool { !report.redactableLines.isEmpty }

    var redactedLines: [Int] { report.lines(of: redacted.sorted().map { report.findings[$0] }) }

    /// The capture as the redaction would leave it.
    var preview: SnapshotConfig {
        var preview = config
        report.redact(&preview, lines: redactedLines, cover: cover)
        // A step's rows can't be redacted in the export, so the thumbnail covers the ones it
        // would draw.
        let stepRows = report.findings.compactMap { finding -> ClosedRange<Int>? in
            guard case .stepLines(let step, let lines) = finding.location,
                step == config.activeCodeStep
            else { return nil }
            return lines
        }
        preview.redactedLineRanges = LineHighlight.normalize(preview.redactedLineRanges + stepRows)
        // Header and annotation text can't be redacted, so it stays out; a blur box still
        // covers its spot.
        preview.annotations.removeAll { !$0.text.isEmpty }
        if report.findings.contains(where: { $0.location == .label }) {
            preview.windowTitle = ""
            preview.metadata.filename = nil
            preview.metadata.title = nil
            preview.metadata.caption = nil
        }
        return preview
    }

    func isRedacted(_ row: ExportPreflightPrompt.Row) -> Binding<Bool> {
        Binding(
            get: { self.redacted.contains(row.id) },
            set: { isOn in
                if isOn { self.redacted.insert(row.id) } else { self.redacted.remove(row.id) }
            })
    }

    func finish(_ choice: ExportPreflightPrompt.Choice) {
        self.choice = choice
        onFinish?()
    }

    func redact() { finish(.redact(lines: redactedLines, cover: cover)) }
}

/// "Before this leaves your Mac": the capture, every flagged row with its own switch, the
/// cover style and the three ways out.
struct ExportPreflightView: View {
    let model: ExportPreflightModel
    var surfaceAppearance: SurfaceAppearance = .fallback

    /// Rows past this many scroll, so the sheet never outgrows a small screen.
    private static let visibleRows = 6
    private static let rowHeight: CGFloat = 44
    private static let thumbnailSize = CGSize(width: 184, height: 112)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                // The transparent title bar above already adds its own height.
                .padding(.top, 6)
                .padding(.bottom, 18)
            rowList
            footer
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
        }
        .frame(width: ExportPreflightPrompt.width)
        .background(VitrineTokens.Surface.card)
        .environment(\.surfaceAppearance, surfaceAppearance)
        .tint(VitrineTokens.Accent.systemText)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("export-preflight")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 20) {
            thumbnailView
            VStack(alignment: .leading, spacing: 8) {
                Text("Before this leaves your Mac")
                    .font(VitrineTokens.Typography.display(size: 26))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(Text("Detection is not exhaustive."))
                    .accessibilityIdentifier("export-preflight-summary")
            }
            Spacer(minLength: 0)
        }
    }

    private var subtitle: String {
        String(localized: "\(model.rows.count) things look private.") + " "
            + String(localized: "Checked on this Mac; nothing was sent anywhere.")
    }

    private var thumbnailView: some View {
        let shape = RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
        return ZStack {
            shape.fill(VitrineTokens.Surface.inset)
            if let thumbnail = model.thumbnail {
                // The capture's own colors, stretched and softened, fill the tile around a
                // whole, uncropped capture of any shape.
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
                    .clipped()
                    .blur(radius: 24)
                Image(nsImage: thumbnail)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
                    .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
            }
        }
        .frame(width: Self.thumbnailSize.width, height: Self.thumbnailSize.height)
        .clipShape(shape)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var rowList: some View {
        let list = VStack(spacing: 0) {
            ForEach(model.rows) { row in
                Rectangle().fill(VitrineTokens.Line.separator).frame(height: 1)
                rowView(row)
            }
            Rectangle().fill(VitrineTokens.Line.separator).frame(height: 1)
        }
        .padding(.horizontal, 24)
        if model.rows.count > Self.visibleRows {
            ScrollView { list }
                .scrollIndicatorsFlash(onAppear: true)
                .frame(height: CGFloat(Self.visibleRows) * Self.rowHeight)
        } else {
            list
        }
    }

    private func rowView(_ row: ExportPreflightPrompt.Row) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: row.place)
                .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Status.badgeInk)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm, style: .continuous)
                        .fill(VitrineTokens.Status.badgeFill)
                )
                .fixedSize()
                // The switch already speaks the place and kind.
                .accessibilityHidden(row.isRedactable)
            Text(verbatim: row.kind)
                .font(.system(size: VitrineTokens.FontSize.body))
                .foregroundStyle(VitrineTokens.Text.primary)
                .lineLimit(1)
                .accessibilityHidden(row.isRedactable)
            Spacer(minLength: 8)
            if row.isRedactable {
                Toggle(isOn: model.isRedacted(row)) {
                    Text("Redact \(row.place): \(row.kind)")
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityIdentifier("export-preflight-row-\(row.id)")
            } else {
                Text("Can't be redacted")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.secondary)
            }
        }
        .frame(minHeight: Self.rowHeight - 1)
        .accessibilityElement(children: row.isRedactable ? .contain : .combine)
    }

    /// One row where it fits; a long translation or "Copy and save anyway" puts the cover
    /// picker on a row of its own above the buttons.
    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                coverControl
                Spacer(minLength: 12)
                buttons
            }
            VStack(alignment: .leading, spacing: 14) {
                coverControl
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
    }

    @ViewBuilder private var coverControl: some View {
        if model.canRedact {
            HStack(spacing: 10) {
                Text(verbatim: RedactionCoverPicker.label())
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
                RedactionCoverPicker(
                    cover: Bindable(model).cover, identifier: "export-preflight-cover")
            }
        }
    }

    /// "Anyway" sits apart from the default button, like "Don't Save" in a save alert.
    @ViewBuilder private var buttons: some View {
        OutlineButton(
            title: Text(verbatim: ExportPreflightPrompt.anywayTitle(for: model.action))
        ) { model.finish(.proceed) }
        .accessibilityIdentifier("export-preflight-anyway")
        OutlineButton(title: Text("Cancel")) { model.finish(.cancel) }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("export-preflight-cancel")
        if model.canRedact {
            GradientCTAButton(verticalPadding: 8) {
                Text(
                    verbatim: ExportPreflightPrompt.redactTitle(
                        count: model.redactedLines.count, action: model.action))
            } action: {
                model.redact()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(model.redactedLines.isEmpty)
            .accessibilityIdentifier("export-preflight-redact")
        }
    }
}
