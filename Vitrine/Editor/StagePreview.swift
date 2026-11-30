import SwiftUI
import VitrineDomain
import VitrineRendering

/// A look the stage shows while the pointer rests on a preset or theme tile.
struct StagePreviewLook: Equatable {
    enum Change: Equatable {
        case preset(StylePreset, theme: Theme)
        case theme(Theme)
    }

    let change: Change
    /// The name of the look that leaving the tile keeps, when it has one.
    let keeping: String?

    /// Resolves the theme as a click on the tile does.
    init(preset: StylePreset, themes: CustomThemeStore, keeping: String?) {
        self.init(
            change: .preset(preset, theme: themes.theme(withID: preset.style.themeID)),
            keeping: keeping)
    }

    init(change: Change, keeping: String?) {
        self.change = change
        self.keeping = keeping
    }

    /// The tile it came from, so leaving one tile never ends another's preview.
    var id: String {
        switch change {
        case .preset(let preset, _): "preset:\(preset.id)"
        case .theme(let theme): "theme:\(theme.id)"
        }
    }

    var name: String {
        switch change {
        case .preset(let preset, _): preset.name
        case .theme(let theme): theme.displayName
        }
    }

    /// Exactly what a click on the tile would apply.
    func applied(to config: SnapshotConfig) -> SnapshotConfig {
        var config = config
        switch change {
        case .preset(let preset, let theme): preset.style.apply(to: &config) { _ in theme }
        case .theme(let theme): config.theme = theme
        }
        return config
    }

    func changes(_ config: SnapshotConfig) -> Bool { applied(to: config) != config }
}

/// The look this window's stage previews. View state only: it never reaches the document,
/// undo, recents, exports or share links.
@Observable
final class StagePreviewModel {
    private(set) var look: StagePreviewLook?
    /// Counts changes of `look`, so the stage cross-fades into a preview and back out.
    private(set) var generation = 0

    @ObservationIgnored private var target: StagePreviewLook?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private let settle: Duration

    /// `settle` lets a pointer sweep across a row without previewing every tile it crosses.
    init(settle: Duration = .milliseconds(120)) {
        self.settle = settle
    }

    /// The pointer entered a tile, or left every tile with `nil`. Waits for it to rest.
    func hover(_ look: StagePreviewLook?) {
        target = look
        pending?.cancel()
        pending = Task { [weak self, settle] in
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled else { return }
            self?.commit(look)
        }
    }

    func pointer(_ look: StagePreviewLook, isInside: Bool) {
        isInside ? hover(look) : leave(look.id)
    }

    /// A tile entered within the settle window takes over instead of the stage snapping back.
    func leave(_ id: String) {
        guard target?.id == id else { return }
        hover(nil)
    }

    /// Shows `look`, or ends the preview, at once.
    func present(_ look: StagePreviewLook?) {
        pending?.cancel()
        target = look
        commit(look)
    }

    /// Waits for a scheduled change to land.
    func settled() async { await pending?.value }

    private func commit(_ next: StagePreviewLook?) {
        guard look != next else { return }
        look = next
        generation += 1
    }
}

extension View {
    /// Previews `look` on this editor window's stage while the pointer rests here.
    func previewsOnStage(_ look: @escaping () -> StagePreviewLook) -> some View {
        modifier(StagePreviewHover(look: look))
    }
}

private struct StagePreviewHover: ViewModifier {
    let look: () -> StagePreviewLook
    @Environment(StagePreviewModel.self) private var stagePreview: StagePreviewModel?

    func body(content: Content) -> some View {
        content
            .onHover { stagePreview?.pointer(look(), isInside: $0) }
            .onDisappear { stagePreview?.leave(look().id) }
    }
}

/// Ends the preview when the window goes inactive, which sends no hover exit. Childless, so
/// a focus change does not re-evaluate the editor.
struct StagePreviewInactiveWatcher: View {
    let model: StagePreviewModel
    @Environment(\.controlActiveState) private var state

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: state) { _, state in
                if state == .inactive { model.present(nil) }
            }
            .accessibilityHidden(true)
    }
}

enum StagePreviewText {
    static func chip(_ look: StagePreviewLook, bundle: Bundle = .main) -> String {
        String(
            localized: "Previewing \(look.name)", bundle: bundle,
            comment: "Stage chip over a hovered preset or theme.")
    }

    static func hint(_ look: StagePreviewLook, bundle: Bundle = .main) -> String {
        guard let keeping = look.keeping else {
            return String(
                localized: "click to apply · move away to keep the current look", bundle: bundle,
                comment: "Stage hint while a preset is previewed and no preset is applied.")
        }
        return String(
            localized: "click to apply · move away to keep \(keeping)", bundle: bundle,
            comment: "Stage hint while a preset or theme is previewed; names the look that stays.")
    }
}

/// "Previewing Sunset" over the card's top-left corner and the hint over its top-right,
/// where the width measure sits otherwise. Stage chrome: never part of an export.
struct StagePreviewBanner: View {
    let look: StagePreviewLook
    let geometry: PreviewCardGeometry
    let stageSize: CGSize

    var body: some View {
        if let card = StageLayout.cardFrame(card: geometry.size, in: stageSize) {
            // Spans the card, or more when the hint needs it.
            ViewThatFits(in: .horizontal) {
                row(spanning: card.width) {
                    chip
                    Spacer(minLength: VitrineTokens.Spacing.md)
                    hint
                }
                row(spanning: card.width) {
                    chip
                    Spacer(minLength: 0)
                }
            }
            .frame(width: max(stageSize.width - 32, 0))
            .position(StageMeasureLayout.labelCenters(around: card).width)
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("editor-stage-preview")
        }
    }

    private func row(
        spanning width: CGFloat, @ViewBuilder content: () -> some View
    )
        -> some View
    {
        HStack(spacing: 0, content: content).frame(minWidth: width).fixedSize()
    }

    private var chip: some View {
        Label {
            Text(verbatim: StagePreviewText.chip(look))
        } icon: {
            Image(systemName: "eye")
        }
        .labelStyle(.titleAndIcon)
        .font(.system(size: VitrineTokens.FontSize.subhead, weight: .medium))
        .foregroundStyle(VitrineTokens.Chrome.selectedLabel)
        .lineLimit(1)
        .fixedSize()
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .background(
            VitrineTokens.Chrome.selectionInk,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var hint: some View {
        Text(verbatim: StagePreviewText.hint(look))
            .font(.system(size: VitrineTokens.FontSize.caption))
            .foregroundStyle(VitrineTokens.Text.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}
