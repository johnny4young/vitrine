import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import VitrineDomain

@testable import VitrineRendering

@MainActor
@Suite("Magic background")
struct MagicBackgroundTests {
    private static let code = """
        import SwiftUI

        // A small counter.
        struct CounterView: View {
            @State private var count = 0
            var body: some View {
                Button("Tapped \\(count) times") { count += 1 }
            }
        }
        """

    private func theme(background: String, foreground: String) throws -> Theme {
        Theme(
            id: "custom.magic.\(background).\(foreground)", displayName: "Magic",
            palette: ThemePalette(
                background: try #require(HexColor(background)),
                foreground: try #require(HexColor(foreground))))
    }

    private func config(_ code: String = code, theme: Theme = .oneDark) -> SnapshotConfig {
        var config = SnapshotConfig(code: code, language: .swift)
        config.theme = theme
        return config
    }

    private func hue(_ color: RGBAColor) -> Double { MagicBackground.HSL(color).hue }

    private func cardColor(_ theme: Theme) throws -> RGBAColor {
        let card = try #require(
            ThemeLegibility.cardColor(theme: theme, language: .swift, palette: .theme))
        return RGBAColor(
            red: card.redComponent, green: card.greenComponent, blue: card.blueComponent,
            opacity: 1)
    }

    private func rule(card: RGBAColor? = nil) -> MagicBackground.StopRule {
        MagicBackground.StopRule(card: card, seenThrough: nil)
    }

    private func gradients(for config: SnapshotConfig) async -> [CustomGradient] {
        Self.gradients(in: await MagicBackground.backgrounds(for: config))
    }

    private static func gradients(in backgrounds: [BackgroundStyle]) -> [CustomGradient] {
        backgrounds.compactMap {
            if case .customGradient(let gradient) = $0 { return gradient }
            return nil
        }
    }

    /// Every color a derived background draws: gradient stops or mesh points.
    private static func colors(in backgrounds: [BackgroundStyle]) -> [RGBAColor] {
        backgrounds.flatMap { background -> [RGBAColor] in
            switch background {
            case .customGradient(let gradient): gradient.stops.map(\.color)
            case .mesh(let mesh): mesh.colors
            default: []
            }
        }
    }

    @Test func theSameCaptureAlwaysDerivesTheSameGradients() async throws {
        let first = await gradients(for: config())
        #expect(first.count >= 2)
        #expect(await gradients(for: config()) == first)
        let data = try JSONEncoder().encode(
            BackgroundStyle.customGradient(try #require(first.first)))
        #expect(
            try JSONDecoder().decode(BackgroundStyle.self, from: data)
                == .customGradient(try #require(first.first)))
    }

    @Test func gradientsFollowTheInkTheTextIsDrawnIn() async throws {
        let theme = try theme(background: "#101010", foreground: "#E0402A")
        let gradient = try #require(
            await gradients(for: config(theme: theme)).first)
        let ink = try #require(RGBAColor(hex: "#E0402A"))
        #expect(MagicBackground.hueDistance(hue(gradient.stops[0].color), hue(ink)) < 0.02)
    }

    @Test(arguments: ["one-dark", "github", "mid-tone"])
    func everyStopLeavesTheCardStandingOff(_ name: String) async throws {
        // A mid-tone card is darker than its HSL lightness suggests, so only darkening works.
        let theme =
            switch name {
            case "one-dark": Theme.oneDark
            case "github": Theme.github
            default: try theme(background: "#00A000", foreground: "#FFFFFF")
            }
        let cardColor = try cardColor(theme)
        let colors = Self.colors(in: await MagicBackground.backgrounds(for: config(theme: theme)))
        #expect(!colors.isEmpty)
        for color in colors {
            #expect(MagicBackground.contrast(color, cardColor) >= Brand.Contrast.aaLarge)
        }
    }

    @Test func anEmptyCaptureStillOffersANeutralPair() async throws {
        let first = try #require(await gradients(for: config("")).first)
        #expect(first.stops.allSatisfy { MagicBackground.HSL($0.color).saturation <= 0.13 })
    }

    @Test(arguments: [("#00000080", "#FFFFFF"), ("#FFFFFF80", "#333333")])
    func aTranslucentCardKeepsTheTextReadableAndTheCardDistinct(
        _ colors: (String, String)
    ) async throws {
        let theme = try theme(background: colors.0, foreground: colors.1)
        let card = try cardColor(theme)
        var probe = config(theme: theme)
        let colors = Self.colors(in: await MagicBackground.backgrounds(for: probe))
        #expect(!colors.isEmpty)
        probe.showShadow = false
        for color in colors {
            probe.background = .solid(color)
            let report = try #require(ThemeLegibility.measure(ThemeLegibility.Input(probe)))
            #expect(!report.isWeak, "\(color.hexString)")
            #expect(
                MagicBackground.rounded(MagicBackground.contrast(color, card))
                    >= Brand.Contrast.aaLarge, "\(color.hexString)")
        }
    }

    @Test func aMidGrayCardStillStandsOff() throws {
        let card = try #require(RGBAColor(hex: "#777777"))
        let tone = MagicBackground.HSL(try #require(RGBAColor(hex: "#3050D0")))
        let stop = MagicBackground.backdrop(tone, rule: rule(card: card))
        #expect(MagicBackground.rounded(MagicBackground.contrast(stop, card)) >= 3)
    }

    @Test func ratiosCompareAtThreeDecimals() {
        #expect(MagicBackground.rounded(2.999_6) == 3)
        #expect(MagicBackground.rounded(2.999_4) < 3)
    }

    @Test func paletteRanksByWeightAndKeepsHuesApart() throws {
        let red = try #require(RGBAColor(hex: "#D03030"))
        let nearRed = try #require(RGBAColor(hex: "#D04030"))
        let blue = try #require(RGBAColor(hex: "#3050D0"))
        let gray = try #require(RGBAColor(hex: "#808080"))
        let palette = MagicBackground.palette(
            from: [
                .init(color: gray, weight: 0.5), .init(color: blue, weight: 0.2),
                .init(color: nearRed, weight: 0.1), .init(color: red, weight: 0.3),
                .init(color: blue, weight: 0),
            ],
            rule: rule())
        #expect(palette.count == 2)
        #expect(MagicBackground.hueDistance(hue(palette[0]), hue(red)) < 0.02)
        #expect(MagicBackground.hueDistance(hue(palette[1]), hue(blue)) < 0.02)
    }

    @Test func oneHueGetsAnAnalogousPartnerAndVariantsNeverRepeat() throws {
        let red = try #require(RGBAColor(hex: "#D03030"))
        let palette = MagicBackground.palette(from: [.init(color: red, weight: 1)], rule: rule())
        #expect(palette.count == 2)
        let gradients = MagicBackground.variants(of: palette, rule: rule())
        #expect(Set(gradients).count == gradients.count)
        #expect(gradients.map(\.angle) == [135, 45, 120, 90])
        #expect(MagicBackground.variants(of: [], rule: rule()).isEmpty)
    }

    @Test func theMeshComesLastAndPutsThePaletteOnItsCorners() async throws {
        let backgrounds = await MagicBackground.backgrounds(for: config())
        guard case .mesh(let mesh) = try #require(backgrounds.last) else {
            Issue.record("The last derived background must be the mesh")
            return
        }
        #expect(
            backgrounds.dropLast().allSatisfy {
                if case .customGradient = $0 { true } else { false }
            })
        #expect(Set(mesh.colors).count > 3)
        let gradient = try #require(Self.gradients(in: backgrounds).first)
        #expect(mesh.color(row: 0, column: 0) == gradient.stops[0].color)
        #expect(mesh.color(row: 0, column: 2) == gradient.stops[1].color)
        #expect(MagicBackground.backgrounds(of: [], rule: rule()).isEmpty)
    }

    @Test func hslRoundTripsThroughEverySector() throws {
        for hex in ["#D03030", "#D0D030", "#30D030", "#30D0D0", "#3030D0", "#D030D0", "#808080"] {
            let color = try #require(RGBAColor(hex: hex))
            let back = MagicBackground.HSL(color).color
            #expect(abs(back.red - color.red) < 0.001, "\(hex)")
            #expect(abs(back.green - color.green) < 0.001, "\(hex)")
            #expect(abs(back.blue - color.blue) < 0.001, "\(hex)")
        }
    }

    @Test func anImageGivesItsDominantColors() async throws {
        let url = try Self.writeImage(halves: (Self.red, Self.blue))
        defer { try? FileManager.default.removeItem(at: url) }
        let backgrounds = await MagicBackground.backgrounds(forImageAt: url)
        #expect(await MagicBackground.backgrounds(forImageAt: url) == backgrounds)
        let gradients = Self.gradients(in: backgrounds)
        let hues = try #require(gradients.first).stops.map { hue($0.color) }
        let red = hue(RGBAColor(red: 0.9, green: 0.2, blue: 0.15, opacity: 1))
        let blue = hue(RGBAColor(red: 0.15, green: 0.3, blue: 0.9, opacity: 1))
        #expect(hues.contains { MagicBackground.hueDistance($0, red) < 0.05 })
        #expect(hues.contains { MagicBackground.hueDistance($0, blue) < 0.05 })
    }

    @Test func somethingThatIsNotAnImageGivesNothing() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-\(UUID().uuidString).txt")
        try Data("not an image".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(MagicBackground.swatches(ofImageAt: url).isEmpty)
    }

    private static let red = NSColor(srgbRed: 0.9, green: 0.2, blue: 0.15, alpha: 1)
    private static let blue = NSColor(srgbRed: 0.15, green: 0.3, blue: 0.9, alpha: 1)

    private static func writeImage(halves: (NSColor, NSColor)) throws -> URL {
        let side = 64
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(halves.0.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side))
        context.setFillColor(halves.1.cgColor)
        context.fill(CGRect(x: side / 2, y: 0, width: side / 2, height: side))
        let image = try #require(context.makeImage())
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("magic-\(UUID().uuidString).png")
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }
}
