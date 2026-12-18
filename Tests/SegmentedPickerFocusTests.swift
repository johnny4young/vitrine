import AppKit
import SwiftUI
import Testing

@testable import Vitrine

/// Drives a real window with AppKit events: a mouse click selects without taking focus from
/// the editor, and the keyboard reaches the control as one stop whose arrows change the value.
@MainActor
@Suite("Segmented picker focus")
struct SegmentedPickerFocusTests {
    @Observable final class Selection { var value = 0 }

    private struct Picker: View {
        @Bindable var selection: Selection
        var body: some View {
            TokenSegmentedPicker(
                options: [
                    (0, Text(verbatim: "A")), (1, Text(verbatim: "B")), (2, Text(verbatim: "C")),
                ],
                selection: $selection.value, fillsWidth: true)
        }
    }

    private struct Harness {
        let window: NSWindow
        let hosting: NSHostingView<Picker>
        let selection: Selection
    }

    private func makeHarness(above: NSView) -> Harness {
        let selection = Selection()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled],
            backing: .buffered, defer: false)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        above.frame = NSRect(x: 0, y: 120, width: 300, height: 60)
        let hosting = NSHostingView(rootView: Picker(selection: selection))
        hosting.frame = NSRect(x: 0, y: 0, width: 300, height: 100)
        container.addSubview(above)
        container.addSubview(hosting)
        window.contentView = container
        window.orderFrontRegardless()
        return Harness(window: window, hosting: hosting, selection: selection)
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(200)) }

    private func click(_ harness: Harness, segment: Int) throws {
        let point = harness.hosting.convert(NSPoint(x: 50 + 100 * segment, y: 50), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            harness.window.sendEvent(
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: harness.window.windowNumber, context: nil, eventNumber: 0,
                        clickCount: 1, pressure: 1)))
        }
    }

    private func pressArrow(_ window: NSWindow, functionKey: Int, keyCode: UInt16) throws {
        let arrow = String(UnicodeScalar(functionKey)!)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(
                try #require(
                    NSEvent.keyEvent(
                        with: type, location: .zero, modifierFlags: [.numericPad, .function],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, characters: arrow,
                        charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: keyCode)))
        }
    }

    private func pressRightArrow(_ window: NSWindow) throws {
        try pressArrow(window, functionKey: NSRightArrowFunctionKey, keyCode: 124)
    }

    private func pressLeftArrow(_ window: NSWindow) throws {
        try pressArrow(window, functionKey: NSLeftArrowFunctionKey, keyCode: 123)
    }

    @Test func mouseSelectionKeepsTheEditorsKeyboardFocus() async throws {
        let editor = NSTextView()
        let harness = makeHarness(above: editor)
        defer { harness.window.orderOut(nil) }
        #expect(harness.window.makeFirstResponder(editor))
        try await settle()

        try click(harness, segment: 0)
        try await settle()
        #expect(harness.window.firstResponder === editor, "clicking the selected segment")

        try click(harness, segment: 1)
        try await settle()
        #expect(harness.selection.value == 1)
        #expect(harness.window.firstResponder === editor, "clicking another segment")
    }

    @Test func keyboardReachesTheControlAsOneStopFollowingTheSystemSetting() async throws {
        let before = NSButton(title: "Before", target: nil, action: nil)
        let harness = makeHarness(above: before)
        defer { harness.window.orderOut(nil) }
        #expect(harness.window.makeFirstResponder(before))
        try await settle()

        harness.window.selectNextKeyView(nil)
        try await settle()
        guard NSApp.isFullKeyboardAccessEnabled else {
            // Like native controls, it joins the key loop only with keyboard navigation on.
            #expect(harness.window.firstResponder === before)
            return
        }
        #expect(harness.window.firstResponder !== before)

        try pressRightArrow(harness.window)
        try await settle()
        try pressRightArrow(harness.window)
        try await settle()
        #expect(harness.selection.value == 2, "arrows keep focus between moves")
        try pressRightArrow(harness.window)
        try await settle()
        #expect(harness.selection.value == 2, "arrows stop at the last segment")

        harness.window.selectNextKeyView(nil)
        try await settle()
        #expect(harness.window.firstResponder === before, "one key-view stop for the whole control")
    }

    @Test func arrowsAndDisabledStateRespectSplitPickers() async throws {
        let selection = Selection()
        selection.value = -1  // Mirrors a split second row whose active option lives in row 1.
        let before = NSButton(title: "Before", target: nil, action: nil)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 260), styleMask: [.titled],
            backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 260))
        before.frame = NSRect(x: 0, y: 180, width: 300, height: 50)
        let enabledHost = NSHostingView(rootView: Picker(selection: selection))
        enabledHost.frame = NSRect(x: 0, y: 90, width: 300, height: 80)
        let disabledHost = NSHostingView(rootView: Picker(selection: selection).disabled(true))
        disabledHost.frame = NSRect(x: 0, y: 0, width: 300, height: 80)
        container.addSubview(before)
        container.addSubview(enabledHost)
        container.addSubview(disabledHost)
        window.contentView = container
        container.layoutSubtreeIfNeeded()
        window.orderFrontRegardless()

        #expect(window.makeFirstResponder(before))
        try await settle()
        window.selectNextKeyView(nil)
        try await settle()
        guard NSApp.isFullKeyboardAccessEnabled else {
            #expect(window.firstResponder === before)
            return
        }
        #expect(window.firstResponder !== before)

        // Pressing Right Arrow on a split row with an external selection enters at index 0.
        try pressRightArrow(window)
        try await settle()
        #expect(selection.value == 0)

        try pressRightArrow(window)
        try await settle()
        #expect(selection.value == 1)

        // Pressing Left Arrow from an external selection enters at the trailing option (index 2).
        selection.value = -1
        try await settle()
        try pressLeftArrow(window)
        try await settle()
        #expect(selection.value == 2)

        // Disabled pickers must not join the key loop.
        window.selectNextKeyView(nil)
        try await settle()
        #expect(window.firstResponder === before)
    }
}
