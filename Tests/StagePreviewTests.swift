import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@MainActor
@Suite("Stage preview of a hovered preset")
struct StagePreviewTests {
    private let english = Self.bundle("en")
    private let spanish = Self.bundle("es")

    private static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
            ?? .main
    }

    private let themes = CustomThemeStore(defaults: PresetTestFixtures.freshDefaults())

    private func look(_ preset: StylePreset, keeping: String? = nil) -> StagePreviewLook {
        StagePreviewLook(preset: preset, themes: themes, keeping: keeping)
    }

    @Test func aPresetPreviewShowsExactlyWhatAClickApplies() {
        let settings = AppSettings(defaults: PresetTestFixtures.freshDefaults())
        settings.config.code = "let x = 1"
        let previewed = look(.sunset).applied(to: settings.config)

        settings.applyStylePreset(.sunset, themes: themes)

        #expect(previewed == settings.config)
    }

    @Test func aThemePreviewChangesOnlyTheTheme() {
        var config = SnapshotConfig()
        config.background = .gradient(.aurora)
        let previewed = StagePreviewLook(change: .theme(.dracula), keeping: nil).applied(to: config)

        var expected = config
        expected.theme = .dracula
        #expect(previewed == expected)
    }

    @Test func theCurrentLookIsNotAPreview() {
        var config = SnapshotConfig()
        StylePreset.sunset.style.apply(to: &config)

        #expect(!look(.sunset).changes(config))
        #expect(look(.midnight).changes(config))
        #expect(!StagePreviewLook(change: .theme(config.theme), keeping: nil).changes(config))
    }

    @Test func hoveringWaitsForThePointerToRest() async {
        let model = StagePreviewModel(settle: .milliseconds(5))
        model.hover(look(.sunset))
        #expect(model.look == nil)

        await model.settled()

        #expect(model.look == look(.sunset))
        #expect(model.generation == 1)
    }

    @Test func movingToTheNextTileNeverFlashesTheCurrentLook() async {
        let model = StagePreviewModel(settle: .milliseconds(5))
        model.present(look(.sunset))

        model.leave(look(.sunset).id)
        model.hover(look(.midnight))
        await model.settled()

        #expect(model.look == look(.midnight))
        #expect(model.generation == 2)
    }

    @Test func leavingRestoresTheCurrentLook() async {
        let model = StagePreviewModel(settle: .milliseconds(5))
        model.present(look(.sunset))

        model.leave(look(.midnight).id)
        await model.settled()
        #expect(model.look == look(.sunset))

        model.leave(look(.sunset).id)
        await model.settled()
        #expect(model.look == nil)
    }

    @Test func endingThePreviewCancelsAPendingHover() async {
        let model = StagePreviewModel(settle: .seconds(60))
        model.present(look(.sunset))
        model.hover(look(.midnight))

        model.present(nil)

        #expect(model.look == nil)
        await model.settled()
        #expect(model.look == nil)
    }

    @Test func theHintNamesTheLookThatStays() {
        let named = look(.sunset, keeping: "Aurora")
        #expect(StagePreviewText.chip(named, bundle: english) == "Previewing Sunset")
        #expect(
            StagePreviewText.hint(named, bundle: english)
                == "click to apply · move away to keep Aurora")
        #expect(
            StagePreviewText.hint(look(.sunset), bundle: english)
                == "click to apply · move away to keep the current look")
        #expect(StagePreviewText.chip(named, bundle: spanish) == "Vista previa: Sunset")
        #expect(
            StagePreviewText.hint(named, bundle: spanish)
                == "haz clic para aplicar · aléjate para conservar Aurora")
    }
}
