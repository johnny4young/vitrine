import SwiftUI
import VitrineDomain

/// The exported visual of one annotation. `SnapshotCanvas` draws
/// these, so a mark looks identical in the editor preview and the rendered PNG/PDF.
/// Coordinates arrive already denormalized to the canvas `size`. Blur is composited
/// separately by the canvas (a masked, blurred copy), so it renders nothing here.
public struct AnnotationMarkView: View {
    public let annotation: Annotation
    public let size: CGSize

    public init(annotation: Annotation, size: CGSize) {
        self.annotation = annotation
        self.size = size
    }

    public var body: some View {
        if annotation.isMagnifier {
            MagnifierMark(annotation: annotation, size: size)
        } else if let path = AnnotationMarkBounds.styledPath(annotation, in: size) {
            StyledStroke(annotation: annotation, path: path)
        } else {
            plainMark
        }
    }

    @ViewBuilder private var plainMark: some View {
        switch annotation.kind {
        case .arrow: ArrowMark(annotation: annotation, size: size)
        case .curvedArrow: CurvedArrowMark(annotation: annotation, size: size)
        case .line: LineMark(annotation: annotation, size: size)
        case .rectangle: RectangleMark(annotation: annotation, size: size)
        case .text: TextMark(annotation: annotation, size: size)
        case .highlighter: HighlighterMark(annotation: annotation, size: size)
        case .counter: CounterMark(annotation: annotation, size: size)
        case .sticker: StickerMark(annotation: annotation, size: size)
        case .measure: MeasureMark(annotation: annotation, size: size)
        // Blur and spotlight are compositing effects the canvas layers separately
        // (a masked blurred copy; an even-odd dim scrim), so they draw no mark here.
        case .blur, .spotlight: EmptyView()
        }
    }
}

/// An emoji sticker — a single large glyph placed as a reaction (👀 🔥 ✅), with a
/// soft drop shadow so it reads as a layer above the card rather than part of it.
/// The glyph rides in `annotation.text`; `thickness` drives its point size. An empty
/// glyph renders nothing (the sticker tool always places one, so this is defensive).
struct StickerMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        if !annotation.text.isEmpty {
            Text(verbatim: annotation.text)
                .font(.system(size: fontSize))
                .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
                .position(annotation.startPoint(in: size))
        }
    }

    /// The emoji's point size, driven by the toolbar's size slider: the 2…28
    /// thickness range maps to ~22…100 pt so the smallest sticker stays legible
    /// and the largest is a deliberate statement, not an accident.
    private var fontSize: CGFloat { Self.fontSize(for: annotation.thickness) }

    nonisolated static func fontSize(for thickness: Double) -> CGFloat { max(22, thickness * 3.6) }
}

/// An arrow: a straight shaft from tail to head with a chevron arrowhead.
struct ArrowMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        ArrowShape(
            from: annotation.startPoint(in: size), to: annotation.endPoint(in: size),
            weight: annotation.thickness
        )
        .stroke(
            annotation.color.color,
            style: StrokeStyle(lineWidth: annotation.thickness, lineCap: .round, lineJoin: .round)
        )
        .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 0.5)
    }
}

/// A curved arrow: a quadratic arc from tail to head — the hand-drawn
/// "swooping" callout CleanShot ships — with the same chevron head as the straight
/// arrow, kept tangent to the curve's end so the head follows the swoop.
struct CurvedArrowMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        CurvedArrowShape(
            from: annotation.startPoint(in: size), to: annotation.endPoint(in: size),
            weight: annotation.thickness
        )
        .stroke(
            annotation.color.color,
            style: StrokeStyle(lineWidth: annotation.thickness, lineCap: .round, lineJoin: .round)
        )
        .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 0.5)
    }
}

/// The arc + chevron head of a curved arrow, in canvas points.
///
/// The annotation shapes are `nonisolated`: the Xcode 27 SDK declares `Shape.path(in:)` a
/// nonisolated requirement, which a main-actor method (this module's default isolation)
/// cannot satisfy. Their geometry is pure value math, so it is safe off the main actor.
nonisolated struct CurvedArrowShape: Shape {
    let from: CGPoint
    let to: CGPoint
    var weight: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = max(hypot(dx, dy), 0.001)

        // Control point: the midpoint pushed perpendicular by a quarter of the span,
        // so the bow scales with the drag and short arrows stay gently curved. The
        // fixed left-hand side gives every curved arrow the same swoop direction;
        // dragging the other way flips which side bows.
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let normal = CGPoint(x: -dy / length, y: dx / length)
        let bow = length * 0.25
        let control = CGPoint(x: mid.x + normal.x * bow, y: mid.y + normal.y * bow)

        path.move(to: from)
        path.addQuadCurve(to: to, control: control)

        // Chevron head tangent to the curve at its end (the control→to direction is
        // the quadratic's exact end tangent), sized like the straight arrow's head.
        let tangentAngle = atan2(to.y - control.y, to.x - control.x)
        ArrowHead.add(to: &path, tip: to, angle: tangentAngle, span: length, weight: weight)
        return path
    }
}

/// The shaft + chevron head of an arrow, in canvas points. `nonisolated` for the same
/// reason as `CurvedArrowShape`.
nonisolated struct ArrowShape: Shape {
    let from: CGPoint
    let to: CGPoint
    var weight: CGFloat = 5

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)

        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = max(hypot(dx, dy), 0.001)
        ArrowHead.add(to: &path, tip: to, angle: atan2(dy, dx), span: length, weight: weight)
        return path
    }
}

/// A plain straight line (no head).
struct LineMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        Path { path in
            path.move(to: annotation.startPoint(in: size))
            path.addLine(to: annotation.endPoint(in: size))
        }
        .stroke(
            annotation.color.color,
            style: StrokeStyle(lineWidth: annotation.thickness, lineCap: .round)
        )
        .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 0.5)
    }
}

/// A stroked rounded rectangle outlining a region.
struct RectangleMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        let rect = annotation.rect(in: size)
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .stroke(annotation.color.color, lineWidth: annotation.thickness)
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
            .shadow(color: .black.opacity(0.18), radius: 1.5, x: 0, y: 0.5)
    }
}

/// A translucent highlighter band — like a marker swiped over the text, with softly
/// rounded ends so it reads as a highlight and not a filled box. The content
/// stays legible through it.
struct HighlighterMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        let rect = annotation.rect(in: size)
        // Round to ~a third of the band's shorter side (capped) for the soft marker
        // ends, like a real highlighter.
        let radius = min(min(rect.width, rect.height) * 0.35, 16)
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(annotation.color.color.opacity(0.4))
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}

/// A text-callout: bold rounded text on a dark translucent pill so it stays legible
/// over any theme or background. An empty string renders nothing.
struct TextMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        if !annotation.text.isEmpty {
            Text(annotation.text)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
                .foregroundStyle(annotation.color.color)
                .padding(.horizontal, fontSize * 0.5)
                .padding(.vertical, fontSize * 0.28)
                .background(
                    RoundedRectangle(cornerRadius: fontSize * 0.5, style: .continuous)
                        .fill(Color.black.opacity(0.55))
                )
                .position(annotation.startPoint(in: size))
        }
    }

    private var fontSize: CGFloat { Self.fontSize(for: annotation.thickness) }

    nonisolated static func fontSize(for thickness: Double) -> CGFloat { max(12, thickness * 4) }

    nonisolated static func font(size: CGFloat) -> NSFont {
        let bold = NSFont.systemFont(ofSize: size, weight: .bold)
        return bold.fontDescriptor.withDesign(.rounded).flatMap {
            NSFont(descriptor: $0, size: size)
        }
            ?? bold
    }
}

/// A comment pinned to a diff line, drawn as a card: its text over a mono line naming the
/// file line, with a dot in the mark's color. The frame comes from `DiffCommentLayout`, which
/// measures with the same metrics, so the card covers exactly the space the layout reserved.
struct CommentCard: View {
    let annotation: Annotation
    let placement: DiffCommentLayout.Placement
    let palette: CommentCardPalette

    var body: some View {
        if !annotation.text.isEmpty {
            let metrics = CommentCardMetrics(thickness: annotation.thickness)
            let frame = placement.frame
            VStack(alignment: .leading, spacing: metrics.spacing) {
                Text(annotation.text)
                    .font(Font(metrics.bodyFont))
                    .foregroundStyle(palette.text)
                    .frame(width: placement.textWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let meta = CommentCardMetrics.meta(line: placement.line) {
                    HStack(spacing: metrics.dotGap) {
                        Circle()
                            .fill(annotation.color.color)
                            .frame(width: metrics.dotSize, height: metrics.dotSize)
                        Text(verbatim: meta)
                            .font(Font(metrics.metaFont))
                            .foregroundStyle(palette.meta)
                    }
                }
            }
            .padding(.horizontal, metrics.horizontalPadding)
            .padding(.vertical, metrics.verticalPadding)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .background {
                let shape = RoundedRectangle(
                    cornerRadius: metrics.cornerRadius, style: .continuous)
                shape.fill(palette.surface)
                    .overlay(shape.strokeBorder(palette.edge, lineWidth: Brand.Stroke.hairline))
                    .brandShadow(
                        Brand.ShadowStyle(
                            color: .black.opacity(0.32), radius: metrics.fontSize * 0.9, x: 0,
                            y: metrics.fontSize * 0.35))
            }
            .position(x: frame.midX, y: frame.midY)
        }
    }
}

/// A pinned comment's colors. The card takes the opposite lightness of the code theme, so it
/// reads as a layer over the code on any theme.
struct CommentCardPalette: Equatable {
    let surface: Color
    let edge: Color
    let text: Color
    let meta: Color

    static let light = CommentCardPalette(
        surface: Color(hex: "#FFFFFF"), edge: .black.opacity(0.08),
        text: Color(hex: "#1A1B22"), meta: Color(hex: "#5C5F6B"))

    static let dark = CommentCardPalette(
        surface: Color(hex: "#24252D"), edge: .white.opacity(0.12),
        text: Color(hex: "#F4F4F6"), meta: Color(hex: "#A8AAB5"))
}

/// The sizes a pinned comment's card is drawn and measured with, scaled from the mark's size.
nonisolated struct CommentCardMetrics {
    let fontSize: CGFloat
    let bodyFont: NSFont
    let metaFont: NSFont
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let spacing: CGFloat
    let cornerRadius: CGFloat
    let dotSize: CGFloat
    let dotGap: CGFloat

    init(thickness: Double) {
        fontSize = TextMark.fontSize(for: thickness)
        bodyFont = .systemFont(ofSize: fontSize, weight: .regular)
        metaFont = .monospacedSystemFont(
            ofSize: max(10, (fontSize * 0.72).rounded()), weight: .medium)
        horizontalPadding = (fontSize * 0.85).rounded()
        verticalPadding = (fontSize * 0.6).rounded()
        spacing = (fontSize * 0.15).rounded()
        cornerRadius = (fontSize * 0.6).rounded()
        dotSize = (metaFont.pointSize * 0.6).rounded()
        dotGap = (metaFont.pointSize * 0.5).rounded()
    }

    /// The meta line under the body, or `nil` when the row names no file line.
    static func meta(line: Int?) -> String? {
        line.map { String(localized: "Line \($0)") }
    }

    /// The meta line's dot and label, or `nil` when there is none.
    func metaSize(line: Int?) -> CGSize? {
        guard let meta = Self.meta(line: line) else { return nil }
        let label = (meta as NSString).size(withAttributes: [.font: metaFont])
        return CGSize(
            width: dotSize + dotGap + ceil(label.width) + 1,
            height: ceil(max(label.height, dotSize)))
    }

    /// The body wrapped at `limit`; its width is the width the text wraps at.
    func bodySize(_ text: String, wrapAt limit: CGFloat) -> CGSize {
        let limit = max(limit, 1)
        let bounds = ((text.isEmpty ? "Note" : text) as NSString).boundingRect(
            with: CGSize(width: limit, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: bodyFont])
        return CGSize(width: min(ceil(bounds.width) + 1, limit), height: ceil(bounds.height))
    }

    /// The card around a measured body and meta line.
    func cardSize(body: CGSize, meta: CGSize?) -> CGSize {
        CGSize(
            width: max(body.width, meta?.width ?? 0) + horizontalPadding * 2,
            height: body.height + (meta.map { spacing + $0.height } ?? 0) + verticalPadding * 2)
    }
}

/// A dimension callout: a technical-drawing measurement — the shaft
/// with perpendicular end caps, and the span's length in canvas points on a small
/// pill at the midpoint. For a fixed-size destination the canvas points *are* the
/// export's logical pixels, so the label reads as a true pixel dimension.
struct MeasureMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        let from = annotation.startPoint(in: size)
        let to = annotation.endPoint(in: size)
        let length = hypot(to.x - from.x, to.y - from.y)
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let weight = max(1.5, annotation.thickness * 0.5)

        ZStack {
            MeasureShape(from: from, to: to)
                .stroke(
                    annotation.color.color,
                    style: StrokeStyle(lineWidth: weight, lineCap: .round)
                )
                .shadow(color: .black.opacity(0.22), radius: 1.5, x: 0, y: 0.5)
            if length >= 8 {
                Text(verbatim: "\(Int(length.rounded())) px")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(annotation.color.color))
                    .position(mid)
            }
        }
    }
}

/// The measure's shaft plus perpendicular end caps, in canvas points. `nonisolated` for
/// the same reason as `CurvedArrowShape`.
nonisolated struct MeasureShape: Shape {
    let from: CGPoint
    let to: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        path.addLine(to: to)

        let dx = to.x - from.x
        let dy = to.y - from.y
        let length = max(hypot(dx, dy), 0.001)
        // Perpendicular unit vector; caps scale gently with the span, bounded so a
        // short measure still reads as a measure and a long one isn't all cap.
        let normal = CGPoint(x: -dy / length, y: dx / length)
        let half = min(max(length * 0.06, 5), 11)
        for anchor in [from, to] {
            path.move(
                to: CGPoint(x: anchor.x + normal.x * half, y: anchor.y + normal.y * half))
            path.addLine(
                to: CGPoint(x: anchor.x - normal.x * half, y: anchor.y - normal.y * half))
        }
        return path
    }
}

/// A numbered badge — a filled circle in the mark color with a white number, for
/// walking a viewer through steps.
struct CounterMark: View {
    let annotation: Annotation
    let size: CGSize

    var body: some View {
        let diameter = Self.diameter(for: annotation.thickness)
        Circle()
            .fill(annotation.color.color)
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: max(1, diameter * 0.04)))
            .overlay(
                Text(verbatim: "\(annotation.number)")
                    .font(.system(size: diameter * 0.52, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            )
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
            .position(annotation.startPoint(in: size))
    }

    nonisolated static func diameter(for thickness: Double) -> CGFloat {
        max(24, thickness * 4 + 16)
    }
}

/// The canvas area a mark paints, in canvas points: stroke, arrowhead, curve and label
/// included, shadows not. Editor chrome uses it to stay off the mark.
public nonisolated enum AnnotationMarkBounds {
    public static func drawn(_ annotation: Annotation, in size: CGSize) -> CGRect {
        let from = annotation.startPoint(in: size)
        let to = annotation.endPoint(in: size)
        let weight = annotation.thickness
        let ends = CGRect(
            x: min(from.x, to.x), y: min(from.y, to.y),
            width: abs(to.x - from.x), height: abs(to.y - from.y))
        // The leader runs between the box and the lens, so the two rects cover every guide.
        if let lens = annotation.lensRect(in: size) {
            let outset =
                MagnifierMetrics.ringWidth(weight) / 2 + HandDrawnStroke.amplitude(weight: weight)
            return lens.union(annotation.rect(in: size)).insetBy(dx: -outset, dy: -outset)
        }
        if let styled = styledPath(annotation, in: size) {
            let outset = weight / 2 + HandDrawnStroke.amplitude(weight: weight)
            return styled.boundingRect.insetBy(dx: -outset, dy: -outset)
        }
        switch annotation.kind {
        case .arrow:
            return ArrowShape(from: from, to: to, weight: weight).path(in: .zero).boundingRect
                .insetBy(dx: -weight / 2, dy: -weight / 2)
        case .curvedArrow:
            return CurvedArrowShape(from: from, to: to, weight: weight).path(in: .zero)
                .boundingRect.insetBy(dx: -weight / 2, dy: -weight / 2)
        case .line:
            return ends.insetBy(dx: -weight / 2, dy: -weight / 2)
        case .measure:
            let stroke = max(1.5, weight * 0.5) / 2
            let shaft = MeasureShape(from: from, to: to).path(in: .zero).boundingRect
                .insetBy(dx: -stroke, dy: -stroke)
            let length = hypot(to.x - from.x, to.y - from.y)
            guard length >= 8 else { return shaft }
            let label = ("\(Int(length.rounded())) px" as NSString).size(withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold)
            ])
            let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            return shaft.union(centered(at: mid, width: label.width + 12, height: label.height + 5))
        case .rectangle:
            return annotation.rect(in: size).insetBy(dx: -weight / 2, dy: -weight / 2)
        case .highlighter, .blur, .spotlight:
            return annotation.rect(in: size)
        case .text where annotation.lineAnchor != nil:
            // Unwrapped with a meta line: the canvas reports only where it placed the card.
            let metrics = CommentCardMetrics(thickness: weight)
            let card = metrics.cardSize(
                body: metrics.bodySize(annotation.text, wrapAt: .greatestFiniteMagnitude),
                meta: metrics.metaSize(line: annotation.lineAnchor?.row))
            return centered(at: from, width: card.width, height: card.height)
        case .text:
            let fontSize = TextMark.fontSize(for: weight)
            let text = (annotation.text as NSString).size(withAttributes: [
                .font: TextMark.font(size: fontSize)
            ])
            return centered(
                at: from, width: text.width + fontSize, height: text.height + fontSize * 0.56)
        case .sticker:
            let glyph = (annotation.text as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: StickerMark.fontSize(for: weight))
            ])
            return centered(at: from, width: glyph.width, height: glyph.height)
        case .counter:
            let diameter = CounterMark.diameter(for: weight)
            return centered(at: from, width: diameter, height: diameter)
        }
    }

    private static func centered(at point: CGPoint, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
    }
}
