import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The next capture rendered small above the capture button. It renders through the same
/// interpretation and geometry as `QuickCapture`, so it shows what the button will produce.
enum MenuBarClipboardPreview {
    /// What the preview box shows.
    enum Subject: Equatable {
        case render(String)
        /// A read is in flight; the box stays an empty wall instead of flashing a glyph.
        case waiting
        /// No inline capture to draw: images and several blocks open the editor, a URL opens
        /// Web Snapshot, and large text is not rendered here.
        case symbol(String)
    }

    static func subject(
        content: ClipboardContent, captureText: String?, isInspecting: Bool, capturesURLs: Bool
    ) -> Subject {
        switch content {
        case .nothing:
            return .symbol("clipboard")
        case .image:
            return .symbol("photo")
        case .possibleWebURL:
            return .symbol(capturesURLs ? "globe" : "doc.text")
        case .text(let facts):
            if let facts, facts.isURL, capturesURLs { return .symbol("globe") }
            if let facts, facts.blockCount > 1 { return .symbol("macwindow") }
            if let captureText { return .render(captureText) }
            return isInspecting ? .waiting : .symbol("doc.text")
        }
    }

    /// Everything the render reads, so the preview follows the theme, size and watermark.
    struct Request: Equatable {
        var text: String
        /// The export style, watermark included.
        var style: SnapshotConfig
        var fixedSize: CGSize?
        var capturesURLs: Bool
        /// The largest bitmap the box can show sharply.
        var pixels: CGSize
    }

    /// The document the capture would render, or `nil` when it renders nothing inline.
    static func document(for request: Request) -> SnapshotConfig? {
        guard
            case .content(let config, let blocks) = QuickCapture.interpret(
                request.text, style: request.style, capturesURLs: request.capturesURLs),
            blocks <= 1
        else { return nil }
        return config
    }

    /// Low resolution on purpose: the scale fits the capture's own size into `pixels`.
    static func render(_ request: Request) -> CGImage? {
        guard let config = document(for: request) else { return nil }
        let logical = request.fixedSize ?? ExportManager.naturalCanvasSize(config)
        guard logical.width > 0, logical.height > 0 else { return nil }
        let scale = min(
            request.pixels.width / logical.width, request.pixels.height / logical.height, 2)
        return try? ExportManager.renderCGImageChecked(
            config, scale: scale, fixedSize: request.fixedSize, budget: .preview)
    }
}

/// The lit wall holding the preview, drawn like the stage's wall.
struct MenuBarClipboardPreviewBox: View {
    let subject: MenuBarClipboardPreview.Subject
    let style: SnapshotConfig
    let fixedSize: CGSize?
    let capturesURLs: Bool

    static let height: CGFloat = 148
    private static let inset = EdgeInsets(top: 16, leading: 74, bottom: 14, trailing: 74)

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var image: CGImage?
    @State private var renderFailed = false
    @State private var width: CGFloat = 312

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
        WallBackdrop(
            isLit: StageLighting.isLit(
                reduceTransparency: reduceTransparency, increasedContrast: contrast == .increased),
            coneStrength: 1
        )
        .overlay(alignment: .top) { content }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .clipShape(shape)
        .overlay(shape.strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline))
        .motionSensitiveAnimation(.easeOut(duration: 0.18), value: image != nil)
        .task(id: request) {
            guard let request else {
                image = nil
                renderFailed = false
                return
            }
            // Lets the panel finish presenting before the main-actor render.
            await Task.yield()
            guard !Task.isCancelled else { return }
            image = MenuBarClipboardPreview.render(request)
            renderFailed = image == nil
        }
    }

    private var request: MenuBarClipboardPreview.Request? {
        guard case .render(let text) = subject else { return nil }
        let room = CGSize(
            width: max(width - Self.inset.leading - Self.inset.trailing, 1),
            height: Self.height - Self.inset.top - Self.inset.bottom)
        return MenuBarClipboardPreview.Request(
            text: text, style: style, fixedSize: fixedSize, capturesURLs: capturesURLs,
            pixels: CGSize(width: room.width * displayScale, height: room.height * displayScale))
    }

    @ViewBuilder private var content: some View {
        switch subject {
        case .render:
            if renderFailed {
                symbol("doc.text")
            } else if let image {
                Image(image, scale: displayScale, label: Text("Preview of the next capture"))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .brandShadow(Brand.Shadow.card)
                    .padding(Self.inset)
                    .frame(maxWidth: .infinity, maxHeight: Self.height)
                    .transition(.opacity)
                    .accessibilityIdentifier("menu-capture-preview-image")
            }
        case .waiting:
            EmptyView()
        case .symbol(let name):
            symbol(name)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(VitrineTokens.Text.tertiary)
            .frame(maxWidth: .infinity, maxHeight: Self.height)
            .accessibilityHidden(true)
    }
}
