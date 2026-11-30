import CoreGraphics
import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Stage destinations")
@MainActor
struct StageDestinationTests {
    @Test func theRowOffersEveryPresetInPickerOrderThenCustom() {
        let destinations = StageDestination.all(customShape: nil)
        #expect(
            destinations.map(\.id)
                == ExportPreset.all.map(\.id) + [EverySizeBoardModel.fittedContentID])
        #expect(destinations.last?.preset == nil)
        #expect(destinations.dropLast().allSatisfy { $0.preset != nil })
    }

    @Test func eachPresetShowsItsTrueShapeAndSize() throws {
        let story = try #require(
            StageDestination.all(customShape: nil).first { $0.id == "instagram-story" })
        #expect(story.detail == "1080 × 1920")
        #expect(story.name == "Story")
        #expect(story.tileSize(height: 60) == CGSize(width: 41, height: 72))
        let x = try #require(StageDestination.all(customShape: nil).first)
        #expect(x.name == "X")
        #expect(x.tileSize(height: 54) == CGSize(width: 96, height: 54))
    }

    @Test func everyNameIsShortAndLeavesTheSizeToItsOwnLine() {
        for destination in StageDestination.all(customShape: nil) {
            let hasDigit = destination.name.contains { $0.isNumber }
            #expect(!hasDigit, "\(destination.id)")
        }
    }

    @Test func customTakesTheContentShapeOnceKnown() {
        let known = StageDestination.custom(shape: CGSize(width: 600, height: 300))
        #expect(known.aspectRatio == 2)
        #expect(known.detail == "fits content")
        let unknown = StageDestination.custom(shape: nil)
        #expect(unknown.aspectRatio == nil)
        #expect(
            unknown.tileSize(height: 50).width
                == (50 * StageDestinationLayout.unknownAspectRatio).rounded())
        // A very tall capture still leaves a tile wide enough to click.
        #expect(
            StageDestination.custom(shape: CGSize(width: 100, height: 2000))
                .tileSize(height: 60) == CGSize(width: 36, height: 72))
    }

    @Test func aWideCaptionShowsTheTallestTiles() {
        let destinations = StageDestination.all(customShape: CGSize(width: 800, height: 400))
        #expect(
            StageDestinationLayout.fittedTileHeight(for: destinations, in: 2000)
                == StageDestinationLayout.maximumTileHeight)
    }

    @Test func theTilesShrinkToFitAndThenScroll() throws {
        let destinations = StageDestination.all(customShape: CGSize(width: 800, height: 400))
        let height = try #require(
            StageDestinationLayout.fittedTileHeight(for: destinations, in: 1000))
        #expect(height < StageDestinationLayout.maximumTileHeight)
        #expect(height >= StageDestinationLayout.minimumTileHeight)
        #expect(StageDestinationLayout.fittedTileHeight(for: destinations, in: 380) == nil)
    }

    @Test func theCaptionsMinimumWidthFitsAnyCustomShape() {
        let width = StageDestinationLayout.minimumRowWidth()
        for shape in [CGSize(width: 2000, height: 100), CGSize(width: 100, height: 2000), nil] {
            let destinations = StageDestination.all(customShape: shape)
            #expect(StageDestinationLayout.fittedTileHeight(for: destinations, in: width) != nil)
        }
    }

    @Test func spanishNamesComeFromTheCatalog() throws {
        let spanish = try #require(
            Bundle.main.path(forResource: "es", ofType: "lproj").flatMap(Bundle.init(path:)))
        let custom = StageDestination.custom(shape: nil, bundle: spanish)
        #expect(custom.name == "Personalizado")
        #expect(custom.detail == "al contenido")
        let story = try #require(
            StageDestination.all(customShape: nil, bundle: spanish)
                .first { $0.id == "instagram-story" })
        #expect(story.name == "Historia")
        #expect(story.spokenDetail.contains(" por "))
    }
}
