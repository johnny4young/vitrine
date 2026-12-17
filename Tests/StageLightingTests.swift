import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Stage lighting")
struct StageLightingTests {
    @Test func reduceTransparencyOrIncreaseContrastShowTheFlatStage() {
        #expect(StageLighting.isLit(reduceTransparency: false, increasedContrast: false))
        #expect(!StageLighting.isLit(reduceTransparency: true, increasedContrast: false))
        #expect(!StageLighting.isLit(reduceTransparency: false, increasedContrast: true))
    }

    @Test func solidSurfaceAppearanceShowsTheFlatStageWhileGlassFollowsAccessibility() {
        #expect(
            StageLighting.isLit(
                surfaceAppearance: .glass, reduceTransparency: false, increasedContrast: false))
        #expect(
            !StageLighting.isLit(
                surfaceAppearance: .solid, reduceTransparency: false, increasedContrast: false))
        #expect(
            !StageLighting.isLit(
                surfaceAppearance: .glass, reduceTransparency: true, increasedContrast: false))
        #expect(
            !StageLighting.isLit(
                surfaceAppearance: .glass, reduceTransparency: false, increasedContrast: true))
    }

    @Test func cardFrameIsTheFittedCardCenteredOnTheStage() {
        let stage = CGSize(width: 800, height: 600)
        #expect(
            StageLayout.cardFrame(card: CGSize(width: 1600, height: 900), in: stage)
                == CGRect(x: 64, y: 111, width: 672, height: 378))
        #expect(
            StageLayout.cardFrame(card: CGSize(width: 400, height: 300), in: stage)
                == CGRect(x: 200, y: 150, width: 400, height: 300))
        #expect(StageLayout.cardFrame(card: .zero, in: stage) == nil)
        #expect(StageLayout.cardFrame(card: CGSize(width: 400, height: 300), in: .zero) == nil)
    }

    @Test func floorAndReflectionEndBeforeTheCaption() {
        #expect(
            StageLayout.floorOffset + StageLayout.reflectionHeight(cardHeight: 10_000)
                < StageLayout.captionGap)
        #expect(StageLayout.reflectionHeight(cardHeight: 200) == 20)
        #expect(StageLayout.reflectionHeight(cardHeight: 600, room: 17) == 17)
        #expect(StageLayout.reflectionHeight(cardHeight: 600, room: -4) == 0)
    }

    @Test(arguments: [CGFloat(280), 640, 1400])
    func coneOpensFromTheLampToJustPastTheCardAtTheFloor(cardWidth: CGFloat) {
        let floorY: CGFloat = 520
        let cone = StageLayout.cone(cardWidth: cardWidth, floorY: floorY)
        #expect((72...210).contains(cone.lampWidth))
        #expect(cone.lampWidth < cardWidth / 2)
        #expect(cone.width(at: 0) == cone.lampWidth)
        #expect(cone.width(at: floorY) >= cardWidth)
        #expect(cone.length > floorY)
    }

    @Test func daylightKeepsTheShippedLightStage() {
        #expect(
            VitrineTokens.StageLight.resolved(for: .light).wall
                == Brand.Palette.stage.resolved(scheme: .light, highContrast: false))
        #expect(VitrineTokens.StageLight.resolved(for: .dark) == .gallery)
    }

    /// The caption sits on the floor and the fit label on the wall, so their text tiers
    /// keep normal-text contrast there, and the check glyphs keep 3:1.
    @Test(arguments: [ColorScheme.light, .dark])
    func captionTextReadsOnTheWallAndFloor(scheme: ColorScheme) {
        let style = VitrineTokens.StageLight.resolved(for: scheme)
        for surface in [style.wall, style.floorTop, style.floorBottom] {
            for text in [
                Brand.Palette.textPrimary, Brand.Palette.textSecondary,
                VitrineTokens.Text.tertiaryPalette,
            ] {
                let ratio = Brand.Contrast.ratio(
                    text.resolved(scheme: scheme, highContrast: false), on: surface)
                #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1 in \(scheme)")
            }
            for glyph in [VitrineTokens.Status.okPalette, VitrineTokens.Status.warningPalette] {
                let ratio = Brand.Contrast.ratio(
                    glyph.resolved(scheme: scheme, highContrast: false), on: surface)
                #expect(ratio >= Brand.Contrast.aaLarge, "\(ratio):1 in \(scheme)")
            }
        }
    }
}
