import SwiftUI

/// Hangs subviews in equal-width columns, each into the column that is shortest so far,
/// so pieces of different heights pack without row gaps. Columns are as many as fit at
/// `minimumColumnWidth`; subviews keep their order for focus and VoiceOver.
struct MasonryLayout: Layout {
    var minimumColumnWidth: CGFloat
    /// Between columns.
    var spacing: CGFloat
    /// Between pieces in a column.
    var rowSpacing: CGFloat

    struct Arrangement: Equatable {
        var frames: [CGRect]
        var size: CGSize
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let frames = arrangement(width: bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> Arrangement {
        // An unbounded proposal would make one infinitely wide column.
        let width = width.flatMap { $0.isFinite ? $0 : nil }
        return Self.arrange(
            heights: { columnWidth in
                subviews.map {
                    $0.sizeThatFits(ProposedViewSize(width: columnWidth, height: nil)).height
                }
            }, width: max(width ?? minimumColumnWidth, minimumColumnWidth),
            minimumColumnWidth: minimumColumnWidth, spacing: spacing, rowSpacing: rowSpacing)
    }

    /// How many columns of at least `minimumColumnWidth` fit in `width`; never fewer than one.
    static func columnCount(width: CGFloat, minimumColumnWidth: CGFloat, spacing: CGFloat) -> Int {
        guard width.isFinite, minimumColumnWidth > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (minimumColumnWidth + spacing)).rounded(.down)))
    }

    /// The frames of pieces whose heights depend on the column width.
    static func arrange(
        heights: (CGFloat) -> [CGFloat], width: CGFloat, minimumColumnWidth: CGFloat,
        spacing: CGFloat, rowSpacing: CGFloat
    ) -> Arrangement {
        let columns = columnCount(
            width: width, minimumColumnWidth: minimumColumnWidth, spacing: spacing)
        let columnWidth = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
        var tops = Array(repeating: CGFloat.zero, count: columns)
        var frames: [CGRect] = []
        for height in heights(columnWidth) {
            // The first of equally short columns wins, so the first row reads left to right.
            let column = tops.indices.min { tops[$0] < tops[$1] } ?? 0
            frames.append(
                CGRect(
                    x: CGFloat(column) * (columnWidth + spacing), y: tops[column],
                    width: columnWidth, height: height))
            tops[column] += height + rowSpacing
        }
        guard !frames.isEmpty else { return Arrangement(frames: [], size: .zero) }
        // Columns keep their width when fewer pieces than columns hang, so one never stretches.
        return Arrangement(
            frames: frames, size: CGSize(width: width, height: tops.max()! - rowSpacing))
    }
}
