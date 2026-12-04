import Foundation
import Testing

@testable import VitrineDomain

@Suite("Code step timeline")
struct CodeStepTimelineTests {
    @Test func totalAddsHoldsAndOneTransitionBetweenEachPair() {
        let timeline = CodeStepTimeline(stepCount: 3, durations: [1.2, 2.0, 1.5])
        #expect(abs(timeline.totalDuration - 5.9) < 1e-9)
        #expect(abs(timeline.start(ofStep: 1) - 1.8) < 1e-9)
        #expect(abs(timeline.start(ofStep: 2) - 4.4) < 1e-9)
        #expect(CodeStepTimeline(stepCount: 1, durations: [2]).totalDuration == 2)
        #expect(CodeStepTimeline(stepCount: 0, durations: []).totalDuration == 0)
    }

    @Test func missingAndInvalidDurationsTakeTheDefaultOrTheBounds() {
        let timeline = CodeStepTimeline(stepCount: 4, durations: [.nan, 0.01, 99])
        #expect(
            timeline.holds == [
                CodeStepTimeline.defaultHold, CodeStepTimeline.holdRange.lowerBound,
                CodeStepTimeline.holdRange.upperBound, CodeStepTimeline.defaultHold,
            ])
        #expect(abs(CodeStepTimeline.clamped(1.234) - 1.2) < 1e-9)
    }

    @Test func momentsWalkHoldsAndTransitions() {
        let timeline = CodeStepTimeline(stepCount: 2, durations: [1, 1])
        #expect(timeline.moment(at: 0) == .hold(step: 0))
        #expect(timeline.moment(at: 0.99) == .hold(step: 0))
        guard case .transition(let from, let progress) = timeline.moment(at: 1.3) else {
            Issue.record("expected a transition")
            return
        }
        #expect(from == 0)
        #expect(abs(progress - 0.5) < 1e-9)
        #expect(timeline.moment(at: 1.6) == .hold(step: 1))
        #expect(timeline.moment(at: 50) == .hold(step: 1))
    }

    @Test func frameRunsFoldHoldsAndCountEveryFrame() {
        let timeline = CodeStepTimeline(stepCount: 2, durations: [1, 1])
        let runs = timeline.frameRuns(fps: 30)
        #expect(runs.reduce(0) { $0 + $1.frameCount } == 78)
        #expect(runs.first == .init(moment: .hold(step: 0), frameCount: 30))
        #expect(runs.last == .init(moment: .hold(step: 1), frameCount: 30))
        #expect(runs.count == 2 + 18)
        #expect(CodeStepTimeline(stepCount: 0, durations: []).frameRuns(fps: 30).isEmpty)
    }

    @Test func easingMatchesTheCurveEnds() {
        #expect(CodeStepTimeline.easedProgress(0) == 0)
        #expect(abs(CodeStepTimeline.easedProgress(1) - 1) < 1e-9)
        #expect(CodeStepTimeline.easedProgress(0.25) > 0.5)
        var last = 0.0
        for step in 1...20 {
            let eased = CodeStepTimeline.easedProgress(Double(step) / 20)
            #expect(eased >= last)
            last = eased
        }
    }
}
