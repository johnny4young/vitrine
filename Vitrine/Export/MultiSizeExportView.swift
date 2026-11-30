import SwiftUI
import VitrineDomain
import VitrineRendering

/// The PRO multi-size one-pass export sheet: every platform size hung on a wall at one
/// true scale, a shared focal point for sizes too small for the capture, and one file per
/// selected size written in a single action.
///
/// This is the code/card export ladder fanned out over `ExportPreset` sizes (a
/// publishing convenience) — distinct from the free multi-viewport web
/// capture. Each file equals what a single export with that preset selected would
/// produce; the rendering itself lives in `ExportManager.exportPresetSizes`.
struct MultiSizeExportView: View {
    /// What the running measurement depends on. `restarts` starts it again after a stop.
    private struct EstimateRequest: Equatable {
        var input: PresetSizeEstimator.Input
        var selected: Set<String>
        var isExporting: Bool
        var restarts: Int
    }

    /// What the tiles depend on. A drag in progress waits for its release.
    private struct BoardRequest: Equatable {
        var config: SnapshotConfig
        var isExporting: Bool
        var restarts: Int
    }

    private struct LegendRequest: Equatable {
        var config: SnapshotConfig
        var selected: Set<String>
    }

    /// What the secret scan reads.
    private struct ScanRequest: Equatable {
        var config: SnapshotConfig
        var payload: ExportPreflight.Payload
    }

    /// The user's current snapshot (code + style + any brand watermark). Each preset
    /// overlays only its own padding/background/size on top of this.
    let baseConfig: SnapshotConfig
    let profile: ColorProfile
    /// Whether the active editor session should write plain-text sidecars next to the
    /// exported images. Passed in by the editor so a per-window session stays
    /// authoritative instead of re-reading the app-wide defaults.
    let textSidecar: Bool
    let feedback: FeedbackDisplay
    let presentation: BatchExportPresentation
    /// Checks the document for what this payload would expose; the config to export once
    /// cleared (a redaction may have changed it), or `nil` when the user cancelled.
    let preflight: (ExportPreflight.Payload) -> SnapshotConfig?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// Starts at the editor's format; a change here is for this export only.
    @State private var format: ExportFormat
    /// The selected preset ids — every preset on by default, so "Export" is one tap
    /// for the common "give me all the sizes" case.
    @State private var selected: Set<String> = Set(MultiSizeExportView.presets.map(\.id))
    /// Asked for on export when none was chosen beforehand.
    @State private var directory: URL?

    /// A short result line shown only when some files failed to write.
    @State private var failureNote: String?

    /// Live "completed/total" while the (off-main) batch runs; `nil` when idle. Drives
    /// the inline progress indicator so a multi-preset export shows work instead of a
    /// frozen sheet.
    @State private var progress: (completed: Int, total: Int)?

    @State private var estimator = PresetSizeEstimator()
    @State private var estimateRestarts = 0
    @State private var secrets: Int?
    @State private var dropsLegendAtSomeSize = false

    @State private var board = EverySizeBoardModel(renderer: .sized(longestSide: 440))
    @State private var focalPoint: CGPoint?
    /// Sizes cropped on their own, by preset id.
    @State private var ownFocalPoints: [String: CGPoint] = [:]
    /// The point under a drag, shown on the tiles it moves before they re-render.
    @GestureState private var drag: FocalDrag?
    /// The mode a drag chose as it began; gesture state is already reset when it ends.
    @State private var dragStart: FocalDragStart?

    init(
        baseConfig: SnapshotConfig, format: ExportFormat, profile: ColorProfile,
        textSidecar: Bool, feedback: FeedbackDisplay, presentation: BatchExportPresentation,
        preflight: @escaping (ExportPreflight.Payload) -> SnapshotConfig?
    ) {
        self.baseConfig = baseConfig
        self.profile = profile
        self.textSidecar = textSidecar
        self.feedback = feedback
        self.presentation = presentation
        self.preflight = preflight
        _format = State(initialValue: format)
    }

    private static let presets = ExportPreset.fixedSizes
    private static let center = CGPoint(x: 0.5, y: 0.5)
    private static let wallInsets = EdgeInsets(top: 52, leading: 32, bottom: 24, trailing: 32)

    /// Whether an export is in flight — disables the buttons so the batch can't be
    /// re-triggered or the sheet dismissed mid-write.
    private var isExporting: Bool { progress != nil }

    private var selectedPresets: [ExportPreset] {
        Self.presets.filter { selected.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(VitrineTokens.Line.separator).frame(height: 1)
            HStack(spacing: 0) {
                wall
                Divider()
                rail.frame(width: 300)
            }
        }
        // Narrower than the editor's minimum window, so the sheet never hangs off it.
        .frame(width: 920, height: 640)
        .background(VitrineTokens.Surface.window)
        // A plain stack's id would clobber every child's id; `.contain` keeps them.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-size-export-sheet")
        // Disabling the buttons stops a *button* dismissal, but not Escape or a click
        // outside, and the export runs in an unstructured `Task` that would keep writing
        // into the chosen folder while reporting completion to a sheet that is gone. This
        // enforces the invariant the buttons only imply.
        .interactiveDismissDisabled(isExporting)
        .task(id: estimateRequest) {
            guard !isExporting else {
                estimator.stop()
                return
            }
            let request = estimateRequest
            await estimator.measure(
                Self.presets.filter { request.selected.contains($0.id) }, for: request.input)
        }
        .task(id: boardRequest) {
            guard !isExporting else {
                board.stop()
                return
            }
            await board.render(Self.presets, for: boardRequest.config)
        }
        .task(id: scanRequest) { await scan(scanRequest) }
        .task(id: LegendRequest(config: baseConfig, selected: selected)) {
            dropsLegendAtSomeSize = dropsLegend(selectedPresets)
        }
        // A point chosen on other content would aim at something else.
        .onChange(of: baseConfig.code) { clearFocalPoints() }
        .onChange(of: baseConfig.foregroundImage) { clearFocalPoints() }
        .onAppear(perform: seedDemoFocalPoint)
    }

    private func seedDemoFocalPoint() {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--demo-focal-point") {
                focalPoint = CGPoint(x: 0.5, y: 0.85)
                ownFocalPoints = [ExportPreset.keynote.id: CGPoint(x: 0.5, y: 0.1)]
            }
        #endif
    }

    /// Marks sit at fixed canvas positions and the PDF path draws every size centered, so
    /// either keeps the focal point out of the export.
    private var acceptsFocalPoint: Bool {
        format != .pdf && !FocalCrop.isBlocked(for: baseConfig)
    }

    private var exportConfig: SnapshotConfig { focused(baseConfig) }

    private func focused(_ config: SnapshotConfig) -> SnapshotConfig {
        var config = config
        if acceptsFocalPoint {
            config.focalPoint = focalPoint
            config.presetFocalPoints = ownFocalPoints
        }
        return config
    }

    private func clearFocalPoints() {
        focalPoint = nil
        ownFocalPoints = [:]
    }

    private var boardRequest: BoardRequest {
        BoardRequest(config: exportConfig, isExporting: isExporting, restarts: estimateRestarts)
    }

    private var estimateInput: PresetSizeEstimator.Input {
        PresetSizeEstimator.Input(config: exportConfig, format: format, profile: profile)
    }

    private var estimateRequest: EstimateRequest {
        EstimateRequest(
            input: estimateInput, selected: selected, isExporting: isExporting,
            restarts: estimateRestarts)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: VitrineTokens.Spacing.md) {
            Text("Export sizes")
                .font(.system(size: VitrineTokens.FontSize.headline, weight: .bold))
                .foregroundStyle(VitrineTokens.Text.primary)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if acceptsFocalPoint {
                focalHint
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 22)
    }

    private var focalHint: some View {
        HStack(spacing: VitrineTokens.Spacing.xs) {
            FocalDot(diameter: 10)
            let hint = Text(
                "Drag on any size to choose what stays in view. Option-drag crops one size.")
            hint
                .font(.system(size: VitrineTokens.FontSize.subhead))
                .foregroundStyle(VitrineTokens.Text.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(hint)
            if focalPoint != nil {
                MeasureText(
                    text: focalValue(focalPoint), size: VitrineTokens.FontSize.subhead,
                    color: VitrineTokens.Text.primary
                )
                .fixedSize()
                .accessibilityIdentifier("multi-size-focal-value")
                .padding(.trailing, VitrineTokens.Spacing.xxs)
            }
            // Clears own crops too, so one action resets every size.
            if focalPoint != nil || !ownFocalPoints.isEmpty {
                CaptionLink(
                    text: String(localized: "Clear"), help: Text("Clear focal point"),
                    identifier: "multi-size-focal-clear",
                    action: isExporting ? nil : { clearFocalPoints() }
                )
                .font(.system(size: VitrineTokens.FontSize.subhead))
                .fixedSize()
            }
        }
    }

    // MARK: - Wall

    private var wall: some View {
        GeometryReader { proxy in
            let insets = Self.wallInsets
            let bounds = CGSize(
                width: proxy.size.width - insets.leading - insets.trailing,
                height: proxy.size.height - insets.top - insets.bottom)
            let layout = SizeWallLayout.make(
                sizes: Self.presets.compactMap(\.sizing.fixedSize), in: bounds)
            ZStack(alignment: .topLeading) {
                WallBackdrop(
                    isLit: StageLighting.isLit(
                        reduceTransparency: reduceTransparency,
                        increasedContrast: contrast == .increased))
                ForEach(layout.rails, id: \.self) { rail in
                    Rectangle()
                        .fill(light.floorLine)
                        .frame(width: max(proxy.size.width - 48, 0), height: 1)
                        .offset(x: 24, y: insets.top + rail)
                        .accessibilityHidden(true)
                }
                let stacked = stacksMeasures(layout)
                let input = estimateInput
                let largest = selectedPresets.compactMap { estimator.bytes(of: $0.id, for: input) }
                    .max()
                ForEach(Array(zip(Self.presets, layout.slots)), id: \.0.id) { preset, slot in
                    hang(
                        preset, slot: slot, scale: layout.scale, stacked: stacked,
                        bytes: estimator.bytes(of: preset.id, for: input), largest: largest
                    )
                    .offset(x: insets.leading + slot.tile.minX, y: insets.top + slot.tile.minY)
                }
                wallBar(scale: layout.scale)
                    .frame(width: max(proxy.size.width - 48, 0))
                    .offset(x: 24, y: 18)
            }
        }
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-size-board")
    }

    private var light: VitrineTokens.StageLight { .resolved(for: colorScheme) }

    private func wallBar(scale: CGFloat) -> some View {
        let allSelected = selectedPresets.count == Self.presets.count
        let (title, identifier) =
            allSelected
            ? (String(localized: "Select none"), "multi-size-select-none")
            : (String(localized: "Select all"), "multi-size-select-all")
        return HStack {
            CaptionLink(
                text: title, help: Text(verbatim: title), identifier: identifier,
                action: isExporting
                    ? nil
                    : { selected = allSelected ? [] : Set(Self.presets.map(\.id)) }
            )
            .font(.system(size: VitrineTokens.FontSize.subhead))
            Spacer(minLength: 0)
            if scale > 0 {
                MeasureText(
                    text: Text(verbatim: MultiSizeExportText.scale(scale)),
                    size: VitrineTokens.FontSize.caption, weight: .medium,
                    color: VitrineTokens.Text.tertiary
                )
                .textCase(.uppercase)
                .tracking(0.9)
                .accessibilityIdentifier("multi-size-scale")
            }
        }
    }

    /// One size on its rail: the render standing on the line, its check, and under the line
    /// its name, measure and share of the largest file.
    private func hang(
        _ preset: ExportPreset, slot: SizeWallLayout.Slot, scale: CGFloat, stacked: Bool,
        bytes: Int?, largest: Int?
    )
        -> some View
    {
        let isSelected = selected.contains(preset.id)
        return VStack(alignment: .leading, spacing: 0) {
            thumbnail(preset, size: slot.tile.size, scale: scale)
                .overlay(alignment: .topLeading) {
                    SelectionCheck(name: preset.localizedShortName(), isOn: isSelected) {
                        toggle(preset)
                    }
                    .disabled(isExporting)
                    .accessibilityIdentifier("multi-size-preset-\(preset.id)")
                    .offset(x: -9, y: -9)
                }
                .zIndex(1)
            VStack(alignment: .leading, spacing: 3) {
                nameRow(preset, isSelected: isSelected)
                measure(
                    ExportOutputLabel.dimensions(preset.sizing.fixedSize ?? .zero),
                    detail: isSelected
                        ? bytes.map(ExportSizeEstimate.shown) : String(localized: "not selected"),
                    stacked: stacked)
                if isSelected {
                    ShareTick(
                        fraction: bytes.flatMap { b in largest.map { CGFloat(b) / CGFloat($0) } }
                    )
                    .frame(width: min(slot.width, 180), height: 3)
                    .padding(.top, 5)
                }
            }
            .lineLimit(1)
            .padding(.top, 10)
        }
        .frame(width: slot.width, alignment: .leading)
        // The check reads the selection; the tile reads and moves the focal point.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-size-slot-\(preset.id)")
    }

    /// The size's name, then its own-crop tag, shortened to a glyph where the slot is narrow.
    @ViewBuilder
    private func nameRow(_ preset: ExportPreset, isSelected: Bool) -> some View {
        let name = Text(verbatim: preset.localizedShortName())
            .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
            .foregroundStyle(isSelected ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary)
        if acceptsFocalPoint, ownFocalPoints[preset.id] != nil {
            let tag = { (compact: Bool) in
                OwnCropTag(name: preset.localizedShortName(), compact: compact) {
                    ownFocalPoints[preset.id] = nil
                }
                .disabled(isExporting || !isSelected)
                .accessibilityIdentifier("multi-size-own-crop-\(preset.id)")
            }
            let row = { (fitted: Bool, compact: Bool) in
                HStack(spacing: 6) {
                    name.fixedSize(horizontal: fitted, vertical: false)
                    tag(compact)
                }
            }
            ViewThatFits(in: .horizontal) {
                row(true, false)
                row(true, true)
                row(false, true)
            }
        } else {
            name
        }
    }

    /// "1920 × 1080 · ~388 KB" on one line, or the detail under the size on every slot
    /// when any slot is too narrow for the widest line, so the rails' labels stay level.
    private func measure(_ dimensions: String, detail: String?, stacked: Bool) -> some View {
        let line = { (text: String) in
            MeasureText(text: Text(verbatim: text), size: VitrineTokens.FontSize.caption)
        }
        return VStack(alignment: .leading, spacing: 2) {
            if stacked {
                line(dimensions)
                line(detail ?? " ")
            } else {
                line(detail.map { dimensions + " · " + $0 } ?? dimensions)
            }
        }
    }

    private func stacksMeasures(_ layout: SizeWallLayout) -> Bool {
        let font = VitrineTokens.Typography.measureFont(size: VitrineTokens.FontSize.caption)
        let details = [
            ExportSizeEstimate.shown(ExportSizeEstimate.widestBytes),
            String(localized: "not selected"),
        ]
        return zip(Self.presets, layout.slots).contains { preset, slot in
            guard let size = preset.sizing.fixedSize else { return false }
            return details.contains { detail in
                let text = ExportOutputLabel.dimensions(size) + " · " + detail
                return StageDestinationLayout.textWidth(text, font: font) > slot.width
            }
        }
    }

    @ViewBuilder
    private func thumbnail(_ preset: ExportPreset, size: CGSize, scale: CGFloat) -> some View {
        let isSelected = selected.contains(preset.id)
        let tile = board.tiles[preset.id]
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        let canFocus =
            isSelected && acceptsFocalPoint && !isExporting
            && tile?.geometry.acceptsFocalPoint == true
        ZStack(alignment: .topLeading) {
            if let tile {
                if (preset.background ?? baseConfig.background) == .transparent {
                    TransparencyGrid(cell: 6)
                }
                Image(decorative: tile.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            } else {
                shape.fill(VitrineTokens.Surface.inset)
            }
            if let tile, canFocus, let focal = shownFocalPoint(for: preset.id) {
                let point = tile.geometry.point(for: focal)
                FocalDot(diameter: 12)
                    .position(x: point.x * scale, y: point.y * scale)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .opacity(isSelected ? 1 : (contrast == .increased ? 0.6 : 0.3))
        .shadow(color: isSelected ? light.contactShadow.opacity(0.6) : .clear, radius: 14, y: 10)
        .contentShape(shape)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in
                    // The mode is chosen when the drag starts, so Option can't switch it midway.
                    let presetID =
                        state.map(\.presetID) ?? (cropsOnItsOwn(preset) ? preset.id : nil)
                    state = focal(at: value.location, on: tile, scale: scale).map {
                        FocalDrag(presetID: presetID, point: $0)
                    }
                }
                .onChanged { value in
                    if dragStart?.began(on: preset.id, at: value.startLocation) != true {
                        dragStart = FocalDragStart(
                            presetID: preset.id, location: value.startLocation,
                            own: cropsOnItsOwn(preset))
                    }
                }
                .onEnded { value in
                    let own =
                        dragStart.flatMap {
                            $0.began(on: preset.id, at: value.startLocation) ? $0.own : nil
                        } ?? cropsOnItsOwn(preset)
                    dragStart = nil
                    if let point = focal(at: value.location, on: tile, scale: scale) {
                        setFocalPoint(point, of: preset, own: own)
                    }
                },
            including: canFocus ? .all : .none
        )
        .contextMenu {
            if canFocus {
                Button {
                    toggleOwnCrop(preset)
                } label: {
                    ownCropTitle(preset)
                }
            }
        }
        .focusable(canFocus, interactions: .activate)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
            guard canFocus else { return .ignored }
            let option = press.modifiers.contains(.option)
            switch press.key {
            case .upArrow: nudgeFocalPoint(of: preset, dx: 0, dy: -1, option: option)
            case .downArrow: nudgeFocalPoint(of: preset, dx: 0, dy: 1, option: option)
            case .leftArrow: nudgeFocalPoint(of: preset, dx: -1, dy: 0, option: option)
            default: nudgeFocalPoint(of: preset, dx: 1, dy: 0, option: option)
            }
            return .handled
        }
        // A size's own crop goes first, then the shared point.
        .onKeyPress(.delete) {
            guard canFocus else { return .ignored }
            if ownFocalPoints.removeValue(forKey: preset.id) == nil {
                guard focalPoint != nil else { return .ignored }
                focalPoint = nil
            }
            return .handled
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Focal point"))
        .accessibilityHidden(!isSelected)
        .accessibilityValue(tileFocalValue(preset))
        // A click places the point; without a role the value never reaches assistive apps.
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: Text("Move focal point up")) {
            if canFocus { nudgeFocalPoint(of: preset, dx: 0, dy: -1, option: false) }
        }
        .accessibilityAction(named: Text("Move focal point down")) {
            if canFocus { nudgeFocalPoint(of: preset, dx: 0, dy: 1, option: false) }
        }
        .accessibilityAction(named: Text("Move focal point left")) {
            if canFocus { nudgeFocalPoint(of: preset, dx: -1, dy: 0, option: false) }
        }
        .accessibilityAction(named: Text("Move focal point right")) {
            if canFocus { nudgeFocalPoint(of: preset, dx: 1, dy: 0, option: false) }
        }
        .accessibilityAction(
            named: ownFocalPoints[preset.id] == nil
                ? Text("Crop this size on its own") : Text("Use the shared crop")
        ) {
            if canFocus { toggleOwnCrop(preset) }
        }
        // Set once the tile shows its render, so a test can wait for something to click.
        .accessibilityIdentifier(
            tile == nil ? "multi-size-tile-\(preset.id)-pending" : "multi-size-tile-\(preset.id)")
    }

    private func toggle(_ preset: ExportPreset) {
        if selected.contains(preset.id) {
            selected.remove(preset.id)
        } else {
            selected.insert(preset.id)
        }
    }

    private func focal(
        at location: CGPoint, on tile: EverySizeBoardModel.Tile?, scale: CGFloat
    ) -> CGPoint? {
        guard let tile, scale > 0 else { return nil }
        return tile.geometry.focal(at: CGPoint(x: location.x / scale, y: location.y / scale))
    }

    private func focalValue(_ point: CGPoint?) -> Text {
        guard let point, acceptsFocalPoint else { return Text("None") }
        let across = Int((point.x * 100).rounded())
        let down = Int((point.y * 100).rounded())
        return Text("\(across)% across, \(down)% down")
    }

    private func tileFocalValue(_ preset: ExportPreset) -> Text {
        guard acceptsFocalPoint, let own = ownFocalPoints[preset.id] else {
            return focalValue(focalPoint)
        }
        return Text("Own crop, \(focalValue(own))")
    }

    /// A size with its own crop keeps moving it; Option gives any other size one.
    private func cropsOnItsOwn(
        _ preset: ExportPreset,
        option: Bool = NSEvent.modifierFlags.contains(.option)
    ) -> Bool {
        ownFocalPoints[preset.id] != nil || option
    }

    /// What a size shows, with a drag in progress ahead of the stored points.
    private func shownFocalPoint(for id: String) -> CGPoint? {
        if let drag, drag.presetID == id { return drag.point }
        if let own = ownFocalPoints[id] { return own }
        if let drag, drag.presetID == nil { return drag.point }
        return focalPoint
    }

    private func setFocalPoint(_ point: CGPoint, of preset: ExportPreset, own: Bool) {
        if own {
            ownFocalPoints[preset.id] = point
        } else {
            focalPoint = point
        }
    }

    /// Steps of a tenth, starting from what the size shows, or the center.
    private func nudgeFocalPoint(
        of preset: ExportPreset, dx: CGFloat, dy: CGFloat, option: Bool
    ) {
        let own = cropsOnItsOwn(preset, option: option)
        let current = (own ? ownFocalPoints[preset.id] : nil) ?? focalPoint ?? Self.center
        func step(_ value: CGFloat, _ delta: CGFloat) -> CGFloat {
            min(max(((value + delta / 10) * 10).rounded() / 10, 0), 1)
        }
        setFocalPoint(
            CGPoint(x: step(current.x, dx), y: step(current.y, dy)), of: preset, own: own)
    }

    /// A new own crop starts where the size looks now.
    private func toggleOwnCrop(_ preset: ExportPreset) {
        if ownFocalPoints[preset.id] == nil {
            ownFocalPoints[preset.id] = focalPoint ?? Self.center
        } else {
            ownFocalPoints[preset.id] = nil
        }
    }

    private func ownCropTitle(_ preset: ExportPreset) -> Text {
        ownFocalPoints[preset.id] == nil
            ? Text("Crop This Size on Its Own") : Text("Use the Shared Crop")
    }

    // MARK: - Rail

    private var rail: some View {
        let presets = selectedPresets
        let input = estimateInput
        let isMeasured = estimator.total(of: selected, for: input) != nil
        return MultiSizeExportRail(
            fileCount: presets.count,
            measured: isMeasured
                ? presets.compactMap { estimator.bytes(of: $0.id, for: input) } : nil,
            format: $format,
            folder: directory.map {
                CarouselPaginator.displayPath($0, home: CarouselPaginator.userHome)
            },
            filename: MultiSizeExportText.filename(
                first: presets.first.map { ExportManager.presetFilename($0, format: format) },
                count: presets.count),
            facts: facts(presets),
            failureNote: failureNote,
            progress: progress,
            isExporting: isExporting,
            onChooseFolder: chooseFolder,
            onExport: exportSelected,
            onCancel: { dismiss() })
    }

    private func facts(_ presets: [ExportPreset]) -> [MultiSizeExportRail.Fact] {
        var facts: [MultiSizeExportRail.Fact] = []
        if let secrets {
            facts.append(
                .init(
                    kind: secrets == 0 ? .passed : .warning,
                    text: StageCaptionText.secrets(secrets), id: "multi-size-fact-secrets"))
        }
        facts.append(
            .init(
                kind: .passed, text: String(localized: "Existing files are kept"),
                id: "multi-size-fact-kept"))
        if dropsLegendAtSomeSize {
            facts.append(
                .init(
                    kind: .warning, text: String(localized: "Some legend entries won't fit"),
                    id: "multi-size-fact-legend"))
        }
        if textSidecar {
            facts.append(
                .init(
                    kind: .note, text: String(localized: "A .txt goes beside each image"),
                    id: "multi-size-fact-sidecar"))
        }
        let centered =
            format == .pdf
            ? String(localized: "PDF keeps every size centered")
            : FocalCrop.isBlocked(for: baseConfig)
                ? String(localized: "Marks keep every size centered") : nil
        if let centered {
            facts.append(.init(kind: .note, text: centered, id: "multi-size-fact-centered"))
        }
        return facts
    }

    /// Whether any preset drops some of the counter legend at its size.
    private func dropsLegend(_ presets: [ExportPreset]) -> Bool {
        presets.contains { preset in
            var config = baseConfig
            preset.apply(to: &config)
            return config.counterLegendFit(in: preset.sizing.fixedSize).dropped > 0
        }
    }

    private var scanRequest: ScanRequest {
        ScanRequest(
            config: baseConfig, payload: textSidecar || format == .pdf ? .text : .image)
    }

    /// Runs on the main actor, so a large document is left to the check before the sheet.
    private func scan(_ request: ScanRequest) async {
        guard request.config.code.utf8.count <= 128 * 1024 else {
            secrets = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        secrets = ExportPreflight(request.config, payload: request.payload).findings.count
    }

    // MARK: - Export

    private func chooseFolder() {
        estimator.stop()
        board.stop()
        if let chosen = askForDirectory() { directory = chosen }
        estimateRestarts += 1
    }

    private func askForDirectory() -> URL? {
        presentation.chooseDirectory(
            message: String(localized: "Choose a folder for the exported images."))
    }

    private func exportSelected() {
        let presets = selectedPresets
        guard !presets.isEmpty else { return }
        // The editor checked before the sheet opened, but a format picked here may expose text.
        guard let cleared = preflight(scanRequest.payload) else { return }
        let config = focused(cleared)

        // The panel runs a modal loop, and renders would keep stealing time from it.
        estimator.stop()
        board.stop()
        guard
            let directory = directory ?? askForDirectory()
        else {
            estimateRestarts += 1
            return
        }
        self.directory = directory

        failureNote = nil
        let total = presets.count
        progress = (0, total)
        let droppedLegend = dropsLegend(presets)
        // Render each preset on the main actor, but encode+write off-main with a yield
        // between presets, so the sheet stays responsive and shows live progress.
        Task {
            let result = await ExportManager.exportPresetSizes(
                config, presets: presets, to: directory, format: format, profile: profile,
                textSidecar: textSidecar,
                onProgress: { completed, total in progress = (completed, total) })
            progress = nil
            let completion = BatchExportCompletion(
                written: result.written,
                failed: result.failed,
                expected: total,
                renderFailure: result.firstRenderFailure)
            if completion.isComplete {
                feedback(
                    Notifier.confirmation(
                        droppedLegend
                            ? String(localized: "Images exported. Some legend entries didn't fit.")
                            : String(localized: "Images exported")))
                presentation.reveal(directory)
                dismiss()
            } else {
                failureNote = completion.failureNote
                estimateRestarts += 1
            }
        }
    }
}

/// The wall the sizes hang on: the stage's wall under one light from the top, or the flat
/// stage where the editor's stage is flat too.
private struct WallBackdrop: View {
    let isLit: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let light = VitrineTokens.StageLight.resolved(for: colorScheme)
        if isLit {
            light.wall
                .overlay {
                    GeometryReader { proxy in
                        ConeShape(lampWidth: proxy.size.width * 0.2, baseWidth: proxy.size.width)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        light.light.opacity(light.coneOpacity * 0.35), .clear,
                                    ],
                                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.8)))
                    }
                }
                .accessibilityHidden(true)
        } else {
            VitrineTokens.Surface.stage
        }
    }
}

/// A drag on a tile: the shared point when `presetID` is `nil`, or that size's own.
private struct FocalDrag: Equatable {
    var presetID: String?
    var point: CGPoint
}

/// Where a drag began and whether it moves that size's own crop.
private struct FocalDragStart: Equatable {
    var presetID: String
    var location: CGPoint
    var own: Bool

    func began(on id: String, at start: CGPoint) -> Bool {
        presetID == id && location == start
    }
}

/// Marks a size cropped on its own; a click hands it back to the shared point.
private struct OwnCropTag: View {
    let name: String
    let compact: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if compact {
                    Image(systemName: "crop")
                        .font(.system(size: 10, weight: .medium))
                        .imageScale(.small)
                        .foregroundStyle(VitrineTokens.Text.secondary)
                } else {
                    MeasureText(
                        text: Text("Own crop"), size: 10, weight: .medium,
                        color: VitrineTokens.Text.secondary
                    )
                    .textCase(.uppercase)
                    .tracking(0.6)
                }
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .imageScale(.small)
                    .foregroundStyle(VitrineTokens.Text.secondary)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(VitrineTokens.Text.tertiary, lineWidth: 1)
            )
            // A larger target than the chip it draws.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(Text("Own crop. Click to use the shared crop."))
        .accessibilityLabel(Text("Use the shared crop for \(name)"))
    }
}

/// The point every size keeps in view. One hue in both appearances, because it sits over
/// the user's capture, like the snap guide.
private struct FocalDot: View {
    let diameter: CGFloat

    var body: some View {
        Circle()
            .fill(VitrineTokens.Chrome.snapGuide)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

/// A size's selection, drawn as a filled check in the selection ink or an empty ring.
private struct SelectionCheck: View {
    let name: String
    let isOn: Bool
    let action: () -> Void

    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isOn ? VitrineTokens.Chrome.selectionInk : VitrineTokens.Surface.window)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(VitrineTokens.Chrome.selectedLabel)
                } else {
                    Circle().strokeBorder(VitrineTokens.Text.tertiary, lineWidth: 1.5)
                }
            }
            .frame(width: 20, height: 20)
            .overlay(
                Circle().inset(by: -3)
                    .stroke(isFocused ? VitrineTokens.Line.focusRing : .clear, lineWidth: 2)
            )
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .contentShape(Circle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .focusEffectDisabled()
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityValue(isOn ? Text("Selected") : Text("not selected"))
        .accessibilityAddTraits(.isToggle)
    }
}

/// A file's size against the largest one selected.
private struct ShareTick: View {
    let fraction: CGFloat?

    var body: some View {
        GeometryReader { proxy in
            Capsule()
                .fill(VitrineTokens.Line.separator)
                .overlay(alignment: .leading) {
                    if let fraction {
                        Capsule()
                            .fill(VitrineTokens.Text.secondary)
                            .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                    }
                }
        }
        .accessibilityHidden(true)
    }
}
