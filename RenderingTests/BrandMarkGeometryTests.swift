import AppKit
import SwiftUI
import Testing
import VitrineRendering

@Suite("Brand mark geometry")
struct BrandMarkGeometryTests {
    @Test func theMarkSitsOnTheTwentyFourGridWithItsStrokeInside() {
        let grid = CGRect(x: 0, y: 0, width: 24, height: 24)
        #expect(
            BrandMarkGeometry.path(in: grid).boundingBoxOfPath
                == CGRect(x: 3, y: 3, width: 18, height: 18))
        let half = BrandMarkGeometry.strokeWidth / 2
        let outline = BrandMarkGeometry.outline(in: grid).boundingBoxOfPath
        #expect(abs(outline.minX - (3 - half)) < 0.01)
        #expect(abs(outline.maxY - (21 + half)) < 0.01)
        #expect(grid.contains(outline))
    }

    @Test func strokesScaleWithTheSide() {
        let outline = BrandMarkGeometry.outline(in: CGRect(x: 0, y: 0, width: 48, height: 48))
            .boundingBoxOfPath
        #expect(abs(outline.minX - (6 - BrandMarkGeometry.strokeWidth)) < 0.01)
    }

    @Test func aWideRectCentresASquareMark() {
        let bounds = BrandMarkGeometry.path(in: CGRect(x: 0, y: 0, width: 48, height: 24))
            .boundingBoxOfPath
        #expect(bounds == CGRect(x: 15, y: 3, width: 18, height: 18))
    }

    @Test func theMenuBarImageIsATemplateThatDrawsOnlyTheStrokes() throws {
        let image = BrandMarkGeometry.templateImage()
        #expect(image.isTemplate)
        #expect(image.size.width == BrandMarkGeometry.menuBarPointSize)
        #expect(image.size.height == BrandMarkGeometry.menuBarPointSize)

        let pixels = 48
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()

        func alpha(_ gridX: CGFloat, _ gridY: CGFloat) -> CGFloat {
            let scale = CGFloat(pixels) / 24
            return rep.colorAt(x: Int(gridX * scale), y: Int(gridY * scale))?.alphaComponent ?? 0
        }
        #expect(alpha(3, 3) > 0.5)  // top-left corner
        #expect(alpha(21, 21) > 0.5)  // bottom-right corner
        #expect(alpha(6.5, 12) > 0.5)  // left chevron tip
        #expect(alpha(12, 12) == 0)  // the case is open
        #expect(alpha(12, 3) == 0)  // corners, not a full frame
    }

    @MainActor
    @Test func theInAppMarkSpansTheSizeItIsGiven() throws {
        let renderer = ImageRenderer(content: BrandMark(size: 48).environment(\.colorScheme, .dark))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let rep = NSBitmapImageRep(cgImage: image)
        let inked = (0..<rep.pixelsWide).filter { x in
            (0..<rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.5 }
        }
        let first = try #require(inked.first)
        let last = try #require(inked.last)
        #expect(first <= 1)
        #expect(last >= rep.pixelsWide - 2)
    }
}
