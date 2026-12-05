import CoreGraphics
import Foundation
import VitrineDomain
import VitrineRendering

/// The pure choices behind the steps export sheet, kept apart from the view so they test
/// without a window.
enum StepsVideoPlan {
    /// What the sheet writes: one still per step, or a video.
    enum Output: String {
        case stills, mp4, gif

        var videoFormat: CodeStepVideoFormat? { CodeStepVideoFormat(rawValue: rawValue) }
    }

    /// Every step's hold with step `index` moved by `delta` seconds, clamped and snapped.
    static func adjusting(
        _ durations: [Double], step index: Int, by delta: Double, stepCount: Int
    ) -> [Double] {
        var holds = CodeStepTimeline(stepCount: stepCount, durations: durations).holds
        guard holds.indices.contains(index) else { return holds }
        holds[index] = CodeStepTimeline.clamped(holds[index] + delta)
        return holds
    }

    /// The holds to store, or `nil` when they match what the document already plays, so
    /// an untouched timeline adds no undo step.
    static func changedHolds(_ holds: [Double], stored: [Double]) -> [Double]? {
        holds == CodeStepTimeline(stepCount: holds.count, durations: stored).holds ? nil : holds
    }

    /// A dragged step's hold: `hold` at the drag's start moved by `points` at the start's
    /// scale, so moves smaller than a tenth add up instead of each snapping away.
    static func draggedHold(
        from hold: Double, by points: CGFloat, pointsPerSecond: CGFloat
    )
        -> Double
    {
        CodeStepTimeline.clamped(hold + Double(points / max(pointsPerSecond, 1)))
    }

    /// The pixel size of what `output` writes for a frame of `frameSize` points.
    static func pixelSize(
        of output: Output, frameSize: CGSize, exportScale: Int
    ) -> (width: Int, height: Int) {
        let requested = CGFloat(max(1, exportScale))
        guard let format = output.videoFormat else {
            return (
                Int((frameSize.width * requested).rounded()),
                Int((frameSize.height * requested).rounded())
            )
        }
        return CodeStepVideoFormat.pixelSize(
            for: frameSize, scale: format.scale(for: frameSize, requested: requested))
    }

    /// `name-step-1.png`, `name-step-2.png`, …
    static func stillFilenames(base: String, count: Int) -> [String] {
        (0..<max(0, count)).map { "\(base)-step-\($0 + 1).png" }
    }

    /// Seconds with one decimal in the user's locale, the precision holds snap to.
    static func seconds(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}
