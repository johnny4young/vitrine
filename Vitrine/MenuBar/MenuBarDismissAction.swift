import AppKit

/// Closes the menu-bar panel from inside its SwiftUI content.
///
/// The panel used to be a SwiftUI `MenuBarExtra(.window)` scene, so its rows closed it
/// through `@Environment(\.dismiss)`. It is now an AppKit `NSPopover` owned by
/// `StatusItemController` (see that type for why the SwiftUI scene had to go), and
/// `\.dismiss` only dismisses presentations SwiftUI itself made. Injecting the close
/// action keeps the content's call sites written the same way — `dismiss()` — while the
/// popover, not SwiftUI, decides what closing means.
///
/// The default action does nothing, so a preview or a test can build the panel without
/// a popover behind it.
struct MenuBarDismissAction {
    private let perform: () -> Void
    private let performDeferred: (@escaping (NSRunningApplication?) -> Void) -> Task<Void, Never>

    init(_ perform: @escaping () -> Void = {}) {
        self.perform = perform
        self.performDeferred = { operation in
            perform()
            return Task {
                await Task.yield()
                operation(nil)
            }
        }
    }

    init(
        dismiss: @escaping () -> Void,
        dismissAndRun: @escaping (@escaping (NSRunningApplication?) -> Void) -> Task<Void, Never>
    ) {
        self.perform = dismiss
        self.performDeferred = dismissAndRun
    }

    /// Called as `dismiss()`, mirroring SwiftUI's own `DismissAction`.
    func callAsFunction() {
        perform()
    }

    /// Closes the panel, then runs `operation` on a later turn. A modal alert opened by
    /// the operation would otherwise run under the panel's Escape monitor.
    @discardableResult
    func thenRun(_ operation: @escaping () -> Void) -> Task<Void, Never> {
        performDeferred { _ in operation() }
    }

    /// Closes the panel, hands the pre-popover frontmost app to `operation`, and defers
    /// focus restoration until after `operation` completes.
    @discardableResult
    func thenRunWithPreviousApp(
        _ operation: @escaping (NSRunningApplication?) -> Void
    ) -> Task<Void, Never> {
        performDeferred(operation)
    }

    /// Runs `operation` at once with the panel still open, unless it `asks` a question: a
    /// prompt would open under the panel, so then the panel closes first.
    func thenRunWithPreviousApp(
        ifAsking asks: Bool, _ operation: @escaping (NSRunningApplication?) -> Void
    ) {
        if asks { thenRunWithPreviousApp(operation) } else { operation(nil) }
    }
}
