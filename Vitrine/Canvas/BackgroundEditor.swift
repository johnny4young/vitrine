import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain
import VitrineRendering

/// The background control shared by the Settings Style pane and the inspectors. Settings has
/// the room to lead with the kind picker. An inspector leads with the gradient preset swatches
/// and a "+", and shows the kind picker once the background is no longer a stock preset.
struct BackgroundControls: View {
    enum Layout {
        /// Settings rows.
        case settings
        /// Compact inspector rows.
        case inspector
    }

    @Binding var background: VitrineDomain.BackgroundStyle
    var layout: Layout = .settings
    var imageStore: BackgroundImageStore = .container
    /// Keeps each surface's accessibility identifiers distinct (e.g. "social-card-").
    var identifierPrefix = ""
    /// Derives backgrounds from the capture; `nil` hides the Magic swatch and panel.
    var magic: MagicBackgroundControl? = nil

    /// The preset to return to when the Gradient kind is chosen again.
    @State private var lastPreset: GradientPreset?

    var body: some View {
        switch layout {
        case .settings:
            kindRow
            if selectedPreset != nil { presetSwatches }
        case .inspector:
            presetSwatches
            if magicIndex != nil { magicPanel }
            if selectedPreset == nil { kindRow }
        }
        if selectedPreset == nil { detail }
    }

    private var presetSwatches: some View {
        ChipScroll(name: "\(identifierPrefix)background", topPadding: 2, bottomPadding: 6) {
            ForEach(GradientPreset.allCases) { preset in
                GradientSwatch(
                    preset: preset, isSelected: selectedPreset == preset, size: swatchSize
                ) {
                    background = .gradient(preset)
                }
                .chipScrollItem(id: preset.id, isSelected: selectedPreset == preset)
            }
            if magic != nil {
                MagicBackgroundSwatch(isSelected: magicIndex != nil, size: swatchSize) {
                    applyMagic(advancing: false)
                }
                .accessibilityIdentifier("\(identifierPrefix)background-magic")
                .chipScrollItem(id: "magic", isSelected: magicIndex != nil)
            }
            if layout == .inspector {
                CustomBackgroundSwatch(size: swatchSize) { switchKind(to: .solid) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Gradient preset")
        .accessibilityIdentifier("\(identifierPrefix)background-gradient-preset")
        // Any other write wins over a derivation still running, and so does closing.
        .onChange(of: background) { magic?.model.cancel() }
        .onDisappear { magic?.model.cancel() }
    }

    /// In Settings the picker takes the row's whole width: the Spanish labels leave no room
    /// beside them for a label the group title already implies.
    @ViewBuilder private var kindRow: some View {
        switch layout {
        case .settings: kindPicker.padding(.vertical, 9)
        case .inspector: InspectorRow(label: Text("Kind")) { kindPicker }
        }
    }

    private var kindPicker: some View {
        TokenSegmentedPicker(
            options: [
                (BackgroundKind.gradient, Text("Gradient")),
                (.customGradient, Text("Custom")),
                (.mesh, Text("Mesh")),
                (.solid, Text("Solid")),
                (.image, Text("Image")),
                (.transparent, Text("Transparent")),
            ],
            selection: kindBinding,
            fillsWidth: layout == .settings
        )
        .accessibilityLabel("Kind")
        .accessibilityIdentifier("\(identifierPrefix)background-kind-picker")
    }

    /// The controls for the active non-preset kind.
    @ViewBuilder private var detail: some View {
        switch background {
        case .gradient:
            EmptyView()
        case .customGradient(let gradient):
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
                CustomGradientEditor(
                    gradient: Binding(
                        get: { gradient }, set: { background = .customGradient($0) }))
            }
            .padding(.vertical, layout == .settings ? 9 : 0)
        case .mesh(let mesh):
            MeshGradientEditor(
                mesh: Binding(get: { mesh }, set: { background = .mesh($0) }),
                identifierPrefix: identifierPrefix
            )
            .padding(.vertical, layout == .settings ? 9 : 0)
        case .solid(let color):
            row(label: Text("Color")) {
                ColorPicker(
                    "Color",
                    selection: Binding(
                        get: { color.color }, set: { background = .solid(RGBAColor($0)) }),
                    supportsOpacity: true
                )
                .labelsHidden()
                .accessibilityLabel("Background color")
                .accessibilityIdentifier("\(identifierPrefix)background-solid-color")
            }
        case .image(let image):
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
                ImageBackgroundEditor(
                    image: Binding(get: { image }, set: { background = .image($0) }),
                    imageStore: imageStore)
            }
            .padding(.vertical, layout == .settings ? 9 : 0)
        case .transparent:
            Text("Exports with a real transparent (alpha) background.")
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
        }
    }

    @ViewBuilder
    private func row<Content: View>(
        label: Text, @ViewBuilder content: () -> Content
    ) -> some View {
        switch layout {
        case .settings: TokenRow(label: label, content: content)
        case .inspector: InspectorRow(label: label, content: content)
        }
    }

    @ViewBuilder private var magicPanel: some View {
        if let magic {
            MagicVariantsPanel(
                variants: magic.model.variants, selection: magicIndex,
                sourceIsImage: magic.model.variantsFromImage, identifierPrefix: identifierPrefix,
                pick: { magic.apply($0) }, shuffle: { applyMagic(advancing: true) })
        }
    }

    private var magicIndex: Int? { magic?.model.index(of: background) }

    private func applyMagic(advancing: Bool) {
        guard let magic else { return }
        magic.model.request(
            advancing: advancing, current: background, input: magic.input, derive: magic.derive,
            apply: magic.apply)
    }

    private var swatchSize: CGFloat { layout == .settings ? 26 : 28 }

    private var selectedPreset: GradientPreset? {
        if case .gradient(let preset) = background { return preset }
        return nil
    }

    /// Switching kind seeds a default from the current style, so the change never
    /// lands on a blank state.
    private var kindBinding: Binding<BackgroundKind> {
        Binding(
            get: { BackgroundKind(background) },
            set: { switchKind(to: $0) }
        )
    }

    private func switchKind(to kind: BackgroundKind) {
        if let selectedPreset { lastPreset = selectedPreset }
        background = kind.makeDefault(
            from: background, lastPreset: lastPreset, imageStore: imageStore)
    }
}

/// What the Magic swatch needs from its surface: where results live, what a derivation reads,
/// how to derive, and how to apply one with undo.
struct MagicBackgroundControl {
    let model: MagicBackgroundModel
    let input: () -> MagicBackgroundModel.Input
    let derive: () async -> [VitrineDomain.BackgroundStyle]
    let apply: (VitrineDomain.BackgroundStyle) -> Void
}

/// The latest derivation as tiles, gradients then the mesh, under a title naming the source.
struct MagicVariantsPanel: View {
    let variants: [VitrineDomain.BackgroundStyle]
    let selection: Int?
    let sourceIsImage: Bool
    let identifierPrefix: String
    let pick: (VitrineDomain.BackgroundStyle) -> Void
    let shuffle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: VitrineTokens.Spacing.sm) {
                Label {
                    sourceIsImage
                        ? Text("Magic, from this image’s colors")
                        : Text("Magic, from this code’s colors")
                } icon: {
                    Image(systemName: "wand.and.sparkles")
                }
                .font(.system(size: VitrineTokens.FontSize.subhead, weight: .medium))
                .foregroundStyle(VitrineTokens.Text.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: VitrineTokens.Spacing.xs)
                Button(action: shuffle) {
                    Label("Shuffle", systemImage: "shuffle")
                        .font(.system(size: VitrineTokens.FontSize.subhead))
                        .foregroundStyle(VitrineTokens.Text.primary)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
                .accessibilityIdentifier("\(identifierPrefix)background-magic-shuffle")
            }
            HStack(spacing: VitrineTokens.Spacing.xs) {
                ForEach(Array(variants.enumerated()), id: \.element) { index, variant in
                    FillSwatch(
                        title: Self.title(of: variant, at: index), isSelected: index == selection,
                        aspectRatio: 1.56, cornerRadius: VitrineTokens.Radius.sm
                    ) {
                        pick(variant)
                    } fill: {
                        BackgroundFill(background: variant)
                    }
                    .accessibilityIdentifier(
                        Self.identifier(of: variant, at: index, identifierPrefix))
                }
            }
        }
        .padding(VitrineTokens.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                .fill(VitrineTokens.Chrome.tile)
        )
        .overlay(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Magic backgrounds")
        .accessibilityIdentifier("\(identifierPrefix)background-magic-panel")
    }

    /// Distinct from the Mesh kind segment on screen with it, for VoiceOver and Voice Control.
    private static func title(of variant: VitrineDomain.BackgroundStyle, at index: Int) -> Text {
        if case .mesh = variant { return Text("Magic mesh") }
        return Text("Magic gradient \(index + 1)")
    }

    private static func identifier(
        of variant: VitrineDomain.BackgroundStyle, at index: Int, _ prefix: String
    ) -> String {
        if case .mesh = variant { return "\(prefix)background-magic-mesh" }
        return "\(prefix)background-magic-variant-\(index)"
    }
}

/// The selectable background kinds shown in the editor's kind picker.
///
/// Distinct from `BackgroundStyle` (which carries each kind's payload): this is
/// the flat, `CaseIterable` set the picker needs, plus the logic for switching
/// between kinds with a reasonable default for the newly selected one.
enum BackgroundKind: String, CaseIterable, Identifiable {
    case gradient, customGradient, mesh, solid, image, transparent

    var id: String { rawValue }

    /// The kind backing an existing style.
    init(_ style: VitrineDomain.BackgroundStyle) {
        switch style {
        case .gradient: self = .gradient
        case .customGradient: self = .customGradient
        case .mesh: self = .mesh
        case .solid: self = .solid
        case .image: self = .image
        case .transparent: self = .transparent
        }
    }

    /// A default `BackgroundStyle` for this kind, seeded from the previous style
    /// where it makes sense so switching kinds carries intent forward.
    func makeDefault(
        from previous: VitrineDomain.BackgroundStyle, lastPreset: GradientPreset? = nil,
        imageStore: BackgroundImageStore
    )
        -> VitrineDomain.BackgroundStyle
    {
        switch self {
        case .gradient:
            if case .gradient = previous { return previous }
            return .gradient(lastPreset ?? .aurora)
        case .customGradient:
            switch previous {
            case .customGradient: return previous
            // Seed the editable gradient from the current preset so "tweak this
            // preset" is one step.
            case .gradient(let preset): return .customGradient(preset.asCustomGradient)
            case .mesh(let mesh): return .customGradient(CustomGradient(mesh: mesh))
            default: return .customGradient(.default)
            }
        case .mesh:
            switch previous {
            case .mesh: return previous
            case .gradient(let preset):
                return .mesh(MeshBackground(gradient: preset.asCustomGradient))
            case .customGradient(let gradient): return .mesh(MeshBackground(gradient: gradient))
            case .solid(let color): return .mesh(MeshBackground(repeating: color))
            default: return .mesh(.default)
            }
        case .solid:
            if case .solid = previous { return previous }
            return .solid(RGBAColor(.black))
        case .image:
            if case .image = previous { return previous }
            // No image chosen yet: present an empty reference so the editor shows
            // its "choose image" affordance and the canvas degrades to the safe
            // default until a file is picked.
            return .image(ImageBackground(reference: ImageReference(fileName: "")))
        case .transparent:
            return .transparent
        }
    }
}

/// Editor for a custom gradient: an angle slider plus per-stop color wells, with
/// add/remove for stops. Keeps at least two stops so the gradient stays
/// well-defined.
struct CustomGradientEditor: View {
    @Binding var gradient: CustomGradient

    var body: some View {
        BackgroundEditorPreview(fill: gradient.linearGradient).frame(height: 44)

        Slider(value: angleBinding, in: 0...360, step: 1) {
            // Surface the live angle next to the label, since the 0°/360°
            // endpoints imply a degree readout that the slider alone omits.
            Text("Angle (\(Int(gradient.angle))°)")
        } minimumValueLabel: {
            // Locale-neutral degree endpoints, shown verbatim.
            Text(verbatim: "0°")
        } maximumValueLabel: {
            Text(verbatim: "360°")
        }
        .help("Gradient direction in degrees")
        .accessibilityValue("\(Int(gradient.angle))°")
        .accessibilityIdentifier("custom-gradient-angle")

        ForEach(Array(zip($gradient.stops.indices, $gradient.stops)), id: \.1.id) { index, $stop in
            HStack {
                // Disambiguate every stop's controls for VoiceOver: without the
                // index, a multi-stop gradient reads as a row of identical
                // "Stop" / unlabeled-slider pairs.
                ColorPicker(
                    "Color stop \(index + 1)",
                    selection: Binding(
                        get: { stop.color.color }, set: { stop.color = RGBAColor($0) }),
                    supportsOpacity: true
                )
                .labelsHidden()
                .accessibilityLabel("Color stop \(index + 1)")
                Slider(value: $stop.location, in: 0...1)
                    .accessibilityLabel("Color stop \(index + 1) position")
                    .accessibilityValue(
                        Text(stop.location, format: .percent.precision(.fractionLength(0))))
                if gradient.stops.count > 2 {
                    Button {
                        removeStop(stop)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove color stop \(index + 1)")
                }
            }
        }

        Button {
            addStop()
        } label: {
            Label("Add color stop", systemImage: "plus")
        }
        .accessibilityIdentifier("custom-gradient-add-stop")
    }

    private var angleBinding: Binding<Double> {
        Binding(get: { gradient.angle }, set: { gradient.angle = $0 })
    }

    private func addStop() {
        // Insert a midpoint stop so the new control starts somewhere sensible.
        let sorted = gradient.stops.sorted { $0.location < $1.location }
        let midpoint = ((sorted.first?.location ?? 0) + (sorted.last?.location ?? 1)) / 2
        let color = sorted.last?.color ?? RGBAColor(.white)
        gradient.stops.append(GradientStop(color: color, location: midpoint))
    }

    private func removeStop(_ stop: GradientStop) {
        guard gradient.stops.count > 2 else { return }
        gradient.stops.removeAll { $0.id == stop.id }
    }
}

/// Editor for a mesh gradient: a live preview beside a well for each grid point, laid out
/// where the point sits.
struct MeshGradientEditor: View {
    @Binding var mesh: MeshBackground
    var identifierPrefix = ""

    var body: some View {
        HStack(alignment: .center, spacing: VitrineTokens.Spacing.md) {
            BackgroundEditorPreview(fill: mesh.meshGradient)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Grid(
                horizontalSpacing: VitrineTokens.Spacing.xs,
                verticalSpacing: VitrineTokens.Spacing.xs
            ) {
                ForEach(0..<MeshBackground.rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<MeshBackground.columns, id: \.self) { column in
                            well(row: row, column: column)
                        }
                    }
                }
            }
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mesh colors")
        .accessibilityIdentifier("\(identifierPrefix)background-mesh-editor")
    }

    /// Named by its place in the grid, which the wells' layout shows and VoiceOver can't.
    private func well(row: Int, column: Int) -> some View {
        let title = Text("Mesh color, row \(row + 1), column \(column + 1)")
        return ColorPicker(
            selection: Binding(
                get: { mesh.color(row: row, column: column).color },
                set: { mesh.setColor(RGBAColor($0), row: row, column: column) }),
            supportsOpacity: true
        ) {
            title
        }
        .labelsHidden()
        .help(title)
        .accessibilityLabel(title)
        .accessibilityIdentifier(
            "\(identifierPrefix)background-mesh-color-\(row * MeshBackground.columns + column + 1)")
    }
}

/// The live preview above or beside a background editor's controls.
private struct BackgroundEditorPreview<Fill: ShapeStyle>: View {
    let fill: Fill

    var body: some View {
        RoundedRectangle(cornerRadius: Brand.Radius.sm, style: .continuous)
            .fill(fill)
            .overlay(
                RoundedRectangle(cornerRadius: Brand.Radius.sm, style: .continuous)
                    .strokeBorder(.separator, lineWidth: Brand.Stroke.hairline)
            )
            .accessibilityHidden(true)
    }
}

/// Editor for an image background: the chosen image, a button to pick another,
/// and fit/blur/dimming controls. Picking uses an `NSOpenPanel`
/// (user-selected access) and imports the file into the app container.
struct ImageBackgroundEditor: View {
    @Binding var image: ImageBackground
    var imageStore: BackgroundImageStore

    @State private var importError: String?
    @State private var isImporting = false
    @State private var importTask: Task<Void, Never>?
    #if VITRINE_DIRECT_DOWNLOAD
        @State private var urlText = ""
        @State private var isDownloading = false
        @State private var downloadTask: Task<Void, Never>?
    #endif
    /// One generation shared by the local import and the URL download. Only the
    /// latest request may commit `image.reference`, surface an error, or clear the
    /// in-flight state — a slow earlier operation of either kind can therefore
    /// never overwrite the user's later selection, and a drained stale task cannot
    /// nil out the handle of the request that superseded it.
    @State private var imageRequestGeneration = 0

    var body: some View {
        Button(action: chooseImage) {
            if isImporting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Importing image")
            } else {
                Label(hasImage ? "Replace image…" : "Choose image…", systemImage: "photo")
            }
        }
        .disabled(isImporting)
        .accessibilityIdentifier("background-choose-image")
        .onDisappear {
            importTask?.cancel()
            importTask = nil
            isImporting = false
        }

        #if VITRINE_DIRECT_DOWNLOAD
            // Downloading from a URL is a network action, so it appears only in a build
            // that carries the network-client entitlement (the direct-download DMG).
            if NetworkCapability.isURLCaptureEnabled {
                HStack(spacing: 6) {
                    TextField("Image URL", text: $urlText, prompt: Text(verbatim: "https://…"))
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .onSubmit(startDownload)
                        .accessibilityIdentifier("background-image-url-field")

                    Button(action: startDownload) {
                        if isDownloading {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                    .disabled(isDownloading || parsedURL == nil)
                    .accessibilityLabel("Download image")
                    .accessibilityIdentifier("background-image-url-add")
                }
                .onDisappear {
                    downloadTask?.cancel()
                    downloadTask = nil
                    isDownloading = false
                }

                Text(
                    "Vitrine downloads the image directly from the URL you enter — nothing else is sent."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        #endif

        if let message = importError {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
        }

        if hasImage {
            Picker("Fit", selection: fitBinding) {
                ForEach(BackgroundFit.allCases) { fit in
                    Text(fit.displayName).tag(fit)
                }
            }
            .accessibilityIdentifier("background-image-fit")

            Slider(value: blurBinding, in: ImageBackground.blurRange, step: 1) {
                Text("Blur")
            }
            .help("Soften the image so code stands out")
            .accessibilityIdentifier("background-image-blur")

            Slider(value: dimmingBinding, in: ImageBackground.dimmingRange) {
                Text("Dimming")
            }
            .help("Darken the image to keep code readable")
            .accessibilityIdentifier("background-image-dimming")
        } else {
            Text("Images stay on your Mac — Vitrine copies the file locally and never uploads it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var hasImage: Bool { imageStore.url(for: image.reference) != nil }

    private var fitBinding: Binding<BackgroundFit> {
        Binding(get: { image.fit }, set: { image.fit = $0 })
    }
    private var blurBinding: Binding<Double> {
        Binding(get: { image.blur }, set: { image.blur = $0 })
    }
    private var dimmingBinding: Binding<Double> {
        Binding(get: { image.dimming }, set: { image.dimming = $0 })
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choose an image to use as the background.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        imageRequestGeneration += 1
        let generation = imageRequestGeneration
        importTask?.cancel()
        #if VITRINE_DIRECT_DOWNLOAD
            downloadTask?.cancel()
            downloadTask = nil
            isDownloading = false
        #endif
        isImporting = true
        importError = nil
        importTask = Task {
            defer {
                if generation == imageRequestGeneration {
                    importTask = nil
                    isImporting = false
                }
            }
            do {
                let reference = try await imageStore.importImageConcurrently(from: url)
                guard await imageStore.preloadImage(for: reference) != nil else {
                    throw BackgroundImageStore.ImportError.notAnImage
                }
                try Task.checkCancellation()
                guard generation == imageRequestGeneration else { return }
                image.reference = reference
            } catch is CancellationError {
                return
            } catch let error as BackgroundImageStore.ImportError {
                guard !Task.isCancelled, generation == imageRequestGeneration else { return }
                importError = error.message
            } catch {
                guard !Task.isCancelled, generation == imageRequestGeneration else { return }
                importError = BackgroundImageStore.ImportError.copyFailed.message
            }
        }
    }

    #if VITRINE_DIRECT_DOWNLOAD
        /// The entered text parsed into a fetchable image URL, or `nil` when it is not a
        /// well-formed `http(s)` URL — also the disabled state for the download button.
        private var parsedURL: URL? {
            let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let url = URL(string: trimmed),
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                url.host?.isEmpty == false
            else { return nil }
            return url
        }

        private func startDownload() {
            guard let url = parsedURL, !isDownloading else { return }
            imageRequestGeneration += 1
            let generation = imageRequestGeneration
            downloadTask?.cancel()
            importTask?.cancel()
            importTask = nil
            isImporting = false
            isDownloading = true
            importError = nil
            downloadTask = Task {
                defer {
                    if generation == imageRequestGeneration {
                        downloadTask = nil
                        isDownloading = false
                    }
                }
                do {
                    let reference = try await imageStore.importImage(downloadedFrom: url)
                    guard await imageStore.preloadImage(for: reference) != nil else {
                        throw BackgroundImageStore.ImportError.notAnImage
                    }
                    try Task.checkCancellation()
                    guard generation == imageRequestGeneration else { return }
                    image.reference = reference
                    urlText = ""
                } catch is CancellationError {
                    return
                } catch let error as BackgroundImageStore.ImportError {
                    guard !Task.isCancelled, generation == imageRequestGeneration else { return }
                    importError = error.message
                } catch {
                    guard !Task.isCancelled, generation == imageRequestGeneration else { return }
                    importError = BackgroundImageStore.ImportError.downloadFailed.message
                }
            }
        }
    #endif
}
