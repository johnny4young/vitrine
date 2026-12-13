import SwiftUI
import VitrineDomain
import VitrineRendering

/// Editor chrome over each hunk header on the stage: a tinted strip with the inspector's
/// include checkbox. It sits beside the canvas, never inside it, so no export draws it.
struct DiffHunkStageToggles: View {
    @Bindable var settings: AppSettings
    /// Each header's drawn geometry by hunk position, in this view's coordinate space.
    let headers: [Int: DiffLineGeometry]
    /// The code the canvas draws, which can trail the editor by a debounce.
    let code: String
    /// Whether the code theme is dark, so the strip and checkbox read on the card.
    let cardIsDark: Bool
    let geometry: PreviewCardGeometry
    let stageSize: CGSize
    let isInteractive: Bool

    @Environment(\.colorSchemeContrast) private var contrast

    /// The small checkbox's natural size, and the on-screen range it is scaled into: the
    /// header row's height, within a size that stays clickable and legible.
    private static let naturalSize: CGFloat = 14
    private static let shownSize: ClosedRange<CGFloat> = 10...14
    /// The smallest checkbox drawn inside a narrow gutter rather than beside the row.
    private static let smallestInGutter: CGFloat = 8
    private static let gap: CGFloat = 4
    /// Below this on-screen row height the card is too small to pick from; the inspector's
    /// list still is.
    private static let smallestRow: CGFloat = 5

    var body: some View {
        let lines = DiffLayoutCache.shared.hunkHeaderLines(in: code)
        let scale = StageLayout.fitScale(card: geometry.size, in: stageSize)
        GeometryReader { proxy in
            ForEach(headers.keys.sorted().filter { $0 <= lines.count }, id: \.self) { position in
                if let rowAnchor = headers[position]?.row,
                    proxy[rowAnchor].height * scale >= Self.smallestRow
                {
                    let band = proxy[rowAnchor].insetBy(dx: -Brand.Spacing.xs, dy: 0)
                    let textStart = headers[position]?.text.map { proxy[$0].minX } ?? band.minX
                    let placement = Self.placement(
                        band: band, textStart: textStart, scale: scale)
                    strip(band: band)
                    checkbox(
                        position: position, of: lines.count, header: lines[position - 1]
                    )
                    .scaleEffect(placement.size / Self.naturalSize)
                    .position(x: placement.x, y: band.midY)
                }
            }
        }
    }

    private func strip(band: CGRect) -> some View {
        Rectangle()
            .fill((cardIsDark ? Color.white : .black).opacity(contrast == .increased ? 0.18 : 0.08))
            .frame(width: band.width, height: band.height)
            .position(x: band.midX, y: band.midY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func checkbox(position: Int, of count: Int, header: String) -> some View {
        Toggle(isOn: settings.diffHunkShown(position, of: count)) {
            Text(verbatim: header)
        }
        .toggleStyle(.checkbox)
        .labelsHidden()
        .controlSize(.small)
        .environment(\.colorScheme, cardIsDark ? .dark : .light)
        // A drawing tool owns clicks on the card, so the checkbox looks and reads disabled.
        .disabled(!isInteractive || settings.diffHunkPickIsLocked(position, of: count))
        .allowsHitTesting(isInteractive)
        .help("Show this hunk in the image")
        .accessibilityIdentifier("diff-hunk-stage-toggle-\(position)")
    }

    /// The checkbox's size and center, in card points (the stage scales this layer with the
    /// card): in the gutter, shrunk to fit a narrow one, or beside the row's leading edge when
    /// there is no gutter to speak of, so it never covers the header's text.
    static func placement(
        band: CGRect, textStart: CGFloat, scale: CGFloat
    ) -> (size: CGFloat, x: CGFloat) {
        let shown = min(max(band.height * scale, shownSize.lowerBound), shownSize.upperBound)
        let gutter = (textStart - band.minX) * scale - gap
        if gutter >= smallestInGutter {
            let size = min(shown, gutter) / scale
            return (size, band.minX + (textStart - band.minX) / 2)
        }
        return (shown / scale, band.minX - (shown / 2 + gap) / scale)
    }
}
