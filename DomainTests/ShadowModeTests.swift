import Foundation
import Testing
import VitrineDomain

@Suite("Shadow mode")
struct ShadowModeTests {
    private static let sunset = RGBAColor(red: 0.95, green: 0.45, blue: 0.15, opacity: 1)

    @Test func aHiddenOrFlatShadowIsOff() {
        #expect(ShadowMode(showShadow: true, radius: 20, adaptive: true) == .adaptive)
        #expect(ShadowMode(showShadow: true, radius: 20, adaptive: false) == .soft)
        #expect(ShadowMode(showShadow: false, radius: 20, adaptive: true) == .off)
        #expect(ShadowMode(showShadow: true, radius: 0, adaptive: false) == .off)
    }

    @Test func backgroundsWithAColorGiveTheirMean() throws {
        let gradient = try #require(BackgroundStyle.gradient(.sunset).meanColor)
        let stops = GradientPreset.sunset.stopColors
        #expect(abs(gradient.red - (stops[0].red + stops[1].red) / 2) < 0.001)
        #expect(BackgroundStyle.solid(Self.sunset).meanColor == Self.sunset)
        #expect(BackgroundStyle.transparent.meanColor == nil)
        #expect(
            BackgroundStyle.solid(RGBAColor(red: 1, green: 0, blue: 0, opacity: 0.2)).meanColor
                == nil)
    }

    @Test func olderStylesDecodeAsTheNeutralShadowAndEncodeWithoutTheKey() throws {
        let style = StyleSnapshot(themeID: "nord", background: .gradient(.aurora))
        let data = try JSONEncoder().encode(style)
        #expect(!String(decoding: data, as: UTF8.self).contains("adaptiveShadow"))
        let decoded = try JSONDecoder().decode(StyleSnapshot.self, from: data)
        #expect(decoded.shadowMode == .soft)
        #expect(decoded == style)
    }

    @Test func anAdaptiveStyleRoundTripsAndReadsAsAdaptive() throws {
        let style = StyleSnapshot(
            themeID: "nord", adaptiveShadow: true, background: .gradient(.aurora))
        let decoded = try JSONDecoder().decode(
            StyleSnapshot.self, from: JSONEncoder().encode(style))
        #expect(decoded.shadowMode == .adaptive)
        var hidden = decoded
        hidden.showShadow = false
        #expect(hidden.shadowMode == .off)
    }
}
