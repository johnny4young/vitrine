import AppKit
import ImageIO
import OSLog
import SwiftUI
import UniformTypeIdentifiers
import VitrineDomain

/// Renders a `SnapshotConfig` to PNG/PDF/HEIC/AVIF and exports it to the clipboard or a
/// file. Raster encoding goes through ImageIO directly from the
/// rendered `CGImage`; PDF uses `ImageRenderer.render` into a `CGContext` — no legacy
/// `NSBitmapImageRep`/TIFF round-trip.
///
/// Color management: a render is always normalized into an explicit ICC
/// color space before PNG encoding — sRGB by default, Display P3 only as an
/// advanced opt-in. `ImageRenderer` happens to default to sRGB today, but the
/// exporter tags the output deliberately rather than trusting that default, so
/// PNG color is predictable across displays, apps, and social platforms. The
/// normalization preserves the alpha channel (no matte), so a transparent
/// background exports with real transparency.
public enum ExportManager {
    /// Renders the canvas for `config` to a `CGImage` at the given scale (1/2/3),
    /// normalized into `profile`'s color space (sRGB by default).
    ///
    /// The render is wrapped in an `os_signpost` interval so render
    /// latency can be measured in Instruments/the unified log without timing code
    /// in the hot path — this is the signal consumed by the render performance budget.
    /// Only non-PII measures are attached to the signpost and the log (the code
    /// length and scale), never the code itself.
    public static func renderCGImage(
        _ config: SnapshotConfig, scale: CGFloat = 2, fixedSize: CGSize? = nil,
        profile: ColorProfile = .sRGB,
        budget: RenderBudget = .export,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) -> CGImage? {
        try? renderCGImageChecked(
            config, scale: scale, fixedSize: fixedSize, profile: profile,
            budget: budget,
            backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
    }

    /// Checked counterpart to `renderCGImage` used by production raster surfaces.
    /// SwiftUI resolves the logical layout first; only after the selected preview or
    /// export budget accepts that size do we allocate the Core Graphics bitmap.
    public static func renderCGImageChecked(
        _ config: SnapshotConfig, scale: CGFloat = 2, fixedSize: CGSize? = nil,
        profile: ColorProfile = .sRGB,
        budget: RenderBudget = .export,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(RenderBudgetError) -> CGImage {
        let crop = focalCrop(
            config, fixedSize: fixedSize, backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
        return try renderCGImageChecked(
            config, scale: scale, fixedSize: fixedSize, crop: crop, profile: profile,
            budget: budget, backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
    }

    /// Renders through a crop already computed from the content's natural size, so a caller
    /// that measured it doesn't lay the content out twice.
    public static func renderCGImageChecked(
        _ config: SnapshotConfig, scale: CGFloat, fixedSize: CGSize?, crop: FocalCrop?,
        profile: ColorProfile = .sRGB,
        budget: RenderBudget = .export,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(RenderBudgetError) -> CGImage {
        let signposter = RenderSignpost.signposter
        let state = signposter.beginInterval(
            RenderSignpost.renderName, "scale=\(Double(scale)) length=\(config.code.count)")
        defer { signposter.endInterval(RenderSignpost.renderName, state) }

        let hasFoldedDiff =
            config.diffOptionsApply && (config.diffContextLines != nil || config.diffHunks != nil)
        if fixedSize == nil, !config.usesImageContent, !config.code.isEmpty,
            config.language != .terminal, !config.diffUsesSplitView, !hasFoldedDiff,
            config.fontSize.isFinite, config.fontSize > 0
        {
            let lines = LineSplitter.lineCount(of: config.code)
            let minimumHeight = CGFloat(lines) * config.fontSize
            try budget.validateMinimumLogicalHeight(minimumHeight, scale: scale)
        }

        let normalizedImage: CGImage
        if let fixedSize, let crop {
            normalizedImage = try renderCGImageChecked(
                FocalCroppedCanvas(config: config, frame: fixedSize, crop: crop)
                    .environment(\.backgroundImageStore, backgroundImageStore)
                    .environment(\.foregroundImageStore, foregroundImageStore),
                proposedSize: fixedSize, scale: scale, profile: profile, budget: budget)
        } else {
            normalizedImage = try renderCGImageChecked(
                SnapshotCanvas(config: config, fixedSize: fixedSize)
                    .environment(\.backgroundImageStore, backgroundImageStore)
                    .environment(\.foregroundImageStore, foregroundImageStore),
                proposedSize: fixedSize,
                scale: scale,
                profile: profile,
                budget: budget)
        }
        if case .image = config.background {
            guard let opaque = compositedOverBlackChecked(normalizedImage) else {
                throw .allocationFailed
            }
            return opaque
        }
        return normalizedImage
    }

    /// Renders arbitrary SwiftUI content through the same pre-allocation budget as
    /// snapshots. Social cards and comparison boards use this overload so every raster
    /// surface shares one allocation policy and one typed failure contract.
    public static func renderCGImageChecked<Content: View>(
        _ content: Content,
        proposedSize: CGSize?,
        scale: CGFloat,
        profile: ColorProfile,
        budget: RenderBudget = .export,
        isOpaque: Bool = false
    ) throws(RenderBudgetError) -> CGImage {
        let renderer = ImageRenderer(content: content)
        if let proposedSize { renderer.proposedSize = ProposedViewSize(proposedSize) }
        renderer.isOpaque = isOpaque

        var result: Result<CGImage, RenderBudgetError>?
        renderer.render(rasterizationScale: scale) { logicalSize, renderInContext in
            do throws(RenderBudgetError) {
                let allocation = try budget.allocation(for: logicalSize, scale: scale)
                guard
                    let colorSpace = profile.cgColorSpace
                        ?? CGColorSpace(name: CGColorSpace.sRGB),
                    let context = CGContext(
                        data: nil,
                        width: allocation.pixelWidth,
                        height: allocation.pixelHeight,
                        bitsPerComponent: 8,
                        bytesPerRow: 0,
                        space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else {
                    result = .failure(.allocationFailed)
                    return
                }
                context.scaleBy(x: scale, y: scale)
                renderInContext(context)
                guard let image = context.makeImage() else {
                    result = .failure(.allocationFailed)
                    return
                }
                result = .success(image)
            } catch let error {
                result = .failure(error)
            }
        }

        switch result {
        case .success(let image):
            return image
        case .failure(let error):
            RenderingLog.render.error("Raster render rejected or failed")
            throw error
        case nil:
            RenderingLog.render.error("Raster render produced no image")
            throw .allocationFailed
        }
    }

    /// Converts a rendered `CGImage` into `profile`'s color space, redrawing it
    /// through a Core Graphics context so the result is both *converted* (the
    /// sRGB↔P3 matrix is applied) and *tagged* with that ICC profile.
    ///
    /// The destination context keeps an alpha channel (`premultipliedLast`) and
    /// is initialized fully transparent, so a transparent-background render keeps
    /// real alpha — its empty regions stay `(0,0,0,0)` and are never composited
    /// over an opaque matte. If the target color space cannot be created (it is
    /// a system constant, so this is not expected) or the context fails, the
    /// original image is returned unchanged rather than failing the export.
    public static func normalized(_ cgImage: CGImage, to profile: ColorProfile) -> CGImage {
        guard let colorSpace = profile.cgColorSpace else {
            RenderingLog.render.error("Color space unavailable; exporting render untagged")
            return cgImage
        }
        // Skip the full-bitmap allocate+draw+copy when the render is already in the exact
        // output format (same color space, 8 bpc, premultiplied-last alpha) — the common
        // default-sRGB path otherwise pays a no-op conversion on every export and thumbnail.
        // The redraw still runs for a real sRGB↔P3 conversion or any other
        // pixel format, so the produced bytes are unchanged.
        if let space = cgImage.colorSpace, space.name == colorSpace.name,
            cgImage.bitsPerComponent == 8,
            cgImage.alphaInfo == .premultipliedLast
        {
            return cgImage
        }
        let width = cgImage.width
        let height = cgImage.height
        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            RenderingLog.render.error("Color context creation failed; exporting render untagged")
            return cgImage
        }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? cgImage
    }

    /// Makes an image-backed snapshot fully opaque after the complete SwiftUI
    /// hierarchy has rendered. Applying a matte inside `BackgroundView` can make
    /// `ImageRenderer` composite that layer above selectable text in fit mode;
    /// flattening the finished bitmap preserves the foreground while filling fit
    /// letterboxes and translucent blur edges deterministically.
    public static func compositedOverBlackChecked(_ cgImage: CGImage) -> CGImage? {
        guard
            let colorSpace = cgImage.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        else {
            RenderingLog.render.error("Opaque image-background context creation failed")
            return nil
        }
        let bounds = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(bounds)
        context.draw(cgImage, in: bounds)
        return context.makeImage()
    }

    /// Renders the canvas to an `NSImage` (used by the share sheet).
    public static func renderNSImage(
        _ config: SnapshotConfig, scale: CGFloat = 2, fixedSize: CGSize? = nil,
        profile: ColorProfile = .sRGB,
        budget: RenderBudget = .export,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) -> NSImage? {
        try? renderNSImageChecked(
            config, scale: scale, fixedSize: fixedSize, profile: profile,
            budget: budget,
            backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
    }

    public static func renderNSImageChecked(
        _ config: SnapshotConfig, scale: CGFloat = 2, fixedSize: CGSize? = nil,
        profile: ColorProfile = .sRGB,
        budget: RenderBudget = .export,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(RenderBudgetError) -> NSImage {
        let cgImage = try renderCGImageChecked(
            config, scale: scale, fixedSize: fixedSize, profile: profile,
            budget: budget,
            backgroundImageStore: backgroundImageStore,
            foregroundImageStore: foregroundImageStore)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    /// PNG-encodes a `CGImage` via ImageIO. `nonisolated` because it is a pure
    /// function of a `Sendable` `CGImage` over thread-safe ImageIO, so the multi-size
    /// export can encode off the main actor.
    nonisolated public static func pngData(
        from cgImage: CGImage, metadata: ImageFileMetadata = .none
    ) -> Data? {
        imageData(from: cgImage, typeIdentifier: UTType.png.identifier, metadata: metadata)
    }

    /// HEIC-encodes a `CGImage` via ImageIO — the same rendered, color-managed
    /// image the PNG path uses, in a far smaller container for docs sites and
    /// wikis that accept it. Alpha survives (HEIC carries an alpha plane), and
    /// the near-lossless quality keeps text crisp; the codec is still lossy, so
    /// PNG remains the byte-exact default.
    nonisolated public static func heicData(
        from cgImage: CGImage, metadata: ImageFileMetadata = .none
    ) -> Data? {
        imageData(
            from: cgImage, typeIdentifier: UTType.heic.identifier, quality: 0.95,
            metadata: metadata)
    }

    /// AVIF-encodes a `CGImage` through ImageIO. AVIF keeps the same color-managed
    /// pixels and alpha channel as PNG while producing compact web-ready artifacts.
    /// `UTType` does not currently expose an `avif` static convenience, so the
    /// system-declared public identifier is resolved explicitly.
    nonisolated public static func avifData(
        from cgImage: CGImage, metadata: ImageFileMetadata = .none
    ) -> Data? {
        imageData(
            from: cgImage, typeIdentifier: "public.avif", quality: 0.95, metadata: metadata)
    }

    /// Shared ImageIO path for every raster format. Keeping destination creation,
    /// quality, metadata, and finalization in one place prevents PNG, HEIC and AVIF
    /// behavior from drifting as export surfaces evolve. `quality` is for lossy codecs.
    nonisolated private static func imageData(
        from cgImage: CGImage, typeIdentifier: String, quality: Double? = nil,
        metadata: ImageFileMetadata
    ) -> Data? {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data, typeIdentifier as CFString, 1, nil
            )
        else { return nil }
        let kept = metadata.kept(by: typeIdentifier)
        var options = kept.properties
        if let quality { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if kept.isEmpty {
            CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        } else {
            guard let xmp = kept.xmp() else { return nil }
            CGImageDestinationAddImageAndMetadata(
                destination, cgImage, xmp, options as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    /// Renders the snapshot canvas for `config` to single-page PDF data, pinning the
    /// page to `fixedSize` for size presets. A thin wrapper over the shared
    /// `pdfData(_:proposedSize:)` rasterizer so the snapshot and social-card PDF paths
    /// share one `CGContext` page dance instead of copying it.
    public static func pdfData(
        _ config: SnapshotConfig, fixedSize: CGSize? = nil,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) -> Data? {
        let opaqueMatte: CGColor? =
            if case .image = config.background { CGColor(gray: 0, alpha: 1) } else { nil }
        return pdfData(
            SnapshotCanvas(config: config, fixedSize: fixedSize)
                .environment(\.backgroundImageStore, backgroundImageStore)
                .environment(\.foregroundImageStore, foregroundImageStore),
            proposedSize: fixedSize, opaqueMatte: opaqueMatte)
    }

    /// Renders any SwiftUI `content` to single-page PDF data, pinning the page to
    /// `proposedSize` when given. The single-page `CGDataConsumer`/`CGContext` dance
    /// lives here once and is shared by both the snapshot and social-card PDF exports.
    /// Returns nil if the page context cannot be created.
    public static func pdfData<Content: View>(
        _ content: Content, proposedSize: CGSize?, opaqueMatte: CGColor? = nil
    ) -> Data? {
        let renderer = ImageRenderer(content: content)
        if let proposedSize { renderer.proposedSize = ProposedViewSize(proposedSize) }
        let data = NSMutableData()
        var produced = false
        renderer.render { size, renderInContext in
            var mediaBox = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
            else { return }
            context.beginPDFPage(nil)
            if let opaqueMatte {
                context.setFillColor(opaqueMatte)
                context.fill(mediaBox)
            }
            renderInContext(context)
            context.endPDFPage()
            context.closePDF()
            produced = true
        }
        return produced ? data as Data : nil
    }

    /// Renders carousel pages into one PDF, every page pinned to `fixedSize` and
    /// clipped to it. Pages are vector unless `rasterized`, which draws each as a `profile`
    /// image so text cut off by the frame can't stay in the file. The main actor is released
    /// between pages, and `onPage` follows them. Returns nil for no pages, a page context
    /// that cannot be created, or a cancelled task.
    public static func pdfData(
        pages: [CarouselPage], fixedSize: CGSize, rasterized: Bool = false,
        profile: ColorProfile = .sRGB,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer,
        onPage: ((_ completed: Int) -> Void)? = nil
    ) async -> Data? {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: fixedSize)
        guard !pages.isEmpty, let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }
        func draw(_ content: some View, background: VitrineDomain.BackgroundStyle) -> Bool {
            let renderer = ImageRenderer(
                content:
                    content
                    .environment(\.backgroundImageStore, backgroundImageStore)
                    .environment(\.foregroundImageStore, foregroundImageStore))
            renderer.proposedSize = ProposedViewSize(fixedSize)
            var drawn = false
            renderer.render { _, renderInContext in
                context.beginPDFPage(nil)
                context.clip(to: mediaBox)
                if case .image = background {
                    context.setFillColor(CGColor(gray: 0, alpha: 1))
                    context.fill(mediaBox)
                }
                renderInContext(context)
                context.endPDFPage()
                drawn = true
            }
            return drawn
        }
        for (index, page) in pages.enumerated() {
            if index > 0 { await Task.yield() }
            guard !Task.isCancelled else { return nil }
            if rasterized {
                guard
                    let image = try? renderCGImageChecked(
                        page, fixedSize: fixedSize, profile: profile,
                        backgroundImageStore: backgroundImageStore,
                        foregroundImageStore: foregroundImageStore)
                else { return nil }
                context.beginPDFPage(nil)
                context.draw(image, in: mediaBox)
                context.endPDFPage()
            } else if case .slide(let config, nil) = page {
                guard
                    draw(
                        SnapshotCanvas(config: config, fixedSize: fixedSize),
                        background: config.background)
                else { return nil }
            } else {
                guard
                    draw(
                        CarouselPageCanvas(page: page, size: fixedSize),
                        background: page.background)
                else { return nil }
            }
            onPage?(index + 1)
        }
        context.closePDF()
        return data as Data
    }

    /// One carousel page at its frame. An uncaptioned slide renders exactly as a snapshot.
    public static func renderCGImageChecked(
        _ page: CarouselPage, scale: CGFloat = 1, fixedSize: CGSize,
        profile: ColorProfile = .sRGB,
        backgroundImageStore: BackgroundImageStore = .container,
        foregroundImageStore: BackgroundImageStore = .foregroundContainer
    ) throws(RenderBudgetError) -> CGImage {
        if case .slide(let config, nil) = page {
            return try renderCGImageChecked(
                config, scale: scale, fixedSize: fixedSize, profile: profile,
                backgroundImageStore: backgroundImageStore,
                foregroundImageStore: foregroundImageStore)
        }
        let image = try renderCGImageChecked(
            CarouselPageCanvas(page: page, size: fixedSize)
                .environment(\.backgroundImageStore, backgroundImageStore)
                .environment(\.foregroundImageStore, foregroundImageStore),
            proposedSize: fixedSize, scale: scale, profile: profile)
        guard case .image = page.background else { return image }
        guard let opaque = compositedOverBlackChecked(image) else { throw .allocationFailed }
        return opaque
    }

    /// Wraps a finished `CGImage` in single-page PDF data — the `CGImage` analogue of the
    /// view-based `pdfData(_:proposedSize:)`, for raster-backed exports (web snapshots,
    /// comparison boards). The page is sized in points (`pixels / scale`), so a 2× capture
    /// keeps the same page size as a 1× one. Returns nil if the page context fails.
    nonisolated public static func pdfData(from cgImage: CGImage, scale: CGFloat = 1) -> Data? {
        let pointScale = scale.isFinite && scale > 0 ? scale : 1
        let data = NSMutableData()
        var mediaBox = CGRect(
            x: 0, y: 0, width: CGFloat(cgImage.width) / pointScale,
            height: CGFloat(cgImage.height) / pointScale)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
            let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else { return nil }
        context.beginPDFPage(nil)
        context.draw(cgImage, in: mediaBox)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    /// The single PNG/PDF/HEIC/AVIF format ladder shared by every save/encode path.
    /// Given a render strategy for each branch — a `png` producer of a
    /// `CGImage` and a `pdf` producer of finished `Data` — it picks the branch for
    /// `format`, encodes PNG through the shared color-managed ImageIO path, and pairs
    /// the bytes with the matching content type and file extension. Returns nil if the
    /// chosen render or encode yields nothing. Centralizing the switch here keeps a
    /// snapshot and a social card (and the automation surface) from ever drifting on
    /// what "PNG"/"PDF" encodes to.
    public static func encodedPayload(
        _ format: ExportFormat, png: () -> CGImage?, pdf: () -> Data?
    ) -> (data: Data, type: UTType, ext: String)? {
        if case .pdf = format { return pdf().map { ($0, .pdf, "pdf") } }
        // Raster formats encode the exact rendered, color-managed CGImage the PNG path
        // produces — they differ only in container/codec, so no call site needs
        // another render closure.
        guard let cgImage = png(),
            let data = rasterData(from: cgImage, format: format),
            let metadata = rasterMetadata(for: format)
        else { return nil }
        return (data, metadata.type, metadata.ext)
    }

    /// Throwing payload ladder for user-facing and automation surfaces. A safe-size
    /// rejection, allocation failure, or encoder failure remains distinguishable all
    /// the way to the caller instead of being collapsed into an ambiguous `nil`.
    /// `metadata` is written into raster files only; PDF keeps its own text.
    public static func encodedPayloadChecked(
        _ format: ExportFormat,
        raster: () throws(RenderBudgetError) -> CGImage,
        pdf: () -> Data?,
        metadata: ImageFileMetadata = .none
    ) throws(RenderBudgetError) -> (data: Data, type: UTType, ext: String) {
        if case .pdf = format {
            guard let data = pdf() else { throw .encodingFailed }
            return (data, .pdf, "pdf")
        }

        let image = try raster()
        guard let data = rasterData(from: image, format: format, metadata: metadata),
            let fileType = rasterMetadata(for: format)
        else {
            throw .encodingFailed
        }
        return (data, fileType.type, fileType.ext)
    }

    /// The single raster format→bytes mapping: every save/batch
    /// path used to carry its own PNG/HEIC/AVIF switch, three copies that had to stay
    /// in sync by hand. `nonisolated` — a pure function of a `Sendable` `CGImage` —
    /// so the main-actor payload ladder and the off-main batch writer share it.
    nonisolated public static func rasterData(
        from cgImage: CGImage, format: ExportFormat, metadata: ImageFileMetadata = .none
    ) -> Data? {
        switch format {
        case .png: pngData(from: cgImage, metadata: metadata)
        case .heic: heicData(from: cgImage, metadata: metadata)
        case .avif: avifData(from: cgImage, metadata: metadata)
        case .pdf: nil
        }
    }

    /// The content type + extension a raster format encodes to; `nil` for PDF (a
    /// vector document, not a raster encode).
    nonisolated public static func rasterMetadata(
        for format: ExportFormat
    ) -> (type: UTType, ext: String)? {
        switch format {
        case .png: (.png, "png")
        case .heic: (.heic, "heic")
        case .avif: (avifContentType, "avif")
        case .pdf: nil
        }
    }

    /// The public AVIF type is system-declared on supported macOS releases, but the
    /// Swift overlay has no `UTType.avif` convenience. Resolve it by identifier for
    /// save panels, with an imported image type as a defensive fallback.
    nonisolated public static var avifContentType: UTType {
        UTType("public.avif") ?? UTType(importedAs: "public.avif", conformingTo: .image)
    }
}
