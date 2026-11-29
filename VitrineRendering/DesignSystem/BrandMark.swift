import SwiftUI
import VitrineDomain

/// Vitrine's brand mark (`BrandMarkGeometry`), the same drawing as the menu-bar item.
/// Chrome draws it in the primary text colour; the signature gradient is reserved for
/// surfaces that stand in for a capture, such as social cards.
public struct BrandMark: View {
    /// Side of the square mark, in points.
    public var size: CGFloat = 48
    /// Fill the strokes with `Brand.Gradient.signature` instead of the text colour.
    public var gradient: Bool = false

    public init(size: CGFloat = 48, gradient: Bool = false) {
        self.size = size
        self.gradient = gradient
    }

    public var body: some View {
        BrandMarkShape()
            .fill(fill)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var fill: AnyShapeStyle {
        gradient
            ? AnyShapeStyle(Brand.Gradient.signature)
            : AnyShapeStyle(Brand.Palette.textPrimary.color)
    }
}

private nonisolated struct BrandMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(BrandMarkGeometry.outline(in: rect))
    }
}
