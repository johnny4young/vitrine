import CoreGraphics
import Foundation
import Observation
import VitrineDomain
import VitrineRendering

/// Steps through a board's scenes on their timers. The clock counts only while playing.
@Observable
final class ComparisonBoardPresenter {
    struct Slide: Identifiable {
        let id: UUID
        let name: String
        let seconds: Int
        let image: CGImage
    }

    let slides: [Slide]
    private(set) var index = 0
    private(set) var isPlaying = false
    /// Whole seconds, so the view redraws once a second rather than on every tick.
    private(set) var clockSeconds = 0
    private(set) var secondsUntilNext: Int?

    @ObservationIgnored private var elapsed: Duration = .zero
    @ObservationIgnored private var sceneElapsed: Duration = .zero
    @ObservationIgnored private let now: () -> ContinuousClock.Instant
    @ObservationIgnored private var lastAdvance: ContinuousClock.Instant?

    init(slides: [Slide], now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.slides = slides
        self.now = now
        publish()
    }

    /// The scenes as the board exports them, redactions included.
    static func slides(
        for draft: ComparisonBoardDraft, profile: ColorProfile
    ) throws(RenderBudgetError) -> [Slide] {
        let images = try ComparisonBoardExporter.sceneImagesChecked(for: draft, profile: profile)
        return zip(draft.scenes, images).map { scene, image in
            Slide(id: scene.id, name: scene.name, seconds: scene.seconds, image: image)
        }
    }

    var current: Slide? { slides.indices.contains(index) ? slides[index] : nil }
    var previous: Slide? { slides.indices.contains(index - 1) ? slides[index - 1] : nil }
    var next: Slide? { slides.indices.contains(index + 1) ? slides[index + 1] : nil }

    private var isFinished: Bool {
        next == nil && sceneElapsed >= duration(of: index)
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    /// Playing again after the last scene ends starts a new run from the first scene.
    func play() {
        guard !slides.isEmpty else { return }
        if isFinished {
            index = 0
            elapsed = .zero
            sceneElapsed = .zero
        }
        isPlaying = true
        lastAdvance = now()
        publish()
    }

    /// Counts the time played since the last advance, so pausing never drops it.
    func pause() {
        advance()
        isPlaying = false
        lastAdvance = nil
        publish()
    }

    /// Feeds the real time since the last advance to the timer while it plays.
    func advance() {
        guard isPlaying, let last = lastAdvance else { return }
        let current = now()
        lastAdvance = current
        tick(by: current - last)
    }

    /// A manual step restarts the countdown and keeps playing or paused as it was.
    func step(by offset: Int) {
        // Time before the step belongs to the scene being left.
        advance()
        guard slides.indices.contains(index + offset) else { return }
        index += offset
        sceneElapsed = .zero
        publish()
    }

    func tick(by delta: Duration) {
        guard isPlaying, delta > .zero else { return }
        elapsed += delta
        sceneElapsed += delta
        while sceneElapsed >= duration(of: index) {
            guard next != nil else {
                sceneElapsed = duration(of: index)
                isPlaying = false
                break
            }
            sceneElapsed -= duration(of: index)
            index += 1
        }
        publish()
    }

    /// How long until the clock or the countdown changes, so a driver wakes only then.
    var timeUntilNextChange: Duration {
        let intoSecond = elapsed - .seconds(elapsed.components.seconds)
        let toScene = duration(of: index) - sceneElapsed
        return max(min(.seconds(1) - intoSecond, toScene), .milliseconds(10))
    }

    private func duration(of index: Int) -> Duration {
        .seconds(slides.indices.contains(index) ? max(slides[index].seconds, 1) : 1)
    }

    private func publish() {
        let clock = Int(elapsed.components.seconds)
        if clockSeconds != clock { clockSeconds = clock }
        let remaining: Int? =
            next == nil
            ? nil
            : Int((duration(of: index) - sceneElapsed).secondsRoundedUp)
        if secondsUntilNext != remaining { secondsUntilNext = remaining }
    }
}

extension Duration {
    fileprivate var secondsRoundedUp: Int64 {
        let (seconds, attoseconds) = components
        return attoseconds > 0 ? seconds + 1 : seconds
    }
}
