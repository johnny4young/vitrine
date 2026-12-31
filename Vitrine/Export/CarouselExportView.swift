import SwiftUI
import VitrineDomain
import VitrineRendering

/// The carousel export sheet: choose how the snippet splits and what each slide says
/// about its place, see the outcome, and write `carousel-01.png` … in one action.
/// Splitting and per-slide configs live in `CarouselPaginator`; rendering in
/// `ExportManager.exportCarousel` — this view only collects the choices.
struct CarouselExportView: View {
    /// What a split depends on.
    private struct SplitRequest: Equatable {
        var split: CarouselSplit
        var code: String
    }

    /// What the planned file names depend on.
    private struct OutputPlan: Equatable {
        var folder: URL?
        var slideCount: Int
        var output: CarouselOutput
    }

    /// What the fitted type size depends on.
    struct FitRequest: Equatable {
        var base: SnapshotConfig
        var slides: [CarouselPaginator.Slide]
        var cues: CarouselPaginator.Cues
        var size: CarouselSlideSize
        var reservesCaptionBand: Bool

        func fitted() -> CarouselFit {
            CarouselPaginator.fit(
                base, slides: slides, cues: cues, size: size,
                reservesCaptionBand: reservesCaptionBand)
        }
    }

    private struct EstimateRequest: Equatable {
        var input: CarouselFilmstripModel.Input
        var output: CarouselOutput
    }

    /// The user's current snapshot (style + any brand watermark); each slide replaces
    /// only its `code` with that page's lines.
    let baseConfig: SnapshotConfig
    let profile: ColorProfile
    let feedback: FeedbackDisplay
    let presentation: BatchExportPresentation
    /// The cover and closing card's handle.
    let brandHandle: String
    /// Captions belong to this document; another one starts without them.
    let documentGeneration: Int
    /// The split lives with the window, because the editor's dividers follow it too.
    @Bindable var splitModel: CarouselSplitModel
    /// Writes the document's pinned breaks, which `baseConfig` then brings back.
    let pinBreaks: ([Int]) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var cues: CarouselPaginator.Cues

    /// The latest finished split, which the sheet reads for everything it shows.
    @State private var outcome: CarouselPaginator.Outcome?

    @State private var filmstrip = CarouselFilmstripModel()

    /// The folder chosen in this sheet. Without one, confirming asks for it, because
    /// the sandbox grants no folder until the user picks it.
    @State private var folder: URL?

    /// The last fit and what it was measured for; tiles, the estimate and the export share it.
    @State private var fit: (request: FitRequest, value: CarouselFit)?

    /// The encoded size of every file, sampled from one slide.
    @State private var estimatedBytes: Int?

    /// Held in state so slides written during the export don't rename the line under it.
    @State private var plannedFilenames: [String] = []

    /// A short result line shown only when some slides failed to write.
    @State private var failureNote: String?

    /// Live "completed/total" while the batch runs; `nil` when idle.
    @State private var progress: (completed: Int, total: Int)?
    @State private var exportTask: Task<Void, Never>?

    init(
        baseConfig: SnapshotConfig, profile: ColorProfile, feedback: FeedbackDisplay,
        presentation: BatchExportPresentation, splitModel: CarouselSplitModel,
        documentGeneration: Int, pinBreaks: @escaping ([Int]) -> Void = { _ in },
        brandHandle: String = BrandKitStore.shared.appliedHandle
    ) {
        self.baseConfig = baseConfig
        self.profile = profile
        self.feedback = feedback
        self.presentation = presentation
        self.splitModel = splitModel
        self.pinBreaks = pinBreaks
        self.brandHandle = brandHandle
        self.documentGeneration = documentGeneration
        _cues = State(
            initialValue: CarouselPaginator.Cues(
                lineNumbers: baseConfig.showLineNumbers ? .continuing : .off,
                showsPageBadge: true,
                showsContinuation: true,
                continuationLabel: String(
                    localized: "continues →",
                    comment: "Cue drawn on a carousel slide when another slide follows.")))
    }

    private var isExporting: Bool { progress != nil }

    private var rule: LocalizedStringKey? { EditorView.carouselRule(for: baseConfig) }

    private var request: SplitRequest {
        SplitRequest(
            split: splitModel.split.pinning(baseConfig.carouselBreaks),
            code: CarouselPaginator.splittableCode(of: baseConfig))
    }

    private var pages: [CarouselPaginator.Slide] { outcome?.slides(for: request.code) ?? [] }

    /// The finished split of this document; another document's would name the wrong lines.
    private var settledOutcome: CarouselPaginator.Outcome? {
        guard let outcome, outcome.code == request.code else { return nil }
        return outcome
    }

    /// Read off the settled split, so a handle never offers lines of another document.
    private var breaks: [CarouselPaginator.SlideBreak] {
        guard let outcome = settledOutcome else { return [] }
        return CarouselPaginator.breaks(
            of: outcome.slides, linesPerSlide: outcome.split.linesPerSlide)
    }

    /// Follows every split, a moved break included.
    private var shortWarning: String? { settledOutcome?.shortWarning }

    private func moveBreak(_ slideBreak: CarouselPaginator.SlideBreak, to line: Int?) {
        // Until the last move settles, the handles still show the split before it.
        guard outcome?.split == request.split else { return }
        let pins = CarouselPaginator.pins(
            baseConfig.carouselBreaks, moving: slideBreak, to: line, in: request.code)
        if pins != baseConfig.carouselBreaks { pinBreaks(pins) }
    }

    private var extras: CarouselExtras {
        var extras = splitModel.extras
        extras.handle = brandHandle
        return extras
    }

    /// Every file page, cover and closing card included.
    private var pageCount: Int { extras.pageCount(slideCount: pages.count) }

    private var fitRequest: FitRequest {
        FitRequest(
            base: baseConfig, slides: pages, cues: cues, size: splitModel.size,
            reservesCaptionBand: extras.hasCaptions(pages))
    }

    /// `nil` while the choices have moved on from the last fit.
    private var currentFit: CarouselFit? {
        guard let fit, fit.request == fitRequest else { return nil }
        return fit.value
    }

    private var filmstripInput: CarouselFilmstripModel.Input {
        CarouselFilmstripModel.Input(
            base: baseConfig, slides: pages, cues: cues, size: splitModel.size,
            fontSize: currentFit?.fontSize, profile: profile, extras: extras)
    }

    private var confirmTitle: LocalizedStringKey {
        guard folder != nil else { return "Export…" }
        let count = pageCount
        return count == 1 ? "Export 1 slide" : "Export \(count) slides"
    }

    var body: some View {
        ExportSheetScaffold(
            title: "Export carousel",
            subtitle: rule == nil
                ? "Split the snippet into numbered slides for a carousel post." : nil,
            width: 440,
            rootIdentifier: "carousel-export-sheet",
            failureNote: failureNote,
            progress: progress,
            cancelIdentifier: "carousel-cancel",
            cancelDisabled: isExporting,
            onCancel: { dismiss() },
            confirmTitle: confirmTitle,
            confirmIdentifier: "carousel-export-confirm",
            showsConfirm: rule == nil,
            confirmDisabled: pages.isEmpty || isExporting,
            onConfirm: exportSlides,
            content: {
                if let rule {
                    Text(rule)
                        .font(.system(size: VitrineTokens.FontSize.body))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("carousel-rule")
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        splitControls
                        Divider()
                        slideControls
                        Divider()
                        sizeControls
                        Divider()
                        outputControls
                    }
                    .toggleStyle(.switch)
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .disabled(isExporting)
                }
            }
        )
        .interactiveDismissDisabled(isExporting)
        // Synchronously, so the sheet doesn't open on an empty strip and a zero count.
        .onAppear {
            outcome = CarouselPaginator.Outcome(
                split: request.split, code: request.code, suggests: false)
            splitModel.adoptDocument(generation: documentGeneration)
            refreshFit()
        }
        .task(id: request) { await refreshSplit() }
        // A break moved from the keyboard or VoiceOver changes no tile under the pointer.
        // Read off the latest split, which never blanks out while another document settles.
        .onChange(of: outcome?.shortWarning) { _, warning in
            if let warning { AccessibilityNotification.Announcement(warning).post() }
        }
        // A fit is several layouts on the main actor, so a stepper run settles first.
        .task(id: fitRequest) {
            guard currentFit == nil else { return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            refreshFit()
        }
        // The tiles' input is everything a slide's pixels depend on, config and profile included.
        .task(id: EstimateRequest(input: filmstripInput, output: splitModel.output)) {
            await refreshSizeEstimate()
        }
        .task(id: OutputPlan(folder: folder, slideCount: pageCount, output: splitModel.output)) {
            refreshPlannedFilenames()
        }
        .onDisappear {
            exportTask?.cancel()
            exportTask = nil
        }
    }

    private var splitControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Stepper(
                    value: $splitModel.split.linesPerSlide,
                    in: CarouselPaginator.linesPerSlideRange
                ) {
                    Text("Lines per slide: \(splitModel.split.linesPerSlide)")
                }
                .accessibilityIdentifier("carousel-lines-stepper")
                Spacer(minLength: 0)
                // The live outcome, so the choice is informed before any file exists.
                Text("\(pages.count) slides")
                    .font(.system(size: VitrineTokens.FontSize.caption, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("carousel-slide-count")
                // Captions wait on a line no slide opens until another split brings it back.
                let hidden = extras.hiddenCaptionCount(pages)
                if hidden > 0 {
                    Group {
                        if hidden == 1 {
                            Text("1 caption not shown")
                        } else {
                            Text("\(hidden) captions not shown")
                        }
                    }
                    .font(.system(size: VitrineTokens.FontSize.caption, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("carousel-hidden-captions")
                }
            }
            let input = filmstripInput
            let breaks = breaks
            CarouselFilmstrip(
                input: input, model: filmstrip, shortSlides: settledOutcome?.shortSlides ?? [],
                breaks: breaks, moveBreak: moveBreak)
            if let shortWarning {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    CheckGlyph(kind: .warning)
                    Text(verbatim: shortWarning)
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Text.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("carousel-short-warning")
            }
            if !breaks.isEmpty {
                Text("Drag a break to move lines between slides; a moved break is pinned.")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("carousel-break-hint")
            }
            if input.tileCount > 0 { pageTextRow(input) }
            switchRow(
                "Prefer blank-line breaks", isOn: $splitModel.split.prefersBlankLineBreaks,
                identifier: "carousel-prefer-blank-lines")
            switchRow(
                "Show dividers in the code", isOn: $splitModel.showsDividers,
                identifier: "carousel-show-dividers")
        }
    }

    private var slideControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeledRow("Line numbers") { lineNumbersPicker }
            switchRow(
                "Page badge “2 / 4”", isOn: $cues.showsPageBadge,
                identifier: "carousel-page-badge")
            switchRow(
                "“continues →” cue", isOn: $cues.showsContinuation,
                identifier: "carousel-continuation-cue")
            bookendRow
        }
    }

    /// The selected tile's text: a slide's caption, the cover title or the call to action.
    private func pageTextRow(_ input: CarouselFilmstripModel.Input) -> some View {
        let page = input.tile(at: min(filmstrip.current, input.tileCount - 1))
        let title: LocalizedStringKey =
            switch page {
            case .cover: "Cover title"
            case .outro: "Call to action"
            case .slide(let index): "Slide \(index + 1) caption"
            }
        return CarouselTextField(
            title: title,
            text: Binding(
                get: { splitModel.extras.text(of: page, slides: input.slides) },
                set: { splitModel.extras.setText($0, of: page, slides: input.slides) })
        )
        // A new page starts a new edit, so typing never lands on the page left behind.
        .id(page)
    }

    /// Turning a card on selects it, so the text field above names it.
    private var bookendRow: some View {
        let cover = Binding(
            get: { splitModel.extras.showsCover },
            set: { isOn in
                splitModel.extras.showsCover = isOn
                filmstrip.current = isOn ? 0 : max(filmstrip.current - 1, 0)
            })
        let outro = Binding(
            get: { splitModel.extras.showsOutro },
            set: { isOn in
                splitModel.extras.showsOutro = isOn
                if isOn { filmstrip.current = max(filmstripInput.tileCount - 1, 0) }
            })
        return HStack(spacing: 12) {
            Toggle("Cover", isOn: cover)
                .accessibilityIdentifier("carousel-cover-toggle")
            Toggle("Closing slide", isOn: outro)
                .accessibilityIdentifier("carousel-outro-toggle")
            Spacer(minLength: 0)
        }
        .toggleStyle(.checkbox)
        .frame(minHeight: 22)
    }

    private var sizeControls: some View {
        labeledRow("Size") {
            Picker("Size", selection: $splitModel.size) {
                Text(verbatim: "LinkedIn 4:5").tag(CarouselSlideSize.linkedIn)
                Text(verbatim: "Instagram 1:1").tag(CarouselSlideSize.instagram)
                Text(verbatim: "X 16:9").tag(CarouselSlideSize.x)
                Text("Story 9:16").tag(CarouselSlideSize.story)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("carousel-slide-size")
        }
    }

    /// Segments share one width, so a long label can outgrow the row.
    private func labeledRow(
        _ title: LocalizedStringKey, @ViewBuilder control: () -> some View
    ) -> some View {
        let control = control()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Text(title).fixedSize()
                Spacer(minLength: 0)
                control
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                control
            }
        }
    }

    private var lineNumbersPicker: some View {
        Picker(
            "Line numbers",
            selection: Binding(
                get: { cues.lineNumbers ?? .off },
                set: { cues.lineNumbers = $0 })
        ) {
            Text("Continue").tag(CarouselPaginator.Cues.LineNumbers.continuing)
            Text("Restart").tag(CarouselPaginator.Cues.LineNumbers.restarting)
            Text("Off").tag(CarouselPaginator.Cues.LineNumbers.off)
        }
        .pickerStyle(.segmented)
        .controlSize(.small)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("carousel-line-numbers")
    }

    private var outputControls: some View {
        // Paginated once here: every line below needs only the count.
        let slideCount = pageCount
        return VStack(alignment: .leading, spacing: 6) {
            labeledRow("Output") {
                Picker("Output", selection: $splitModel.output) {
                    Text("PNG set").tag(CarouselOutput.pngSet)
                    Text(verbatim: "PDF").tag(CarouselOutput.pdf)
                    Text("Both").tag(CarouselOutput.both)
                }
                .pickerStyle(.segmented)
                .controlSize(.small)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("carousel-output-format")
            }
            HStack(spacing: 10) {
                folderLabel
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityIdentifier("carousel-folder-path")
                Spacer(minLength: 0)
                Button(folder == nil ? "Choose…" : "Change…", action: chooseFolder)
                    .controlSize(.small)
                    .accessibilityIdentifier("carousel-folder-change")
            }
            // A hidden copy holds room for the size, so its arrival cannot add a line.
            ZStack(alignment: .topLeading) {
                Text(
                    verbatim: outputLine(
                        slideCount: slideCount,
                        estimatedBytes: estimatedBytes ?? ExportSizeEstimate.widestBytes)
                )
                .hidden()
                Text(verbatim: outputLine(slideCount: slideCount, estimatedBytes: estimatedBytes))
                    .accessibilityLabel(
                        Text(
                            verbatim: spokenOutputLine(
                                slideCount: slideCount, estimatedBytes: estimatedBytes))
                    )
                    .accessibilityIdentifier("carousel-output-summary")
            }
            .font(.system(size: VitrineTokens.FontSize.caption))
            .foregroundStyle(VitrineTokens.Text.secondary)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func switchRow(
        _ title: LocalizedStringKey, isOn: Binding<Bool>, identifier: String
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn)
                .controlSize(.small)
                .labelsHidden()
                .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private var folderLabel: some View {
        if let folder {
            Text(verbatim: CarouselPaginator.displayPath(folder, home: CarouselPaginator.userHome))
                .font(.system(size: VitrineTokens.FontSize.caption, design: .monospaced))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .help(folder.path)
        } else {
            Text("No folder chosen")
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
        }
    }

    private func outputLine(slideCount: Int, estimatedBytes: Int?) -> String {
        guard slideCount > 0 else { return "" }
        let summary = CarouselPaginator.outputSummary(
            filenames: outputFilenames(slideCount: slideCount), estimatedBytes: estimatedBytes)
        let size = CarouselPaginator.slideSizeLabel(splitModel.size.pixels)
        return ([summary, size, String(localized: "Existing files are kept")] + overflowNote)
            .joined(separator: " · ")
    }

    private func refreshSplit() async {
        let request = request
        guard
            outcome?.split != request.split || outcome?.code != request.code
                || outcome?.searchedSuggestion == false
        else { return }
        let finished = await request.split.outcome(of: request.code)
        guard !Task.isCancelled else { return }
        outcome = finished
    }

    private func spokenOutputLine(slideCount: Int, estimatedBytes: Int?) -> String {
        guard slideCount > 0 else { return "" }
        let summary = CarouselPaginator.spokenOutputSummary(
            filenames: outputFilenames(slideCount: slideCount), estimatedBytes: estimatedBytes)
        let size = CarouselPaginator.slideSizeLabel(splitModel.size.pixels)
        return ([summary, size, String(localized: "Existing files are kept")] + overflowNote)
            .joined(separator: ", ")
    }

    private var overflowNote: [String] {
        currentFit?.overflows == true ? [String(localized: "Some lines don't fit the slide")] : []
    }

    private func refreshFit() {
        let request = fitRequest
        fit = (request, request.fitted())
    }

    private func outputFilenames(slideCount: Int) -> [String] {
        let requested = CarouselPaginator.requestedFilenames(
            slideCount: slideCount, output: splitModel.output)
        return plannedFilenames.count == requested.count ? plannedFilenames : requested
    }

    /// Waits out a stepper run before rendering, since the sample renders on the main actor.
    private func refreshSizeEstimate() async {
        // The old sample described other slides, so the size is left out until the new one.
        estimatedBytes = nil
        guard let fit = currentFit else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        let estimate = await ExportManager.estimatedCarouselBytes(
            baseConfig, slides: pages, cues: cues, size: splitModel.size, fit: fit,
            output: splitModel.output, extras: extras, profile: profile)
        guard !Task.isCancelled else { return }
        estimatedBytes = estimate
    }

    private func refreshPlannedFilenames() {
        plannedFilenames = CarouselPaginator.plannedFilenames(
            slideCount: pageCount, output: splitModel.output, in: folder)
    }

    private func chooseFolder() {
        if let chosen = presentation.chooseDirectory(message: folderPrompt) {
            folder = chosen
        }
    }

    private var folderPrompt: String {
        String(localized: "Choose a folder for the carousel slides.")
    }

    private func exportSlides() {
        guard rule == nil, exportTask == nil else { return }
        // A click can land before the split catches up with the last stepper tick.
        let pages = request.split.slides(of: request.code)
        guard !pages.isEmpty else { return }
        guard let directory = folder ?? presentation.chooseDirectory(message: folderPrompt)
        else { return }

        let (size, output, extras) = (splitModel.size, splitModel.output, extras)
        let pageCount = extras.pageCount(slideCount: pages.count)
        let fileCount = CarouselPaginator.requestedFilenames(
            slideCount: pageCount, output: output
        ).count
        // The settled fit holds only for the split it was measured on.
        let fit = currentFit.flatMap { pages == fitRequest.slides ? $0 : nil }
        failureNote = nil
        progress = (0, ExportManager.carouselProgressUnits(slideCount: pageCount, output: output))
        exportTask = Task {
            defer {
                progress = nil
                exportTask = nil
            }
            let result = await ExportManager.exportCarousel(
                baseConfig, slides: pages, cues: cues, size: size, fit: fit, output: output,
                extras: extras, to: directory, profile: profile,
                onProgress: { completed, total in progress = (completed, total) })
            guard !Task.isCancelled else { return }
            let completion = BatchExportCompletion(
                written: result.written,
                failed: result.failed,
                expected: fileCount,
                renderFailure: result.firstRenderFailure)
            if completion.isComplete {
                feedback(Notifier.confirmation(String(localized: "Carousel exported")))
                presentation.reveal(directory)
                dismiss()
            } else {
                failureNote = completion.failureNote
                refreshPlannedFilenames()
            }
        }
    }
}

/// Edits a draft and writes it back clamped. Storing the clamp into an unchanged value
/// wouldn't redraw the field, so the draft itself is set back and the field follows it.
struct CarouselTextField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    @State private var draft: String

    init(title: LocalizedStringKey, text: Binding<String>) {
        self.title = title
        _text = text
        _draft = State(initialValue: text.wrappedValue)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField(title, text: $draft)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .accessibilityIdentifier("carousel-caption-field")
            Text(verbatim: "\(draft.count)/\(CarouselExtras.textLimit)")
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
                .monospacedDigit()
                .accessibilityIdentifier("carousel-caption-count")
        }
        .onChange(of: draft) { _, edited in
            let limited = CarouselExtras.limited(edited)
            if limited != edited { draft = limited }
            if text != limited { text = limited }
        }
        // A new split can point the same page at another caption.
        .onChange(of: text) { _, stored in
            if stored != CarouselExtras.limited(draft) { draft = stored }
        }
    }
}
