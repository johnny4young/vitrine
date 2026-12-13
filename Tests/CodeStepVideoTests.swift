import AVFoundation
import AppKit
import SwiftUI
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

@MainActor
@Suite("Code steps video")
struct CodeStepVideoTests {
    private let short = "let a = 1"
    private let long = "let a = 1\nlet total = a + 41\nprint(total)"
    private var secret: String {
        "let key = \"" + "AKIA" + String(repeating: "Q", count: 16) + "\""
    }

    private func config() -> SnapshotConfig {
        var config = SnapshotConfig(code: long, language: .swift)
        config.fontSize = 12
        config.padding = 16
        return config
    }

    private func renderer(
        steps: [String]? = nil, config: SnapshotConfig? = nil, fixedSize: CGSize? = nil,
        transition: CodeStepTransitionStyle = .morph, durations: [Double] = [0.5, 0.5]
    ) throws -> CodeStepFrameRenderer {
        try CodeStepFrameRenderer(
            config: config ?? self.config(), steps: steps ?? [short, long], durations: durations,
            transition: transition, fixedSize: fixedSize, scale: { _ in 1 })
    }

    private func png(_ image: CGImage) throws -> Data {
        try #require(ExportManager.pngData(from: image))
    }

    @Test func refusesWhatAVideoCouldNotHideOrPlay() {
        #expect(throws: CodeStepVideoError.tooFewSteps) { try renderer(steps: [short]) }
        #expect(throws: CodeStepVideoError.secret(step: 1)) {
            try renderer(steps: [short, secret])
        }
        var redacted = config()
        redacted.redactedLineRanges = [1...1]
        #expect(throws: CodeStepVideoError.unavailable) { try renderer(config: redacted) }
        var terminal = config()
        terminal.language = .terminal
        #expect(throws: CodeStepVideoError.unavailable) { try renderer(config: terminal) }
    }

    @Test func onlyAPreviewDrawsAStepHoldingASecret() throws {
        let preview = try CodeStepFrameRenderer(
            config: config(), steps: [short, secret], durations: [], transition: .morph,
            fixedSize: nil, scale: { _ in 1 }, refusingSecrets: false)
        #expect(preview.steps.count == 2)
        #expect(throws: CodeStepVideoError.secret(step: 1)) {
            try CodeStepFrameRenderer.validate(steps: preview.steps, config: config())
        }
    }

    @Test func framesTakeTheLargestStepOrTheDestination() throws {
        let both = try renderer()
        var single = config()
        single.code = long
        let natural = ExportManager.naturalCanvasSize(single)
        #expect(both.frameSize.width == natural.width.rounded(.up))
        #expect(both.frameSize.height == natural.height.rounded(.up))
        let still = try both.still(0)
        #expect(CGFloat(still.width) == both.frameSize.width)
        #expect(CGFloat(still.height) == both.frameSize.height)

        let fixed = try renderer(fixedSize: CGSize(width: 640, height: 360))
        #expect(fixed.frameSize == CGSize(width: 640, height: 360))
    }

    @Test func transitionsSitBetweenTheStepsTheyJoin() throws {
        for style in CodeStepTransitionStyle.allCases {
            let renderer = try renderer(transition: style)
            var cache = CodeStepFrameRenderer.FrameCache()
            let first = try png(renderer.image(at: .hold(step: 0), cache: &cache))
            let last = try png(renderer.image(at: .hold(step: 1), cache: &cache))
            let middle = try png(
                renderer.image(at: .transition(from: 0, progress: 0.5), cache: &cache))
            #expect(first != last)
            #expect(middle != first)
            #expect(middle != last)
            #expect(cache.cachedSteps == [0, 1])
        }
    }

    @Test func aFrozenMorphDrawsItsProgressWithoutAnimating() throws {
        let renderer = try renderer()
        var cache = CodeStepFrameRenderer.FrameCache()
        let early = try png(
            renderer.image(at: .transition(from: 0, progress: 0.1), cache: &cache))
        let again = try png(
            renderer.image(at: .transition(from: 0, progress: 0.1), cache: &cache))
        let late = try png(renderer.image(at: .transition(from: 0, progress: 0.9), cache: &cache))
        #expect(early == again)
        #expect(early != late)
    }

    @Test func aMovieRunsForTheTimelineAndCancellingLeavesNothing() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let renderer = try renderer()
        let movie = directory.appendingPathComponent("steps.mp4")
        var reported: [Double] = []
        try await CodeStepVideoExporter.write(
            renderer, format: .mp4, to: movie, onProgress: { reported.append($0) })
        let duration = try await AVURLAsset(url: movie).load(.duration).seconds
        #expect(abs(duration - renderer.timeline.totalDuration) < 0.05)
        #expect(reported.last == 1)

        let cancelled = directory.appendingPathComponent("cancelled.mp4")
        let task = Task { @MainActor in
            try await CodeStepVideoExporter.write(renderer, format: .mp4, to: cancelled)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!FileManager.default.fileExists(atPath: cancelled.path))
    }

    @Test func theDraftReplacesTheStepItWasLoadedFrom() {
        var config = SnapshotConfig(code: "edited", language: .swift)
        config.codeSteps = ["a", "b"]
        config.activeCodeStep = 1
        #expect(config.codeStepsWithDraft == ["a", "edited"])
        config.activeCodeStep = nil
        #expect(config.codeStepsWithDraft == ["a", "b"])
    }

    @Test func planAdjustsNamesAndSizesTheOutput() {
        let adjusted = StepsVideoPlan.adjusting([1.2], step: 1, by: 0.26, stepCount: 3)
        #expect(adjusted.count == 3)
        #expect(abs(adjusted[1] - 1.8) < 1e-9)
        #expect(StepsVideoPlan.adjusting([1], step: 0, by: -5, stepCount: 1) == [0.5])
        #expect(CodeStepFrameRenderer.secretStep(in: [short, secret]) == 1)
        #expect(CodeStepFrameRenderer.secretStep(in: [short, long]) == nil)
        #expect(
            StepsVideoPlan.stillFilenames(base: "demo", count: 2) == [
                "demo-step-1.png", "demo-step-2.png",
            ])
        let frame = CGSize(width: 800, height: 450)
        #expect(StepsVideoPlan.pixelSize(of: .mp4, frameSize: frame, exportScale: 2) == (1600, 900))
        #expect(StepsVideoPlan.pixelSize(of: .gif, frameSize: frame, exportScale: 2) == (800, 450))
        #expect(
            StepsVideoPlan.pixelSize(of: .stills, frameSize: frame, exportScale: 3) == (2400, 1350))
    }

    @Test func onlyAChangedTimelineIsStored() {
        let defaults = CodeStepTimeline(stepCount: 3, durations: []).holds
        #expect(StepsVideoPlan.changedHolds(defaults, stored: []) == nil)
        #expect(StepsVideoPlan.changedHolds([1.5, 2, 1.5], stored: []) == [1.5, 2, 1.5])
        #expect(StepsVideoPlan.changedHolds([1.5, 2, 1.5], stored: [1.5, 2]) == nil)
    }

    @Test func aSlowDragAddsUpFromWhereItStarted() {
        // 2 pt per event at 120 pt/s: each move alone is under a tenth.
        let moves = stride(from: 2, through: 24, by: 2).map {
            StepsVideoPlan.draggedHold(from: 1.5, by: CGFloat($0), pointsPerSecond: 120)
        }
        #expect(moves.first == 1.5)
        #expect(abs((moves.last ?? 0) - 1.7) < 1e-9)
        #expect(StepsVideoPlan.draggedHold(from: 9.9, by: 600, pointsPerSecond: 120) == 10)
    }

    @Test func aCrossFadeNeverDimsTheFrame() throws {
        func solid(_ gray: CGFloat) throws -> CGImage {
            let context = try #require(
                CGContext(
                    data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(gray: gray, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            return try #require(context.makeImage())
        }
        let frame = try solid(0.8)
        let blended = try #require(CodeStepFrameRenderer.blend(frame, frame, progress: 0.5))
        let source = try #require(frame.dataProvider?.data as Data?)
        let bytes = try #require(blended.dataProvider?.data as Data?)
        #expect(abs(Int(bytes[0]) - Int(source[0])) <= 1)
        #expect(bytes[3] == 255)
    }

    @Test func removingAStepDropsItsLength() {
        var style = SnapshotConfig()
        style.codeSteps = ["a", "b", "c"]
        style.codeStepDurations = [1, 2, 3]
        style.activeCodeStep = 1
        _ = CodeStepRules.removing(from: &style)
        #expect(style.codeStepDurations == [1, 3])
        let pasted = CodeStepRules.pastingDocument(over: style, language: .swift)
        #expect(pasted.codeStepDurations == [1, 3])
        #expect(style.replacingContent(with: "x").codeStepDurations.isEmpty)
    }

    @Test func stepLengthsChangeAsOneUndoableEdit() {
        let settings = AppSettings(defaults: testDefaults())
        settings.style.codeSteps = ["a", "b"]
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        EditorView.setCodeStepDurations([1.2, 2], in: settings, undoManager: undo)
        undo.endUndoGrouping()
        #expect(settings.style.codeStepDurations == [1.2, 2])
        #expect(undo.undoActionName == String(localized: "Change Step Length"))
        undo.undo()
        #expect(settings.style.codeStepDurations.isEmpty)
    }
}
