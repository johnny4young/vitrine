import SwiftUI
import VitrineRendering

// Selection carries no colour: an outline in the appearance's ink (white in dark, ink in
// Daylight), or that ink as a fill behind ``VitrineTokens/Chrome/selectedLabel``.

enum SelectionMetrics {
    /// The space between an item and its outline.
    static let gap: CGFloat = 3
    static let width: CGFloat = 2
    static var outset: CGFloat { gap + width }

    /// The outline around a rounded rectangle of `cornerRadius`.
    static func outlineShape(cornerRadius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius + outset, style: .continuous)
    }
}

extension View {
    /// Tiles and cards: the outline a gap outside a rounded rectangle of `cornerRadius`.
    /// Its space is reserved in every state, so selecting never moves a neighbour.
    func selectionOutline(_ isSelected: Bool, cornerRadius: CGFloat) -> some View {
        padding(SelectionMetrics.outset)
            .overlay {
                if isSelected {
                    SelectionMetrics.outlineShape(cornerRadius: cornerRadius)
                        .strokeBorder(
                            VitrineTokens.Chrome.selectionInk, lineWidth: SelectionMetrics.width)
                }
            }
    }

    /// Chips and dots: the item's own edge turns into the outline; `rest` is its edge
    /// otherwise.
    func selectionRing<S: InsettableShape>(
        _ isSelected: Bool, in shape: S, rest: Color = VitrineTokens.Line.border
    ) -> some View {
        overlay(
            shape.strokeBorder(
                isSelected ? VitrineTokens.Chrome.selectionInk : rest,
                lineWidth: isSelected ? SelectionMetrics.width : Brand.Stroke.hairline)
        )
    }

    /// Swatches whose own fill may match the outline: when selected, the fill shrinks
    /// inside a gap so the outline stays readable. Apply before sizing the fill.
    func insetSelection(_ isSelected: Bool, cornerRadius: CGFloat) -> some View {
        clipShape(
            RoundedRectangle(
                cornerRadius: isSelected ? cornerRadius - SelectionMetrics.gap : cornerRadius,
                style: .continuous)
        )
        .padding(isSelected ? SelectionMetrics.gap + Brand.Stroke.hairline : 0)
        .selectionRing(
            isSelected, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// A button-style toggle whose on state is the selection ink, not the window's accent.
struct SelectionToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm, style: .continuous)
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: VitrineTokens.FontSize.body, weight: .medium))
                .foregroundStyle(
                    configuration.isOn
                        ? VitrineTokens.Chrome.selectedLabel : VitrineTokens.Text.secondary
                )
                .frame(minWidth: 28, minHeight: 22)
                .padding(.horizontal, VitrineTokens.Spacing.xs)
                .background(
                    shape.fill(
                        configuration.isOn
                            ? VitrineTokens.Chrome.selectionInk
                            : VitrineTokens.Chrome.segmentTrack)
                )
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
    }
}
