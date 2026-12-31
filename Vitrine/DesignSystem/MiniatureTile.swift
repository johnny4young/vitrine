import SwiftUI
import VitrineRendering

enum MiniatureTileMetrics {
    static let size = CGSize(width: 64, height: 42)
    static let focusWidth: CGFloat = 2.5
    /// Reserved around the tile so a clipping container keeps the focus halo.
    static var margin: CGFloat { SelectionMetrics.outset + focusWidth }
}

/// The tile's look for one combination of states. Selection is the selection outline,
/// keyboard focus an accent halo outside it, and hover a lifted hairline.
struct MiniatureTileChrome<Miniature: View>: View {
    let isSelected: Bool
    let isHovered: Bool
    let isFocused: Bool
    var size = MiniatureTileMetrics.size
    @ViewBuilder var miniature: Miniature

    @ReducesMotion private var reduceMotion

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Brand.Radius.sm, style: .continuous)
    }
    private var outlineShape: RoundedRectangle {
        SelectionMetrics.outlineShape(cornerRadius: Brand.Radius.sm)
    }

    var body: some View {
        miniature
            .frame(width: size.width, height: size.height)
            .clipShape(tileShape)
            // A plain caster, so the shadow never darkens the miniature's own layers.
            .background(
                tileShape.fill(VitrineTokens.Surface.panel)
                    .brandShadow(
                        isHovered && !isSelected ? Brand.Shadow.card : Brand.ShadowStyle.none)
            )
            .overlay(
                tileShape.strokeBorder(
                    isHovered ? VitrineTokens.Text.tertiary : VitrineTokens.Line.border,
                    lineWidth: Brand.Stroke.hairline)
            )
            .selectionOutline(isSelected, cornerRadius: Brand.Radius.sm)
            .background(
                outlineShape
                    .inset(by: -MiniatureTileMetrics.focusWidth / 2)
                    .stroke(
                        isFocused ? VitrineTokens.Line.focusHalo : .clear,
                        lineWidth: MiniatureTileMetrics.focusWidth)
            )
            .padding(MiniatureTileMetrics.focusWidth)
            .offset(y: isHovered && !reduceMotion ? -2 : 0)
            .contentShape(outlineShape)
            .motionSensitiveAnimation(.easeOut(duration: 0.15), value: isHovered)
    }
}
