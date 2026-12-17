import OSLog
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// Exports the code steps as one still per step, an MP4 or a GIF: the steps as
/// thumbnails, a timeline whose step lengths the user drags or nudges, the output choice
/// and what it will write.
struct StepsVideoExportView: View {
    let baseConfig: SnapshotConfig
    let fixedSize: CGSize?
    let exportScale: Int
    let profile: ColorProfile
    let feedback: FeedbackDisplay
    let presentation: BatchExportPresentation
    /// Asks where a video goes; `nil` when the user cancels.
    let chooseFile: @MainActor (_ suggestedName: String, _ type: UTType) -> URL?
    /// Stores edited step lengths in the document as one undoable change.
    let setDurations: ([Double]) -> Void
    private let check: Check

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var output: StepsVideoPlan.Output = .mp4
    @State private var selectedStep = 0
    @State private var durations: [Double]
    @State private var preview: Preview?
    @State private var progress: Double?
    @State private var exportTask: Task<Void, Never>?
    @State private var failureNote: String?

    static let width: CGFloat = 760
    private static let thumbnailWidth: CGFloat = 216

    init(
        baseConfig: SnapshotConfig, fixedSize: CGSize?, exportScale: Int, profile: ColorProfile,
        feedback: FeedbackDisplay, presentation: BatchExportPresentation,
        chooseFile: @escaping @MainActor (String, UTType) -> URL? = {
            FileExchangePanel.chooseDestination(
                contentType: $1, suggestedFilename: $0,
                copy: FileExchangePanel.Copy(
                    title: String(localized: "Export Steps"), message: "",
                    prompt: String(localized: "panel.prompt.export", defaultValue: "Export")),
                logLabel: "steps video")
        },
        setDurations: @escaping ([Double]) -> Void
    ) {
        self.baseConfig = baseConfig
        self.fixedSize = fixedSize
        self.exportScale = exportScale
        self.profile = profile
        self.feedback = feedback
        self.presentation = presentation
        self.chooseFile = chooseFile
        self.setDurations = setDurations
        check = Check(baseConfig)
        _durations = State(initialValue: baseConfig.codeStepDurations)
        let last = max(0, baseConfig.codeSteps.count - 1)
        _selectedStep = State(initialValue: min(max(0, baseConfig.activeCodeStep ?? 0), last))
    }

    /// What the footer reports about the steps and the text around them.
    struct Check {
        /// The first step holding a detected secret, which blocks the export.
        let secretStep: Int?
        /// Everything flagged in any step or label, which the editor asked about beforehand.
        private let scan: StageCaptionText.SecretScan

        init(_ config: SnapshotConfig) {
            let steps = config.codeStepsWithDraft
            secretStep = CodeStepFrameRenderer.secretStep(in: steps)
            scan = .init(ExportPreflight(steps: steps, of: config, payload: .image))
        }

        func status(fades: Bool) -> (kind: CheckGlyph.Kind, text: String) {
            if let secretStep { return (.warning, message(for: .secret(step: secretStep))) }
            guard scan.count == 0 else { return (.warning, StageCaptionText.secrets(scan)) }
            return (
                .passed,
                fades
                    ? String(localized: "No secrets found · cross-fades for Reduce Motion")
                    : StageCaptionText.secrets(scan)
            )
        }
    }

    private struct Preview {
        let frameSize: CGSize
        let thumbnails: [CGImage]
    }

    private var steps: [String] { baseConfig.codeStepsWithDraft }
    private var timeline: CodeStepTimeline {
        CodeStepTimeline(stepCount: steps.count, durations: durations)
    }
    private var transition: CodeStepTransitionStyle { reduceMotion ? .fade : .morph }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            thumbnailRow
            StepsTimeline(
                timeline: timeline, selectedStep: $selectedStep,
                adjust: { step, delta in adjust(step: step, by: delta) },
                commit: commitDurations
            )
            .padding(.top, 36)
            exportBar
                .padding(.top, 28)
            if let failureNote {
                Text(verbatim: failureNote)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Accent.destructiveText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, VitrineTokens.Spacing.sm)
                    .accessibilityIdentifier("steps-video-failure")
            }
            footer
                .padding(.top, 18)
        }
        .padding(.horizontal, 36)
        .padding(.vertical, 28)
        .frame(width: Self.width)
        .background(VitrineTokens.Surface.window)
        .chromePresentationSurface(VitrineTokens.Surface.window)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("steps-video-sheet")
        .task(id: PreviewKey(baseConfig, fixedSize: fixedSize)) {
            await renderPreview()
        }
        .onChange(of: failureNote) { _, note in
            if let note { AccessibilityNotification.Announcement(note).post() }
        }
        .onDisappear { exportTask?.cancel() }
    }

    // MARK: Thumbnails

    private var thumbnailRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(steps.indices, id: \.self) { index in
                        thumbnail(index).id(index)
                    }
                }
                .padding(SelectionMetrics.outset)
            }
            // A step picked on the timeline keeps its thumbnail in view.
            .onChange(of: selectedStep) { _, step in
                withAnimation(reduceMotion ? nil : .default) {
                    proxy.scrollTo(step, anchor: .center)
                }
            }
        }
        .scrollIndicators(.never)
        .scrollDisabled(steps.count <= 3)
        // The thumbnails' shadows would otherwise be cut into a band at the row's edges.
        .scrollClipDisabled()
        .padding(-SelectionMetrics.outset)
    }

    private func thumbnail(_ index: Int) -> some View {
        let aspect = preview.map { $0.frameSize.width / max($0.frameSize.height, 1) } ?? 16 / 9
        // Tall steps shrink to a square so long code can't push the sheet off screen.
        let height = min(Self.thumbnailWidth / aspect, Self.thumbnailWidth)
        return Button {
            selectedStep = index
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                Group {
                    if let image = preview?.thumbnails[safe: index] {
                        Image(decorative: image, scale: 2)
                            .resizable()
                            .interpolation(.high)
                    } else {
                        VitrineTokens.Chrome.tile
                    }
                }
                .aspectRatio(aspect, contentMode: .fit)
                .frame(width: height * aspect, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 8)
                .selectionOutline(selectedStep == index, cornerRadius: 5)
                .padding(-SelectionMetrics.outset)
                Text(verbatim: "\(index + 1)")
                    .font(VitrineTokens.Typography.display(size: 26))
                    .foregroundStyle(VitrineTokens.Text.primary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Step \(index + 1)"))
        .accessibilityAddTraits(selectedStep == index ? .isSelected : [])
        .accessibilityIdentifier("steps-video-thumbnail-\(index + 1)")
    }

    // MARK: Output

    private var exportBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: VitrineTokens.Spacing.md) {
            Text("Export")
                .font(.system(size: VitrineTokens.FontSize.body))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .accessibilityHidden(true)
            TokenSegmentedPicker(
                options: [
                    (value: StepsVideoPlan.Output.stills, label: Text("PNG per step")),
                    (value: .mp4, label: Text(verbatim: "MP4")),
                    (value: .gif, label: Text(verbatim: "GIF")),
                ],
                selection: $output,
                optionIdentifiers: [
                    "steps-video-format-png", "steps-video-format-mp4",
                    "steps-video-format-gif",
                ]
            )
            .fixedSize()
            .accessibilityLabel("Export")
            .accessibilityIdentifier("steps-video-format")
            Spacer(minLength: VitrineTokens.Spacing.sm)
            Group {
                if output == .stills {
                    Text("\(steps.count) images")
                } else {
                    Text(verbatim: "\(StepsVideoPlan.seconds(timeline.totalDuration)) s")
                }
            }
            .font(VitrineTokens.Typography.display(size: 34))
            .foregroundStyle(VitrineTokens.Text.primary)
            .lineLimit(1)
            .accessibilityLabel(output == .stills ? Text("Images") : Text("Duration"))
            .accessibilityValue(
                output == .stills
                    ? Text("\(steps.count) images")
                    : Text("\(StepsVideoPlan.seconds(timeline.totalDuration)) seconds")
            )
            .accessibilityIdentifier("steps-video-duration")
            if let summary {
                Text(verbatim: summary)
                    .font(VitrineTokens.Typography.measure(size: 12))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityIdentifier("steps-video-summary")
            }
        }
    }

    /// The file's pixels and, for a video, its frame rate.
    private var summary: String? {
        guard let preview else { return nil }
        let pixels = StepsVideoPlan.pixelSize(
            of: output, frameSize: preview.frameSize, exportScale: exportScale)
        let size = "\(pixels.width) × \(pixels.height)"
        guard let format = output.videoFormat else { return size }
        return "\(size) · \(String(localized: "\(format.framesPerSecond) fps"))"
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: VitrineTokens.Spacing.md) {
            statusLine
            Spacer(minLength: VitrineTokens.Spacing.sm)
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .frame(width: 96)
                    .accessibilityLabel("Export progress")
                    .accessibilityIdentifier("steps-video-progress")
            }
            Button("Cancel", action: cancel)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("steps-video-cancel")
            GradientCTAButton(verticalPadding: VitrineTokens.Spacing.sm) {
                Text(output == .stills ? "Export images" : "Export video")
                Text(verbatim: "⌘↩")
                    .font(VitrineTokens.Typography.measure(size: 10.5))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(.white.opacity(0.45), lineWidth: Brand.Stroke.hairline)
                    )
                    .accessibilityHidden(true)
            } action: {
                export()
            }
            .disabled(check.secretStep != nil || preview == nil || progress != nil)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityIdentifier("steps-video-export")
        }
    }

    private var statusLine: some View {
        let status = check.status(fades: output != .stills && reduceMotion)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            CheckGlyph(kind: status.kind)
            Text(verbatim: status.text)
                .foregroundStyle(
                    status.kind == .passed
                        ? VitrineTokens.Text.secondary : VitrineTokens.Text.primary)
        }
        .font(.system(size: VitrineTokens.FontSize.subhead))
        .foregroundStyle(VitrineTokens.Text.secondary)
        .lineLimit(2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("steps-video-status")
    }

    // MARK: Actions

    private func adjust(step: Int, by delta: Double) {
        durations = StepsVideoPlan.adjusting(
            durations, step: step, by: delta, stepCount: steps.count)
    }

    /// Stores the holds only when they differ from what the document plays, so an untouched
    /// timeline adds no undo step.
    private func commitDurations() {
        guard
            let holds = StepsVideoPlan.changedHolds(
                timeline.holds, stored: baseConfig.codeStepDurations)
        else { return }
        setDurations(holds)
    }

    private func cancel() {
        if let exportTask {
            exportTask.cancel()
        } else {
            dismiss()
        }
    }

    private func renderPreview() async {
        // Lets the sheet appear before the steps are measured and drawn.
        await Task.yield()
        guard
            let renderer = try? frameRenderer(
                scale: { size in 2 * Self.thumbnailWidth / max(size.width, 1) },
                fixedSize: fixedSize, refusingSecrets: false)
        else {
            preview = nil
            return
        }
        var thumbnails: [CGImage] = []
        for index in renderer.steps.indices {
            guard !Task.isCancelled, let image = try? renderer.still(index) else { return }
            thumbnails.append(image)
            await Task.yield()
        }
        preview = Preview(frameSize: renderer.frameSize, thumbnails: thumbnails)
    }

    private func frameRenderer(
        scale: (CGSize) -> CGFloat, fixedSize: CGSize?, refusingSecrets: Bool = true
    ) throws(CodeStepVideoError) -> CodeStepFrameRenderer {
        try CodeStepFrameRenderer(
            config: baseConfig, steps: steps, durations: timeline.holds,
            transition: transition, fixedSize: fixedSize, scale: scale, profile: profile,
            refusingSecrets: refusingSecrets)
    }

    private func export() {
        guard check.secretStep == nil, progress == nil, let preview else { return }
        failureNote = nil
        commitDurations()
        let base = SuggestedFilename.basename(for: baseConfig)
        if let format = output.videoFormat {
            guard
                let destination = chooseFile(
                    "\(base).\(format.fileExtension)", format.contentType)
            else { return }
            runExport(
                format, frameSize: preview.frameSize,
                failure: String(localized: "The video couldn't be written.")
            ) { renderer in
                let data = try await CodeStepVideoExporter.data(
                    renderer, format: format, onProgress: { progress = $0 })
                try Task.checkCancellation()
                try FileExchangePanel.write(data, to: destination)
                Log.export.notice("Saved steps video (\(format.rawValue, privacy: .public))")
                feedback(Notifier.confirmation(String(localized: "Video exported")))
            }
        } else {
            guard
                let directory = presentation.chooseDirectory(
                    message: String(localized: "Choose a folder for the step images."))
            else { return }
            runExport(
                nil, frameSize: preview.frameSize,
                failure: String(localized: "The step images couldn't be written.")
            ) { renderer in
                let files = try BatchOutputFiles.plan(
                    filenames: StepsVideoPlan.stillFilenames(
                        base: base, count: renderer.steps.count),
                    in: directory)
                for (index, file) in files.enumerated() {
                    try Task.checkCancellation()
                    guard let data = ExportManager.pngData(from: try renderer.still(index)) else {
                        throw CodeStepVideoError.render(.encodingFailed)
                    }
                    try BatchOutputFiles.publish(data, to: file.image)
                    progress = Double(index + 1) / Double(files.count)
                    await Task.yield()
                }
                feedback(Notifier.confirmation(String(localized: "Step images exported")))
                presentation.reveal(directory)
            }
        }
    }

    /// Runs `work` as the sheet's one cancellable export of a video `format`, or of stills
    /// when `nil`, and dismisses when it finishes. The preview's frame size is reused, so
    /// the steps aren't measured again.
    private func runExport(
        _ format: CodeStepVideoFormat?, frameSize: CGSize, failure: String,
        work: @escaping (CodeStepFrameRenderer) async throws -> Void
    ) {
        let requested = CGFloat(max(1, exportScale))
        let renderer: CodeStepFrameRenderer
        do {
            renderer = try frameRenderer(
                scale: { format?.scale(for: $0, requested: requested) ?? requested },
                fixedSize: frameSize)
        } catch {
            failureNote = Self.message(for: error)
            return
        }
        progress = 0
        exportTask = Task {
            defer {
                progress = nil
                exportTask = nil
            }
            do {
                try await work(renderer)
                dismiss()
            } catch is CancellationError {
                Log.export.info("Steps export cancelled")
            } catch let error as CodeStepVideoError {
                failureNote = Self.message(for: error)
            } catch {
                let nsError = error as NSError
                Log.export.error(
                    "Steps export failed (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))"
                )
                failureNote = failure
            }
        }
    }

    static func message(for error: CodeStepVideoError) -> String {
        switch error {
        case .tooFewSteps: String(localized: "Add at least two steps to export them.")
        case .unavailable:
            String(
                localized:
                    "Steps can't be used with redactions, blur boxes, terminal output or images.")
        case .secret(let step): String(localized: "Step \(step + 1) holds a detected secret.")
        case .render: String(localized: "The steps are too large to render.")
        }
    }

    /// What the thumbnails depend on: step lengths only change the timeline.
    private struct PreviewKey: Equatable {
        let config: SnapshotConfig
        let fixedSize: CGSize?

        init(_ config: SnapshotConfig, fixedSize: CGSize?) {
            var config = config
            config.codeStepDurations = []
            self.config = config
            self.fixedSize = fixedSize
        }
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// The steps laid end to end at their lengths, with the transitions between them. One
/// keyboard stop: arrows pick a step, up and down change its length; dragging a step's
/// trailing edge does the same.
struct StepsTimeline: View {
    let timeline: CodeStepTimeline
    @Binding var selectedStep: Int
    let adjust: (_ step: Int, _ delta: Double) -> Void
    let commit: () -> Void

    @State private var dragStart: (hold: Double, applied: Double, pointsPerSecond: CGFloat)?
    @FocusState private var isFocused: Bool

    private static let gap: CGFloat = 4
    private static let height: CGFloat = 44

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let pointsPerSecond = pointsPerSecond(in: proxy.size.width)
                HStack(spacing: Self.gap) {
                    ForEach(timeline.holds.indices, id: \.self) { index in
                        if index > 0 {
                            TransitionStripes()
                                .frame(width: CodeStepTimeline.transition * pointsPerSecond)
                                .help(
                                    "Transition, \(StepsVideoPlan.seconds(CodeStepTimeline.transition)) s"
                                )
                                .accessibilityHidden(true)
                        }
                        block(index, pointsPerSecond: pointsPerSecond)
                    }
                }
            }
            .frame(height: Self.height)
            ruler
        }
        // A key-view stop that follows the keyboard-navigation setting, like the segments.
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($isFocused)
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(VitrineTokens.Line.focusRing, lineWidth: 2)
                .padding(-8)
                .opacity(isFocused ? 1 : 0)
                .allowsHitTesting(false)
        }
        .onKeyPress(.leftArrow) { select(selectedStep - 1) }
        .onKeyPress(.rightArrow) { select(selectedStep + 1) }
        .onKeyPress(.upArrow) { nudge(by: CodeStepTimeline.holdStep) }
        .onKeyPress(.downArrow) { nudge(by: -CodeStepTimeline.holdStep) }
        // A held key's run of nudges lands as one undoable change on release.
        .onKeyPress(keys: [.upArrow, .downArrow], phases: .up) { _ in
            commit()
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
        .accessibilityIdentifier("steps-video-timeline")
    }

    private func pointsPerSecond(in width: CGFloat) -> CGFloat {
        let gaps = CGFloat(max(0, timeline.holds.count * 2 - 2)) * Self.gap
        return max(0, width - gaps) / max(timeline.totalDuration, 0.1)
    }

    private func block(_ index: Int, pointsPerSecond: CGFloat) -> some View {
        let isSelected = index == selectedStep
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let hold = timeline.holds[index]
        return ViewThatFits(in: .horizontal) {
            HStack {
                Text("Step \(index + 1)")
                    .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
                Spacer(minLength: 6)
                Text(verbatim: "\(StepsVideoPlan.seconds(hold)) s")
                    .font(VitrineTokens.Typography.measure(size: 12, weight: .medium))
            }
            Text(verbatim: "\(index + 1)")
                .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
            Color.clear
        }
        .lineLimit(1)
        .foregroundStyle(
            isSelected ? VitrineTokens.Chrome.selectedLabel : VitrineTokens.Text.primary
        )
        .padding(.horizontal, 10)
        .frame(width: hold * pointsPerSecond, height: Self.height)
        .background(
            shape.fill(
                isSelected ? VitrineTokens.Chrome.selectionInk : VitrineTokens.Chrome.tile)
        )
        .overlay(alignment: .trailing) {
            // The trailing edge is the handle: dragging it lengthens or shortens the step.
            Color.clear
                .frame(width: 10)
                .contentShape(Rectangle())
                .pointerStyle(.frameResize(position: .trailing))
                .gesture(resize(index, pointsPerSecond: pointsPerSecond))
        }
        .contentShape(shape)
        .onTapGesture {
            selectedStep = index
            isFocused = true
        }
        .help("Drag the edge to change how long this step shows.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(index + 1)"))
        .accessibilityValue(Text("\(StepsVideoPlan.seconds(hold)) seconds"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selectedStep = index }
        .accessibilityAdjustableAction { direction in
            selectedStep = index
            switch direction {
            case .increment: adjust(index, CodeStepTimeline.holdStep)
            case .decrement: adjust(index, -CodeStepTimeline.holdStep)
            @unknown default: return
            }
            commit()
        }
        .accessibilityIdentifier("steps-video-step-\(index + 1)")
    }

    private func resize(_ index: Int, pointsPerSecond: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let hold = timeline.holds[index]
                let start = dragStart ?? (hold, hold, pointsPerSecond)
                selectedStep = index
                isFocused = true
                // From the hold and scale at the start, so the step tracks the pointer while
                // the timeline rescales, and moves smaller than a tenth add up.
                let target = StepsVideoPlan.draggedHold(
                    from: start.hold, by: value.translation.width,
                    pointsPerSecond: start.pointsPerSecond)
                adjust(index, target - start.applied)
                dragStart = (start.hold, target, start.pointsPerSecond)
            }
            .onEnded { _ in
                dragStart = nil
                commit()
            }
    }

    /// Zero, when the selected step starts, and the total.
    private var ruler: some View {
        GeometryReader { proxy in
            let pointsPerSecond = pointsPerSecond(in: proxy.size.width)
            let start = timeline.start(ofStep: selectedStep)
            let x = start * pointsPerSecond + CGFloat(selectedStep * 2) * Self.gap
            ZStack(alignment: .topLeading) {
                Text(verbatim: "0")
                    .foregroundStyle(VitrineTokens.Text.secondary)
                if selectedStep > 0 {
                    Text(verbatim: "\(StepsVideoPlan.seconds(start)) s")
                        .foregroundStyle(VitrineTokens.Text.primary)
                        .offset(x: min(x, proxy.size.width - 90))
                        .accessibilityIdentifier("steps-video-step-start")
                }
                Text(verbatim: "\(StepsVideoPlan.seconds(timeline.totalDuration)) s")
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(VitrineTokens.Typography.measure(size: 12))
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }

    private func select(_ index: Int) -> KeyPress.Result {
        guard timeline.holds.indices.contains(index) else { return .ignored }
        selectedStep = index
        return .handled
    }

    private func nudge(by delta: Double) -> KeyPress.Result {
        adjust(selectedStep, delta)
        return .handled
    }
}

/// A transition between two steps: diagonal stripes, as the timeline draws them.
private struct TransitionStripes: View {
    var body: some View {
        Canvas { context, size in
            let shape = Path(
                roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 8,
                style: .continuous)
            context.clip(to: shape)
            context.fill(shape, with: .color(VitrineTokens.Text.primary.opacity(0.07)))
            var stripes = Path()
            var x = -size.height
            while x < size.width {
                stripes.move(to: CGPoint(x: x, y: size.height))
                stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 10
            }
            context.stroke(
                stripes, with: .color(VitrineTokens.Text.primary.opacity(0.14)), lineWidth: 5)
        }
    }
}
