import CoreGraphics
import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Comparison board presenter")
struct ComparisonBoardPresenterTests {
    @Test func opensPausedOnTheFirstScene() {
        let presenter = makePresenter(seconds: [3, 3, 5])
        #expect(presenter.index == 0)
        #expect(!presenter.isPlaying)
        #expect(presenter.clockSeconds == 0)
        #expect(presenter.secondsUntilNext == 3)
        #expect(presenter.previous == nil)
        #expect(presenter.next?.name == "Scene 2")
    }

    @Test func pausedTimeNeverMovesTheClock() {
        let presenter = makePresenter(seconds: [3, 3])
        presenter.tick(by: .seconds(10))
        #expect(presenter.index == 0 && presenter.clockSeconds == 0)
    }

    @Test func countdownRoundsUpAndAdvancesOnTime() {
        let presenter = makePresenter(seconds: [3, 3, 5])
        presenter.play()
        presenter.tick(by: .milliseconds(100))
        #expect(presenter.secondsUntilNext == 3, "Two point nine seconds still reads as three")
        presenter.tick(by: .milliseconds(1_900))
        #expect(presenter.secondsUntilNext == 1)
        #expect(presenter.clockSeconds == 2)
        presenter.tick(by: .seconds(1))
        #expect(presenter.index == 1)
        #expect(presenter.secondsUntilNext == 3)
        #expect(presenter.clockSeconds == 3)
    }

    /// A late wake-up carries its leftover time into the next scenes instead of losing it.
    @Test func aLongTickCrossesSeveralScenes() {
        let presenter = makePresenter(seconds: [1, 2, 5])
        presenter.play()
        presenter.tick(by: .milliseconds(3_500))
        #expect(presenter.index == 2)
        #expect(presenter.secondsUntilNext == nil, "The last scene has no next")
        #expect(presenter.isPlaying)
    }

    @Test func theLastSceneStopsTheRunAndPlayStartsOver() {
        let presenter = makePresenter(seconds: [1, 2])
        presenter.play()
        presenter.tick(by: .seconds(10))
        #expect(presenter.index == 1)
        #expect(!presenter.isPlaying)
        #expect(presenter.clockSeconds == 10)

        presenter.play()
        #expect(presenter.index == 0)
        #expect(presenter.clockSeconds == 0)
        #expect(presenter.isPlaying)
    }

    @Test func playingAgainMidRunResumes() {
        let presenter = makePresenter(seconds: [3, 3])
        presenter.play()
        presenter.tick(by: .seconds(2))
        presenter.togglePlayback()
        #expect(!presenter.isPlaying)
        presenter.togglePlayback()
        #expect(presenter.isPlaying && presenter.clockSeconds == 2)
        #expect(presenter.secondsUntilNext == 1)
    }

    @Test func steppingRestartsTheCountdownAndStaysInBounds() {
        let presenter = makePresenter(seconds: [3, 4])
        presenter.play()
        presenter.tick(by: .seconds(2))
        presenter.step(by: -1)
        #expect(
            presenter.index == 0 && presenter.secondsUntilNext == 1, "No scene before the first")
        presenter.step(by: 1)
        #expect(presenter.index == 1 && presenter.isPlaying)
        presenter.step(by: 1)
        #expect(presenter.index == 1)
        presenter.step(by: -1)
        #expect(presenter.index == 0 && presenter.secondsUntilNext == 3)
    }

    @Test func wakesAtTheNextClockSecondOrSceneEnd() {
        let presenter = makePresenter(seconds: [1, 3])
        presenter.play()
        presenter.tick(by: .milliseconds(300))
        #expect(presenter.timeUntilNextChange == .milliseconds(700))
        presenter.tick(by: .milliseconds(1_000))
        #expect(presenter.index == 1)
        #expect(presenter.timeUntilNextChange == .milliseconds(700))
    }

    /// Time played since the last wake-up counts when pausing or stepping.
    @Test func pausingAndSteppingKeepTheTimeSinceTheLastWake() {
        final class ManualClock {
            var now = ContinuousClock.now
        }
        let clock = ManualClock()
        let presenter = ComparisonBoardPresenter(
            slides: [3, 4].enumerated().map { index, seconds in
                .init(id: UUID(), name: "Scene \(index + 1)", seconds: seconds, image: Self.image)
            },
            now: { clock.now })
        presenter.play()
        clock.now += .milliseconds(1_500)
        presenter.pause()
        presenter.play()
        clock.now += .milliseconds(1_000)
        presenter.advance()
        #expect(presenter.clockSeconds == 2)
        #expect(presenter.secondsUntilNext == 1)

        clock.now += .milliseconds(400)
        presenter.step(by: 1)
        #expect(presenter.clockSeconds == 2)
        clock.now += .milliseconds(1_200)
        presenter.advance()
        #expect(presenter.clockSeconds == 4)
        #expect(presenter.secondsUntilNext == nil)
        #expect(presenter.isPlaying, "The last scene still has 2.8 seconds to run")
    }

    @Test func emptyPresenterNeverPlays() {
        let presenter = ComparisonBoardPresenter(slides: [])
        presenter.play()
        presenter.tick(by: .seconds(1))
        #expect(!presenter.isPlaying && presenter.current == nil)
    }

    @Test func clockPadsMinutesAndGrowsHours() {
        #expect(ComparisonBoardPresenterView.clockText(seconds: 42) == "00:42")
        #expect(ComparisonBoardPresenterView.clockText(seconds: 754) == "12:34")
        #expect(ComparisonBoardPresenterView.clockText(seconds: 3_723) == "1:02:03")
    }

    @Test func sceneFillsTheHeightAndNeighboursGiveWayFirst() {
        // A short window: the scene fills the height and neighbours stay at half size.
        let short = ComparisonBoardPresenterView.layout(
            in: CGSize(width: 1_000, height: 200), aspect: 2)
        #expect(short.current == CGSize(width: 400, height: 200))
        #expect(short.neighbor == CGSize(width: 200, height: 100))
        // A tall window: neighbours shrink to a quarter so the scene grows.
        let tall = ComparisonBoardPresenterView.layout(
            in: CGSize(width: 900, height: 1_000), aspect: 2)
        #expect(tall.current == CGSize(width: 600, height: 300))
        #expect(tall.neighbor == CGSize(width: 150, height: 75))
        for free in [CGSize(width: 700, height: 300), CGSize(width: 1_400, height: 900)] {
            let layout = ComparisonBoardPresenterView.layout(in: free, aspect: 1.6)
            #expect(layout.current.width + 2 * layout.neighbor.width <= free.width + 0.001)
            #expect(layout.current.height <= free.height + 0.001)
        }
        #expect(ComparisonBoardPresenterView.layout(in: .zero, aspect: 2).current == .zero)
    }

    /// The presenter shows the exported crops, in scene order, with their names and times.
    @Test func slidesFollowTheBoardScenes() throws {
        let draft = try ComparisonBoardDraft(
            captures: [
                Capture(code: "before", languageID: "swift", themeID: "one-dark"),
                Capture(code: "after", languageID: "swift", themeID: "one-dark"),
            ],
            baseConfig: SnapshotConfig(), profile: .sRGB, renderScale: 1,
            render: { _, _, _ in Self.image })
        draft.addSceneFromView()
        draft.camera = ComparisonBoardViewport(zoom: 2, center: CGPoint(x: 0.25, y: 0.5))
        draft.addSceneFromView()
        draft.renameScene(id: draft.scenes[1].id, to: "Before")
        draft.setSeconds(7, forScene: draft.scenes[1].id)

        let slides = try ComparisonBoardPresenter.slides(for: draft, profile: .sRGB)
        let images = try ComparisonBoardExporter.sceneImagesChecked(for: draft, profile: .sRGB)
        #expect(slides.map(\.id) == draft.scenes.map(\.id))
        #expect(slides.map(\.name) == ["Scene 1", "Before"])
        #expect(slides.map(\.seconds) == [3, 7])
        #expect(slides.map(\.image.width) == images.map(\.width))
    }

    private func makePresenter(seconds: [Int]) -> ComparisonBoardPresenter {
        ComparisonBoardPresenter(
            slides: seconds.enumerated().map { index, seconds in
                .init(id: UUID(), name: "Scene \(index + 1)", seconds: seconds, image: Self.image)
            })
    }

    private static let image: CGImage = {
        let context = CGContext(
            data: nil, width: 64, height: 36, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        return context.makeImage()!
    }()
}
