import OSLog
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// Exports an asciinema `.cast` recording loaded in the editor as an MP4 or GIF with
/// the active theme and automatic per-frame secret redaction.
struct CastVideoExportView: View {
    let baseConfig: SnapshotConfig
    let recording: AsciinemaCast.Recording
    let sourceFilename: String
    let hasEdits: Bool
    let fixedSize: CGSize?
    let exportScale: Int
    let profile: ColorProfile
    let feedback: FeedbackDisplay
    let preflight: ExportPreflightPrompt.Resolver
    let chooseFile: @MainActor (_ suggestedName: String, _ type: UTType) -> URL?

    @Environment(\.dismiss) private var dismiss
    @State private var format: CodeStepVideoFormat = .mp4
    @State private var idleLimitOption: IdleLimitOption = .twoSeconds
    @State private var timeline: CastPlayback.Timeline?
    @State private var progress: (completed: Int, total: Int)?
    @State private var exportTask: Task<Void, Never>?
    @State private var failureNote: String?

    private struct ReplayKey: Equatable {
        let format: CodeStepVideoFormat
        let idleLimit: IdleLimitOption
    }

    enum IdleLimitOption: String, CaseIterable, Identifiable {
        case none
        case oneSecond
        case twoSeconds
        case fiveSeconds

        var id: String { rawValue }

        var seconds: Double? {
            switch self {
            case .none: nil
            case .oneSecond: 1.0
            case .twoSeconds: 2.0
            case .fiveSeconds: 5.0
            }
        }

        var title: LocalizedStringKey {
            switch self {
            case .none: "No cap"
            case .oneSecond: "1 s"
            case .twoSeconds: "2 s"
            case .fiveSeconds: "5 s"
            }
        }
    }

    init(
        baseConfig: SnapshotConfig,
        recording: AsciinemaCast.Recording,
        sourceFilename: String,
        hasEdits: Bool,
        fixedSize: CGSize?,
        exportScale: Int,
        profile: ColorProfile,
        feedback: FeedbackDisplay,
        preflight: @escaping ExportPreflightPrompt.Resolver = {
            ExportPreflightPrompt.resolve($0, action: $1, config: $2)
        },
        chooseFile: @escaping @MainActor (String, UTType) -> URL? = {
            FileExchangePanel.chooseDestination(
                contentType: $1, suggestedFilename: $0,
                copy: FileExchangePanel.Copy(
                    title: String(localized: "Export Recording Video"), message: "",
                    prompt: String(localized: "panel.prompt.export", defaultValue: "Export")),
                logLabel: "cast video")
        }
    ) {
        self.baseConfig = baseConfig
        self.recording = recording
        self.sourceFilename = sourceFilename
        self.hasEdits = hasEdits
        self.fixedSize = fixedSize
        self.exportScale = exportScale
        self.profile = profile
        self.feedback = feedback
        self.preflight = preflight
        self.chooseFile = chooseFile
    }

    private var isUnavailable: Bool {
        !CastVideoFrameRenderer.canRender(baseConfig)
    }

    private func status(
        of timeline: CastPlayback.Timeline
    ) -> (kind: CheckGlyph.Kind, text: String) {
        let header = CastVideoFrameRenderer.headerFindingKinds(in: baseConfig)
        let names = (timeline.visibleFindingKinds + header).map(ExportPreflightPrompt.kindName)
        if !names.isEmpty {
            let list = Set(names).sorted().formatted(.list(type: .and))
            return (.warning, String(localized: "Visible in the video: \(list)"))
        }
        return timeline.redactedFrameCount > 0
            ? (.passed, String(localized: "Secrets automatically redacted"))
            : (.passed, String(localized: "No secrets found"))
    }

    private var replayKey: ReplayKey {
        ReplayKey(format: format, idleLimit: idleLimitOption)
    }

    private var playbackOptions: CastPlayback.Options {
        CastPlayback.Options(
            idleLimit: idleLimitOption.seconds,
            maxFramesPerSecond: format.framesPerSecond,
            maximumDuration: CastVideoFrameRenderer.defaultMaximumDuration(for: format),
            cursor: baseConfig.terminalCursor == .bar ? .block : baseConfig.terminalCursor,
            redactSecrets: true)
    }

    var body: some View {
        ExportSheetScaffold(
            title: "Export Recording Video",
            subtitle: nil,
            width: 440,
            rootIdentifier: "cast-video-export-sheet",
            failureNote: failureNote,
            progress: progress,
            cancelIdentifier: "cast-video-cancel-button",
            cancelDisabled: false,
            onCancel: {
                exportTask?.cancel()
                dismiss()
            },
            confirmTitle: "Export video",
            confirmIdentifier: "cast-video-export-button",
            showsConfirm: !isUnavailable,
            confirmDisabled: isUnavailable || (timeline?.frames.isEmpty ?? true)
                || exportTask != nil,
            onConfirm: startExport
        ) {
            if isUnavailable {
                HStack(alignment: .top, spacing: 8) {
                    CheckGlyph(kind: .warning)
                    Text(
                        "Remove line marks, annotations and the crop to export the recording. They can’t follow scrolling output."
                    )
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Format")
                            .font(.system(size: VitrineTokens.FontSize.subhead, weight: .medium))
                            .foregroundStyle(VitrineTokens.Text.secondary)
                        Spacer()
                        Picker("Format", selection: $format) {
                            Text(verbatim: "MP4").tag(CodeStepVideoFormat.mp4)
                            Text(verbatim: "GIF").tag(CodeStepVideoFormat.gif)
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 140)
                        .disabled(exportTask != nil)
                        .accessibilityIdentifier("cast-video-format-picker")
                    }

                    HStack {
                        Text("Idle pause cap")
                            .font(.system(size: VitrineTokens.FontSize.subhead, weight: .medium))
                            .foregroundStyle(VitrineTokens.Text.secondary)
                        Spacer()
                        Picker("Idle pause cap", selection: $idleLimitOption) {
                            ForEach(IdleLimitOption.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 240)
                        .disabled(exportTask != nil)
                        .accessibilityIdentifier("cast-video-idle-limit-picker")
                    }

                    HStack(spacing: 12) {
                        summaryStat(
                            label: String(localized: "Frames"),
                            value: timeline.map { "\($0.frames.count)" } ?? "—")
                        summaryStat(
                            label: String(localized: "Duration"),
                            value: timeline.map { "\(StepsVideoPlan.seconds($0.totalDuration)) s" }
                                ?? "—")
                        summaryStat(
                            label: String(localized: "Rate"),
                            value: String(localized: "\(format.framesPerSecond) fps"))
                    }

                    if let timeline {
                        HStack(spacing: 8) {
                            let status = status(of: timeline)
                            CheckGlyph(kind: status.kind)
                            Text(verbatim: status.text)
                                .font(.system(size: VitrineTokens.FontSize.caption))
                                .foregroundStyle(VitrineTokens.Text.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("cast-video-redaction-status")
                        }
                        if hasEdits {
                            HStack(spacing: 8) {
                                CheckGlyph(kind: .warning)
                                Text("The video plays the original recording, without your edits.")
                                    .font(.system(size: VitrineTokens.FontSize.caption))
                                    .foregroundStyle(VitrineTokens.Text.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("cast-video-edits-note")
                            }
                        }

                        if timeline.isTruncated {
                            Text(
                                "Recording trimmed to the maximum video duration for this format."
                            )
                            .font(.system(size: VitrineTokens.FontSize.caption))
                            .foregroundStyle(VitrineTokens.Text.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .task(id: replayKey) {
            guard !isUnavailable else { return }
            // The previous timeline has the other format's cap and pacing.
            timeline = nil
            let computed = await Self.replayTimeline(recording, options: playbackOptions)
            guard !Task.isCancelled else { return }
            timeline = computed
        }
        .onDisappear { exportTask?.cancel() }
    }

    @concurrent
    private static func replayTimeline(
        _ recording: AsciinemaCast.Recording,
        options: CastPlayback.Options
    ) async -> CastPlayback.Timeline {
        CastPlayback.replay(recording, options: options)
    }

    private func summaryStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: label)
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
            Text(verbatim: value)
                .font(.system(size: VitrineTokens.FontSize.subhead, weight: .semibold))
                .foregroundStyle(VitrineTokens.Text.primary)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(VitrineTokens.Surface.card)
        )
    }

    static func clearsPreflight(
        baseConfig: SnapshotConfig,
        visibleKinds: [String],
        resolve: ExportPreflightPrompt.Resolver
    ) -> Bool {
        let report = ExportPreflight(castConfig: baseConfig, visibleKinds: visibleKinds)
        guard !report.isClean else { return true }
        return resolve(report, .export, baseConfig) != .cancel
    }

    private func startExport() {
        guard let timeline, !timeline.frames.isEmpty else { return }
        ExportPreflightPrompt.afterAction {
            guard
                Self.clearsPreflight(
                    baseConfig: baseConfig, visibleKinds: timeline.visibleFindingKinds,
                    resolve: preflight)
            else { return }
            runExport(timeline: timeline)
        }
    }

    private func runExport(timeline: CastPlayback.Timeline) {
        let baseName =
            sourceFilename.isEmpty
            ? "recording"
            : URL(fileURLWithPath: sourceFilename).deletingPathExtension().lastPathComponent
        let suggested = "\(baseName).\(format.fileExtension)"
        guard let destination = chooseFile(suggested, format.contentType) else { return }

        failureNote = nil
        let selectedFormat = format
        let requestedScale = CGFloat(max(1, exportScale))
        exportTask = Task {
            defer {
                exportTask = nil
                progress = nil
            }
            do {
                let renderer = try CastVideoFrameRenderer(
                    config: baseConfig,
                    timeline: timeline,
                    fixedSize: fixedSize,
                    scale: { selectedFormat.scale(for: $0, requested: requestedScale) },
                    profile: profile)
                let total = max(1, renderer.timeline.frames.count)
                progress = (0, total)
                let data = try await CastVideoExporter.data(
                    renderer, format: selectedFormat,
                    onProgress: { fraction in
                        progress = (min(total, Int((fraction * Double(total)).rounded())), total)
                    })
                try Task.checkCancellation()
                try FileExchangePanel.write(data, to: destination)
                Log.export.notice(
                    "Exported cast recording video (\(selectedFormat.rawValue, privacy: .public))")
                feedback(Notifier.confirmation(String(localized: "Video exported")))
                dismiss()
            } catch is CancellationError {
                return
            } catch {
                failureNote = String(
                    localized: "Vitrine could not export this recording as video.")
            }
        }
    }
}
