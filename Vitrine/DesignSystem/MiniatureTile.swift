import SwiftUI
import VitrineRendering

/// A style choice drawn as a miniature of the capture rather than a word: presets,
/// themes, sizes and recipes. The tile owns its states; the caller supplies the
/// miniature and the selection.
struct MiniatureTile<Miniature: View>: View {
    let title: Text
    let isSelected: Bool
    var size = MiniatureTileMetrics.size
    let action: () -> Void
    @ViewBuilder var miniature: Miniature

    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            MiniatureTileChrome(
                isSelected: isSelected, isHovered: isHovered, isFocused: isFocused, size: size,
                miniature: { miniature })
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

enum MiniatureTileMetrics {
    static let size = CGSize(width: 64, height: 42)
    /// The space between the miniature and its selection outline.
    static let selectionGap: CGFloat = 3
    static let selectionWidth: CGFloat = 2
    static let focusWidth: CGFloat = 2.5
    static var outset: CGFloat { selectionGap + selectionWidth }
    /// Reserved around the tile so a clipping container keeps the focus halo.
    static var margin: CGFloat { outset + focusWidth }
}

/// The tile's look for one combination of states. Selection is the white outline,
/// keyboard focus an accent halo outside it, and hover a lifted hairline.
struct MiniatureTileChrome<Miniature: View>: View {
    let isSelected: Bool
    let isHovered: Bool
    let isFocused: Bool
    var size = MiniatureTileMetrics.size
    @ViewBuilder var miniature: Miniature

    @ReducesMotion private var reduceMotion

    private var outset: CGFloat { MiniatureTileMetrics.outset }
    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Brand.Radius.sm, style: .continuous)
    }
    private var outlineShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Brand.Radius.sm + outset, style: .continuous)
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
            // Reserved in every state so selecting a tile never moves its neighbours.
            .padding(outset)
            .overlay(
                outlineShape.strokeBorder(
                    isSelected ? VitrineTokens.Chrome.swatchSelectedBorder : .clear,
                    lineWidth: MiniatureTileMetrics.selectionWidth)
            )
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
