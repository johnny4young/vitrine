import CoreGraphics
import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Size wall")
struct SizeWallTests {
    private let english = Self.bundle("en")
    private let spanish = Self.bundle("es")

    private static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
            ?? .main
    }

    private static let sizes = ExportPreset.all.compactMap(\.sizing.fixedSize)

    @Test func everyTileSharesOneScaleAndKeepsItsShape() throws {
        let layout = SizeWallLayout.make(sizes: Self.sizes, in: CGSize(width: 660, height: 520))
        #expect(layout.slots.count == Self.sizes.count)
        #expect(layout.scale > 0)
        for (size, slot) in zip(Self.sizes, layout.slots) {
            #expect(abs(slot.tile.width - size.width * layout.scale) < 0.001)
            #expect(abs(slot.tile.height - size.height * layout.scale) < 0.001)
        }
    }

    @Test func tilesStandOnTheirRailInsideTheBounds() {
        let metrics = SizeWallLayout.Metrics()
        let bounds = CGSize(width: 660, height: 520)
        let layout = SizeWallLayout.make(sizes: Self.sizes, in: bounds, metrics: metrics)
        #expect(layout.rails.count == 2)
        for slot in layout.slots {
            #expect(abs(slot.tile.maxY - layout.rails[slot.row]) < 0.001)
            #expect(slot.tile.minX >= 0)
            #expect(slot.tile.minX + slot.width <= bounds.width + 0.001)
            #expect(slot.width >= metrics.minimumSlotWidth)
            #expect(slot.tile.minY >= 0)
        }
        #expect((layout.rails.last ?? .infinity) + metrics.labelHeight <= bounds.height + 0.001)
    }

    @Test func sizesKeepTheirOrderAcrossTheRails() {
        let layout = SizeWallLayout.make(sizes: Self.sizes, in: CGSize(width: 660, height: 520))
        let rows = layout.slots.map(\.row)
        #expect(rows == rows.sorted())
        for (previous, next) in zip(layout.slots, layout.slots.dropFirst())
        where previous.row == next.row {
            #expect(previous.tile.minX < next.tile.minX)
        }
    }

    @Test func picksTheSplitThatHangsTheSizesLargest() {
        // One row: 4280 s ≤ 400. [wide, wide] over [tall]: 3200 s ≤ 400.
        // [wide] over [wide, tall]: 2680 s ≤ 400, the largest, with (900 + 1920) s ≤ 900.
        let sizes = [
            CGSize(width: 1600, height: 900), CGSize(width: 1600, height: 900),
            CGSize(width: 1080, height: 1920),
        ]
        let bounds = CGSize(width: 400, height: 900)
        let metrics = SizeWallLayout.Metrics(minimumSlotWidth: 0, labelHeight: 0, gap: 0, rowGap: 0)
        let layout = SizeWallLayout.make(sizes: sizes, in: bounds, metrics: metrics)
        #expect(layout.slots.map(\.row) == [0, 1, 1])
        #expect(abs(layout.scale - 400 / 2680) < 0.0001)
    }

    @Test func aNarrowWallLetsLabelsTruncateRatherThanDropTheTiles() {
        let layout = SizeWallLayout.make(sizes: Self.sizes, in: CGSize(width: 300, height: 400))
        #expect(layout.slots.count == Self.sizes.count)
        #expect(layout.scale > 0)
    }

    @Test func nothingToHangLaysOutNothing() {
        #expect(SizeWallLayout.make(sizes: [], in: CGSize(width: 600, height: 400)) == .empty)
        #expect(SizeWallLayout.make(sizes: Self.sizes, in: .zero) == .empty)
    }

    @Test func totalsReadAsANumeralAndAWord() {
        #expect(MultiSizeExportText.files(6, bundle: english) == ("6", "files"))
        #expect(MultiSizeExportText.files(1, bundle: english) == ("1", "file"))
        #expect(MultiSizeExportText.files(6, bundle: spanish) == ("6", "archivos"))
        #expect(MultiSizeExportText.exportTitle(6, bundle: english) == "Export 6 sizes")
        #expect(MultiSizeExportText.exportTitle(1, bundle: english) == "Export 1 size")
        #expect(MultiSizeExportText.exportTitle(2, bundle: spanish) == "Exportar 2 tamaños")
    }

    @Test func outputShowsTheFormatAloneUntilEverySizeIsMeasured() {
        #expect(
            MultiSizeExportText.output(format: .png, bytes: nil, bundle: english).shown == "PNG 1×")
        let measured = MultiSizeExportText.output(format: .png, bytes: 1_300_000, bundle: english)
        #expect(measured.shown.hasPrefix("~"))
        #expect(measured.shown.hasSuffix(" · PNG 1×"))
        #expect(measured.spoken.hasPrefix("about "))
        #expect(
            MultiSizeExportText.output(format: .pdf, bytes: nil, bundle: english).shown == "PDF")
    }

    @Test func namesShowTheFirstFileAndMarkTheRest() {
        let first = ExportManager.presetFilename(.twitter, format: .heic)
        #expect(first == "vitrine-twitter.heic")
        #expect(MultiSizeExportText.filename(first: first, count: 2) == "vitrine-twitter.heic …")
        #expect(MultiSizeExportText.filename(first: first, count: 1) == "vitrine-twitter.heic")
        #expect(MultiSizeExportText.filename(first: nil, count: 0) == nil)
    }
}
