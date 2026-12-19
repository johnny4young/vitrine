import SwiftUI
import VitrineDomain
import VitrineRendering

/// Inspector sections that canvas mode opens on their own, in a popover.
enum InspectorPane: String, CaseIterable, Identifiable {
    case theme, frame, typography, background, canvas

    var id: String { rawValue }

    /// The dock's buttons. Language and destination stay in the toolbar and the stage
    /// caption, which canvas mode keeps; an image swaps theme and type for its frame.
    static func dockPanes(usesImageContent: Bool) -> [InspectorPane] {
        usesImageContent
            ? [.frame, .background, .canvas] : [.theme, .typography, .background, .canvas]
    }

    var dockTitle: String {
        switch self {
        case .theme: String(localized: "Theme")
        case .frame: String(localized: "Frame")
        case .typography: String(localized: "Typography")
        case .background: String(localized: "Background")
        case .canvas: String(localized: "Padding")
        }
    }

    func dockValue(in style: SnapshotConfig) -> String {
        switch self {
        case .theme: style.theme.displayName
        case .frame: Self.frameName(style.imageFrame)
        case .typography:
            InspectorReadout.typography(fontName: style.fontName, fontSize: style.fontSize)
        case .background: style.background.localizedName()
        case .canvas: "\(Int(style.padding.rounded()))"
        }
    }

    private static func frameName(_ frame: ImageFrame) -> String {
        switch frame {
        case .none: String(localized: "None")
        case .macOSWindow: String(localized: "Window")
        case .browser: String(localized: "Browser")
        case .macBook: String(localized: "MacBook")
        case .iPhone: String(localized: "iPhone")
        }
    }
}

/// Canvas mode's dock: the current value of the controls that change most images, each
/// opening the inspector's own section in a popover.
struct CanvasDock: View {
    let settings: AppSettings
    let themes: CustomThemeStore
    let presets: PresetStore
    let entitlements: Entitlements
    let legibility: LegibilityModel
    let presetThumbnails: PresetThumbnailModel
    var stageRegions: StageRegionModel? = nil
    let magicBackground: MagicBackgroundModel
    let presentFramePaywall: () -> Void

    @Environment(\.surfaceAppearance) private var surfaceAppearance
    @State private var openPane: InspectorPane?
    @State private var lastClose: DockPopoverClose?

    var body: some View {
        let style = settings.style
        HStack(spacing: VitrineTokens.Spacing.xxs) {
            ForEach(InspectorPane.dockPanes(usesImageContent: style.usesImageContent)) { pane in
                CanvasDockButton(
                    title: pane.dockTitle, value: pane.dockValue(in: style),
                    identifier: "canvas-dock-\(pane.rawValue)"
                ) {
                    openPane = DockPopoverClose.pane(
                        afterPressing: pane, open: openPane, lastClose: lastClose,
                        now: ProcessInfo.processInfo.systemUptime)
                }
                .background {
                    DockPopoverAnchor(
                        isPresented: openPane == pane,
                        surfaceAppearance: surfaceAppearance
                    ) {
                        lastClose = DockPopoverClose(
                            pane: pane, uptime: ProcessInfo.processInfo.systemUptime)
                        if openPane == pane { openPane = nil }
                    } content: { undoManager in
                        EditorInspectorView(
                            settings: settings, themes: themes, presets: presets,
                            entitlements: entitlements, legibility: legibility,
                            presetThumbnails: presetThumbnails, magicBackground: magicBackground,
                            pane: pane,
                            presentFramePaywall: {
                                openPane = nil
                                presentFramePaywall()
                            },
                            windowUndoManager: undoManager)
                    }
                }
            }
        }
        .padding(5)
        .chromeSurface(.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                // It lies over the buttons, and its shape took their clicks.
                .allowsHitTesting(false)
        }
        // Four capped values and the longest Spanish titles stay under 840 pt, inside the
        // stage of the narrowest (940 pt) window.
        .fixedSize()
        .padding(.bottom, VitrineTokens.Spacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas dock")
        .accessibilityIdentifier("canvas-dock")
        // The swapped panes' popover closes with its button; it must not reopen on return.
        .onChange(of: style.usesImageContent) { openPane = nil }
        .onChange(of: stageRegions?.reveal) { _, reveal in
            guard case .pane(let pane) = reveal?.target else { return }
            openPane = DockPopoverClose.pane(
                afterStageReveal: pane, open: openPane, lastClose: lastClose,
                now: ProcessInfo.processInfo.systemUptime)
        }
        #if DEBUG
            .task {
                let arguments = ProcessInfo.processInfo.arguments
                if let flag = arguments.firstIndex(of: "--open-canvas-pane"),
                    arguments.indices.contains(flag + 1)
                {
                    openPane = InspectorPane(rawValue: arguments[flag + 1])
                }
            }
        #endif
    }
}

/// When a dock popover last closed. A click on its own button closes it on mouse down,
/// before the button's action runs, so that action must not reopen it.
struct DockPopoverClose: Equatable {
    let pane: InspectorPane
    let uptime: TimeInterval

    static func pane(
        afterPressing pane: InspectorPane, open: InspectorPane?, lastClose: DockPopoverClose?,
        now: TimeInterval
    ) -> InspectorPane? {
        if open == pane { return nil }
        if let lastClose, lastClose.pane == pane, now - lastClose.uptime < 0.5 { return nil }
        return pane
    }

    /// A stage click that just closed any popover only closes it, as a click elsewhere would.
    static func pane(
        afterStageReveal pane: InspectorPane, open: InspectorPane?, lastClose: DockPopoverClose?,
        now: TimeInterval
    ) -> InspectorPane? {
        if let lastClose, now - lastClose.uptime < 0.5 { return open }
        return pane
    }
}

/// An AppKit popover, because SwiftUI's is transient and closed whenever its color well,
/// open panel or paywall took focus. Semitransient closes only for clicks in the editor
/// window, Escape, or an explicit close.
private struct DockPopoverAnchor<Content: View>: NSViewRepresentable {
    let isPresented: Bool
    let surfaceAppearance: SurfaceAppearance
    let onClose: () -> Void
    @ViewBuilder let content: (UndoManager?) -> Content

    func makeCoordinator() -> DockPopoverCoordinator { DockPopoverCoordinator() }

    func makeNSView(context: Context) -> NSView { DockPopoverAnchorView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onClose = onClose
        coordinator.isPresented = isPresented
        coordinator.surfaceAppearance = surfaceAppearance
        guard isPresented else { return coordinator.close() }
        if coordinator.popover != nil {
            if coordinator.lastSurfaceAppearance != surfaceAppearance,
                let window = view.window
            {
                coordinator.hosting?.rootView = makeRootView(
                    undoManager: window.undoManager,
                    coordinator: coordinator,
                    surfaceAppearance: surfaceAppearance)
                coordinator.lastSurfaceAppearance = surfaceAppearance
            }
            return
        }
        // On the next turn, once the anchor is laid out in its window.
        Task { [weak view] in
            guard let view, let window = view.window, coordinator.isPresented,
                coordinator.popover == nil
            else { return }
            let currentAppearance = coordinator.surfaceAppearance
            let hosting = NSHostingController(
                rootView: makeRootView(
                    undoManager: window.undoManager,
                    coordinator: coordinator,
                    surfaceAppearance: currentAppearance))
            hosting.sizingOptions = .preferredContentSize
            let popover = NSPopover()
            popover.behavior = .semitransient
            popover.contentViewController = hosting
            popover.delegate = coordinator
            coordinator.popover = popover
            coordinator.hosting = hosting
            coordinator.lastSurfaceAppearance = currentAppearance
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
            // Keyboard focus follows, so Tab reaches the section and Escape closes it.
            hosting.view.window?.makeKey()
        }
    }

    private func makeRootView(
        undoManager: UndoManager?,
        coordinator: DockPopoverCoordinator,
        surfaceAppearance: SurfaceAppearance
    ) -> AnyView {
        AnyView(
            content(undoManager)
                .environment(\.surfaceAppearance, surfaceAppearance)
                .onExitCommand { [weak coordinator] in coordinator?.close() })
    }

    static func dismantleNSView(_ view: NSView, coordinator: DockPopoverCoordinator) {
        coordinator.onClose = nil
        coordinator.isPresented = false
        coordinator.close()
        coordinator.clearReferences()
    }
}

/// Never the hit view, so a click reaches the button in front of it.
/// Kept non-generic outside `DockPopoverAnchor`: Xcode 26.6's Swift 6.3 optimizer crashes
/// in `EarlyPerfInliner` on generic `@MainActor` class destructors when targeting macOS 15.
private final class DockPopoverAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Owns the dock's open popover until AppKit reports it closed, so a re-render during the
/// close animation cannot orphan it and a late close from a replaced popover is ignored.
final class DockPopoverCoordinator: NSObject, NSPopoverDelegate {
    var popover: NSPopover?
    var hosting: NSHostingController<AnyView>?
    var surfaceAppearance: SurfaceAppearance = .fallback
    var lastSurfaceAppearance: SurfaceAppearance?
    var onClose: (() -> Void)?
    var isPresented = false

    func close() { popover?.close() }

    func clearReferences() {
        popover = nil
        hosting = nil
        lastSurfaceAppearance = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        clearReferences()
        onClose?()
    }
}

private struct CanvasDockButton: View {
    let title: String
    let value: String
    let identifier: String
    let action: () -> Void

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: 10, weight: .bold))
                    .textCase(.uppercase)
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .fixedSize()
                Text(verbatim: value)
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .monospacedDigit()
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 120)
                Image(systemName: "chevron.up")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isHovered ? VitrineTokens.Chrome.toolHoverFill : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isFocused ? VitrineTokens.Line.focusRing : .clear,
                        lineWidth: Brand.Stroke.focus)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .help(Text(verbatim: value))
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityIdentifier(identifier)
    }
}

/// Enters and leaves canvas mode from the stage's corner, so the stage keeps one route
/// that does not need the keyboard.
struct CanvasModeButton: View {
    let isCanvasMode: Bool
    let toggle: () -> Void

    var body: some View {
        let title =
            isCanvasMode
            ? String(localized: "Exit Canvas Mode") : String(localized: "Enter Canvas Mode")
        GlassIconButton(
            systemImage: isCanvasMode
                ? "arrow.down.right.and.arrow.up.left"
                : VitrineCommand.toggleCanvasMode.systemImageName,
            action: toggle
        )
        .chromeSurface(.raised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .help(Text(verbatim: "\(title) (⇧⌘F)"))
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityIdentifier("canvas-mode-button")
        .markToolbarAvoids()
        .padding(VitrineTokens.Spacing.sm)
    }
}
