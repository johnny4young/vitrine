import AppKit
import KeyboardShortcuts
import Observation
import VitrineDomain

/// Panel state that SwiftUI cannot observe on its own. The popover is reused, so the
/// status-item controller refreshes it every time the panel opens.
@Observable
final class MenuBarPanelState {
    /// The recorded global shortcut as glyphs, or `nil` when none is set.
    private(set) var hotkeyGlyphs: String?
    /// What the global shortcut does, read aloud with the glyphs.
    private(set) var hotkeyPurpose = MenuBarPanelState.hotkeyPurpose(for: .fallback)
    /// What the capture button would pick up.
    var clipboard: ClipboardContent { clipboardMonitor.clipboard }
    /// The text the capture button would render, for the preview. Kept only while the panel
    /// is open and the clipboard may be read.
    var captureText: String? { clipboardMonitor.captureText }
    var isInspectingClipboard: Bool { clipboardMonitor.isInspecting }
    /// Decided when the panel opens, because AppKit sizes the popover only then.
    private(set) var showsClipboardPreview = false

    @ObservationIgnored private let clipboardMonitor: ClipboardMonitor

    init(
        pasteboard: NSPasteboard = .general, reader: ClipboardReader = .live,
        watchInterval: Duration = .seconds(1), access: NSPasteboard.AccessBehavior? = nil
    ) {
        clipboardMonitor = ClipboardMonitor(
            pasteboard: pasteboard, reader: reader, watchInterval: watchInterval,
            keepsCaptureText: true, access: access)
    }

    /// The panel's state for this launch. In Debug, `--demo-clipboard` reads a private
    /// pasteboard as under Always Allow, so screenshots never read the user's clipboard.
    static func forLaunch(
        arguments: [String] = ProcessInfo.processInfo.arguments
    )
        -> MenuBarPanelState
    {
        #if DEBUG
            if arguments.contains("--demo-clipboard") {
                return MenuBarPanelState(pasteboard: demoPasteboard, access: .alwaysAllow)
            }
        #endif
        return MenuBarPanelState()
    }

    #if DEBUG
        static let demoPasteboard = NSPasteboard(
            name: NSPasteboard.Name("com.johnny4young.vitrine.demo-clipboard"))
    #endif

    func refresh(
        hotkeyAction: HotkeyAction,
        shortcut: KeyboardShortcuts.Shortcut? = KeyboardShortcuts.getShortcut(for: .quickCapture)
    ) {
        hotkeyGlyphs = shortcut?.description
        hotkeyPurpose = Self.hotkeyPurpose(for: hotkeyAction)
    }

    /// Called as the panel opens: the preview shows only when the clipboard holds text that
    /// may be read without asking, which is Always Allow.
    func refreshClipboard(access: NSPasteboard.AccessBehavior? = nil) {
        clipboardMonitor.refresh(access: access)
        showsClipboardPreview = clipboardMonitor.readsContents
    }

    /// Finishes once every inspection started so far has been applied.
    func clipboardInspectionFinished() async {
        await clipboardMonitor.inspectionFinished()
    }

    /// The panel stays open after its own Copy actions, so it follows the clipboard for as
    /// long as it is on screen.
    func startWatchingClipboard() {
        clipboardMonitor.startWatching()
    }

    func stopWatchingClipboard() {
        clipboardMonitor.stopWatching()
    }

    static func hotkeyPurpose(for action: HotkeyAction) -> String {
        switch action {
        case .quickCapture: String(localized: "Capture hotkey")
        case .openEditor: String(localized: "Editor hotkey")
        }
    }
}
