import CoreGraphics

/// Hangs every size on one or two rails at a single common scale, so the tiles compare by
/// their true areas. Sizes keep their order; the split between the rails is the one that
/// lets the scale grow largest.
struct SizeWallLayout: Equatable {
    struct Metrics: Equatable {
        /// The narrowest a slot gets, so its name and measure line never truncate.
        var minimumSlotWidth: CGFloat = 100
        /// The name, measure line and size bar under a rail.
        var labelHeight: CGFloat = 64
        var gap: CGFloat = 18
        var rowGap: CGFloat = 26
    }

    struct Slot: Equatable {
        /// The tile, standing on its rail.
        let tile: CGRect
        /// The tile's column, at least ``Metrics/minimumSlotWidth`` wide.
        let width: CGFloat
        let row: Int
    }

    /// Points per pixel, the same for every tile.
    let scale: CGFloat
    /// One per size, in the order given.
    let slots: [Slot]
    /// Where each rail runs, top to bottom.
    let rails: [CGFloat]

    static let empty = SizeWallLayout(scale: 0, slots: [], rails: [])

    static func make(
        sizes: [CGSize], in bounds: CGSize, metrics: Metrics = Metrics()
    ) -> SizeWallLayout {
        guard !sizes.isEmpty, bounds.width > 0, bounds.height > 0,
            sizes.allSatisfy({ $0.width > 0 && $0.height > 0 })
        else { return .empty }
        let count = sizes.count
        var best: (rows: [Range<Int>], scale: CGFloat)?
        for rows in [[0..<count]] + (1..<count).map({ [0..<$0, $0..<count] }) {
            let scale = largestScale(
                rows: rows.map { Array(sizes[$0]) }, in: bounds, metrics: metrics)
            if scale > (best?.scale ?? 0) { best = (rows, scale) }
        }
        guard let best else {
            // Too narrow for the labels' floor: let the labels truncate instead.
            guard metrics.minimumSlotWidth > 0 else { return .empty }
            var unfloored = metrics
            unfloored.minimumSlotWidth = 0
            return make(sizes: sizes, in: bounds, metrics: unfloored)
        }
        return place(sizes, rows: best.rows, scale: best.scale, in: bounds, metrics: metrics)
    }

    /// The scale at which every row fits the width and all rows with their labels fit the
    /// height. A slot's width has a floor, so a row's width is solved by bisection.
    private static func largestScale(
        rows: [[CGSize]], in bounds: CGSize, metrics: Metrics
    ) -> CGFloat {
        let tallest = rows.reduce(0) { $0 + ($1.map(\.height).max() ?? 0) }
        var scale = (bounds.height - labelsHeight(rows: rows.count, metrics: metrics)) / tallest
        for row in rows {
            guard width(of: row, at: 0, metrics: metrics) <= bounds.width else { return 0 }
            var low: CGFloat = 0
            var high = scale
            guard width(of: row, at: high, metrics: metrics) > bounds.width else { continue }
            for _ in 0..<40 {
                let middle = (low + high) / 2
                if width(of: row, at: middle, metrics: metrics) <= bounds.width {
                    low = middle
                } else {
                    high = middle
                }
            }
            scale = min(scale, low)
        }
        return max(scale, 0)
    }

    /// The labels under every rail and the gaps between the rails.
    private static func labelsHeight(rows: Int, metrics: Metrics) -> CGFloat {
        CGFloat(rows) * metrics.labelHeight + CGFloat(rows - 1) * metrics.rowGap
    }

    private static func width(of row: [CGSize], at scale: CGFloat, metrics: Metrics) -> CGFloat {
        row.reduce(0) { $0 + max($1.width * scale, metrics.minimumSlotWidth) }
            + CGFloat(row.count - 1) * metrics.gap
    }

    private static func place(
        _ sizes: [CGSize], rows: [Range<Int>], scale: CGFloat, in bounds: CGSize,
        metrics: Metrics
    ) -> SizeWallLayout {
        let heights = rows.map { row in (sizes[row].map(\.height).max() ?? 0) * scale }
        let total = heights.reduce(0, +) + labelsHeight(rows: rows.count, metrics: metrics)
        var rail = max((bounds.height - total) / 2, 0)
        var slots: [Slot] = []
        var rails: [CGFloat] = []
        for (index, row) in rows.enumerated() {
            rail += heights[index]
            rails.append(rail)
            var x: CGFloat = 0
            for size in sizes[row] {
                let tile = CGSize(width: size.width * scale, height: size.height * scale)
                let width = max(tile.width, metrics.minimumSlotWidth)
                slots.append(
                    Slot(
                        tile: CGRect(
                            x: x, y: rail - tile.height, width: tile.width, height: tile.height),
                        width: width, row: index))
                x += width + metrics.gap
            }
            rail += metrics.labelHeight + metrics.rowGap
        }
        return SizeWallLayout(scale: scale, slots: slots, rails: rails)
    }
}
