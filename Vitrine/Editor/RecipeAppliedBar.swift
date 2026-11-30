import SwiftUI
import VitrineDomain
import VitrineRendering

/// The recipe a drop applied to a window and the style it left behind, so the bar
/// can list real style changes against it and restore it.
struct AppliedRecipe {
    var associationID: UUID
    var name: String
    var workspaceName: String
    /// The window's render inputs right after the recipe and the file applied.
    var baseline: SnapshotConfig
    var documentGeneration: Int

    /// Judged under the current language and highlight, so switching either alone is not a
    /// style change (other lines only render while something is highlighted).
    func changes(in style: SnapshotConfig) -> [StyleSnapshot.Change] {
        var reference = baseline
        reference.language = style.language
        reference.highlightedLineRanges = style.highlightedLineRanges
        let old = Values(reference)
        let new = Values(style)
        return StyleSnapshot.changes(old: { old[$0] }, new: { new[$0] })
    }

    /// The fields that still hold the recipe's value and that this content draws.
    func keptFields(
        in style: SnapshotConfig, changes: [StyleSnapshot.Change]
    ) -> [StyleSnapshot.Field] {
        let changed = Set(changes.map(\.field))
        var hidden =
            style.usesImageContent
            ? Self.codeOnlyFields
            : style.language == .terminal ? [] : Self.terminalOnlyFields
        // Other lines draw nothing until a line is highlighted.
        if style.highlightedLineRanges.isEmpty { hidden.insert(.otherLines) }
        return StyleSnapshot.Field.allCases.filter { !changed.contains($0) && !hidden.contains($0) }
    }

    private static let terminalOnlyFields: Set<StyleSnapshot.Field> = [
        .terminalPalette, .terminalCursor,
    ]

    /// A beautified image swaps these for its frame picker.
    private static let codeOnlyFields: Set<StyleSnapshot.Field> = terminalOnlyFields.union([
        .theme, .font, .ligatures, .lineNumbers, .otherLines, .wrap,
    ])

    /// A style's field values, captured once. A snapshot swaps an image background for a
    /// gradient, so the background is read raw; other lines are read as they render.
    struct Values {
        let snapshot: StyleSnapshot
        let background: VitrineDomain.BackgroundStyle
        let otherLines: OtherLinesMode

        init(_ style: SnapshotConfig) {
            snapshot = StyleSnapshot(capturing: style)
            background = style.background
            otherLines = style.effectiveOtherLines
        }

        subscript(field: StyleSnapshot.Field) -> StyleSnapshot.Value {
            switch field {
            case .background: .background(background)
            case .otherLines: .otherLines(otherLines)
            default: field.value(in: snapshot)
            }
        }
    }

    /// The style fields Revert writes, taken raw so an image background round-trips.
    struct Look {
        var snapshot: StyleSnapshot
        var theme: Theme
        var terminalPalette: TerminalPaletteMode
        var terminalCursor: TerminalCursorStyle
        var background: VitrineDomain.BackgroundStyle
        /// Raw, since a snapshot leaves Normal unsaid.
        var otherLines: OtherLinesMode

        init(_ config: SnapshotConfig) {
            snapshot = StyleSnapshot(capturing: config)
            theme = config.theme
            terminalPalette = config.terminalPalette
            terminalCursor = config.terminalCursor
            background = config.background
            otherLines = config.otherLines
        }

        func apply(to config: inout SnapshotConfig) {
            snapshot.apply(to: &config) { _ in theme }
            config.terminalPalette = terminalPalette
            config.terminalCursor = terminalCursor
            config.background = background
            config.otherLines = otherLines
        }
    }

    /// Writes `look` into the style only, and registers its inverse so undo and redo
    /// never touch code, marks or redactions made in between.
    static func restore(_ look: Look, to settings: AppSettings, undoManager: UndoManager?) {
        let current = Look(settings.style)
        undoManager?.registerUndo(withTarget: settings) { settings in
            restore(current, to: settings, undoManager: undoManager)
        }
        undoManager?.setActionName(String(localized: "Revert to Recipe"))
        var style = settings.style
        look.apply(to: &style)
        settings.style = style
    }
}

extension AppliedRecipe {
    init(_ resolved: WorkspaceRecipeStore.ResolvedRecipe, settings: AppSettings) {
        self.init(
            associationID: resolved.association.id, name: resolved.recipe.name,
            workspaceName: resolved.association.workspaceName, baseline: settings.style,
            documentGeneration: settings.documentGeneration)
    }
}

/// Floats over the top of the stage, inside the margin the card is fitted with, so
/// showing it never moves or covers the preview. It never reads the document text.
struct RecipeAppliedBar: View {
    let session: EditorSession
    let settings: AppSettings

    @Environment(\.undoManager) private var undoManager
    @State private var isShowingChanges = false

    var body: some View {
        if let applied = Self.applied(in: session, settings: settings) {
            bar(applied, changes: applied.changes(in: settings.style))
        }
    }

    /// The recipe the bar shows: the one applied to the document still open.
    static func applied(in session: EditorSession, settings: AppSettings) -> AppliedRecipe? {
        guard let applied = session.appliedRecipe,
            applied.documentGeneration == settings.documentGeneration
        else { return nil }
        return applied
    }

    private func bar(_ applied: AppliedRecipe, changes: [StyleSnapshot.Change]) -> some View {
        // ViewThatFits builds every row, so the spoken summary is worked out once here.
        let spoken = accessibilityValue(applied, changes: changes)
        // Narrower stages and longer translations lose the folder first, then the labels,
        // then the count, which the popover and VoiceOver still give.
        return ViewThatFits(in: .horizontal) {
            row(applied, changes, spoken, labelStyle: .titleOnly, showsFolder: true)
            row(applied, changes, spoken, labelStyle: .titleOnly, showsFolder: false)
            row(applied, changes, spoken, labelStyle: .iconOnly, showsFolder: false)
            row(
                applied, changes, spoken, labelStyle: .iconOnly, showsFolder: false,
                showsCount: false)
        }
        .neutralBorderedButtonStyle()
        .controlSize(.small)
        .font(.system(size: VitrineTokens.FontSize.caption))
        .padding(.horizontal, VitrineTokens.Spacing.sm)
        .frame(height: 26)
        .background(Capsule(style: .continuous).fill(VitrineTokens.Chrome.statusCapsule))
        .overlay(
            // Drawn over the buttons, so it must not take their clicks.
            Capsule(style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                .allowsHitTesting(false)
        )
        // On the bar, not a row: ViewThatFits rebuilds the rows as the stage resizes.
        .popover(isPresented: $isShowingChanges, arrowEdge: .bottom) {
            RecipeChangesView(applied: applied, style: settings.style, changes: changes)
                // Opaque, so the chips keep their contrast over a bright card.
                .presentationBackground(VitrineTokens.Surface.panel)
        }
        // The bar's state outlives it, so the next recipe must not open the popover.
        .onDisappear { isShowingChanges = false }
        #if DEBUG
            .task {
                isShowingChanges = ProcessInfo.processInfo.arguments.contains(
                    "--open-recipe-changes")
            }
        #endif
        .markToolbarAvoids()
        // 6 + 26 stays inside the 44 pt the stage keeps above a height-fitted card.
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recipe")
        .accessibilityIdentifier("recipe-applied-bar")
    }

    private func row(
        _ applied: AppliedRecipe, _ changes: [StyleSnapshot.Change], _ spoken: String,
        labelStyle: some LabelStyle, showsFolder: Bool, showsCount: Bool = true
    ) -> some View {
        HStack(spacing: VitrineTokens.Spacing.xs) {
            Button {
                isShowingChanges.toggle()
            } label: {
                summary(
                    applied, count: showsCount && !changes.isEmpty ? changes.count : nil,
                    showsFolder: showsFolder)
            }
            .buttonStyle(.plain)
            .modifier(PlainFocusRing())
            .help("Show what changed since the recipe")
            .accessibilityLabel(Text("\(applied.name) recipe"))
            .accessibilityValue(Text(verbatim: spoken))
            .accessibilityHint(
                isShowingChanges
                    ? Text("Hides what changed since the recipe")
                    : Text("Shows what changed since the recipe")
            )
            .accessibilityIdentifier("recipe-bar-summary")

            Button {
                AppliedRecipe.restore(
                    AppliedRecipe.Look(applied.baseline), to: settings, undoManager: undoManager)
            } label: {
                Label("Revert", systemImage: "arrow.uturn.backward")
            }
            .labelStyle(labelStyle)
            .fixedSize()
            .help("Restore the recipe's look. Undo brings your changes back.")
            .disabled(changes.isEmpty)
            .accessibilityIdentifier("recipe-bar-revert")
            Button {
                session.appliedRecipe = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Close. Your changes stay.")
            .accessibilityLabel("Close recipe bar")
            .accessibilityIdentifier("recipe-bar-close")
        }
    }

    private func accessibilityValue(
        _ applied: AppliedRecipe, changes: [StyleSnapshot.Change]
    ) -> String {
        let folder = String(localized: "Folder \(applied.workspaceName)")
        return changes.isEmpty ? folder : folder + ", " + RecipeFieldText.count(changes.count)
    }

    private func summary(_ applied: AppliedRecipe, count: Int?, showsFolder: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "books.vertical")
                .foregroundStyle(VitrineTokens.Text.secondary)
            // The icon says "recipe" on screen, which leaves Spanish room for the name.
            Text(verbatim: applied.name)
                .fontWeight(.semibold)
                .foregroundStyle(VitrineTokens.Text.primary)
            if showsFolder {
                Label {
                    Text(verbatim: applied.workspaceName)
                } icon: {
                    Image(systemName: "folder")
                }
                .labelStyle(.titleAndIcon)
                .foregroundStyle(VitrineTokens.Text.secondary)
                .fixedSize()
            }
            if let count {
                Text(verbatim: "·")
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                Text(verbatim: RecipeFieldText.count(count))
                    .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .fixedSize()
            }
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(VitrineTokens.Text.tertiary)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
    }
}

/// What differs from the recipe, old to new, and what still comes from it.
struct RecipeChangesView: View {
    let applied: AppliedRecipe
    let style: SnapshotConfig
    let changes: [StyleSnapshot.Change]

    var body: some View {
        let kept = applied.keptFields(in: style, changes: changes)
        let names = RecipeFieldText.ThemeNames(applied.baseline.theme, style.theme)
        let values = AppliedRecipe.Values(style)
        VStack(alignment: .leading, spacing: VitrineTokens.Spacing.sm) {
            if !changes.isEmpty {
                TokenGroupLabel(title: Text("Changed since the recipe"), isProminent: true)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2),
                    alignment: .leading, spacing: 10
                ) {
                    ForEach(changes, id: \.field) { change in
                        card(change, names: names)
                    }
                }
            }
            if !kept.isEmpty {
                TokenGroupLabel(title: Text("Still from the recipe"), isProminent: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, changes.isEmpty ? 0 : VitrineTokens.Spacing.xs)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(kept, id: \.self) { field in
                        chip(field, value: values[field], names: names)
                    }
                }
            }
        }
        .padding(VitrineTokens.Spacing.md)
        .frame(width: 440, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipe-bar-changes")
    }

    private func card(
        _ change: StyleSnapshot.Change, names: RecipeFieldText.ThemeNames
    ) -> some View {
        let old = RecipeFieldText.value(change.old, themes: names)
        let new = RecipeFieldText.value(change.new, themes: names)
        return VStack(alignment: .leading, spacing: VitrineTokens.Spacing.xs) {
            Text(RecipeFieldText.name(change.field))
                .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
                .foregroundStyle(VitrineTokens.Text.primary)
            // A long value, such as a font, drops the new value to its own line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VitrineTokens.Spacing.xs) {
                    oldValue(change.old, old)
                    newValue(change.new, new)
                }
                VStack(alignment: .leading, spacing: 4) {
                    oldValue(change.old, old)
                    newValue(change.new, new)
                }
            }
            .font(VitrineTokens.Typography.measure(size: VitrineTokens.FontSize.subhead))
            .lineLimit(1)
        }
        .padding(VitrineTokens.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                .fill(VitrineTokens.Chrome.tile)
        )
        .overlay(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(RecipeFieldText.name(change.field)))
        .accessibilityValue(Text("from \(old) to \(new)"))
        .accessibilityIdentifier("recipe-change-\(change.field.rawValue)")
    }

    private func oldValue(_ value: StyleSnapshot.Value, _ text: String) -> some View {
        HStack(spacing: VitrineTokens.Spacing.xs) {
            swatch(value)?.opacity(0.6)
            Text(verbatim: text)
                .strikethrough()
                .foregroundStyle(VitrineTokens.Text.secondary)
        }
    }

    private func newValue(_ value: StyleSnapshot.Value, _ text: String) -> some View {
        HStack(spacing: VitrineTokens.Spacing.xs) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(VitrineTokens.Text.tertiary)
            swatch(value)
            Text(verbatim: text)
                .foregroundStyle(VitrineTokens.Text.primary)
        }
    }

    private func chip(
        _ field: StyleSnapshot.Field, value: StyleSnapshot.Value, names: RecipeFieldText.ThemeNames
    ) -> some View {
        Text(verbatim: RecipeFieldText.chip(field, value, themes: names))
            .font(.system(size: VitrineTokens.FontSize.subhead))
            .foregroundStyle(VitrineTokens.Text.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .overlay(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm + 2, style: .continuous)
                    .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
            )
            // Spoken with a comma, not the middle dot.
            .accessibilityLabel(
                Text(verbatim: RecipeFieldText.chip(field, value, themes: names, separator: ", "))
            )
            .accessibilityIdentifier("recipe-kept-\(field.rawValue)")
    }

    private func swatch(_ value: StyleSnapshot.Value) -> RecipeBackgroundChip? {
        guard case .background(let background) = value else { return nil }
        return RecipeBackgroundChip(background: background)
    }
}

/// A small chip of a background, for naming one in text.
private struct RecipeBackgroundChip: View {
    let background: VitrineDomain.BackgroundStyle

    var body: some View {
        fill
            .frame(width: 22, height: 16)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
            )
            .accessibilityHidden(true)
    }

    @ViewBuilder private var fill: some View {
        switch background {
        case .solid(let color): color.color
        case .gradient(let preset): preset.gradient
        case .customGradient(let gradient): gradient.linearGradient
        case .image:
            VitrineTokens.Chrome.tile.overlay(
                Image(systemName: "photo")
                    .font(.system(size: 8))
                    .foregroundStyle(VitrineTokens.Text.secondary))
        case .transparent: TransparencyGrid(cell: 4)
        }
    }
}

/// The words for a style field and its values, shared by the bar and its tests.
enum RecipeFieldText {
    /// Resolves theme ids to names, custom themes included, from the two looks on screen.
    struct ThemeNames {
        let known: [String: String]

        init(_ themes: Theme...) {
            known = Dictionary(
                themes.map { ($0.id, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        }

        func name(_ id: String) -> String { known[id] ?? Theme.theme(withID: id).displayName }
    }

    static func count(_ count: Int, bundle: Bundle = .main) -> String {
        String(localized: "\(count) fields changed", bundle: bundle)
    }

    static func name(_ field: StyleSnapshot.Field, bundle: Bundle = .main) -> String {
        switch field {
        case .theme: String(localized: "Theme", bundle: bundle)
        case .font: String(localized: "Font", bundle: bundle)
        case .ligatures: String(localized: "Ligatures", bundle: bundle)
        case .padding: String(localized: "Padding", bundle: bundle)
        case .corners: String(localized: "Corners", bundle: bundle)
        case .windowChrome: String(localized: "Window chrome", bundle: bundle)
        case .shadow: String(localized: "Shadow", bundle: bundle)
        case .lineNumbers: String(localized: "Line numbers", bundle: bundle)
        case .otherLines: OtherLinesText.label(bundle: bundle)
        case .wrap: String(localized: "Wrap long lines", bundle: bundle)
        case .terminalPalette: String(localized: "ANSI palette", bundle: bundle)
        case .terminalCursor: String(localized: "Cursor", bundle: bundle)
        case .background: String(localized: "Background", bundle: bundle)
        }
    }

    static func value(
        _ value: StyleSnapshot.Value, themes: ThemeNames, bundle: Bundle = .main
    ) -> String {
        switch value {
        case .theme(let id): themes.name(id)
        // Unrounded, so a fractional size change never reads as the same value twice.
        case .font(let name, let size): "\(name) \(size.formatted())"
        case .toggle(let isOn): isOn ? on(bundle) : off(bundle)
        case .padding(let points, let balanced):
            balanced
                ? "\(points.formatted()) · "
                    + (InspectorReadout.canvas(.balanced, bundle: bundle) ?? "")
                : points.formatted()
        case .points(let points): points.formatted()
        case .shadow(let mode, let depth):
            mode == .off
                ? off(bundle)
                : "\(ShadowModeText.name(mode, bundle: bundle)) · \(depth.formatted())"
        case .otherLines(let mode): OtherLinesText.name(mode, bundle: bundle)
        case .wrap(let columns):
            columns.map { String(localized: "\($0) columns", bundle: bundle) } ?? off(bundle)
        case .terminalPalette(let mode):
            mode == .raw
                ? String(localized: "Raw", bundle: bundle)
                : String(localized: "Theme", bundle: bundle)
        case .terminalCursor(let cursor):
            switch cursor {
            case .hidden: String(localized: "Hidden", bundle: bundle)
            case .block: String(localized: "Block", bundle: bundle)
            case .bar: String(localized: "Bar", bundle: bundle)
            }
        case .background(let background):
            switch background {
            case .gradient(let preset): preset.rawValue
            case .solid(let color): color.hexString
            case .customGradient: String(localized: "Custom", bundle: bundle)
            case .image: String(localized: "Image", bundle: bundle)
            case .transparent: String(localized: "Transparent", bundle: bundle)
            }
        }
    }

    /// "Theme · Nord"; a font already reads as one: "JetBrains Mono 14".
    static func chip(
        _ field: StyleSnapshot.Field, _ value: StyleSnapshot.Value, themes: ThemeNames,
        separator: String = " · ", bundle: Bundle = .main
    ) -> String {
        let text = Self.value(value, themes: themes, bundle: bundle)
        return field == .font ? text : name(field, bundle: bundle) + separator + text
    }

    private static func on(_ bundle: Bundle) -> String {
        String(localized: "recipe.value.on", defaultValue: "On", bundle: bundle)
    }

    private static func off(_ bundle: Bundle) -> String {
        String(localized: "recipe.value.off", defaultValue: "Off", bundle: bundle)
    }
}

/// Plain buttons draw no focus ring, so this one shows Full Keyboard Access where it is.
private struct PlainFocusRing: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focused($isFocused)
            .overlay {
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm, style: .continuous)
                    .inset(by: -2)
                    .stroke(isFocused ? VitrineTokens.Line.focusRing : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
    }
}
