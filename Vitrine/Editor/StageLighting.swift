import SwiftUI
import VitrineDomain
import VitrineRendering

/// Where the card, its floor and its caption sit on the stage, shared by the lighting and
/// the caption so the two never disagree.
enum StageLayout {
    /// The room the fitted card keeps from the stage's edges, across both sides: enough for
    /// the measures along its top and right edges and their labels.
    static let fitMargin = CGSize(width: 128, height: 88)
    /// How the card and everything placed around it ease to a new fit.
    static let fitAnimation = Animation.easeInOut(duration: 0.25)
    /// From the card's bottom edge to the floor line.
    static let floorOffset: CGFloat = 18
    /// From the card's bottom edge to the caption, clear of the floor and reflection.
    static let captionGap: CGFloat = 48

    /// A tenth of the card, kept short enough to end above the caption and within `room`.
    static func reflectionHeight(cardHeight: CGFloat, room: CGFloat = .infinity) -> CGFloat {
        max(min(max(cardHeight * 0.1, 12), 26, room), 0)
    }

    /// The scale that keeps a card of size `card` fully visible in `stage` with
    /// ``fitMargin`` to spare, never upscaling past its natural size.
    static func fitScale(card: CGSize, in stage: CGSize) -> CGFloat {
        guard card.width > 0, card.height > 0 else { return 1 }
        return min(
            1,
            (stage.width - fitMargin.width) / card.width,
            (stage.height - fitMargin.height) / card.height)
    }

    /// The fitted card's frame in the stage's coordinates, centered; nil until the card is
    /// measured.
    static func cardFrame(card: CGSize, in stage: CGSize) -> CGRect? {
        guard card.width > 0, card.height > 0 else { return nil }
        let scale = fitScale(card: card, in: stage)
        // A stage narrower than the margin, such as the unmeasured zero size, fits nothing.
        guard scale > 0 else { return nil }
        let size = CGSize(width: card.width * scale, height: card.height * scale)
        return CGRect(
            x: (stage.width - size.width) / 2, y: (stage.height - size.height) / 2,
            width: size.width, height: size.height)
    }

    /// The light from the top: a lamp about a fifth of the card's width, opening to just
    /// past the card's width where it meets the floor.
    struct Cone: Equatable {
        let lampWidth: CGFloat
        /// The width where the light has faded out, `length` below the lamp.
        let baseWidth: CGFloat
        let length: CGFloat

        func width(at y: CGFloat) -> CGFloat {
            lampWidth + (baseWidth - lampWidth) * y / length
        }
    }

    static func cone(cardWidth: CGFloat, floorY: CGFloat) -> Cone {
        let lampWidth = min(max(cardWidth * 0.19, 72), 210)
        let floorWidth = max(cardWidth * 1.06, lampWidth + 80)
        let floorY = max(floorY, 1)
        let length = floorY / 0.9
        return Cone(
            lampWidth: lampWidth,
            baseWidth: lampWidth + (floorWidth - lampWidth) * length / floorY, length: length)
    }
}

/// The two colors the stage catches from the capture's background.
struct StageTint: Equatable {
    let leading: Color
    let trailing: Color
}

/// The editor's lit case: a dark wall, one light from the top, a floor line under the card
/// and a short reflection, all gradients behind the stage. Stage chrome, so no export,
/// share link or CLI render draws it. Reduce Transparency, Increase Contrast and Solid
/// surfaces show the flat stage instead, with a solid strip for the copy signal.
struct StageLighting: View {
    let geometry: PreviewCardGeometry
    /// The card's fit area, above the caption.
    let stageSize: CGSize
    /// Nil for a capture with no color of its own to cast, such as a transparent one.
    let tint: StageTint?
    let confirmation: CopyConfirmation

    @Environment(\.colorScheme) private var colorScheme
    @ChromeSurfaceResolution private var surface

    var body: some View {
        Group {
            if surface.usesStageLighting {
                lit
            } else {
                VitrineTokens.Surface.stage
                    .overlay(alignment: .top) {
                        FlatStageLamp(width: lampWidth, confirmation: confirmation)
                    }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var lampWidth: CGFloat {
        let card = StageLayout.cardFrame(card: geometry.size, in: stageSize)
        let floorY = card.map { $0.maxY + StageLayout.floorOffset } ?? stageSize.height
        return StageLayout.cone(cardWidth: card?.width ?? stageSize.width / 2, floorY: floorY)
            .lampWidth
    }

    private var lit: some View {
        let style = VitrineTokens.StageLight.resolved(for: colorScheme)
        let card = StageLayout.cardFrame(card: geometry.size, in: stageSize)
        let floorY = card.map { $0.maxY + StageLayout.floorOffset } ?? stageSize.height
        return GeometryReader { proxy in
            let width = proxy.size.width
            let floorHeight = max(proxy.size.height - floorY, 0)
            let cone = StageLayout.cone(cardWidth: card?.width ?? width / 2, floorY: floorY)
            ZStack(alignment: .topLeading) {
                style.wall
                if let card, let tint {
                    halo(around: card, tint: tint.leading, style: style)
                }
                StageLamp(cone: cone, width: width, style: style, confirmation: confirmation)
                floor(width: width, height: floorHeight, top: floorY, style: style)
                if let card {
                    if let tint {
                        reflection(under: card, floorY: floorY, tint: tint, style: style)
                    }
                    EllipticalGradient(colors: [style.contactShadow, .clear])
                        .frame(width: card.width * 1.1, height: 28)
                        .position(x: card.midX, y: floorY)
                }
            }
        }
        .clipped()
        // Eases only when the card's fit does, as the card does, so the floor never trails it.
        .motionSensitiveAnimation(
            StageLayout.fitAnimation,
            value: StageLayout.fitScale(card: geometry.size, in: stageSize)
        )
        .motionSensitiveAnimation(.easeInOut(duration: 0.6), value: tint)
    }

    /// The background's color spilling onto the wall around the card.
    private func halo(
        around card: CGRect, tint: Color, style: VitrineTokens.StageLight
    ) -> some View {
        EllipticalGradient(stops: [
            .init(color: tint.opacity(style.haloOpacity), location: 0),
            .init(color: tint.opacity(style.haloOpacity * 0.6), location: 0.6),
            .init(color: .clear, location: 1),
        ])
        .frame(width: card.width + 280, height: card.height + 280)
        .position(x: card.midX, y: card.midY)
    }

    /// The floor the card stands over, cut by one bright line.
    private func floor(
        width: CGFloat, height: CGFloat, top: CGFloat, style: VitrineTokens.StageLight
    ) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(
                stops: [
                    .init(color: style.floorTop, location: 0),
                    .init(color: style.floorBottom, location: min(1, 120 / max(height, 1))),
                ], startPoint: .top, endPoint: .bottom)
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: style.floorLine, location: 0.2),
                    .init(color: style.floorLine, location: 0.8),
                    .init(color: .clear, location: 1),
                ], startPoint: .leading, endPoint: .trailing
            )
            .frame(height: 1)
        }
        .frame(width: width, height: height)
        .offset(y: top)
    }

    /// The card's lower edge on the floor: its background's colors, fading within a few
    /// points. A gradient, so the canvas is never drawn twice.
    private func reflection(
        under card: CGRect, floorY: CGFloat, tint: StageTint, style: VitrineTokens.StageLight
    ) -> some View {
        // A card fitted by height leaves the caption closer than `captionGap`; stop above it.
        let height = StageLayout.reflectionHeight(
            cardHeight: card.height, room: stageSize.height - floorY - 1)
        return LinearGradient(
            colors: [tint.leading, tint.trailing], startPoint: .leading, endPoint: .trailing
        )
        .mask(
            LinearGradient(
                colors: [.white.opacity(style.reflectionOpacity), .clear], startPoint: .top,
                endPoint: .bottom)
        )
        .frame(width: card.width, height: height)
        .position(x: card.midX, y: floorY + 1 + height / 2)
    }
}

/// The lamp and its cone, a view of its own so a copy relights only them.
private struct StageLamp: View {
    let cone: StageLayout.Cone
    let width: CGFloat
    let style: VitrineTokens.StageLight
    let confirmation: CopyConfirmation

    /// How much of the light the lamp and cone give until a copy raises it to full.
    private static let restingLevel = 0.6

    var body: some View {
        let isCopied = confirmation.isShowing
        let beam = style.light.opacity(style.coneOpacity)
        ZStack(alignment: .top) {
            ConeShape(lampWidth: cone.lampWidth, baseWidth: cone.baseWidth)
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: beam, location: 0),
                            .init(color: beam.opacity(0.2), location: 0.62),
                            .init(color: .clear, location: 0.86),
                        ], startPoint: .top, endPoint: .bottom))
            if let lamp = style.lamp {
                EllipticalGradient(colors: [lamp.opacity(0.45), .clear])
                    .frame(width: cone.lampWidth * 1.7, height: 64)
                    .offset(y: -32)
                UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
                    .fill(
                        LinearGradient(
                            colors: [.clear, lamp, .clear], startPoint: .leading,
                            endPoint: .trailing)
                    )
                    .frame(width: cone.lampWidth, height: 4)
            }
        }
        .frame(width: width, height: cone.length)
        .opacity(isCopied ? 1 : Self.restingLevel)
        .motionSensitiveAnimation(.easeOut(duration: 0.32), value: isCopied)
    }
}

/// The flat stage's copy signal: the lamp's strip in solid accent, shown only while copied.
private struct FlatStageLamp: View {
    let width: CGFloat
    let confirmation: CopyConfirmation

    var body: some View {
        let isCopied = confirmation.isShowing
        UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
            .fill(VitrineTokens.Accent.system)
            .frame(width: width, height: 4)
            .opacity(isCopied ? 1 : 0)
            .motionSensitiveAnimation(.easeOut(duration: 0.32), value: isCopied)
    }
}

/// A trapezoid from a centered top edge `lampWidth` wide to a bottom edge `baseWidth` wide.
nonisolated struct ConeShape: Shape {
    let lampWidth: CGFloat
    let baseWidth: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX - lampWidth / 2, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX + lampWidth / 2, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX + baseWidth / 2, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX - baseWidth / 2, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

/// The stage's wall under one light from the top, or the flat stage where the editor's stage
/// is flat too. The size wall hangs its sizes on it; the menu-bar panel its preview.
struct WallBackdrop: View {
    let isLit: Bool
    /// The cone's share of the stage light; the size wall keeps it faint behind many sizes.
    var coneStrength = 0.35
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let light = VitrineTokens.StageLight.resolved(for: colorScheme)
        if isLit {
            light.wall
                .overlay {
                    GeometryReader { proxy in
                        ConeShape(lampWidth: proxy.size.width * 0.2, baseWidth: proxy.size.width)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        light.light.opacity(light.coneOpacity * coneStrength),
                                        .clear,
                                    ],
                                    startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.8)))
                    }
                }
                .accessibilityHidden(true)
        } else {
            VitrineTokens.Surface.stage
        }
    }
}

/// A card on the stage's wall, flat wherever the editor's stage is flat, in a hairline.
private struct LitWallCard: ViewModifier {
    let radius: CGFloat
    let coneStrength: Double
    @ChromeSurfaceResolution private var surface

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                WallBackdrop(
                    isLit: surface.usesStageLighting,
                    coneStrength: coneStrength)
            }
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline))
    }
}

extension View {
    func litWallCard(radius: CGFloat, coneStrength: Double) -> some View {
        modifier(LitWallCard(radius: radius, coneStrength: coneStrength))
    }
}
