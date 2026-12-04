import SwiftUI
import VitrineDomain

/// Renders the snapshot background: solid color, gradient preset, custom
/// gradient, mesh gradient, user image, or transparent.
///
/// The transparent case is load-bearing for color management: it must
/// export with a real alpha channel and never composite the canvas over an
/// opaque matte. `Color.clear` produces fully transparent pixels — `(0, 0, 0, 0)`
/// which the exporter carries through to the PNG's alpha channel unchanged. The
/// solid and gradient cases are explicitly opaque. Image fit/blur can create
/// translucent edge pixels in the SwiftUI layer; `ExportManager` composites an
/// image-backed finished render over black so those pixels never leak into an
/// exported PNG, HEIC, AVIF, clipboard image, or PDF.
///
/// A missing or unreadable background image degrades gracefully to the signature
/// gradient default rather than rendering nothing, so a relocated file
/// never produces a blank or broken export.
struct BackgroundView: View {
    let style: VitrineDomain.BackgroundStyle

    /// Resolves image references to files in the app container. Taken from the
    /// environment so a test or preview can inject an isolated store
    /// (`\.backgroundImageStore`).
    @Environment(\.backgroundImageStore) private var imageStore

    var body: some View {
        switch style {
        case .solid(let color):
            color.color.opacity(1)
        case .gradient(let preset):
            preset.gradient.opacity(1)
        case .customGradient(let gradient):
            gradient.linearGradient.opacity(1)
        case .mesh(let mesh):
            mesh.meshGradient.opacity(1)
        case .image(let image):
            imageBackground(image)
        case .transparent:
            // Real transparency: clear in the preview and a true alpha channel in
            // the export, with no matte fill behind the card.
            Color.clear
        }
    }

    /// Renders an image background with fit, optional blur, and dimming. Falls
    /// back to the signature gradient when the file cannot be resolved.
    @ViewBuilder
    private func imageBackground(_ image: ImageBackground) -> some View {
        if let nsImage = imageStore.image(for: image.reference) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: image.fit.contentMode)
                // Blur first, then clip so a blurred edge never bleeds past the
                // canvas. The exporter applies the final opaque matte after the
                // whole canvas renders, preserving foreground compositing.
                .blur(radius: image.blur)
                .clipped()
                // A dark overlay improves code legibility over a busy photo
                // without modifying the photo's pixels.
                .overlay(Color.black.opacity(image.dimming))
        } else {
            // Graceful degradation: a relocated/missing image still produces a
            // valid, recognizably-Vitrine background instead of nothing.
            GradientPreset.aurora.gradient.opacity(1)
        }
    }
}
