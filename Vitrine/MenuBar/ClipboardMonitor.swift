import AppKit
import Observation

/// What a surface may currently know about the clipboard, following the access rules in
/// ``ClipboardInspector``. Holds measurements; a surface that previews the capture also gets
/// the capture text, under Always Allow and only until it stops watching.
@Observable
final class ClipboardMonitor {
    private(set) var clipboard = ClipboardContent.nothing
    /// The text a capture would render, when the surface keeps it and the text is small enough.
    private(set) var captureText: String?

    private struct InspectedClipboard: Equatable {
        let changeCount: Int
        let access: NSPasteboard.AccessBehavior
        let types: [String]
        let detectsWebURLs: Bool

        var inspection: ClipboardInspector.Inspection {
            guard ClipboardInspector.content(types: types) == .text(nil) else { return .none }
            let inspection = ClipboardInspector.inspection(access: access, types: types)
            return inspection == .detectWebURL && !detectsWebURLs ? .none : inspection
        }
    }

    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let reader: ClipboardReader
    @ObservationIgnored private let watchInterval: Duration
    @ObservationIgnored private let detectsWebURLs: Bool
    @ObservationIgnored private let keepsCaptureText: Bool
    @ObservationIgnored private let accessOverride: NSPasteboard.AccessBehavior?
    @ObservationIgnored private var inspected: InspectedClipboard?
    /// Whether the text was read for the clipboard inspected, even if too large to keep.
    @ObservationIgnored private var didReadCaptureText = false
    /// Counts watching periods, so a read that outlives one never keeps its text.
    @ObservationIgnored private var watchPeriod = 0
    private var inspection: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(
        pasteboard: NSPasteboard = .general, reader: ClipboardReader = .live,
        watchInterval: Duration = .seconds(1), detectsWebURLs: Bool = true,
        keepsCaptureText: Bool = false, access: NSPasteboard.AccessBehavior? = nil
    ) {
        self.pasteboard = pasteboard
        self.reader = reader
        self.watchInterval = watchInterval
        self.detectsWebURLs = detectsWebURLs
        self.keepsCaptureText = keepsCaptureText
        self.accessOverride = access
    }

    /// Whether the clipboard last inspected holds text whose contents may be read.
    var readsContents: Bool { inspected?.inspection == .read }
    /// True while an inspection is in flight, so a surface can wait instead of showing a gap.
    var isInspecting: Bool { inspection != nil }

    /// Updates what the pasteboard's types reveal right away, then inspects any text in the
    /// background. A measurement keeps the previous facts on screen until it arrives.
    func refresh(access: NSPasteboard.AccessBehavior? = nil) {
        // Writers bump the change count when clearing, before adding types, so a refresh
        // between the two steps must not hide what arrives next.
        let source = currentClipboard(access: access)
        guard source != inspected else {
            // A slow read must not leave the previous clipboard's facts on screen.
            if inspection != nil, case .text = clipboard {
                show(.text(nil))
            } else if keepsCaptureText, reader.readKeepingText != nil, !didReadCaptureText,
                source.inspection == .read
            {
                // The text was dropped when the surface stopped watching; read it again.
                startInspection()
            }
            return
        }
        inspected = source
        didReadCaptureText = false
        // The previous clipboard's text must not preview while the new one is read.
        captureText = nil

        let known = ClipboardInspector.content(types: source.types)
        if source.inspection != .read || !clipboardHasFacts { show(known) }
        if source.inspection != .none { startInspection() }
    }

    private func currentClipboard(access: NSPasteboard.AccessBehavior?) -> InspectedClipboard {
        InspectedClipboard(
            changeCount: pasteboard.changeCount,
            access: access ?? accessOverride ?? pasteboard.accessBehavior,
            types: pasteboard.types?.map(\.rawValue) ?? [],
            detectsWebURLs: detectsWebURLs)
    }

    private func show(_ content: ClipboardContent, captureText text: String? = nil) {
        clipboard = content
        captureText = text
    }

    private var clipboardHasFacts: Bool {
        if case .text(.some) = clipboard { return true }
        return false
    }

    /// Runs one inspection at a time. A result for an older clipboard is discarded, and the
    /// latest clipboard is inspected next.
    private func startInspection() {
        guard inspection == nil, let target = inspected else { return }
        let name = pasteboard.name
        let readKeepingText = keepsCaptureText ? reader.readKeepingText : nil
        let period = watchPeriod
        inspection = Task { [weak self, reader] in
            let result: ClipboardContent?
            var text: String?
            if target.inspection == .read, let readKeepingText {
                let reading = await readKeepingText(name, target.changeCount)
                result = reading?.content
                text = reading?.captureText
            } else if target.inspection == .read {
                result = await reader.read(name, target.changeCount)
            } else {
                let isURL = await reader.detectsWebURL(name, target.changeCount)
                result = isURL ? .possibleWebURL : nil
            }
            guard let self else { return }
            inspection = nil
            guard target == inspected else {
                if inspected?.inspection != ClipboardInspector.Inspection.none {
                    startInspection()
                }
                return
            }
            let isCurrent = period == watchPeriod
            show(result ?? .text(nil), captureText: isCurrent ? text : nil)
            didReadCaptureText = isCurrent && target.inspection == .read
            // The surface reopened while this read ran: read for it now, not on the next tick.
            if !isCurrent, readKeepingText != nil, watcher != nil, target.inspection == .read {
                startInspection()
            }
        }
    }

    /// Finishes once every inspection started so far has been applied.
    func inspectionFinished() async {
        while let inspection { await inspection.value }
    }

    /// Follows the change count and types, which read no content, until stopped.
    func startWatching() {
        watcher?.cancel()
        let interval = watchInterval
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval, tolerance: interval / 4)
                guard !Task.isCancelled, let self else { return }
                refresh()
            }
        }
    }

    func stopWatching() {
        watcher?.cancel()
        watcher = nil
        // The capture text lives only while the surface watches; the next refresh reads again.
        captureText = nil
        didReadCaptureText = false
        watchPeriod &+= 1
    }

    /// Picks up after `stopWatching()`. An unchanged clipboard keeps its measurement and is
    /// not read again; a changed one drops it, so the old facts never reappear.
    func resumeWatching(access: NSPasteboard.AccessBehavior? = nil) {
        if currentClipboard(access: access) != inspected { show(.nothing) }
        refresh(access: access)
        startWatching()
    }
}
