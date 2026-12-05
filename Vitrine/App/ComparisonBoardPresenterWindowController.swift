import AppKit
import SwiftUI

/// Owns the single presenter window that steps through a comparison board's scenes.
final class ComparisonBoardPresenterWindowController: NSObject, NSWindowDelegate {
    static let shared = ComparisonBoardPresenterWindowController()
    static let windowIdentifier = "comparison-presenter-window"

    private var window: NSWindow?

    func show(slides: [ComparisonBoardPresenter.Slide]) {
        guard !slides.isEmpty else { return }
        window?.close()
        let hosting = NSHostingController(
            rootView: ComparisonBoardPresenterView(
                presenter: ComparisonBoardPresenter(slides: slides)))
        // The default sizing options re-measure the whole view on every clock tick.
        hosting.sizingOptions = []
        let window = PresenterWindow(contentViewController: hosting)
        window.title = String(localized: "Presenter")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMinSize = NSSize(width: 720, height: 360)
        window.setContentSize(NSSize(width: 1080, height: 440))
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.setAccessibilityIdentifier(Self.windowIdentifier)
        window.delegate = self
        WindowPlacement.placeNew(window)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        AppActivation.bringForward()
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === window else { return }
        window = nil
    }

    /// Escape leaves full screen first, then closes, whichever control has focus.
    private final class PresenterWindow: NSWindow {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.isPlainEscape {
                cancelOperation(nil)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }

        override func cancelOperation(_ sender: Any?) {
            if styleMask.contains(.fullScreen) {
                toggleFullScreen(nil)
            } else {
                performClose(nil)
            }
        }
    }
}
