// The menu-bar helper compiles this file on its own, so it imports AppKit only.
import AppKit

/// Vitrine's mark: code chevrons inside the four corners of a case, drawn with round
/// strokes on a 24-unit grid. The in-app `BrandMark`, the menu-bar item and its helper
/// all draw from this one definition.
public nonisolated enum BrandMarkGeometry {
    public static let strokeWidth: CGFloat = 1.6
    public static let menuBarPointSize: CGFloat = 20
    private static let grid: CGFloat = 24
    /// Margin between the canvas and the stroked mark's outer edge, as a fraction of the ink span.
    public static let inkInset: CGFloat = (3 - strokeWidth / 2) / (18 + strokeWidth)

    /// The unstroked centre-line path, scaled from the grid to fit `rect` (y-down).
    public static func path(in rect: CGRect) -> CGPath {
        let scale = min(rect.width, rect.height) / grid
        let transform = CGAffineTransform(
            translationX: rect.midX - grid * scale / 2,
            y: rect.midY - grid * scale / 2
        ).scaledBy(x: scale, y: scale)
        let path = CGMutablePath()
        for polyline in polylines {
            path.addLines(between: polyline, transform: transform)
        }
        return path
    }

    /// The filled outline of the stroked mark, so every surface shares one stroke style.
    public static func outline(in rect: CGRect) -> CGPath {
        path(in: rect).copy(
            strokingWithWidth: strokeWidth * (min(rect.width, rect.height) / grid),
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 10
        )
    }

    /// A template image of the mark, so AppKit tints it for light, dark and selected bars.
    public static func templateImage() -> NSImage {
        let side = NSSize(width: menuBarPointSize, height: menuBarPointSize)
        let image = NSImage(size: side, flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(outline(in: rect))
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Vitrine"
        return image
    }

    private static let polylines: [[CGPoint]] = [
        [CGPoint(x: 3, y: 7.5), CGPoint(x: 3, y: 3), CGPoint(x: 7.5, y: 3)],
        [CGPoint(x: 16.5, y: 3), CGPoint(x: 21, y: 3), CGPoint(x: 21, y: 7.5)],
        [CGPoint(x: 21, y: 16.5), CGPoint(x: 21, y: 21), CGPoint(x: 16.5, y: 21)],
        [CGPoint(x: 7.5, y: 21), CGPoint(x: 3, y: 21), CGPoint(x: 3, y: 16.5)],
        [CGPoint(x: 9.75, y: 8.625), CGPoint(x: 6.375, y: 12), CGPoint(x: 9.75, y: 15.375)],
        [CGPoint(x: 14.25, y: 8.625), CGPoint(x: 17.625, y: 12), CGPoint(x: 14.25, y: 15.375)],
    ]
}
