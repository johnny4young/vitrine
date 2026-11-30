import AppKit
import SwiftUI
import Testing
import VitrineDomain

@testable import VitrineRendering

@MainActor
@Suite("Adaptive shadow rendering")
struct AdaptiveShadowRenderTests {
    private static let store = BackgroundImageStore(
        directory: FileManager.default.temporaryDirectory
            .appending(path: "AdaptiveShadowRenderTests-\(UUID().uuidString)"))

    private static func config(
        _ mode: ShadowMode, background: VitrineDomain.BackgroundStyle
    )
        -> SnapshotConfig
    {
        var config = SnapshotConfig(code: "let answer = 42", language: .swift)
        config.background = background
        config.shadowMode = mode
        return config
    }

    private static let sunset = RGBAColor(red: 0.95, green: 0.45, blue: 0.15, opacity: 1)

    private static func hue(_ color: RGBAColor) -> Double {
        let high = max(color.red, color.green, color.blue)
        let low = min(color.red, color.green, color.blue)
        guard high > low else { return 0 }
        let delta = high - low
        let sector: Double =
            switch high {
            case color.red: (color.green - color.blue) / delta
            case color.green: (color.blue - color.red) / delta + 2
            default: (color.red - color.green) / delta + 4
            }
        return (sector < 0 ? sector + 6 : sector) / 6
    }

    @Test func aColoredBackdropCastsADarkerShadowOfTheSameHue() {
        let tone = AdaptiveShadow.tone(over: Self.sunset)
        #expect(abs(Self.hue(tone) - Self.hue(Self.sunset)) < 0.01)
        #expect(0.2126 * tone.red + 0.7152 * tone.green + 0.0722 * tone.blue < 0.2)
        #expect(tone.red > tone.blue)
        #expect((0.5...0.75).contains(tone.opacity))
    }

    @Test func aGreyBackdropCastsAGreyShadow() {
        let tone = AdaptiveShadow.tone(over: RGBAColor(red: 0.9, green: 0.9, blue: 0.9, opacity: 1))
        #expect(tone.red == tone.green && tone.green == tone.blue)
    }

    @Test func aDarkBackdropGetsAStrongerShadowThanALightOne() {
        let dark = AdaptiveShadow.tone(
            over: RGBAColor(red: 0.1, green: 0.15, blue: 0.2, opacity: 1))
        let light = AdaptiveShadow.tone(
            over: RGBAColor(red: 0.9, green: 0.92, blue: 0.95, opacity: 1))
        #expect(dark.opacity > light.opacity)
    }

    @Test func softKeepsTheNeutralShadowAndAdaptiveKeepsItsGeometry() {
        let soft = Self.config(.soft, background: .gradient(.sunset))
        #expect(soft.renderedCardShadow(backgroundImages: Self.store) == soft.cardShadow)
        let adaptive = Self.config(.adaptive, background: .gradient(.sunset))
        let tinted = adaptive.renderedCardShadow(backgroundImages: Self.store)
        #expect(tinted != adaptive.cardShadow)
        #expect(tinted.radius == soft.cardShadow.radius)
        #expect(tinted.y == soft.cardShadow.y)
        // The mode never moves the card: balanced padding measures the same shadow.
        #expect(adaptive.canvasInsets == soft.canvasInsets)
    }

    @Test func adaptiveFallsBackToSoftWithNothingUnderTheCard() {
        let adaptive = Self.config(.adaptive, background: .transparent)
        #expect(adaptive.renderedCardShadow(backgroundImages: Self.store) == adaptive.cardShadow)
    }

    @Test func anImageIsAveragedOnce() throws {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<20 {
            for x in 0..<40 {
                rep.setColor(
                    x < 20
                        ? NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
                        : NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1),
                    atX: x, y: y)
            }
        }
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        let mean = try #require(AdaptiveShadowSampler.mean(of: image))
        #expect(abs(mean.red - mean.blue) < 0.1)
        #expect(mean.green < 0.05)
    }

    @Test func anAdaptiveExportCastsARicherShadeThanBlack() throws {
        // A backdrop with every channel lit: black only darkens it, the adaptive shade
        // also saturates it.
        let backdrop = VitrineDomain.BackgroundStyle.solid(RGBAColor(hex: "#C08060")!)
        func render(_ mode: ShadowMode) throws -> NSBitmapImageRep {
            NSBitmapImageRep(
                cgImage: try #require(
                    ExportManager.renderCGImage(
                        Self.config(mode, background: backdrop), scale: 1,
                        fixedSize: CGSize(width: 480, height: 320))))
        }
        func saturation(_ color: NSColor) -> CGFloat {
            let high = max(color.redComponent, color.greenComponent, color.blueComponent)
            let low = min(color.redComponent, color.greenComponent, color.blueComponent)
            return high > 0 ? (high - low) / high : 0
        }
        let soft = try render(.soft)
        let adaptive = try render(.adaptive)
        var gains: [CGFloat] = []
        for y in stride(from: 0, to: 320, by: 2) {
            for x in stride(from: 0, to: 480, by: 2) {
                guard let a = adaptive.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                    let b = soft.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                    abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
                        + abs(a.blueComponent - b.blueComponent) > 0.05
                else { continue }
                gains.append(saturation(a) - saturation(b))
            }
        }
        #expect(!gains.isEmpty)
        #expect(gains.reduce(0, +) / CGFloat(max(gains.count, 1)) > 0.02)
    }

    @Test func aMissingImageTintsLikeTheAuroraItFallsBackTo() throws {
        let missing = VitrineDomain.BackgroundStyle.image(
            ImageBackground(reference: ImageReference(fileName: "missing.png")))
        let config = Self.config(.adaptive, background: missing)
        let aurora = try #require(VitrineDomain.BackgroundStyle.gradient(.aurora).meanColor)
        #expect(
            config.renderedCardShadow(backgroundImages: Self.store).color
                == AdaptiveShadow.tone(over: aurora).color)
    }

    @Test func aCroppedSizeStillTintsFromTheBackgroundBehindIt() {
        let config = Self.config(.adaptive, background: .gradient(.sunset))
        let content = FocalCroppedCanvas.content(of: config)
        #expect(content.background == .transparent)
        #expect(content.shadowTintSource == .gradient(.sunset))
    }

    @Test func aHiddenTintStaysOutOfPresetsAndRecipes() {
        var config = Self.config(.adaptive, background: .gradient(.sunset))
        config.shadowMode = .off
        #expect(StyleSnapshot(capturing: config).adaptiveShadow == nil)
        config.shadowMode = .adaptive
        #expect(StyleSnapshot(capturing: config).adaptiveShadow == true)
    }
}
