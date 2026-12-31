import AppIntents
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

private struct AutomationProProvider: EntitlementProvider {
    var cachedIsPro: Bool { true }
    func currentIsPro() async -> Bool { true }
}

@MainActor
private func makeAutomationEnvironment(isPro: Bool) throws -> AppEnvironment {
    let defaults = testDefaults()
    let entitlements: Entitlements
    if isPro {
        entitlements = Entitlements(provider: AutomationProProvider())
    } else {
        entitlements = Entitlements(provider: FreeProvider())
    }
    return AppEnvironment(defaults: defaults, entitlements: entitlements)
}

/// Shortcuts, Services, and App Intents.
///
/// The automation surfaces share one pure core (`SnapshotRenderRequest` →
/// `SnapshotConfig`) and one render shell (`SnapshotRenderService`) that wraps the
/// unchanged `ExportManager` path, mirroring how the CLI is built. These
/// tests cover the unit-testable halves directly — request resolution, the picker
/// enum mappings, the render shell, and the Services registration contract — without
/// needing the live App Intents / Services runtime:
///
/// - **Request resolution** proves a Shortcut's parameters compose into exactly the
///   `SnapshotConfig` the app would render, applying the same precedence and never
///   touching the user's code.
/// - **Picker enums** prove every case maps to a real model and that the literal
///   display titles cannot drift from the in-app catalog.
/// - **Render shell** proves automation produces real image bytes through the shared
///   pipeline and rejects empty input with a clear error.
/// - **Services contract** proves the declared send/return types and the pinned
///   provider selector line up with the Info.plist `NSServices` declaration.
///
/// `@MainActor` where a test touches the render path or main-actor model catalogs
/// (every render test in the project is); the test host is the app bundle, so the
/// bundled fonts are already registered.

// MARK: - Request resolution (the pure config core)

@MainActor
@Suite("SnapshotRenderRequest resolution")
struct SnapshotRenderRequestTests {
    @Test func defaultsMatchTheAppConfiguration() {
        // A bare request (just code) renders what the editor would with untouched
        // settings: the factory base style, the default scale, no fixed size.
        let request = SnapshotRenderRequest(code: "let x = 1")
        let config = request.makeConfig()

        #expect(config.code == "let x = 1")
        #expect(request.effectiveScale == CGFloat(SettingsDefaults.exportScale))
        #expect(request.fixedSize == nil)
        #expect(request.format == .png)
        #expect(request.profile == .sRGB)
        // The non-code fields come straight from the base style.
        #expect(config.theme == SnapshotConfig().theme)
        #expect(config.background == SnapshotConfig().background)
    }

    @Test func emptyOrWhitespaceCodeIsNotRenderable() {
        #expect(!SnapshotRenderRequest(code: "").hasRenderableCode)
        #expect(!SnapshotRenderRequest(code: "   \n\t ").hasRenderableCode)
        #expect(SnapshotRenderRequest(code: "x").hasRenderableCode)
    }

    @Test func languageIsDetectedWhenNotGiven() {
        // No explicit language → the same interpreter quick capture uses. A clear
        // Swift signal must resolve to Swift, not plain text.
        let request = SnapshotRenderRequest(
            code: "import SwiftUI\nstruct V: View { var body: some View { Text(\"hi\") } }")
        #expect(request.resolvedLanguage == .swift)
        #expect(request.makeConfig().language == .swift)
    }

    @Test func aFencedSnippetRendersItsBodyNotTheFence() {
        let request = SnapshotRenderRequest(code: "```swift\nlet x = 1\n```")
        #expect(request.makeConfig().code == "let x = 1")
        #expect(request.makeConfig().language == .swift)
        let verbatim = SnapshotRenderRequest(code: "```swift\nlet x = 1\n```", language: .markdown)
        #expect(verbatim.makeConfig().code.hasPrefix("```"))
    }

    @Test func explicitLanguageOverridesDetection() {
        // An explicit language wins over what detection would have guessed.
        let request = SnapshotRenderRequest(code: "SELECT * FROM t", language: .python)
        #expect(request.resolvedLanguage == .python)
        #expect(request.makeConfig().language == .python)
    }

    @Test func themeOverrideResolvesThroughTheCatalog() {
        let request = SnapshotRenderRequest(code: "x", themeID: "dracula")
        #expect(request.makeConfig().theme == .dracula)
    }

    @Test func customThemeResolutionIsExplicit() throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        let custom = environment.customThemes.addTheme(
            named: "Automation", palette: ThemeTestFixtures.samplePalette())
        let request = SnapshotRenderRequest(code: "x", themeID: custom.id)

        #expect(request.makeConfig().theme == .oneDark)
        #expect(
            request.makeConfig(themeResolver: environment.customThemes.theme(withID:)).theme
                == custom)
    }

    @Test func unknownThemeFallsBackToOneDark() {
        // A bad id degrades to One Dark rather than producing a broken render
        // (mirrors the catalog lookup the GUI uses).
        let request = SnapshotRenderRequest(code: "x", themeID: "no-such-theme")
        #expect(request.makeConfig().theme == .oneDark)
    }

    @Test func presetReframesPresentationButNeverTheCode() {
        var base = SnapshotConfig()
        base.code = "secret"
        base.language = .ruby
        let request = SnapshotRenderRequest(
            code: "let answer = 42", language: .swift, presetID: "opengraph", baseStyle: base)
        let config = request.makeConfig()

        // The code/language come from the request, never the base or the preset.
        #expect(config.code == "let answer = 42")
        #expect(config.language == .swift)
        // The preset's presentation guidance is applied.
        #expect(config.background == .gradient(.aurora))
        #expect(config.padding == SettingsDefaults.clampPadding(ExportPreset.openGraph.padding))
        // And it pins the OpenGraph size and 1× scale.
        #expect(request.fixedSize == CGSize(width: 1200, height: 630))
        #expect(request.effectiveScale == 1)
    }

    @Test func transparentBackgroundWinsOverAPresetBackground() {
        // `--transparent`-style override is the last word on the background, even
        // when a preset declares one.
        let request = SnapshotRenderRequest(
            code: "x", presetID: "opengraph", transparent: true)
        #expect(request.makeConfig().background == .transparent)
    }

    @Test func explicitScaleOverridesPresetAndDefault() {
        // Precedence: explicit scale wins over the preset's recommended scale.
        let request = SnapshotRenderRequest(code: "x", presetID: "opengraph", scale: 3)
        #expect(request.effectiveScale == 3)
        // The fixed size is still pinned by the preset.
        #expect(request.fixedSize == CGSize(width: 1200, height: 630))
    }

    @Test func scaleIsClampedIntoTheSupportedRange() {
        // A wild value can never reach the renderer.
        #expect(SnapshotRenderRequest(code: "x", scale: 99).effectiveScale == 3)
        #expect(SnapshotRenderRequest(code: "x", scale: 0).effectiveScale == 2)
    }

    @Test func baseStyleIsHonoredWhenNoOverrideGiven() {
        // The live style flows through: a request that overrides nothing keeps the
        // base style's theme/background/font.
        var base = SnapshotConfig()
        base.theme = .nord
        base.fontName = "Fira Code"
        base.background = .solid(RGBAColor(.black))
        let config = SnapshotRenderRequest(code: "x", baseStyle: base).makeConfig()
        #expect(config.theme == .nord)
        #expect(config.fontName == "Fira Code")
        #expect(config.background == .solid(RGBAColor(.black)))
    }
}

// MARK: - Picker enums (no drift from the model catalogs)

@MainActor
@Suite("Snapshot intent picker enums")
struct SnapshotIntentEnumTests {
    @Test func languageEnumSentinelMeansAutomatic() {
        #expect(SnapshotLanguageAppEnum.automatic.language == nil)
        #expect(SnapshotLanguageAppEnum.swift.language == .swift)
    }

    @Test func everyNonAutomaticLanguageCaseMapsToARealLanguage() {
        // The picker must never offer a language the renderer cannot honor.
        for value in SnapshotLanguageAppEnum.allCases where value != .automatic {
            #expect(value.language != nil, "\(value) does not map to a Language")
        }
    }

    @Test func languageEnumCoversEveryAdvertisedLanguage() {
        // Every `Language` the app advertises is offered as a picker case, so a
        // Shortcut can pick any language the editor can.
        let mapped = Set(
            SnapshotLanguageAppEnum.allCases.compactMap { $0.language })
        #expect(mapped == Set(Language.allCases))
    }

    @Test func languageTitlesMatchTheInAppDisplayNames() {
        // The literal picker titles must not drift from `Language.displayName`.
        let titles = SnapshotLanguageAppEnum.caseDisplayRepresentations
        for value in SnapshotLanguageAppEnum.allCases {
            guard let language = value.language else { continue }
            let title = titles[value]?.title
            #expect(
                title == LocalizedStringResource(stringLiteral: language.displayName),
                "\(value) title drifted from Language.displayName")
        }
    }

    @Test func themeEnumSentinelMeansDefault() {
        #expect(SnapshotThemeAppEnum.default.themeID == nil)
        #expect(SnapshotThemeAppEnum.dracula.themeID == "dracula")
    }

    @Test func everyNonDefaultThemeCaseIsABuiltIn() {
        // The picker only offers stable, shareable built-in theme ids.
        for value in SnapshotThemeAppEnum.allCases where value != .default {
            let id = value.themeID ?? ""
            #expect(Theme.builtInIDs.contains(id), "\(value) is not a built-in theme id")
        }
    }

    @Test func themeEnumCoversEveryBuiltInTheme() {
        let mapped = Set(SnapshotThemeAppEnum.allCases.compactMap { $0.themeID })
        #expect(mapped == Theme.builtInIDs)
    }

    @Test func themeTitlesMatchTheCatalogDisplayNames() {
        let titles = SnapshotThemeAppEnum.caseDisplayRepresentations
        for value in SnapshotThemeAppEnum.allCases {
            guard let id = value.themeID else { continue }
            let theme = Theme.theme(withID: id)
            #expect(
                titles[value]?.title == LocalizedStringResource(stringLiteral: theme.displayName),
                "\(value) title drifted from the theme catalog")
        }
    }

    @Test func presetEnumSentinelMeansNone() {
        #expect(SnapshotPresetAppEnum.none.presetID == nil)
        #expect(SnapshotPresetAppEnum.openGraph.presetID == "opengraph")
    }

    @Test func everyNonNonePresetCaseResolves() {
        for value in SnapshotPresetAppEnum.allCases where value != .none {
            #expect(
                ExportPreset.preset(withID: value.presetID) != nil,
                "\(value) does not map to an ExportPreset")
        }
    }

    @Test func presetEnumCoversEveryDestinationPreset() {
        let mapped = Set(SnapshotPresetAppEnum.allCases.compactMap { $0.presetID })
        #expect(mapped == Set(ExportPreset.all.map(\.id)))
    }

    @Test func presetTitlesMatchTheCatalogDisplayNames() {
        let titles = SnapshotPresetAppEnum.caseDisplayRepresentations
        for value in SnapshotPresetAppEnum.allCases {
            guard let preset = ExportPreset.preset(withID: value.presetID) else { continue }
            #expect(
                titles[value]?.title == LocalizedStringResource(stringLiteral: preset.displayName),
                "\(value) title drifted from the preset catalog")
        }
    }

    @Test func formatEnumMapsToExportFormat() {
        #expect(SnapshotFormatAppEnum.png.format == .png)
        #expect(SnapshotFormatAppEnum.pdf.format == .pdf)
    }
}

// MARK: - Render shell (the shared automation render path)

@MainActor
@Suite("SnapshotRenderService")
struct SnapshotRenderServiceTests {
    @Test func rendersRealPNGBytes() throws {
        let request = SnapshotRenderRequest(code: "let x = 1", language: .swift)
        let data = try SnapshotRenderService.renderData(request)
        // A PNG file starts with the 8-byte signature.
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    }

    @Test func forwardsTheThemeResolverToRequestResolution() throws {
        var resolvedIDs: [String] = []
        let request = SnapshotRenderRequest(code: "let x = 1", themeID: "custom.example")

        let data = try SnapshotRenderService.renderData(
            request,
            themeResolver: { id in
                resolvedIDs.append(id)
                return .dracula
            })

        #expect(resolvedIDs == ["custom.example"])
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    }

    @Test func rendersRealPDFBytes() throws {
        let request = SnapshotRenderRequest(code: "let x = 1", language: .swift, format: .pdf)
        let data = try SnapshotRenderService.renderData(request)
        #expect(data.starts(with: Array("%PDF-".utf8)))
    }

    @Test func emptyCodeThrowsAClearError() {
        let request = SnapshotRenderRequest(code: "   ")
        #expect(throws: SnapshotRenderService.RenderError.emptyCode) {
            try SnapshotRenderService.renderData(request)
        }
        #expect(throws: SnapshotRenderService.RenderError.emptyCode) {
            try SnapshotRenderService.renderCGImage(request)
        }
    }

    @Test func sharedRenderFailuresKeepActionableAutomationCategories() {
        #expect(
            SnapshotRenderService.RenderError.renderFailure(
                .tooLarge(.arithmeticOverflow)) == .tooLarge)
        #expect(
            SnapshotRenderService.RenderError.renderFailure(.allocationFailed)
                == .allocationFailed)
        #expect(
            SnapshotRenderService.RenderError.renderFailure(.encodingFailed)
                == .encodingFailed)
        #expect(
            SnapshotRenderService.RenderError.renderFailure(.cancelled)
                == .cancelled)
        #expect(SnapshotRenderService.RenderError.tooLarge.description.contains("Reduce"))
    }

    @Test func renderCGImageProducesANonEmptyRaster() throws {
        let request = SnapshotRenderRequest(code: "print(1)", language: .python)
        let image = try SnapshotRenderService.renderCGImage(request)
        #expect(image.width > 0 && image.height > 0)
    }

    @Test func openGraphPresetRendersExactPinnedPixels() throws {
        // The automation path honors a fixed-size preset exactly like the GUI/CLI.
        let request = SnapshotRenderRequest(code: "let x = 1", presetID: "opengraph")
        let data = try SnapshotRenderService.renderData(request)
        let image = try #require(NSImage(data: data))
        let rep = try #require(image.representations.first)
        #expect(rep.pixelsWide == 1200)
        #expect(rep.pixelsHigh == 630)
    }

    @Test func automationRenderGoesThroughTheSameExportManagerPipeline() throws {
        // The shell adds only request resolution + an empty-code guard around the
        // unchanged `ExportManager` path, so a render through the service must match a
        // direct `ExportManager` render of the same config — the "same pipeline
        // as the app" guarantee.
        //
        // Equality is asserted on the *decoded image dimensions*, not raw PNG bytes:
        // `ImageRenderer` text rasterization is not guaranteed byte-stable across two
        // separate renders on every OS/Xcode, so two encodings of the same canvas can
        // differ by a few bytes. The dimensions are deterministic and prove both paths
        // laid out and rendered the identical canvas; the byte-identity guarantee is
        // covered separately by the CLI suite where it is recorded on the pinned image.
        let request = SnapshotRenderRequest(
            code: "let answer = 42", language: .swift, themeID: "dracula")
        let viaService = try SnapshotRenderService.renderData(request)
        let serviceImage = try #require(decodeCGImage(viaService))

        let config = request.makeConfig()
        let direct = try #require(
            ExportManager.renderCGImage(
                config, scale: request.effectiveScale, fixedSize: request.fixedSize,
                profile: request.profile))

        #expect(serviceImage.width == direct.width)
        #expect(serviceImage.height == direct.height)
    }

    @Test func renderCodeImageIntentPreflightBlocksRedactsAndAllowsExplicitOverride() throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        let awsKey = "AKIA" + "IOSFODNN7EXAMPLE"
        let snippet = "let key = \"\(awsKey)\""

        func makeIntent(
            code: String = snippet,
            redactSecrets: Bool = false,
            allowSensitiveExport: Bool = false
        ) -> RenderCodeImageIntent {
            let intent = RenderCodeImageIntent()
            intent.code = code
            intent.language = .swift
            intent.theme = .default
            intent.destination = .none
            intent.format = .png
            intent.transparentBackground = false
            intent.resolution = 1
            intent.redactSecrets = redactSecrets
            intent.allowSensitiveExport = allowSensitiveExport
            return intent
        }

        // Default: refuses to export unredacted secrets and never echoes the raw secret.
        do {
            _ = try makeIntent().execute(in: environment)
            Issue.record("Expected IntentRenderError when code contains an unredacted secret")
        } catch let error as IntentRenderError {
            #expect(error.message.contains(String(localized: "Line \(1)")))
            #expect(error.message.contains(ExportPreflightPrompt.kindName("aws-access-key")))
            #expect(!error.message.contains(awsKey))
        }

        // Personal data is also gated by default (use a non-RFC-2606 domain so it is not exempt).
        do {
            _ = try makeIntent(code: "let email = \"alice@company.dev\"").execute(in: environment)
            Issue.record("Expected IntentRenderError when code contains personal data")
        } catch let error as IntentRenderError {
            #expect(error.message.contains(String(localized: "Line \(1)")))
            #expect(!error.message.contains("alice@company.dev"))
        }

        // Redact Secrets covers the flagged row so preflight passes and renders a PNG.
        let redactedFile = try makeIntent(redactSecrets: true).execute(in: environment)
        #expect(!redactedFile.data.isEmpty)
        let redactedImage = try #require(decodeCGImage(redactedFile.data))
        #expect(redactedImage.width > 0 && redactedImage.height > 0)

        // Allow Sensitive Export lets the caller opt in explicitly without redacting.
        let overrideFile = try makeIntent(allowSensitiveExport: true).execute(in: environment)
        #expect(!overrideFile.data.isEmpty)
        #expect(overrideFile.data != redactedFile.data)

        // Non-redactable metadata findings still block even with redactSecrets unless overridden,
        // and mixed code + header findings say both switches are needed.
        environment.appSettings.config.windowTitle = "Key \(awsKey)"
        do {
            _ = try makeIntent(code: snippet, redactSecrets: false).execute(in: environment)
            Issue.record("Expected IntentRenderError for mixed code and header secrets")
        } catch let error as IntentRenderError {
            #expect(error.message.contains(String(localized: "Header")))
            #expect(
                error.message.contains(
                    String(
                        localized:
                            "Enable Redact Secrets to cover flagged lines, and Allow Sensitive Export to render the rest."
                    )))
            #expect(!error.message.contains(awsKey))
        }

        do {
            _ = try makeIntent(code: "let safe = 1", redactSecrets: true).execute(in: environment)
            Issue.record("Expected IntentRenderError for unredactable secret in window title")
        } catch let error as IntentRenderError {
            #expect(error.message.contains(String(localized: "Header")))
            #expect(!error.message.contains(awsKey))
        }

        let labelOverride = try makeIntent(
            code: "let safe = 1", redactSecrets: true, allowSensitiveExport: true
        ).execute(in: environment)
        #expect(!labelOverride.data.isEmpty)

        // Many non-consecutive findings are bounded with a "+N more" suffix rather than an unbounded alert.
        environment.appSettings.config.windowTitle = ""
        let manyEmails = (1...8).map { "let e\($0) = \"user\($0)@company.dev\"" }
            .joined(separator: "\n\n")
        do {
            _ = try makeIntent(code: manyEmails).execute(in: environment)
            Issue.record("Expected IntentRenderError for many personal-data findings")
        } catch let error as IntentRenderError {
            #expect(error.message.contains(String(format: String(localized: "+%lld more"), 3)))
            #expect(!error.message.contains("user1@company.dev"))
        }
    }

    /// The open document's image, marks and alternative text belong to other content.
    @Test func renderCodeImageIntentIgnoresTheOpenDocumentsContent() throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        let intent = RenderCodeImageIntent()
        intent.language = .swift
        intent.theme = .default
        intent.destination = .none
        intent.format = .png
        intent.transparentBackground = false
        intent.resolution = 1
        intent.redactSecrets = false
        intent.allowSensitiveExport = false

        environment.appSettings.config.altText = try SnapshotAltText.normalized(
            "Mail alice@company.dev")
        intent.code = "let safe = 1"
        #expect(try !intent.execute(in: environment).data.isEmpty)

        environment.appSettings.config.foregroundImage = ImageReference(fileName: "open.png")
        intent.code = "let key = \"\("AKIA" + "IOSFODNN7EXAMPLE")\""
        #expect(throws: IntentRenderError.self) { try intent.execute(in: environment) }
    }

    @Test func snapshotRenderRequestRedactionIgnoresTheBaseStylesRedactions() {
        var base = SnapshotConfig()
        base.redactedLineRanges = [1...1]
        let marker = "PRIVATE KEY-----"
        let key = "-----BEGIN \(marker)\nc2VjcmV0\n-----END \(marker)"
        let config = SnapshotRenderRequest(
            code: key, language: .plaintext, redactSecrets: true, baseStyle: base
        ).makeConfig()
        #expect(config.redactedLineRanges == [1...3])

        // A banner hidden by hand, as `--redact-lines 1` does, must not hide the key body.
        base.code = key
        base.redactSecretRows()
        #expect(base.redactedLineRanges == [1...3])
    }

    @Test func snapshotRenderRequestRedactSecretsCoversSecretRowsOnlyWhenEnabled() {
        let awsKey = "AKIA" + "IOSFODNN7EXAMPLE"
        let code = "let safe = 1\nlet key = \"\(awsKey)\""

        let unredacted = SnapshotRenderRequest(code: code, language: .swift).makeConfig()
        #expect(unredacted.redactedLineRanges.isEmpty)

        let redacted = SnapshotRenderRequest(
            code: code, language: .swift, redactSecrets: true
        ).makeConfig()
        #expect(redacted.redactedLineRanges == [2...2])
    }

    @Test func renderCodeImageIntentRefreshesEntitlementBeforeCheckingAutomation() async throws {
        struct FlippingEntitlementProvider: EntitlementProvider {
            let cachedIsPro: Bool
            let liveIsPro: Bool
            func currentIsPro() async -> Bool { liveIsPro }
        }

        let unlockingEnvironment = AppEnvironment(
            defaults: InMemoryUserDefaults(),
            entitlements: Entitlements(
                provider: FlippingEntitlementProvider(cachedIsPro: false, liveIsPro: true)))
        let intent = RenderCodeImageIntent()
        intent.code = "let ok = 1"
        intent.language = .swift
        intent.theme = .default
        intent.destination = .none
        intent.format = .png
        intent.transparentBackground = false
        intent.resolution = 1
        intent.redactSecrets = false
        intent.allowSensitiveExport = false

        let file = try await intent.perform(in: unlockingEnvironment)
        #expect(!file.data.isEmpty)

        let revokingEnvironment = AppEnvironment(
            defaults: InMemoryUserDefaults(),
            entitlements: Entitlements(
                provider: FlippingEntitlementProvider(cachedIsPro: true, liveIsPro: false)))
        await #expect(throws: IntentRenderError.self) {
            _ = try await intent.perform(in: revokingEnvironment)
        }
    }

    /// Decodes PNG `data` back into a `CGImage` so a render's pixel dimensions can be
    /// asserted independently of its exact byte encoding.
    private func decodeCGImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

// MARK: - Services registration contract (matches the Info.plist NSServices)

@MainActor
@Suite("Automation composition root")
struct AutomationCompositionTests {
    @Test func servicesProviderRetainsTheProvidedEnvironment() throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        environment.brandKit.isEnabled = true
        environment.brandKit.brandKit = BrandKit(handle: "@automation")
        environment.appSettings.config.theme = .dracula
        let provider = CodeImageService(environment: environment)
        let request = provider.makeRenderRequest(for: "let answer = 42")

        #expect(provider.environment === environment)
        #expect(request.baseStyle.watermark?.text == "@automation")
        #expect(request.baseStyle.theme == .dracula)
    }

    @Test func systemIntentAdaptersBindThroughOneAppEnvironment() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relativePath in [
            "Vitrine/AppIntents/RenderCodeImageIntent.swift",
            "Vitrine/AppIntents/OpenCodeInEditorIntent.swift",
        ] {
            let source = try String(
                contentsOf: repositoryRoot.appendingPathComponent(relativePath),
                encoding: .utf8)
            #expect(
                source.components(separatedBy: "AppEnvironment.shared").count == 2,
                "\(relativePath) must bind to the app-wide graph exactly once")
            for forbiddenStore in [
                "AppSettings.shared",
                "Entitlements.shared",
                "BrandKitStore.shared",
                "CustomThemeStore.shared",
            ] {
                #expect(!source.contains(forbiddenStore))
            }
        }
    }

    @Test func renderCoreDoesNotReadTheGlobalThemeStore() throws {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relativePath in [
            "VitrineRendering/Models/SnapshotConfig.swift",
            "Vitrine/AppIntents/SnapshotRenderRequest.swift",
            "Vitrine/AppIntents/SnapshotRenderService.swift",
        ] {
            let source = try String(
                contentsOf: repositoryRoot.appendingPathComponent(relativePath),
                encoding: .utf8)
            #expect(
                !source.contains("CustomThemeStore.shared"),
                "\(relativePath) must receive theme resolution explicitly")
        }
    }
}

@MainActor
@Suite("Services registration")
struct ServiceRegistrationTests {
    @Test func launchRegistersTheProviderWithTheLiveEnvironment() throws {
        let provider = try #require(NSApp.servicesProvider as? CodeImageService)
        #expect(provider.environment === AppEnvironment.shared)
    }

    @Test func acceptsPlainTextAndReturnsImageTypes() {
        // The service takes a text selection and returns an image, matching the
        // NSSendTypes/NSReturnTypes declared in the Info.plist.
        #expect(ServiceRegistration.sendTypes.contains(.string))
        #expect(ServiceRegistration.returnTypes.contains(.png))
    }

    @Test func providerRespondsToThePinnedSelector() {
        // The Info.plist NSMessage is `renderCodeImage`, so AppKit invokes
        // `renderCodeImage:userData:error:`; the provider must expose exactly that
        // selector regardless of the Swift argument label.
        let selector = NSSelectorFromString("renderCodeImage:userData:error:")
        #expect(CodeImageService(environment: .shared).responds(to: selector))
    }

    @Test func emptySelectionIsRejectedWithAMessageAndWritesNoImage() throws {
        // With no text on the pasteboard, the service fails with a user-facing
        // message and leaves no image behind — it never renders a blank picture.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("VitrineServiceTest-empty"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()

        let outcome = CodeImageService(environment: try makeAutomationEnvironment(isPro: true))
            .process(pasteboard: pasteboard)

        guard case .failed(let message) = outcome else {
            Issue.record("expected a failure outcome for an empty selection")
            return
        }
        #expect(!message.isEmpty)
        #expect(pasteboard.data(forType: .png) == nil)
    }

    @Test func selectedTextIsRenderedOntoThePasteboardAsAnImage() throws {
        // The happy path: text on the pasteboard is replaced by a rendered PNG the
        // host app can paste, and the outcome reports success.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("VitrineServiceTest-render"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("let greeting = \"hello\"", forType: .string)

        let outcome = CodeImageService(environment: try makeAutomationEnvironment(isPro: true))
            .process(pasteboard: pasteboard)

        #expect(outcome == .rendered)
        // An image representation is now on the pasteboard.
        #expect(pasteboard.data(forType: .png) != nil)
    }

    @Test func servicesMenuIsGatedByProAndNeverRendersWhenLocked() throws {
        // Without PRO the Services menu reports the requirement and writes no
        // image — automation never bypasses the gate.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("VitrineServiceTest-locked"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("let greeting = \"hello\"", forType: .string)

        let outcome = CodeImageService(environment: try makeAutomationEnvironment(isPro: false))
            .process(pasteboard: pasteboard)

        guard case .failed(let message) = outcome else {
            Issue.record("expected a PRO-locked failure outcome")
            return
        }
        #expect(!message.isEmpty)
        #expect(pasteboard.data(forType: .png) == nil)
    }

    @Test(arguments: [false, true])
    func servicesRespectClipboardConfidentiality(_ concealed: Bool) throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        environment.appSettings.outputBehavior.concealClipboard = concealed
        let pasteboard = NSPasteboard(name: .init("VitrineServicePrivacy-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.setString("let synthetic = 42", forType: .string))

        #expect(
            CodeImageService(environment: environment).process(pasteboard: pasteboard) == .rendered)
        #expect(pasteboard.pasteboardItems?.count == 1)
        #expect(pasteboard.types?.contains(ClipboardWriter.concealedType) == concealed)
        let data = try #require(pasteboard.data(forType: .png))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil) != nil)
        #expect(NSImage(pasteboard: pasteboard) != nil)
        #expect(pasteboard.string(forType: .string) == nil)
    }

    @Test func servicesPreflightBlocksSensitiveSelectionWithoutWritingImage() throws {
        let secret = "gh" + "p_" + String(repeating: "S", count: 36)
        let pasteboard = NSPasteboard(name: .init("VitrineServicePreflight-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        #expect(pasteboard.setString("let token = \"\(secret)\"", forType: .string))

        let outcome = CodeImageService(environment: try makeAutomationEnvironment(isPro: true))
            .process(pasteboard: pasteboard)

        guard case .failed(let message) = outcome else {
            Issue.record("expected Services preflight to block sensitive selection")
            return
        }
        #expect(!message.isEmpty)
        #expect(!message.contains(secret))
        #expect(pasteboard.data(forType: .png) == nil)
    }
}

@MainActor
@Suite("Services output settings")
struct ServicesOutputSettingsTests {
    @Test func servicesRequestMatchesQuickCaptureOutput() throws {
        let environment = try makeAutomationEnvironment(isPro: true)
        let settings = environment.appSettings
        settings.export.scale = 3
        settings.export.colorProfile = .displayP3
        settings.selectPreset(.openGraph)

        let request = CodeImageService(environment: environment)
            .makeRenderRequest(for: "let answer = 42")
        let plan = QuickCapture.renderPlan(
            for: settings.config, settings: settings, destinationPreset: nil)

        #expect(request.effectiveScale == plan.scale)
        #expect(request.fixedSize == plan.fixedSize)
        #expect(request.fixedSize == ExportPreset.openGraph.sizing.fixedSize)
        #expect(request.profile == .displayP3)
    }
}
