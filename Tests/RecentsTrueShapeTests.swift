import AppKit
import Foundation
import Testing
import VitrineRendering

@testable import Vitrine

/// Recents hangs each capture at its own shape: the preview plan, the masonry columns,
/// the caption's kind and the storage line.
@MainActor
@Suite("Recents true shape")
struct RecentsTrueShapeTests {
    // MARK: - Preview plan

    @Test func previewKeepsAShapeInsideTheRange() throws {
        let plan = try #require(RecentsThumbnail.plan(natural: CGSize(width: 800, height: 500)))
        #expect(plan == RecentsThumbnail.Plan(frame: CGSize(width: 800, height: 500), scale: 0.8))
    }

    @Test func tallPreviewKeepsItsTop() throws {
        let plan = try #require(RecentsThumbnail.plan(natural: CGSize(width: 400, height: 2_000)))
        // 1:2 at most: the top 800 pt of a 2000 pt file, drawn 640 × 1280 px.
        #expect(plan == RecentsThumbnail.Plan(frame: CGSize(width: 400, height: 800), scale: 1.6))
    }

    @Test func widePreviewKeepsItsLeadingEdge() throws {
        let plan = try #require(RecentsThumbnail.plan(natural: CGSize(width: 3_000, height: 200)))
        #expect(
            plan.frame == CGSize(width: 200 * RecentsThumbnail.aspectRange.upperBound, height: 200))
        #expect(plan.frame.width * plan.scale == RecentsThumbnail.pixelWidth)
    }

    @Test func emptyCanvasHasNoPreview() {
        #expect(RecentsThumbnail.plan(natural: .zero) == nil)
        #expect(RecentsThumbnail.plan(natural: CGSize(width: CGFloat.infinity, height: 10)) == nil)
    }

    @Test func renderedPreviewFollowsTheCaptureShape() throws {
        func pixels(_ lines: Int) throws -> NSBitmapImageRep {
            let capture = Capture(
                code: (1...lines).map { "let value\($0) = \($0)" }.joined(separator: "\n"),
                languageID: "swift", themeID: "one-dark")
            return try #require(
                RecentsThumbnail.pngData(for: capture).flatMap(NSBitmapImageRep.init(data:)))
        }
        let short = try pixels(1)
        let medium = try pixels(12)
        // Far taller than 1:2: the preview keeps the top and never draws the full height.
        let long = try pixels(2_000)
        #expect([short, medium, long].map(\.pixelsWide) == [640, 640, 640])
        #expect(short.pixelsHigh < medium.pixelsHigh)
        #expect(medium.pixelsHigh < long.pixelsHigh)
        #expect(long.pixelsHigh == 1_280)
    }

    // MARK: - Missing and outdated previews

    @Test func missingPreviewRendersWhenAsked() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VitrineTrueShape-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let renderer = StubRenderer(output: nil)
        let store = RecentsStore(
            defaults: testDefaults(), thumbnails: RecentsThumbnailCache(directory: directory),
            renderThumbnail: renderer.render)
        let capture = Capture(code: "let a = 1", languageID: "swift", themeID: "one-dark")
        store.add(capture)
        #expect(store.capturesMissingPreviews.map(\.id) == [capture.id])

        let output = try png(width: 640, height: 300)
        renderer.output = output
        store.renderMissingPreview(of: capture)
        #expect(store.capturesMissingPreviews.isEmpty)
        #expect(store.thumbnail(for: capture)?.size == CGSize(width: 640, height: 300))
        #expect(store.storage.thumbnailBytes == output.count)

        // A capture that has a preview is not rendered again.
        store.renderMissingPreview(of: capture)
        #expect(renderer.renders == 2)
    }

    @Test func previewsAreNotWrittenWhileHistoryIsOffOrAwaitsADecision() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VitrineTrueShape-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = testDefaults()
        let cache = RecentsThumbnailCache(directory: directory)
        let renderer = StubRenderer(output: nil)
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache, renderThumbnail: renderer.render)
        let capture = Capture(code: "let a = 1", languageID: "swift", themeID: "one-dark")
        store.add(capture)
        renderer.output = try png(width: 640, height: 300)

        store.isEnabled = false
        #expect(store.capturesMissingPreviews.isEmpty)
        store.renderMissingPreview(of: capture)
        #expect(renderer.renders == 1)

        // History saved before the privacy notice waits for Keep or Delete.
        defaults.removeObject(forKey: "captureHistoryPrivacyVersion")
        let legacy = RecentsStore(
            defaults: defaults, thumbnails: cache, renderThumbnail: renderer.render)
        legacy.isEnabled = true
        #expect(legacy.hasLegacyHistory)
        #expect(legacy.capturesMissingPreviews.isEmpty)
        legacy.renderMissingPreview(of: capture)
        #expect(renderer.renders == 1)
        #expect(legacy.storage.thumbnailBytes == 0)
    }

    @Test func previewsFromEarlierBuildsArePrunedAtLaunch() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VitrineTrueShape-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = testDefaults()
        let cache = RecentsThumbnailCache(directory: directory)
        let first = RecentsStore(
            defaults: defaults, thumbnails: cache, renderThumbnail: StubRenderer(output: nil).render
        )
        let capture = Capture(code: "let a = 1", languageID: "swift", themeID: "one-dark")
        first.add(capture)
        // An earlier build named previews by the bare capture id.
        let outdated = directory.appendingPathComponent("\(capture.id.uuidString).png")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png(width: 320, height: 200).write(to: outdated)

        let relaunched = RecentsStore(
            defaults: defaults, thumbnails: cache, renderThumbnail: StubRenderer(output: nil).render
        )
        #expect(!FileManager.default.fileExists(atPath: outdated.path))
        #expect(relaunched.thumbnail(for: capture) == nil)
        #expect(relaunched.capturesMissingPreviews.map(\.id) == [capture.id])
        #expect(relaunched.storage.thumbnailBytes == 0)
    }

    /// Hands the store whatever preview bytes the test sets, counting renders.
    private final class StubRenderer {
        var output: Data?
        private(set) var renders = 0

        init(output: Data?) { self.output = output }

        func render(_: Capture) -> Data? {
            renders += 1
            return output
        }
    }

    @Test func isolatedSuitesNeverShareTheRealCache() throws {
        #expect(RecentsThumbnailCache.isolated(suite: nil) == nil)
        #expect(RecentsThumbnailCache.isolated(suite: "") == nil)
        let cache = try #require(RecentsThumbnailCache.isolated(suite: "ui/../tests run"))
        #expect(!cache.directory.lastPathComponent.contains("/"))
        #expect(
            cache.directory.deletingLastPathComponent().standardizedFileURL
                == FileManager.default.temporaryDirectory.standardizedFileURL)
        // Distinct suites never share a directory.
        #expect(
            RecentsThumbnailCache.isolated(suite: "a.b")?.directory
                != RecentsThumbnailCache.isolated(suite: "a/b")?.directory)
    }

    private func png(width: Int, height: Int) throws -> Data {
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.3, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        return try #require(ExportManager.pngData(from: image))
    }

    // MARK: - Masonry

    @Test func columnsAreAsManyAsFit() {
        #expect(MasonryLayout.columnCount(width: 888, minimumColumnWidth: 220, spacing: 28) == 3)
        #expect(MasonryLayout.columnCount(width: 100, minimumColumnWidth: 220, spacing: 28) == 1)
        #expect(MasonryLayout.columnCount(width: 468, minimumColumnWidth: 220, spacing: 28) == 2)
    }

    @Test func eachPieceHangsInTheShortestColumn() {
        let arrangement = MasonryLayout.arrange(
            heights: { _ in [300, 100, 100, 100] }, width: 228, minimumColumnWidth: 100,
            spacing: 28, rowSpacing: 20)
        let columnWidth: CGFloat = 100
        #expect(
            arrangement.frames == [
                CGRect(x: 0, y: 0, width: columnWidth, height: 300),
                CGRect(x: 128, y: 0, width: columnWidth, height: 100),
                CGRect(x: 128, y: 120, width: columnWidth, height: 100),
                CGRect(x: 128, y: 240, width: columnWidth, height: 100),
            ])
        #expect(arrangement.size == CGSize(width: 228, height: 340))
    }

    @Test func onePieceKeepsItsColumnWidth() {
        let arrangement = MasonryLayout.arrange(
            heights: { width in [width] }, width: 900, minimumColumnWidth: 220, spacing: 28,
            rowSpacing: 22)
        let frame = arrangement.frames.first
        #expect(frame?.width == CGFloat(900 - 2 * 28) / 3)
        #expect(arrangement.frames.count == 1)
    }

    @Test func noPiecesTakeNoSpace() {
        let arrangement = MasonryLayout.arrange(
            heights: { _ in [] }, width: 900, minimumColumnWidth: 220, spacing: 28, rowSpacing: 22)
        #expect(arrangement == MasonryLayout.Arrangement(frames: [], size: .zero))
    }

    // MARK: - Caption

    @Test func codeCaptionNamesLanguageAndTheme() {
        let capture = Capture(code: "\n  let a = 1\nlet b = 2", languageID: "swift", themeID: "x")
        #expect(capture.firstLine == "let a = 1")
        let indented = Capture(code: "    \n\tlet a = 1", languageID: "swift", themeID: "x")
        #expect(indented.firstLine == "let a = 1")
        let minified = Capture(
            code: String(repeating: "x", count: 100_000), languageID: "javascript", themeID: "x")
        #expect(minified.firstLine.count <= 4_096)
        #expect(capture.kind(themeName: "One Dark").name == "Swift")
        #expect(capture.kind(themeName: "One Dark").detail == "One Dark")
    }

    @Test func diffCaptionCountsItsLines() {
        let diff = Capture(
            code: "@@ -1,2 +1,3 @@\n a\n-b\n+c\n+d", languageID: "diff", themeID: "x")
        #expect(diff.kind(themeName: "One Dark").name == "Diff")
        #expect(diff.kind(themeName: "One Dark").detail == "+2 \u{2212}1")
        let unchanged = Capture(code: "just text", languageID: "diff", themeID: "x")
        #expect(unchanged.kind(themeName: "One Dark").name == "Diff")
        #expect(unchanged.kind(themeName: "One Dark").detail == "One Dark")
    }

    @Test func terminalCaptionNamesItsTheme() {
        let run = Capture(code: "$ swift test", languageID: "terminal", themeID: "x")
        #expect(run.kind(themeName: "Tokyo Night").name == "Terminal")
        #expect(run.kind(themeName: "Tokyo Night").detail == "Tokyo Night")
        let colored = Capture(
            code: "\u{1B}[1;32m$\u{1B}[0m swift test\nok", languageID: "terminal", themeID: "x")
        #expect(colored.firstLine == "$ swift test")
        #expect(colored.menuTitle == "$ swift test")
    }

    @Test func captionTimesUseNamedFullAndShortFormatters() {
        let full = Capture.fullDateFormatter
        let short = Capture.shortDateFormatter
        #expect(full.unitsStyle == .full)
        #expect(short.unitsStyle == .abbreviated)
        #expect([full, short].allSatisfy { $0.dateTimeStyle == .named })
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        var capture = Capture(code: "x", languageID: "swift", themeID: "x")
        capture.date = now.addingTimeInterval(2)
        #expect(
            capture.relativeDateText(using: short, now: now)
                == short.localizedString(for: now, relativeTo: now))
    }

    // MARK: - Storage line

    @Test func storageLineCountsCapturesAndBytes() throws {
        #expect(
            RecentsStorage(captureCount: 0, historyBytes: 0, thumbnailCount: 0, thumbnailBytes: 0)
                .summary == nil)
        let one = try #require(
            RecentsStorage(captureCount: 1, historyBytes: 300, thumbnailCount: 1, thumbnailBytes: 0)
                .summary)
        let bytes = Int64(300).formatted(.byteCount(style: .file))
        #expect(one == "\(String(localized: "\(1) captures")) · \(bytes)")
        // The count is plural-aware: one capture is not "1 captures".
        #expect(
            String(localized: "\(1) captures")
                != String(localized: "\(2) captures").replacingOccurrences(of: "2", with: "1"))
        let many = try #require(
            RecentsStorage(
                captureCount: 42, historyBytes: 2_000_000, thumbnailCount: 40,
                thumbnailBytes: 16_000_000
            ).summary)
        #expect(many.hasPrefix(String(localized: "\(42) captures")))
        #expect(many.hasSuffix(Int64(18_000_000).formatted(.byteCount(style: .file))))
    }
}
