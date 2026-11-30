import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Stage caption")
struct StageCaptionTests {
    private let english = Self.bundle("en")
    private let spanish = Self.bundle("es")

    /// The compiled `.lproj` in the test host app; the main bundle if it is missing, so a
    /// Spanish expectation fails with a message instead of crashing.
    private static func bundle(_ language: String) -> Bundle {
        Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
            ?? .main
    }

    @Test func splitsAFileExtensionToDrawItQuieter() {
        #expect(
            StageCaptionText.split("ForecastClient.swift")
                == .init(name: "ForecastClient", fileExtension: ".swift"))
        #expect(StageCaptionText.split("README") == .init(name: "README", fileExtension: ""))
        #expect(StageCaptionText.split(".env") == .init(name: ".env", fileExtension: ""))
        #expect(
            StageCaptionText.split("Release v1.2 notes")
                == .init(name: "Release v1.2 notes", fileExtension: ""))
    }

    @Test func titleFollowsTheWatchedFileThenTheSourceThenTheCardTitle() {
        var config = SnapshotConfig()
        config.windowTitle = ""
        config.metadata.title = "Weather"
        #expect(StageCaptionText.title(for: config, watchedFile: nil).name == "Weather")
        config.windowTitle = "ContentView.swift"
        #expect(StageCaptionText.title(for: config, watchedFile: nil).name == "ContentView")
        config.metadata.filename = "Forecast.swift"
        #expect(StageCaptionText.title(for: config, watchedFile: nil).name == "Forecast")
        #expect(StageCaptionText.title(for: config, watchedFile: "Live.ts").name == "Live")
        #expect(StageCaptionText.title(for: config, watchedFile: "  ").name == "Forecast")
    }

    @Test func untitledWhenNothingNamesThePiece() {
        var config = SnapshotConfig()
        config.windowTitle = ""
        config.metadata = SnapshotMetadata()
        let title = StageCaptionText.title(for: config, watchedFile: nil)
        #expect(title.fileExtension.isEmpty)
        #expect(!title.name.isEmpty)
    }

    @Test func factsNameTheLanguageAndCountLines() {
        var config = SnapshotConfig()
        config.language = .swift
        config.code = "let a = 1\nlet b = 2\nlet c = 3"
        #expect(StageCaptionText.content(of: config, bundle: english) == "Swift, 3 lines")
        config.code = "let a = 1"
        #expect(StageCaptionText.content(of: config, bundle: english) == "Swift, 1 line")
        #expect(StageCaptionText.content(of: config, bundle: spanish) == "Swift, 1 línea")
    }

    @Test func backgroundsReadAsWords() {
        #expect(StageCaptionText.background(.gradient(.aurora), bundle: english) == "Aurora")
        #expect(StageCaptionText.background(.transparent, bundle: english) == "transparent")
        #expect(
            StageCaptionText.background(
                .solid(RGBAColor(red: 0, green: 0, blue: 0, opacity: 1)), bundle: spanish)
                == "un color sólido")
    }

    @Test func checkLineReportsSecretsAndAltText() throws {
        #expect(StageCaptionText.secrets(0, bundle: english) == "No secrets found")
        #expect(StageCaptionText.secrets(1, bundle: english) == "1 possible secret")
        #expect(StageCaptionText.secrets(3, bundle: spanish) == "3 posibles secretos")
        #expect(StageCaptionText.altText(nil, bundle: english) == "alt text missing")
        let drafted = try SnapshotAltText.normalized("A Swift struct")
        #expect(StageCaptionText.altText(drafted, bundle: english) == "alt text drafted")
    }

    @Test func outputLineCarriesSizeFormatAndScale() {
        let size = CGSize(width: 1200.4, height: 629.6)
        #expect(
            ExportOutputLabel.shown(size: size, format: .png, scale: 2) == "1200 × 630 · PNG 2×")
        #expect(ExportOutputLabel.shown(size: size, format: .pdf, scale: 2) == "1200 × 630 · PDF")
        // Spoken numbers take the locale's grouping, as VoiceOver reads them.
        let spoken = ExportOutputLabel.spoken(size: size, format: .png, scale: 2, bundle: english)
        #expect(spoken.contains(" by ") && spoken.hasSuffix("630, PNG 2×"))
    }

    @Test func secretsOpenTheSectionThatCanDealWithThem() {
        let row = ExportPreflight.Finding(location: .lines(3...3), kind: "AWS access key")
        let title = ExportPreflight.Finding(location: .label, kind: "AWS access key")
        #expect(StageCaptionText.SecretScan([row, title]).target == .lines)
        #expect(StageCaptionText.SecretScan([title]).target == .header)
        #expect(StageCaptionText.SecretScan([]).count == 0)
    }

    @Test func canvasModeReachesOnlyPanes() {
        #expect(InspectorReveal.Target.pane(.theme).isReachable(isCanvasMode: true))
        for target: InspectorReveal.Target in [.header, .lines, .output] {
            #expect(!target.isReachable(isCanvasMode: true))
            #expect(target.isReachable(isCanvasMode: false))
        }
    }

    @Test func captionPartsOpenTheirSections() {
        let model = StageRegionModel()
        model.open(.lines)
        #expect(model.reveal?.target == .lines)
        model.open(.output)
        #expect(model.reveal == InspectorReveal(target: .output, generation: 2))
        model.route(.background, usesImageContent: false)
        #expect(model.reveal == InspectorReveal(target: .pane(.background), generation: 3))
    }
}
