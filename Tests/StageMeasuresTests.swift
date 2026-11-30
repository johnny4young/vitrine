import CoreGraphics
import Testing

@testable import Vitrine

@Suite("Stage measures")
struct StageMeasuresTests {
    /// Room for a four-digit label in the measure voice and its gap, half on each side.
    private let labelHalfWidth: CGFloat = 24
    private let labelHalfHeight: CGFloat = 12

    @Test(arguments: [
        CGSize(width: 1600, height: 900), CGSize(width: 1080, height: 1920),
        CGSize(width: 1200, height: 630), CGSize(width: 300, height: 120),
    ])
    func labelsStayOnTheStageAtEveryFit(card: CGSize) throws {
        for stage in [CGSize(width: 420, height: 300), CGSize(width: 820, height: 540)] {
            let frame = try #require(StageLayout.cardFrame(card: card, in: stage))
            let centers = StageMeasureLayout.labelCenters(around: frame)
            #expect(centers.width.y - labelHalfHeight >= 0)
            #expect(centers.height.x + labelHalfWidth <= stage.width)
            #expect(centers.width.x == frame.midX && centers.height.y == frame.midY)
        }
    }
}
