import SwiftUI
import VitrineDomain

/// The cover drawn over a redacted row's neutral mask. Every style starts from the mask,
/// so none of them can reveal the original text.
struct RedactionMask: View {
    let text: Text
    let cover: RedactionCover
    let font: NSFont
    let textColor: Color
    /// The background a colored cover takes its color from.
    let backdrop: VitrineDomain.BackgroundStyle?

    @Environment(\.backgroundImageStore) private var backgroundImages

    var body: some View {
        switch cover {
        case .blur:
            text
                .foregroundStyle(textColor.opacity(0.55))
                .blur(radius: max(6, font.pointSize * 0.45))
        case .bar, .color:
            text
                .foregroundStyle(.clear)
                .background(
                    RoundedRectangle(cornerRadius: font.pointSize * 0.25, style: .continuous)
                        .fill(fill))
        }
    }

    /// A transparent or unreadable background falls back to the bar's color.
    private var fill: Color {
        guard cover == .color, let backdrop,
            let color = AdaptiveShadowSampler.backdrop(of: backdrop, in: backgroundImages)
        else { return textColor.opacity(0.9) }
        return color.color
    }
}
