import SwiftUI
import VitrineDomain
import VitrineRendering

/// Where the diagram draws the card. Insets are drawn at half size from a floor that keeps
/// each label room, and capped so the card never shrinks to a sliver.
struct FrameDiagramLayout {
    static let size = CGSize(width: 120, height: 100)
    static let scale: CGFloat = 0.5
    static let minimumInset: CGFloat = 14
    static let maximumInset = CGSize(width: 36, height: 30)
    static let labelSize: CGFloat = 10

    let card: CGRect
    let cornerRadius: CGFloat

    init(insets: EdgeInsets, cornerRadius: CGFloat) {
        let size = Self.size
        let leading = Self.drawn(insets.leading, cap: Self.maximumInset.width)
        let trailing = Self.drawn(insets.trailing, cap: Self.maximumInset.width)
        let top = Self.drawn(insets.top, cap: Self.maximumInset.height)
        let bottom = Self.drawn(insets.bottom, cap: Self.maximumInset.height)
        card = CGRect(
            x: leading, y: top, width: size.width - leading - trailing,
            height: size.height - top - bottom)
        self.cornerRadius = min(cornerRadius * Self.scale, min(card.width, card.height) / 2)
    }

    private static func drawn(_ inset: CGFloat, cap: CGFloat) -> CGFloat {
        let floor = CGFloat(SettingsDefaults.paddingRange.lowerBound)
        return min(minimumInset + max(0, inset - floor) * scale, cap)
    }
}

/// The capture's canvas in miniature beside the Canvas sliders: the padding on each edge as
/// it renders, so Balance shows the card lifted and the shadow counted, and the corner radius.
struct FrameDiagram: View {
    let style: SnapshotConfig

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.backgroundImageStore) private var backgroundImages

    var body: some View {
        let insets = style.canvasInsets
        let layout = FrameDiagramLayout(insets: insets, cornerRadius: style.cornerRadius)
        let card = layout.card
        let lineColor =
            contrast == .increased ? VitrineTokens.Text.secondary : VitrineTokens.Text.tertiary
        let labelColor = StageMeasureLayout.labelColor(contrast)
        let cardShape = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm, style: .continuous)
                .fill(VitrineTokens.Chrome.segmentTrack)
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: VitrineTokens.Radius.sm, style: .continuous)
                            .strokeBorder(VitrineTokens.Line.border)
                    }
                }
            // A plain caster, so the dots are not shadowed too.
            cardShape
                .fill(cardFill)
                .brandShadow(cardShadow)
                .overlay(cardShape.strokeBorder(VitrineTokens.Line.border, lineWidth: 1))
                .overlay(alignment: .topLeading) {
                    if style.drawsWindowChrome { trafficLights(cornerRadius: layout.cornerRadius) }
                }
                .frame(width: card.width, height: card.height)
                .offset(x: card.minX, y: card.minY)
            FrameDiagramMeasures(card: card).stroke(lineColor, lineWidth: 1)
            FrameDiagramCorner(card: card, radius: layout.cornerRadius)
                .stroke(
                    VitrineTokens.Text.primary,
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            label(insets.leading, color: labelColor)
                .position(x: card.minX / 2, y: card.midY - 8)
            label(insets.top, color: labelColor)
                .fixedSize()
                .frame(height: card.minY)
                .offset(x: card.midX + 4)
            label(style.cornerRadius, prefix: "r", color: labelColor)
                .fixedSize()
                .offset(
                    x: card.maxX - 2,
                    y: min(
                        card.maxY + 4,
                        FrameDiagramLayout.size.height - FrameDiagramLayout.labelSize - 3))
        }
        .frame(width: FrameDiagramLayout.size.width, height: FrameDiagramLayout.size.height)
        .motionSensitiveAnimation(.easeOut(duration: 0.2), value: style.paddingMode)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(Text("Padding on each edge"))
        .accessibilityValue(
            Text(
                "\(Int(insets.leading.rounded())) at the sides, \(Int(insets.top.rounded())) at the top, \(Int(insets.bottom.rounded())) at the bottom, corners \(Int(style.cornerRadius.rounded()))"
            )
        )
        .accessibilityIdentifier("canvas-frame-diagram")
    }

    /// The card's own fill for code; an image has no single colour.
    private var cardFill: Color {
        style.usesImageContent ? VitrineTokens.Surface.card : style.cardBackgroundColor
    }

    private var cardShadow: Brand.ShadowStyle {
        let shadow = style.renderedCardShadow(backgroundImages: backgroundImages)
        return Brand.ShadowStyle(
            color: shadow.color, radius: shadow.radius * FrameDiagramLayout.scale / 2,
            x: shadow.x, y: shadow.y * FrameDiagramLayout.scale / 2)
    }

    private func trafficLights(cornerRadius: CGFloat) -> some View {
        HStack(spacing: 2.5) {
            ForEach(Brand.windowDotColors, id: \.self) {
                Circle().fill($0).frame(width: 4, height: 4)
            }
        }
        .padding(.top, 5)
        .padding(.leading, max(5, cornerRadius / 2))
    }

    private func label(_ value: CGFloat, prefix: String = "", color: Color) -> some View {
        MeasureText(
            text: Text(verbatim: "\(prefix)\(Int(value.rounded()))"),
            size: FrameDiagramLayout.labelSize, weight: .medium, color: color
        )
        .monospacedDigit()
    }
}

/// The leading padding along the card's middle and the top padding above its center, each
/// with a tick at both ends.
nonisolated private struct FrameDiagramMeasures: Shape {
    let card: CGRect
    private let tick: CGFloat = 3

    func path(in rect: CGRect) -> Path {
        var path = Path()
        measure(&path, from: CGPoint(x: 0, y: card.midY), to: CGPoint(x: card.minX, y: card.midY))
        measure(&path, from: CGPoint(x: card.midX, y: 0), to: CGPoint(x: card.midX, y: card.minY))
        return path
    }

    /// A horizontal or vertical line with a tick across each end, inset half a point.
    private func measure(_ path: inout Path, from start: CGPoint, to end: CGPoint) {
        path.move(to: start)
        path.addLine(to: end)
        let horizontal = start.y == end.y
        let along = CGVector(dx: horizontal ? 0.5 : 0, dy: horizontal ? 0 : 0.5)
        let across = CGVector(dx: horizontal ? 0 : tick, dy: horizontal ? tick : 0)
        for (point, sign) in [(start, 1.0), (end, -1.0)] {
            let center = CGPoint(x: point.x + sign * along.dx, y: point.y + sign * along.dy)
            path.move(to: CGPoint(x: center.x - across.dx, y: center.y - across.dy))
            path.addLine(to: CGPoint(x: center.x + across.dx, y: center.y + across.dy))
        }
    }
}

/// The card's bottom-trailing corner, traced just outside its curve so it reads on any
/// theme's card, and a little past it so a small radius still shows.
nonisolated private struct FrameDiagramCorner: Shape {
    let card: CGRect
    let radius: CGFloat
    private let outset: CGFloat = 2.5
    private let reach: CGFloat = 9

    func path(in rect: CGRect) -> Path {
        let edge = card.insetBy(dx: -outset, dy: -outset)
        let radius = radius + outset
        let reach = max(radius, reach)
        return Path { path in
            path.move(to: CGPoint(x: edge.maxX - reach, y: edge.maxY))
            path.addLine(to: CGPoint(x: edge.maxX - radius, y: edge.maxY))
            path.addQuadCurve(
                to: CGPoint(x: edge.maxX, y: edge.maxY - radius),
                control: CGPoint(x: edge.maxX, y: edge.maxY))
            path.addLine(to: CGPoint(x: edge.maxX, y: edge.maxY - reach))
        }
    }
}
