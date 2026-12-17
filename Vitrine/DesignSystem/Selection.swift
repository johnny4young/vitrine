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

    /// Adds a keyboard focus ring around controls styled with `.plain`, which drop
    /// macOS's native focus outline.
    func plainFocusRing<S: InsettableShape>(
        _ shape: S, padding: CGFloat = 2, glow: Bool = false
    ) -> some View {
        modifier(PlainFocusRing(shape: shape, padding: padding, glow: glow))
    }

    func plainFocusRing(
        cornerRadius: CGFloat = VitrineTokens.Radius.control,
        padding: CGFloat = 2, glow: Bool = false
    ) -> some View {
        plainFocusRing(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            padding: padding, glow: glow)
    }
}

private struct PlainFocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    let padding: CGFloat
    let glow: Bool

    func body(content: Content) -> some View {
        PlainFocusRingHost(shape: shape, padding: padding, glow: glow) {
            content
        }
    }
}

private struct PlainFocusRingHost<Content: View, S: InsettableShape>: View {
    let shape: S
    let padding: CGFloat
    let glow: Bool
    @ViewBuilder let content: Content

    @FocusState private var isFocused: Bool

    var body: some View {
        let focused = isFocused
        content
            .focused($isFocused)
            .overlay {
                if focused {
                    shape
                        .strokeBorder(VitrineTokens.Line.focusRing, lineWidth: Brand.Stroke.focus)
                        .padding(-padding)
                        .allowsHitTesting(false)
                }
            }
            .background {
                if glow && focused {
                    shape
                        .stroke(VitrineTokens.Line.focusGlow, lineWidth: 3)
                        .padding(-padding)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// A button-style toggle whose on state is the selection ink, not the window's accent.
struct SelectionToggleStyle: ToggleStyle {
    @Environment(\.colorSchemeContrast) private var contrast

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
                .overlay {
                    if contrast == .increased && !configuration.isOn {
                        shape
                            .strokeBorder(
                                VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline
                            )
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .plainFocusRing(shape, padding: 1.5)
        .accessibilityAddTraits(configuration.isOn ? [.isSelected] : [])
    }
}
