import SwiftUI

/// The caption that names the piece, in Bodoni Moda Italic. Never drawn under
/// ``VitrineTokens/Typography/displayMinimumSize``.
struct CaptionTitle: View {
    let text: Text
    var size: CGFloat = VitrineTokens.Typography.displayMinimumSize
    var lineLimit = 1

    var body: some View {
        text
            .font(VitrineTokens.Typography.display(size: size))
            .foregroundStyle(VitrineTokens.Text.primary)
            .lineLimit(lineLimit)
            .truncationMode(.middle)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A measure in Geist Mono: dimensions, file sizes, shortcuts.
struct MeasureText: View {
    let text: Text
    var size: CGFloat = VitrineTokens.FontSize.subhead
    var weight: VitrineTokens.Typography.MeasureWeight = .regular
    var color = VitrineTokens.Text.secondary

    var body: some View {
        text
            .font(VitrineTokens.Typography.measure(size: size, weight: weight))
            .foregroundStyle(color)
            .lineLimit(1)
    }
}
