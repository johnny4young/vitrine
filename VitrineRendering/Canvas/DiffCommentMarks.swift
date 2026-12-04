import SwiftUI
import VitrineDomain

/// One drawn copy of a source row: the row and the diff side it shows.
struct DiffLineSlot: Hashable {
    let row: Int
    let side: DiffLineAnchor.Side
}

/// A drawn diff row's full band, and the extent of its drawn text, so a mark placed against
/// the row can stay off its code.
public struct DiffLineGeometry {
    public var row: Anchor<CGRect>?
    public var text: Anchor<CGRect>?

    func merging(_ next: Self) -> Self {
        Self(row: next.row ?? row, text: next.text ?? text)
    }
}

/// The geometry of each drawn row a comment is pinned to.
struct DiffLineFrameKey: PreferenceKey {
    static let defaultValue: [DiffLineSlot: DiffLineGeometry] = [:]
    static func reduce(
        value: inout [DiffLineSlot: DiffLineGeometry],
        nextValue: () -> [DiffLineSlot: DiffLineGeometry]
    ) {
        value.merge(nextValue()) { $0.merging($1) }
    }
}

/// Where the canvas placed each pinned comment, normalized to the canvas, so the editor's
/// handles follow the drawn mark. A comment missing here is not drawn.
public struct DiffCommentPositionsKey: PreferenceKey {
    public static let defaultValue: [UUID: CGPoint] = [:]
    public static func reduce(value: inout [UUID: CGPoint], nextValue: () -> [UUID: CGPoint]) {
        value.merge(nextValue()) { _, next in next }
    }
}

extension View {
    /// Reports this view's bounds as `part` of the row's geometry, for every side in `sides`
    /// that a comment is pinned to, keeping what its subtree reported.
    @ViewBuilder
    func reportingDiffLine(
        _ part: WritableKeyPath<DiffLineGeometry, Anchor<CGRect>?> = \.row, row: Int,
        sides: [DiffLineAnchor.Side], wanted: Set<DiffLineSlot>
    ) -> some View {
        let slots = sides.map { DiffLineSlot(row: row, side: $0) }.filter(wanted.contains)
        if slots.isEmpty {
            self
        } else {
            transformAnchorPreference(key: DiffLineFrameKey.self, value: .bounds) {
                value, anchor in
                for slot in slots {
                    value[slot, default: DiffLineGeometry()][keyPath: part] = anchor
                }
            }
        }
    }
}

extension SnapshotConfig {
    /// The rows pinned comments need placed. Only a diff draws them: other text has no
    /// sides, and a terminal crop renumbers its rows.
    var diffCommentSlots: Set<DiffLineSlot> {
        guard diffOptionsApply, !code.isEmpty else { return [] }
        return Set(
            annotations.compactMap { annotation in
                guard annotation.kind == .text, let anchor = annotation.lineAnchor,
                    !anchor.isDetached
                else { return nil }
                return DiffLineSlot(row: anchor.row, side: anchor.side)
            })
    }

    /// The file line each pinned comment names.
    var diffCommentLines: [DiffLineSlot: Int] {
        let slots = diffCommentSlots
        guard !slots.isEmpty else { return [:] }
        let lines = DiffLayoutCache.shared.document(for: code).fileLines(
            of: slots.map { DiffLineAnchor(row: $0.row, side: $0.side) },
            firstLineNumber: firstLineNumber,
            redacting: LineHighlight.normalize(redactedLineRanges))
        return Dictionary(
            uniqueKeysWithValues: lines.map {
                (DiffLineSlot(row: $0.key.row, side: $0.key.side), $0.value)
            })
    }

    var hasLineAnchoredAnnotations: Bool {
        annotations.contains { $0.lineAnchor != nil }
    }

    /// Whether the code layout draws source `row`: a diff row that no fold or hunk pick hides.
    public func showsDiffRow(_ row: Int) -> Bool {
        guard diffOptionsApply, !code.isEmpty else { return false }
        let document = DiffLayoutCache.shared.document(for: code)
        guard document.rowKinds.indices.contains(row - 1) else { return false }
        return diffDisplayRows(of: document)?.contains(.line(row)) ?? true
    }
}

/// Places pinned comments from their rows: after the row's text, centered on the row, or
/// below the row at its column's trailing edge when the text leaves no room. A comment never
/// covers its own row's text.
public enum DiffCommentLayout {
    static let trailingInset: CGFloat = 8
    static let gap: CGFloat = 4
    /// The space between a row's text and the comment after it.
    static let textGap: CGFloat = 12

    /// A comment to place: its row's band and drawn text in canvas points, and the file line
    /// it names. Without a text extent the comment goes below the row.
    public struct Pin {
        public var annotation: Annotation
        public var row: CGRect
        public var text: CGRect?
        public var line: Int?

        public init(annotation: Annotation, row: CGRect, text: CGRect? = nil, line: Int? = nil) {
            self.annotation = annotation
            self.row = row
            self.text = text
            self.line = line
        }
    }

    /// A comment's card in canvas points, the width its text wraps at, and its file line.
    public struct Placement: Equatable, Sendable {
        public var frame: CGRect
        public var textWidth: CGFloat
        public var line: Int?
        public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    }

    /// Places each comment in reading order. One that would cover a comment placed before it
    /// moves below that comment. Only the comment's own text sizes the card, so a redacted
    /// row's content never shows; its drawn mask only decides where the card starts.
    public static func place(_ pins: [Pin], in bounds: CGRect = .infinite) -> [UUID: Placement] {
        var placed: [UUID: Placement] = [:]
        var taken: [CGRect] = []
        let ordered = pins.enumerated().sorted {
            ($0.element.row.minY, $0.offset) < ($1.element.row.minY, $1.offset)
        }
        for (_, pin) in ordered {
            let card = Card(pin)
            var placement = afterText(pin, card) ?? belowRow(pin, card, in: bounds)
            for _ in 0...taken.count {
                guard
                    let other = taken.first(where: {
                        placement.frame.insetBy(dx: -gap / 2, dy: -gap / 2).intersects($0)
                    })
                else { break }
                placement.frame.origin.y = other.maxY + gap
                // A card flipped above its row must not slide down onto the row's own text.
                let ownText = pin.text ?? pin.row
                if placement.frame.intersects(ownText) {
                    placement.frame.origin.y = max(other.maxY, ownText.maxY) + gap
                }
            }
            taken.append(placement.frame)
            placed[pin.annotation.id] = placement
        }
        return placed
    }

    /// One comment's metrics, meta line and unwrapped body, measured once per placement.
    private struct Card {
        let metrics: CommentCardMetrics
        let text: String
        let line: Int?
        let meta: CGSize?
        let natural: CGSize

        init(_ pin: Pin) {
            metrics = CommentCardMetrics(thickness: pin.annotation.thickness)
            text = pin.annotation.text
            line = pin.line
            meta = metrics.metaSize(line: pin.line)
            natural = metrics.bodySize(text, wrapAt: .greatestFiniteMagnitude)
        }

        /// The card with its body wrapped to fit `width`, reusing the unwrapped body when it fits.
        func fitting(_ width: CGFloat) -> (size: CGSize, textWidth: CGFloat) {
            let body =
                natural.width <= width
                ? natural : metrics.bodySize(text, wrapAt: width)
            return (metrics.cardSize(body: body, meta: meta), body.width)
        }
    }

    /// The card on the row, past its text, when the space left there fits the comment
    /// unwrapped or at a readable wrap width.
    private static func afterText(_ pin: Pin, _ card: Card) -> Placement? {
        guard let text = pin.text else { return nil }
        let row = pin.row
        let padding = card.metrics.horizontalPadding * 2
        let start = max(row.minX, text.maxX + textGap)
        let room = row.maxX - trailingInset - start
        let unwrapped = card.metrics.cardSize(body: card.natural, meta: card.meta).width
        let readable = card.metrics.fontSize * 8 + padding
        guard room >= min(unwrapped, readable) else { return nil }
        let fit = card.fitting(room - padding)
        return Placement(
            frame: CGRect(
                x: start, y: row.midY - fit.size.height / 2, width: min(fit.size.width, room),
                height: fit.size.height),
            textWidth: fit.textWidth, line: card.line)
    }

    /// The card under the row, at the trailing edge of its column where code is shortest, or
    /// above the row when below would leave the canvas.
    private static func belowRow(_ pin: Pin, _ card: Card, in bounds: CGRect) -> Placement {
        let metrics = card.metrics
        let row = pin.row
        let limit = max(
            metrics.fontSize * 3,
            min(row.width * 0.6, row.width - metrics.fontSize - trailingInset)
                - metrics.horizontalPadding * 2)
        let fit = card.fitting(limit)
        var frame = CGRect(
            x: max(row.maxX - trailingInset - fit.size.width, row.minX), y: row.maxY + gap,
            width: fit.size.width, height: fit.size.height)
        if frame.maxY > bounds.maxY, row.minY - gap - frame.height >= bounds.minY {
            frame.origin.y = row.minY - gap - frame.height
        }
        return Placement(frame: frame, textWidth: fit.textWidth, line: card.line)
    }
}

/// The annotation marks, with each pinned comment placed from its row's geometry. A comment
/// whose row is folded away, detached or missing is left out.
struct AnchoredAnnotationMarks: View {
    let annotations: [Annotation]
    let anchors: [DiffLineSlot: DiffLineGeometry]
    /// The file line each pinned comment names, for its card's meta line.
    let lines: [DiffLineSlot: Int]
    let palette: CommentCardPalette

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let placed = placements(in: proxy)
            ZStack {
                ForEach(annotations) { annotation in
                    if annotation.lineAnchor == nil {
                        AnnotationMarkView(annotation: annotation, size: size)
                    } else if let placement = placed[annotation.id] {
                        CommentCard(annotation: annotation, placement: placement, palette: palette)
                    }
                }
            }
            .preference(
                key: DiffCommentPositionsKey.self,
                value: placed.mapValues { normalized($0.center, in: size) })
        }
    }

    private func placements(in proxy: GeometryProxy) -> [UUID: DiffCommentLayout.Placement] {
        DiffCommentLayout.place(
            annotations.compactMap { annotation in
                guard annotation.kind == .text, let anchor = annotation.lineAnchor,
                    !anchor.isDetached
                else { return nil }
                let slot = DiffLineSlot(row: anchor.row, side: anchor.side)
                guard let geometry = anchors[slot], let row = geometry.row else { return nil }
                return DiffCommentLayout.Pin(
                    annotation: annotation, row: proxy[row], text: geometry.text.map { proxy[$0] },
                    line: lines[slot])
            }, in: CGRect(origin: .zero, size: proxy.size))
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return .zero }
        return CGPoint(x: point.x / size.width, y: point.y / size.height)
    }
}
