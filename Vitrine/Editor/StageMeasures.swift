import SwiftUI

/// Where the dimension lines sit around the fitted card.
enum StageMeasureLayout {
    /// From the card's edge to its dimension line.
    nonisolated static let offset: CGFloat = 20
    /// The tick across each end of a line.
    nonisolated static let tick: CGFloat = 7
    static let labelSize = VitrineTokens.FontSize.caption
    /// Measure numbers step up to primary text under Increase Contrast.
    static func labelColor(_ contrast: ColorSchemeContrast) -> Color {
        contrast == .increased ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
    }
    /// The line breaks around its label by this much on each side.
    static let gap = EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)

    /// The centers of the width label, over the top edge, and the height label, beside the
    /// right edge.
    static func labelCenters(around card: CGRect) -> (width: CGPoint, height: CGPoint) {
        (
            CGPoint(x: card.midX, y: card.minY - offset),
            CGPoint(x: card.maxX + offset, y: card.midY)
        )
    }
}

/// A destination change, as opposed to the card growing with its content. The destination
/// is known a pass before the card is measured at it, so the count starts with it.
private struct StageFitReadout: Equatable {
    let destination: CGSize?
    let morph: Int
}

/// Dimension lines along the card's top and right edges, labelled with the output size like
/// a drawing. Stage chrome: no export, share link or CLI render draws them.
///
/// It reads the card's measured size, so it is a view of its own and the editor's body
/// does not. See ``PreviewCardGeometry``.
struct StageMeasures: View {
    let settings: AppSettings
    let geometry: PreviewCardGeometry
    let stageSize: CGSize

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var widthLabel = CGSize.zero
    @State private var heightLabel = CGSize.zero

    var body: some View {
        if let card = StageLayout.cardFrame(card: geometry.size, in: stageSize) {
            let destination = settings.effectiveFixedSize
            let output = destination ?? geometry.size
            let readout = StageFitReadout(
                destination: destination, morph: geometry.morph.generation)
            let style = VitrineTokens.StageLight.resolved(for: colorScheme)
            let pixel = 1 / max(displayScale, 1)
            let increased = contrast == .increased
            let labelColor = StageMeasureLayout.labelColor(contrast)
            let centers = StageMeasureLayout.labelCenters(around: card)
            let gap = StageMeasureLayout.gap
            let lines = DimensionLines(
                card: card, pixel: pixel,
                widthGap: widthLabel.width + gap.leading + gap.trailing,
                heightGap: heightLabel.height + gap.top + gap.bottom)
            ZStack(alignment: .topLeading) {
                // Not until the labels are measured, or the lines run through them.
                if widthLabel != .zero, heightLabel != .zero {
                    Group {
                        lines.stroke(
                            increased ? style.measureTick : style.measureLine, lineWidth: pixel)
                        lines.ticks.stroke(style.measureTick, lineWidth: pixel)
                    }
                    .accessibilityHidden(true)
                }
                // The one element, at the width label, so it never covers the card.
                label(output.width, color: labelColor, readout: readout, size: $widthLabel)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(
                        Text("Output size, \(ExportOutputLabel.spokenDimensions(output))")
                    )
                    .accessibilityIdentifier("editor-stage-measures")
                    .position(centers.width)
                label(output.height, color: labelColor, readout: readout, size: $heightLabel)
                    .accessibilityHidden(true)
                    .position(centers.height)
            }
            .frame(width: stageSize.width, height: stageSize.height, alignment: .topLeading)
            // As the card moves: a spring for a new destination, an ease for any other refit.
            .motionSensitiveAnimation(.spring(StageFitMorph.spring), value: readout.morph)
            .motionSensitiveAnimation(
                StageLayout.fitAnimation,
                value: StageLayout.fitScale(card: geometry.size, in: stageSize)
            )
            .allowsHitTesting(false)
        }
    }

    private func label(
        _ value: CGFloat, color: Color, readout: StageFitReadout, size: Binding<CGSize>
    ) -> some View {
        CountingMeasure(value: value, color: color)
            // Counts along only while the card eases to a new destination.
            .motionSensitiveAnimation(.spring(StageFitMorph.spring), value: readout)
            .transaction { $0.animation = nil }
            .onGeometryChange(for: CGSize.self, of: \.size) { size.wrappedValue = $0 }
    }
}

/// A whole number in the measure voice that counts from one value to the next when animated.
private struct CountingMeasure: View, Animatable {
    var value: CGFloat
    let color: Color

    var animatableData: CGFloat {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        MeasureText(
            text: Text(verbatim: "\(Int(value.rounded()))"), size: StageMeasureLayout.labelSize,
            weight: .medium, color: color
        )
        .monospacedDigit()
        .fixedSize()
    }
}

/// A one-pixel line just off the card's top and right edges, broken around each label, or
/// only the ticks across their ends.
nonisolated private struct DimensionLines: Shape {
    var card: CGRect
    let pixel: CGFloat
    /// How much of the top and right lines their labels take, at the middle of each.
    let widthGap: CGFloat
    let heightGap: CGFloat
    var drawsTicks = false

    var ticks: DimensionLines {
        var ticks = self
        ticks.drawsTicks = true
        return ticks
    }

    var animatableData: CGRect.AnimatableData {
        get { card.animatableData }
        set { card.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let offset = StageMeasureLayout.offset
        let half = StageMeasureLayout.tick / 2
        // Centered on a device pixel, so the hairline stays crisp.
        let top = snapped(card.minY - offset)
        let right = snapped(card.maxX + offset)
        return Path { path in
            if drawsTicks {
                for x in [snapped(card.minX), snapped(card.maxX)] {
                    path.move(to: CGPoint(x: x, y: top - half))
                    path.addLine(to: CGPoint(x: x, y: top + half))
                }
                for y in [snapped(card.minY), snapped(card.maxY)] {
                    path.move(to: CGPoint(x: right - half, y: y))
                    path.addLine(to: CGPoint(x: right + half, y: y))
                }
            } else {
                let across = min(widthGap, card.width) / 2
                for (from, to) in [
                    (card.minX, card.midX - across), (card.midX + across, card.maxX),
                ] {
                    path.move(to: CGPoint(x: from, y: top))
                    path.addLine(to: CGPoint(x: to, y: top))
                }
                let down = min(heightGap, card.height) / 2
                for (from, to) in [(card.minY, card.midY - down), (card.midY + down, card.maxY)] {
                    path.move(to: CGPoint(x: right, y: from))
                    path.addLine(to: CGPoint(x: right, y: to))
                }
            }
        }
    }

    private func snapped(_ value: CGFloat) -> CGFloat {
        (value / pixel).rounded(.down) * pixel + pixel / 2
    }
}
