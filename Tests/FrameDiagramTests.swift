import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Frame diagram")
struct FrameDiagramTests {
    private let size = FrameDiagramLayout.size

    private func layout(_ configure: (inout SnapshotConfig) -> Void) -> FrameDiagramLayout {
        var config = SnapshotConfig()
        configure(&config)
        return FrameDiagramLayout(insets: config.canvasInsets, cornerRadius: config.cornerRadius)
    }

    @Test func manualPaddingCentersTheCard() {
        let card = layout { $0.paddingMode = .manual }.card
        #expect(card.minX == size.width - card.maxX)
        #expect(card.minY == size.height - card.maxY)
    }

    @Test func balanceLiftsTheCardAndCountsTheShadow() {
        let manual = layout { $0.paddingMode = .manual }.card
        let balanced = layout { $0.paddingMode = .balanced }.card
        #expect(balanced.minY < size.height - balanced.maxY)
        #expect(balanced.minX > manual.minX)
    }

    @Test func morePaddingDrawsAWiderMargin() {
        let tight = layout { $0.padding = 16 }.card
        let roomy = layout { $0.padding = 48 }.card
        #expect(roomy.minX > tight.minX)
        #expect(tight.minX == FrameDiagramLayout.minimumInset)
    }

    @Test func theLargestMarginsLeaveTheCardVisible() {
        let card = layout {
            $0.padding = SettingsDefaults.paddingRange.upperBound
            $0.paddingMode = .balanced
            $0.shadowRadius = SettingsDefaults.shadowRadiusRange.upperBound
        }.card
        #expect(card.width >= size.width - 2 * FrameDiagramLayout.maximumInset.width)
        #expect(card.height >= size.height - 2 * FrameDiagramLayout.maximumInset.height)
    }

    @Test func cornerRadiusNeverExceedsHalfTheCard() {
        let drawn = layout {
            $0.padding = SettingsDefaults.paddingRange.upperBound
            $0.cornerRadius = SettingsDefaults.cornerRadiusRange.upperBound
        }
        #expect(drawn.cornerRadius <= min(drawn.card.width, drawn.card.height) / 2)
        #expect(layout { $0.cornerRadius = 16 }.cornerRadius == 16 * FrameDiagramLayout.scale)
    }

    @Test func canvasHeaderNamesOnlyBalancedPadding() {
        #expect(InspectorReadout.canvas(.balanced) == String(localized: "Balanced"))
        #expect(InspectorReadout.canvas(.manual) == nil)
    }

    @Test func turningTheShadowOffKeepsItsDepthAndTint() {
        var config = SnapshotConfig()
        config.shadowRadius = 12
        config.shadowMode = .adaptive
        config.shadowMode = .off
        #expect(!config.showShadow)
        #expect(config.shadowRadius == 12)
        #expect(config.adaptiveShadow)
        config.shadowMode = .soft
        #expect(config.showShadow && !config.adaptiveShadow)
        #expect(config.shadowRadius == 12)
    }

    @Test func aShownShadowWithoutDepthReadsAsOffAndComesBackAtTheDefault() {
        var config = SnapshotConfig()
        config.shadowRadius = 0
        #expect(config.shadowMode == .off)
        config.shadowMode = .soft
        #expect(config.shadowRadius == SnapshotConfig.defaultShadowRadius)
        #expect(config.shadowMode == .soft)
    }

    @Test func aZeroRadiusShadowDrawsNothing() {
        var config = SnapshotConfig()
        config.showShadow = true
        config.shadowRadius = 0
        #expect(config.cardShadow == .none)
        #expect(!config.drawsShadow)
        #expect(!StageRegion.drawn(by: config).contains(.shadow))
    }

    @Test func onlyWindowAndBrowserFramesDrawWindowDots() {
        var config = SnapshotConfig()
        config.showChrome = false
        #expect(!config.drawsWindowChrome)
        config.foregroundImage = ImageReference(fileName: "shot.png")
        for frame in ImageFrame.allCases {
            config.imageFrame = frame
            #expect(config.drawsWindowChrome == (frame == .macOSWindow || frame == .browser))
        }
    }
}
