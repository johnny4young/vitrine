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

    // Assembled at runtime so secret-shaped fixtures never trip push protection.
    private static let token = "let t = \"" + "gh" + "p_" + String(repeating: "x", count: 36) + "\""
    private static let email = "let to = \"ana" + "@" + "studio.dev\""

    /// Flagged rows are kept apart so each one is its own finding.
    private func scan(_ lines: String..., title: String = "") -> StageCaptionText.SecretScan {
        var config = SnapshotConfig()
        config.code = lines.joined(separator: "\nlet gap = 0\n")
        config.language = .swift
        config.windowTitle = title
        return .init(ExportPreflight(config, payload: .image))
    }

    @Test func checkLineReportsSecretsAndAltText() throws {
        let token = Self.token
        #expect(StageCaptionText.secrets(scan("let a = 1"), bundle: english) == "No secrets found")
        #expect(StageCaptionText.secrets(scan(token), bundle: english) == "1 possible secret")
        #expect(
            StageCaptionText.secrets(scan(token, token, token), bundle: spanish)
                == "3 posibles secretos")
        #expect(
            StageCaptionText.secrets(scan(token, Self.email), bundle: english)
                == "2 things look private")
        #expect(
            StageCaptionText.secrets(scan("let card = \"4242 4242 4242 4242\""), bundle: spanish)
                == "1 dato parece privado")
        #expect(StageCaptionText.altText(nil, bundle: english) == "alt text missing")
        let drafted = try SnapshotAltText.normalized("A Swift struct")
        #expect(StageCaptionText.altText(drafted, bundle: english) == "alt text drafted")
    }

    @Test func outputLabelsRoundTheSizeAndDropScaleForVectors() {
        let size = CGSize(width: 1200.4, height: 629.6)
        #expect(ExportOutputLabel.dimensions(size) == "1200 × 630")
        #expect(ExportOutputLabel.format(.png, scale: 2) == "PNG 2×")
        #expect(ExportOutputLabel.format(.pdf, scale: 2) == "PDF")
        // Spoken numbers take the locale's grouping, as VoiceOver reads them.
        let spoken = ExportOutputLabel.spokenDimensions(size, bundle: english)
        #expect(spoken.contains(" by ") && spoken.hasSuffix("630"))
    }

    @Test func secretsOpenTheSectionThatCanDealWithThem() {
        let secret = String(Self.token.dropFirst(9).dropLast())
        #expect(scan(Self.token, title: secret).target == .lines)
        #expect(scan("let a = 1", title: secret).target == .header)
        #expect(scan("let a = 1").count == 0)
    }

    @Test func canvasModeReachesOnlyPanes() {
        #expect(InspectorReveal.Target.pane(.theme).isReachable(isCanvasMode: true))
        for target: InspectorReveal.Target in [.header, .lines, .altText] {
            #expect(!target.isReachable(isCanvasMode: true))
            #expect(target.isReachable(isCanvasMode: false))
        }
    }

    @Test func captionPartsOpenTheirSections() {
        let model = StageRegionModel()
        model.open(.lines)
        #expect(model.reveal?.target == .lines)
        model.open(.altText)
        #expect(model.reveal == InspectorReveal(target: .altText, generation: 2))
        model.route(.background, usesImageContent: false)
        #expect(model.reveal == InspectorReveal(target: .pane(.background), generation: 3))
    }
}
