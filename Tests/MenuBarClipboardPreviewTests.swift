import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

@MainActor
@Suite("Menu-bar clipboard preview")
struct MenuBarClipboardPreviewTests {
    private func pasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("ClipboardPreview-\(UUID().uuidString)"))
        pasteboard.clearContents()
        return pasteboard
    }

    private static let code = "func greet() {\n    print(\"Hello\")\n}\n"

    // MARK: - Panel state

    @Test func captureTextIsKeptOnlyUnderAlwaysAllow() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(Self.code, forType: .string)
        let state = MenuBarPanelState(pasteboard: pasteboard)

        state.refreshClipboard(access: .ask)
        await state.clipboardInspectionFinished()
        #expect(state.captureText == nil)
        #expect(!state.showsClipboardPreview)

        state.refreshClipboard(access: .alwaysAllow)
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)
        #expect(state.showsClipboardPreview)
    }

    @Test func closingThePanelDropsTheTextAndReopeningReadsItAgain() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(Self.code, forType: .string)
        let state = MenuBarPanelState(pasteboard: pasteboard, access: .alwaysAllow)

        state.refreshClipboard()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)

        state.stopWatchingClipboard()
        #expect(state.captureText == nil)

        state.refreshClipboard()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)
    }

    @Test func aReadThatOutlivesThePanelKeepsNoText() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(Self.code, forType: .string)
        let gate = ReadGate()
        let facts = ClipboardContent.text(ClipboardTextFacts(language: .swift, lineCount: 3))
        let code = Self.code
        let reader = ClipboardReader(
            read: { _, _ in nil }, detectsWebURL: { _, _ in false },
            readKeepingText: { _, _ in
                await gate.wait()
                return ClipboardReading(content: facts, captureText: code)
            })
        let state = MenuBarPanelState(pasteboard: pasteboard, reader: reader, access: .alwaysAllow)

        state.refreshClipboard()
        state.stopWatchingClipboard()
        await gate.open()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == nil)

        state.refreshClipboard()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)
    }

    /// Reads the pasteboard as the live reader does, holding every read after the first.
    private func reader(gate: ReadGate) -> ClipboardReader {
        let reads = ReadCounter()
        return ClipboardReader(
            read: { _, _ in nil }, detectsWebURL: { _, _ in false },
            readKeepingText: { name, _ in
                if await reads.next() > 1 { await gate.wait() }
                let text = QuickCapture.readClipboardText(from: NSPasteboard(name: name))
                let facts = text.flatMap { ClipboardInspector.facts(of: $0) }
                return ClipboardReading(content: .text(facts), captureText: text)
            })
    }

    @Test func reopeningDuringAReadReadsAgainWithoutWaitingForATick() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(Self.code, forType: .string)
        let gate = ReadGate()
        let state = MenuBarPanelState(
            pasteboard: pasteboard, reader: reader(gate: gate), watchInterval: .seconds(3600),
            access: .alwaysAllow)
        state.refreshClipboard()
        await state.clipboardInspectionFinished()
        state.stopWatchingClipboard()

        state.refreshClipboard()
        state.stopWatchingClipboard()
        state.refreshClipboard()
        state.startWatchingClipboard()
        defer { state.stopWatchingClipboard() }
        await gate.open()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)
    }

    @Test func aNewClipboardDoesNotPreviewTheOldTextWhileItIsRead() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString(Self.code, forType: .string)
        let gate = ReadGate()
        let state = MenuBarPanelState(
            pasteboard: pasteboard, reader: reader(gate: gate), access: .alwaysAllow)
        state.refreshClipboard()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == Self.code)

        pasteboard.clearContents()
        pasteboard.setString("let other = 2\n", forType: .string)
        state.refreshClipboard()
        #expect(state.captureText == nil)
        await gate.open()
        await state.clipboardInspectionFinished()
        #expect(state.captureText == "let other = 2\n")
    }

    @Test func previewIsDecidedWhenThePanelOpens() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        let state = MenuBarPanelState(pasteboard: pasteboard, access: .alwaysAllow)

        state.refreshClipboard()
        #expect(!state.showsClipboardPreview, "An image opens the editor; no box is reserved")

        state.refreshClipboard(access: .ask)
        #expect(!state.showsClipboardPreview)

        pasteboard.clearContents()
        pasteboard.setString(Self.code, forType: .string)
        state.refreshClipboard()
        #expect(state.showsClipboardPreview)
        await state.clipboardInspectionFinished()
    }

    private func read(
        _ pasteboard: NSPasteboard, changeCount: Int? = nil
    ) async
        -> ClipboardReading?
    {
        await ClipboardInspector.read(
            from: pasteboard.name, expecting: changeCount ?? pasteboard.changeCount,
            keepingText: true)
    }

    @Test func largeOrMarkedTextIsNotReadForThePreview() async {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        let large = String(repeating: "x", count: ClipboardInspector.maximumPreviewBytes + 1)
        pasteboard.setString(large, forType: .string)
        let oversized = await read(pasteboard)
        #expect(oversized?.captureText == nil)
        #expect(oversized?.content != nil, "The measurement still runs")

        pasteboard.clearContents()
        pasteboard.setString(Self.code, forType: .string)
        pasteboard.setData(Data(), forType: ClipboardWriter.concealedType)
        #expect(await read(pasteboard) == nil)

        pasteboard.clearContents()
        pasteboard.setString(Self.code, forType: .string)
        #expect(
            await read(pasteboard, changeCount: pasteboard.changeCount - 1) == nil,
            "A clipboard that moved on is not read")
        #expect(await read(pasteboard)?.captureText == Self.code)
    }

    @Test func terminalRTFBecomesTheSameANSITextTheCaptureReads() async throws {
        let pasteboard = pasteboard()
        defer { pasteboard.releaseGlobally() }
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let styled = NSMutableAttributedString(
            string: "ok", attributes: [.font: font, .foregroundColor: NSColor.systemGreen])
        styled.append(
            NSAttributedString(
                string: " failed\n",
                attributes: [.font: font, .foregroundColor: NSColor.systemRed]))
        let rtf = try #require(
            styled.rtf(
                from: NSRange(location: 0, length: styled.length),
                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]))
        pasteboard.setString(styled.string, forType: .string)
        pasteboard.setData(rtf, forType: .rtf)
        pasteboard.setString(
            "com.apple.Terminal", forType: NSPasteboard.PasteboardType("org.nspasteboard.source"))

        let text = try #require(await read(pasteboard)?.captureText)
        #expect(ANSIParser.containsANSI(text))
        #expect(text == QuickCapture.readClipboardText(from: pasteboard))
    }

    // MARK: - Subject

    @Test func subjectRendersTextAndNamesWhatOpensElsewhere() {
        let facts = ClipboardTextFacts(language: .swift, lineCount: 3)
        func subject(
            _ content: ClipboardContent, text: String? = nil, inspecting: Bool = false,
            capturesURLs: Bool = true
        ) -> MenuBarClipboardPreview.Subject {
            MenuBarClipboardPreview.subject(
                content: content, captureText: text, isInspecting: inspecting,
                capturesURLs: capturesURLs)
        }
        #expect(subject(.text(facts), text: Self.code) == .render(Self.code))
        #expect(subject(.text(nil), inspecting: true) == .waiting)
        #expect(subject(.text(facts), inspecting: true) == .waiting)
        #expect(subject(.text(facts)) == .symbol("doc.text"))
        #expect(subject(.image) == .symbol("photo"))
        #expect(subject(.nothing) == .symbol("clipboard"))

        var url = facts
        url.isURL = true
        #expect(subject(.text(url), text: "https://example.com") == .symbol("globe"))
        #expect(
            subject(.text(url), text: "https://example.com", capturesURLs: false)
                == .render("https://example.com"))

        var blocks = facts
        blocks.blockCount = 2
        #expect(subject(.text(blocks), text: Self.code) == .symbol("macwindow"))
    }

    // MARK: - Render

    private func request(
        _ text: String = MenuBarClipboardPreviewTests.code, fixedSize: CGSize? = nil,
        watermark: Watermark? = nil, capturesURLs: Bool = true
    ) -> MenuBarClipboardPreview.Request {
        var style = SnapshotConfig()
        style.theme = .dracula
        style.watermark = watermark
        return MenuBarClipboardPreview.Request(
            text: text, style: style, fixedSize: fixedSize, capturesURLs: capturesURLs,
            pixels: CGSize(width: 560, height: 236))
    }

    @Test func documentFollowsTheCaptureInterpretation() throws {
        let fenced = "```swift\n\(Self.code)```"
        let document = try #require(MenuBarClipboardPreview.document(for: request(fenced)))
        guard
            case .content(let expected, _) = QuickCapture.interpret(
                fenced, style: request().style, capturesURLs: true)
        else {
            Issue.record("The capture interprets the fence as content")
            return
        }
        #expect(document.code == expected.code)
        #expect(document.language == .swift)
        #expect(document.theme == .dracula)

        #expect(MenuBarClipboardPreview.document(for: request("https://example.com")) == nil)
        #expect(
            MenuBarClipboardPreview.document(
                for: request("https://example.com", capturesURLs: false)) != nil)
        let twoBlocks = "```swift\nlet a = 1\n```\n\n```swift\nlet b = 2\n```"
        #expect(MenuBarClipboardPreview.document(for: request(twoBlocks)) == nil)
        #expect(MenuBarClipboardPreview.document(for: request("   \n")) == nil)
    }

    @Test func documentCarriesTheExportWatermark() throws {
        let watermark = Watermark(text: "vitrine.app")
        let document = try #require(
            MenuBarClipboardPreview.document(for: request(watermark: watermark)))
        #expect(document.watermark == watermark)
    }

    @Test func renderFitsTheCaptureShapeIntoTheBox() throws {
        let fixed = CGSize(width: 1600, height: 900)
        let image = try #require(MenuBarClipboardPreview.render(request(fixedSize: fixed)))
        // The bitmap rounds up to whole pixels.
        #expect(image.width <= 561 && image.height <= 237)
        let ratio = Double(image.width) / Double(image.height)
        #expect(abs(ratio - 16.0 / 9.0) < 0.05)

        let natural = try #require(MenuBarClipboardPreview.render(request()))
        #expect(natural.width <= 561 && natural.height <= 237)
        #expect(natural.width >= 100)
    }

    // MARK: - Drag

    @Test func aBlockedDragSaysWhyAndACleanOneStaysQuiet() {
        var shown: [Notifier.CaptureFeedback] = []
        let content = MenuBarContent(
            environment: AppEnvironment(defaults: testDefaults()),
            feedback: CaptureFeedbackPresenter(
                display: FeedbackDisplay { feedback, _ in shown.append(feedback) }),
            navigation: .noOp)
        func capture(_ code: String) -> Capture {
            Capture(
                code: code, languageID: Language.swift.rawValue, themeID: Theme.oneDark.id,
                date: .now)
        }

        let clean = content.dragItem(for: capture("let ok = 1"))
        #expect(clean.registeredContentTypes.contains(.png))
        #expect(shown.isEmpty)

        let token = "gh" + "p_" + String(repeating: "D", count: 36)
        let blocked = content.dragItem(for: capture("let key = \"\(token)\""))
        #expect(blocked.registeredContentTypes.isEmpty)
        #expect(shown == [ExportFeedback.blockedDrag])
        #expect(shown.first?.category == .failure && shown.first?.detail != nil)
    }

    @Test func dragItemCarriesThePNGAndAFileNamedLikeTheCopyPreview() async throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let provider = CopyPreview.dragItem(png: png, at: date)

        #expect(provider.registeredContentTypes.contains(.png))
        #expect(
            provider.suggestedName
                == (CopyPreview.fileName(at: date) as NSString).deletingPathExtension)

        let data: Data = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .png) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                }
            }
        }
        #expect(data == png)

        let written: Data = try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(for: .png, openInPlace: false) { url, _, error in
                if let url, let bytes = try? Data(contentsOf: url) {
                    continuation.resume(returning: bytes)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                }
            }
        }
        #expect(written == png)

        CopyPreview.removeDragFiles(olderThan: 0)
        let left = try? FileManager.default.contentsOfDirectory(
            at: CopyPreview.dragFolder, includingPropertiesForKeys: nil)
        #expect(left?.isEmpty ?? true, "Quitting leaves no dragged render behind")
    }
}

/// Holds reads until the test opens it; later reads pass straight through.
private actor ReadGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        for continuation in waiting { continuation.resume() }
        waiting.removeAll()
    }
}

private actor ReadCounter {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
