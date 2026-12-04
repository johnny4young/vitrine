import Foundation

/// When each code step shows in a video of the steps: every step holds for its own
/// duration, and consecutive steps are joined by a fixed-length transition.
public struct CodeStepTimeline: Equatable, Sendable {
    /// The most steps one capture holds.
    public static let stepLimit = 20
    public static let defaultHold = 1.5
    public static let holdRange: ClosedRange<Double> = 0.5...10
    /// The step the stage plays and the one a video plays, so both move alike.
    public static let transition = 0.6
    /// Holds snap to tenths, the precision the timeline shows.
    public static let holdStep = 0.1

    /// Each step's hold in seconds, clamped and snapped.
    public let holds: [Double]

    /// One hold per step; a missing or invalid duration takes the default.
    public init(stepCount: Int, durations: [Double]) {
        holds = (0..<max(0, stepCount)).map { index in
            durations.indices.contains(index)
                ? Self.clamped(durations[index]) : Self.defaultHold
        }
    }

    public static func clamped(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return defaultHold }
        let snapped = (seconds / holdStep).rounded() * holdStep
        return min(max(snapped, holdRange.lowerBound), holdRange.upperBound)
    }

    /// Snapped to tenths like every hold, so float noise never shows in a duration.
    public var totalDuration: Double {
        let total = holds.reduce(0, +) + Double(max(0, holds.count - 1)) * Self.transition
        return (total / Self.holdStep).rounded() * Self.holdStep
    }

    /// When step `index` starts showing on its own.
    public func start(ofStep index: Int) -> Double {
        holds.prefix(max(0, index)).reduce(0, +) + Double(max(0, index)) * Self.transition
    }

    public enum Moment: Equatable, Sendable {
        case hold(step: Int)
        /// `progress` runs linearly from 0 to 1 across the transition.
        case transition(from: Int, progress: Double)
    }

    public func moment(at time: Double) -> Moment {
        var cursor = 0.0
        for (index, hold) in holds.enumerated() {
            cursor += hold
            if time < cursor || index == holds.count - 1 { return .hold(step: index) }
            if time < cursor + Self.transition {
                return .transition(from: index, progress: (time - cursor) / Self.transition)
            }
            cursor += Self.transition
        }
        return .hold(step: 0)
    }

    /// A stretch of identical frames: a hold renders once however long it lasts.
    public struct FrameRun: Equatable, Sendable {
        public let moment: Moment
        public let frameCount: Int
    }

    /// Every frame at `fps`, with consecutive frames of one hold folded into one run. Frame
    /// `n` shows the moment at its start time `n / fps`.
    public func frameRuns(fps: Int) -> [FrameRun] {
        guard fps > 0, !holds.isEmpty else { return [] }
        let total = Int((totalDuration * Double(fps)).rounded())
        var runs: [FrameRun] = []
        for frame in 0..<max(1, total) {
            // Nudged past float error, so a frame on a boundary takes the later moment.
            let moment = moment(at: Double(frame) / Double(fps) + 1e-9)
            if case .hold = moment, let last = runs.last, last.moment == moment {
                runs[runs.count - 1] = FrameRun(moment: moment, frameCount: last.frameCount + 1)
            } else {
                runs.append(FrameRun(moment: moment, frameCount: 1))
            }
        }
        return runs
    }

    /// The control points of the stage's step curve, a cubic Bézier.
    public static let curve = (x1: 0.2, y1: 0.8, x2: 0.2, y2: 1.0)

    /// `curve` solved for `linear` time, so an exported frame lands where the live
    /// animation would.
    public static func easedProgress(_ linear: Double) -> Double {
        guard linear > 0 else { return 0 }
        guard linear < 1 else { return 1 }
        let t = linear
        let (x1, y1, x2, y2) = curve
        func bezier(_ s: Double, _ p1: Double, _ p2: Double) -> Double {
            let inverse = 1 - s
            return 3 * inverse * inverse * s * p1 + 3 * inverse * s * s * p2 + s * s * s
        }
        // x(s) is monotonic on [0, 1], so bisection always converges.
        var (low, high) = (0.0, 1.0)
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if bezier(mid, x1, x2) < t { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2, y1, y2)
    }
}
