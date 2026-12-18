import SwiftUI
import VitrineDomain
import VitrineRendering

// The shared chrome components of the current designed surfaces.
// Every visual value here resolves through `VitrineTokens`; the shapes and
// measurements mirror the design-system component classes one to one, so the
// Settings window, the editor inspector, and the menu-bar panel all read as the
// same design system.

// MARK: - Gradient swatches

/// One gradient swatch (`.swatch`): rounded, hover-scaled, with a hairline, or a
/// ring when selected. 26 pt in Settings, 28 pt in the editor inspector.
struct GradientSwatch: View {
    let preset: GradientPreset
    let isSelected: Bool
    var size: CGFloat = 26
    let action: () -> Void

    var body: some View {
        FillSwatch(
            title: Text(verbatim: preset.rawValue), isSelected: isSelected, size: size,
            action: action
        ) {
            preset.gradient
        }
    }
}

/// The swatch chrome around any fill.
struct FillSwatch<Fill: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: Text
    let isSelected: Bool
    var size: CGFloat = 26
    /// Width over height for a swatch that fills its share of a row; `nil` keeps it `size` square.
    var aspectRatio: CGFloat? = nil
    var cornerRadius: CGFloat = 9
    let action: () -> Void
    @ViewBuilder var fill: Fill

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            sized(fill.insetSelection(isSelected, cornerRadius: cornerRadius))
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .modifier(
                    DecorativeScaleEffect(
                        isActive: isHovered, scale: DecorativeScaleEffect.hoverScale,
                        reduceMotion: reduceMotion))
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: cornerRadius, padding: 2)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder private func sized(_ content: some View) -> some View {
        if let aspectRatio {
            content.aspectRatio(aspectRatio, contentMode: .fit).frame(maxWidth: .infinity)
        } else {
            content.frame(width: size, height: size)
        }
    }
}

/// Any background as a flat fill, for chips and tiles that name or offer one.
struct BackgroundFill: View {
    let background: VitrineDomain.BackgroundStyle

    var body: some View {
        switch background {
        case .solid(let color): color.color
        case .gradient(let preset): preset.gradient
        case .customGradient(let gradient): gradient.linearGradient
        case .mesh(let mesh): mesh.meshGradient
        case .image:
            VitrineTokens.Chrome.tile.overlay(
                Image(systemName: "photo")
                    .font(.system(size: 8))
                    .foregroundStyle(VitrineTokens.Text.secondary))
        case .transparent: TransparencyGrid(cell: 4)
        }
    }
}

/// The cells an image viewer shows behind transparency.
struct TransparencyGrid: View {
    var cell: CGFloat = 8

    var body: some View {
        Canvas { context, size in
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .color(VitrineTokens.Chrome.checkerBase))
            let squares = Path { path in
                for row in 0...Int(size.height / cell) {
                    for column in 0...Int(size.width / cell) where (row + column).isMultiple(of: 2)
                    {
                        path.addRect(
                            CGRect(
                                x: CGFloat(column) * cell, y: CGFloat(row) * cell,
                                width: cell, height: cell))
                    }
                }
            }
            context.fill(squares, with: .color(VitrineTokens.Chrome.checkerSquare))
        }
    }
}

/// The swatch that derives a background from the capture.
struct MagicBackgroundSwatch: View {
    let isSelected: Bool
    var size: CGFloat = 26
    let action: () -> Void

    var body: some View {
        FillSwatch(title: Text("Magic"), isSelected: isSelected, size: size, action: action) {
            AngularGradient(
                colors: GradientPreset.allCases.flatMap { $0.stopColors.map(\.color) },
                center: .center
            )
            .overlay(
                Image(systemName: "wand.and.sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(radius: 1)
            )
        }
    }
}

/// The dashed "+" swatch that leads to the custom background kinds.
struct CustomBackgroundSwatch: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var size: CGFloat = 26
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    contrast == .increased
                        ? VitrineTokens.Text.tertiary : VitrineTokens.Line.border,
                    style: StrokeStyle(lineWidth: 1.5, dash: [3, 2.5])
                )
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: "plus")
                        .font(.system(size: 11))
                        .foregroundStyle(
                            contrast == .increased
                                ? VitrineTokens.Text.secondary : VitrineTokens.Text.tertiary)
                )
                .modifier(
                    DecorativeScaleEffect(
                        isActive: isHovered, scale: DecorativeScaleEffect.hoverScale,
                        reduceMotion: reduceMotion)
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: 9, padding: 2)
        .onHover { isHovered = $0 }
        .help("Solid color, custom gradient, mesh, or image")
        .accessibilityLabel("Custom background")
    }
}
