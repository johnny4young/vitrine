import AppKit
import Foundation
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

@Suite("Settings default look")
struct DefaultLookCardTests {
    private static func bundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    private static var style: SnapshotConfig {
        var style = SnapshotConfig()
        style.background = .gradient(.aurora)
        style.theme = .oneDark
        style.fontName = "JetBrains Mono"
        style.fontSize = 14
        style.padding = 32
        return style
    }

    @Test func namesTheBackgroundAndThemeThenFontPaddingAndOutput() throws {
        let english = try Self.bundle("en")
        let summary = DefaultLookSummary.make(
            style: Self.style, destination: .twitter, format: .png, scale: 2, bundle: english)
        let size = try #require(ExportPreset.twitter.sizing.fixedSize)
        let (width, height) = (Int(size.width), Int(size.height))
        #expect(summary.title == "Aurora, One Dark")
        #expect(
            summary.lines == [
                ["JetBrains Mono 14", "Padding 32"],
                ["\(ExportPreset.twitter.displayName) \(width) × \(height)", "PNG 2×"],
            ])
        #expect(
            summary.accessibilityLabel
                == "New captures start as Aurora, One Dark, JetBrains Mono 14, Padding 32, "
                + "\(ExportOutputLabel.spokenDestination(.twitter, bundle: english)), PNG 2×"
        )
    }

    @Test func speaksSpanish() throws {
        let summary = DefaultLookSummary.make(
            style: Self.style, destination: .twitter, format: .png, scale: 1,
            bundle: try Self.bundle("es"))
        #expect(summary.lines[0] == ["JetBrains Mono 14", "Relleno 32"])
        #expect(
            summary.accessibilityLabel.hasPrefix(
                "Las capturas nuevas empiezan como Aurora, One Dark, "))
        #expect(summary.accessibilityLabel.contains(" por 900, PNG 1×"))
    }

    /// Custom fits the code, so there is no destination to name.
    @Test func withoutADestinationOnlyTheFormatIsShown() throws {
        var style = Self.style
        style.background = .transparent
        let summary = DefaultLookSummary.make(
            style: style, destination: nil, format: .pdf, scale: 2, bundle: try Self.bundle("en"))
        #expect(summary.title == "Transparent, One Dark")
        #expect(summary.lines[1] == ["PDF"])
    }

    /// Balanced padding renders differently from its slider value, so the summary says so.
    @Test func namesBalancedPadding() throws {
        var style = Self.style
        style.paddingMode = .balanced
        let summary = DefaultLookSummary.make(
            style: style, destination: nil, format: .png, scale: 2, bundle: try Self.bundle("en"))
        #expect(summary.lines[0] == ["JetBrains Mono 14", "Padding 32", "Balanced"])
    }

    @Test func thePreviewUsesSampleCodeAndDropsAnnotations() {
        var style = Self.style
        style.annotations = [
            Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 1, y: 1))
        ]
        let config = DefaultLookPreview.config(style, watermark: nil)
        #expect(config.code == DefaultLookPreview.sampleCode)
        #expect(config.annotations.isEmpty)

        style.code = "let answer = 42"
        #expect(DefaultLookPreview.config(style, watermark: nil).code == "let answer = 42")
    }

    /// General shows how new captures start, so the app's open document stays out of it.
    @Test func theGeneralPreviewAlwaysShowsTheSample() {
        var style = Self.style
        style.code = "let answer = 42"
        let config = DefaultLookPreview.config(style, watermark: nil, usesSampleCode: true)
        #expect(config.code == DefaultLookPreview.sampleCode)
    }

    @Test func aFontRegistrationDropsTheCachedPreview() async throws {
        var style = Self.style
        style.code = "let cached = \(UUID().uuidString.count)"
        let inputs = DefaultLookPreview.Inputs(
            config: DefaultLookPreview.config(style, watermark: nil), fixedSize: nil,
            profile: .sRGB)
        _ = await DefaultLookPreview.image(for: inputs, replacing: nil)
        #expect(DefaultLookPreview.cachedImage(for: inputs) != nil)
        NotificationCenter.default.post(
            name: Notification.Name(kCTFontManagerRegisteredFontsChangedNotification as String),
            object: nil)
        #expect(DefaultLookPreview.cachedImage(for: inputs) == nil)
    }

    @Test func aFixedDestinationRendersAThumbnailNotItsFullSize() {
        #expect(DefaultLookPreview.scale(fixedSize: nil) == 1)
        let scale = DefaultLookPreview.scale(fixedSize: CGSize(width: 1600, height: 900))
        #expect(scale * 1600 == DefaultLookPreview.maximumPixels)
    }

    @Test func rendersTheDefaultLook() throws {
        let inputs = DefaultLookPreview.Inputs(
            config: DefaultLookPreview.config(Self.style, watermark: nil),
            fixedSize: ExportPreset.twitter.sizing.fixedSize, profile: .sRGB)
        let image = try #require(DefaultLookPreview.render(inputs))
        #expect(abs(image.size.width / image.size.height - 16.0 / 9.0) < 0.01)
    }
}
