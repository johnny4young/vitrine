import AppKit
import Foundation
import ImageIO
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

@Suite("Alternative text in image files")
struct ImageFileMetadataTests {
    private let text = "Swift code, 3 lines — “quoted” & <tags> 説明"

    private func config(altText: String? = nil) throws -> SnapshotConfig {
        let altText = try SnapshotAltText.normalized(altText)
        return ExportTestFixtures.sampleConfig { $0.altText = altText }
    }

    private func tinyImage() throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return try #require(context.makeImage())
    }

    /// The description as other apps read it: PNG `Description`, else EXIF `ImageDescription`.
    private func fileDescription(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any]
        else { return nil }
        let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        return (png?[kCGImagePropertyPNGDescription] ?? tiff?[kCGImagePropertyTIFFImageDescription])
            as? String
    }

    private func xmpDescription(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        else { return nil }
        return CGImageMetadataCopyStringValueWithPath(metadata, nil, "dc:description" as CFString)
            as String?
    }

    private func pixels(_ data: Data) throws -> Data {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try #require(decoded.dataProvider?.data as Data?)
    }

    // MARK: - Encoder

    @Test(arguments: ExportFormat.availableCases.filter { $0 != .pdf })
    func everyRasterFormatCarriesTheDescription(_ format: ExportFormat) throws {
        let data = try #require(
            ExportManager.rasterData(
                from: try tinyImage(), format: format, metadata: .init(description: text)))
        #expect(fileDescription(data) == text)
        #expect(xmpDescription(data) == text)
    }

    /// Readers that skip XMP find the EXIF copy, so the raw bytes hold the text twice.
    @Test(arguments: ExportFormat.availableCases.filter { $0 != .pdf })
    func theDescriptionIsAlsoWrittenAsEXIF(_ format: ExportFormat) throws {
        let plain = "Prints the answer to the console"
        let data = try #require(
            ExportManager.rasterData(
                from: try tinyImage(), format: format, metadata: .init(description: plain)))
        let needle = Data(plain.utf8)
        var count = 0
        var start = data.startIndex
        while let found = data.range(of: needle, in: start..<data.endIndex) {
            count += 1
            start = found.upperBound
        }
        #expect(count == 2)
    }

    @Test func noMetadataKeepsThePlainEncodingAndPixels() throws {
        let image = try tinyImage()
        let plain = try #require(ExportManager.pngData(from: image))
        #expect(ExportManager.pngData(from: image, metadata: .none) == plain)
        #expect(fileDescription(plain) == nil)
        let described = try #require(
            ExportManager.pngData(from: image, metadata: .init(description: text)))
        #expect(try pixels(described) == pixels(plain))
    }

    @Test func theDescriptionAndTheProjectShareOnePNG() throws {
        let document = try config(altText: text)
        let link = try #require(
            EmbeddedProject.plan(for: document, format: .png, enabled: true).link)
        let data = try #require(
            ExportManager.pngData(
                from: try tinyImage(), metadata: ImageFileMetadata(document, projectLink: link)))
        #expect(fileDescription(data) == text)
        var reopened = SnapshotConfig()
        try #require(EmbeddedProject.snapshot(inPNG: data)).apply(to: &reopened)
        #expect(reopened.altText?.text == text)
    }

    @Test func onlyPNGKeepsTheProject() throws {
        guard ExportFormat.heic.isEncodingAvailable else { return }
        let data = try #require(
            ExportManager.heicData(
                from: try tinyImage(),
                metadata: .init(description: text, projectLink: "vitrine://open?d=x")))
        #expect(fileDescription(data) == text)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil)
        #expect(
            metadata.flatMap {
                CGImageMetadataCopyStringValueWithPath($0, nil, "vitrineProject:link" as CFString)
            } == nil)
        let linkOnly = ImageFileMetadata(projectLink: "vitrine://open?d=x")
        #expect(linkOnly.kept(by: "public.heic").isEmpty)
        #expect(ExportManager.heicData(from: try tinyImage(), metadata: linkOnly) != nil)
    }

    // MARK: - Saves

    @Test(arguments: [ExportFormat.png, .heic])
    func aSavedFileCarriesTheAlternativeText(_ format: ExportFormat) throws {
        guard format.isEncodingAvailable else { return }
        let payload = try ExportManager.filePayload(
            try config(altText: text), scale: 1, format: format, fixedSize: nil,
            profile: .sRGB, embeddedProject: nil)
        #expect(fileDescription(payload.data) == text)
        let undescribed = try ExportManager.filePayload(
            try config(), scale: 1, format: format, fixedSize: nil, profile: .sRGB,
            embeddedProject: nil)
        #expect(fileDescription(undescribed.data) == nil)
    }

    @Test func everyMultiSizeFileCarriesTheAlternativeText() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("alt-text-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let presets = [ExportPreset.twitter, .openGraph]
        let result = await ExportManager.exportPresetSizes(
            try config(altText: text), presets: presets, to: directory, format: .png)
        #expect(result.written == presets.count)
        for preset in presets {
            let data = try Data(
                contentsOf: directory.appendingPathComponent("vitrine-\(preset.id).png"))
            #expect(fileDescription(data) == text)
        }
    }

    // MARK: - Clipboard only when chosen

    @Test(arguments: [false, true])
    func aCopyCarriesTheAlternativeTextOnlyWhenChosen(_ richText: Bool) throws {
        let settings = AppSettings(defaults: testDefaults())
        settings.export.richClipboard = richText
        let document = try config(altText: text)
        for chosen in [false, true] {
            settings.outputBehavior.copiesAltText = chosen
            let pasteboard = NSPasteboard(name: .init("AltText-\(UUID().uuidString)"))
            defer { pasteboard.releaseGlobally() }
            var handed: Data?
            let outcome = RenderedImageCopy.copy(
                document, settings: settings, pasteboard: pasteboard, onCopied: { handed = $0 })
            #expect(outcome == .copied)
            let png = try #require(pasteboard.data(forType: .png))
            #expect(fileDescription(png) == (chosen ? text : nil))
            #expect(handed == png)
            let dragged = try #require(RenderedImageCopy.png(document, settings: settings))
            #expect(fileDescription(dragged) == (chosen ? text : nil))
        }
    }

    @Test func theChoiceIsOffByDefaultPersistentAndResettable() {
        let defaults = testDefaults()
        let behavior = OutputBehavior(defaults: defaults)
        #expect(behavior.copiesAltText == false)
        behavior.copiesAltText = true
        #expect(OutputBehavior(defaults: defaults).copiesAltText)
        behavior.resetToDefaults()
        #expect(behavior.copiesAltText == false)
        #expect(SettingsCodec.Keys.all.contains(SettingsCodec.Keys.copyAltText))
    }

    // MARK: - Pre-flight

    @Test func thePreflightScansTheAlternativeTextAFileCarries() throws {
        let settings = AppSettings(defaults: testDefaults())
        settings.export.format = .png
        settings.config = try config()
        #expect(EditorPresentation.savePayload(of: settings) == .image)
        #expect(EditorPresentation.copyPayload(of: settings) == .image)
        settings.config = try config(altText: "Mail me at someone@vitrine-users.dev")
        #expect(EditorPresentation.savePayload(of: settings) == .text)
        #expect(EditorPresentation.copyPayload(of: settings) == .image)
        settings.outputBehavior.copiesAltText = true
        #expect(EditorPresentation.copyPayload(of: settings) == .text)
        let report = ExportPreflight(
            settings.config, payload: EditorPresentation.savePayload(of: settings))
        #expect(report.findings.contains { $0.location == .label })
    }
}
