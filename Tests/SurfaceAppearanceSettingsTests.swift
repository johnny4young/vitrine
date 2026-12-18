import AppKit
import SwiftUI
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@MainActor
@Suite("Surface appearance settings & contrast")
struct SurfaceAppearanceSettingsTests {
    @Test func defaultsToGlassWithoutWritingKey() {
        let defaults = testDefaults()
        let settings = AppSettings(defaults: defaults)

        #expect(settings.surfaceAppearance == .glass)
        #expect(defaults.object(forKey: SettingsCodec.Keys.surfaceAppearance) == nil)
    }

    @Test func toleratesCorruptOrWronglyTypedValues() {
        for bogus: Any in ["invalid", 42, true, Data([1, 2, 3])] {
            let defaults = testDefaults()
            defaults.set(bogus, forKey: SettingsCodec.Keys.surfaceAppearance)
            let settings = AppSettings(defaults: defaults)
            #expect(settings.surfaceAppearance == .glass)
            #expect(SettingsCodec.readSurfaceAppearance(from: defaults) == .glass)
        }
    }

    @Test func persistsAndReloadsSolidAndGlassModes() {
        let defaults = testDefaults()
        let first = AppSettings(defaults: defaults)

        first.surfaceAppearance = .solid
        #expect(defaults.string(forKey: SettingsCodec.Keys.surfaceAppearance) == "solid")
        #expect(AppSettings(defaults: defaults).surfaceAppearance == .solid)

        first.surfaceAppearance = .glass
        #expect(defaults.string(forKey: SettingsCodec.Keys.surfaceAppearance) == "glass")
        #expect(AppSettings(defaults: defaults).surfaceAppearance == .glass)
    }

    @Test func resetRestoresGlass() {
        let defaults = testDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.surfaceAppearance = .solid

        settings.resetToDefaults()

        #expect(settings.surfaceAppearance == .glass)
        #expect(SettingsCodec.Keys.all.contains(SettingsCodec.Keys.surfaceAppearance))
        #expect(AppSettings(defaults: defaults).surfaceAppearance == .glass)
    }

    @Test func diagnosticsSnapshotRecordsSurfaceAppearance() {
        let settings = AppSettings(defaults: testDefaults())
        #expect(
            settings.diagnosticsSnapshot.redactedLines().contains(
                DiagnosticsBundle.SettingLine(key: "surfaceAppearance", value: "glass")))

        settings.surfaceAppearance = .solid
        #expect(
            settings.diagnosticsSnapshot.redactedLines().contains(
                DiagnosticsBundle.SettingLine(key: "surfaceAppearance", value: "solid")))
    }

    @Test(arguments: [
        NSAppearance.Name.aqua, .darkAqua,
        .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
    ])
    func solidChromeRolesAreOpaqueAndMeetAAInLightAndDark(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        let texts: [(String, Color)] = [
            ("primary", VitrineTokens.Text.primary),
            ("secondary", VitrineTokens.Text.secondary),
            ("tertiary", VitrineTokens.Text.tertiary),
            ("systemText", VitrineTokens.Accent.systemText),
            ("destructiveText", VitrineTokens.Accent.destructiveText),
        ]

        appearance.performAsCurrentDrawingAppearance {
            for role in ChromeSurfaceRole.allCases {
                let roleName = String(describing: role)
                let bg = NSColor(role.solidColor).usingColorSpace(.sRGB)
                #expect(bg?.alphaComponent == 1, "\(roleName) must be opaque in \(name.rawValue)")

                for (textName, textColor) in texts {
                    let ratio = Brand.Contrast.ratio(textColor, on: role.solidColor)
                    #expect(
                        ratio >= Brand.Contrast.aaNormal,
                        "\(textName) on \(roleName) is \(ratio):1 in \(name.rawValue)")
                }

                let selectionRatio = Brand.Contrast.ratio(
                    VitrineTokens.Chrome.selectionInk, on: role.solidColor)
                #expect(
                    selectionRatio >= Brand.Contrast.aaLarge,
                    "selectionInk on \(roleName) is \(selectionRatio):1 in \(name.rawValue)")
            }

            // Solid inspector/toolbar panels and raised cards stay visually distinct from the stage.
            let stage = NSColor(VitrineTokens.Surface.stage).usingColorSpace(.sRGB)
            let panel = NSColor(ChromeSurfaceRole.panel.solidColor).usingColorSpace(.sRGB)
            let card = NSColor(ChromeSurfaceRole.raised.solidColor).usingColorSpace(.sRGB)
            #expect(panel != nil && stage != nil && panel != stage)
            #expect(card != nil && stage != nil && card != stage)
        }
    }

    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func solidChromeVariantsMeetAAAcrossHighContrastModes(
        scheme: ColorScheme, highContrast: Bool
    ) {
        let solidSurfaces: [(String, Brand.BrandColor)] = [
            ("panel", Brand.Palette.panel),
            ("stage", Brand.Palette.stage),
        ]
        for (surfaceName, surface) in solidSurfaces {
            let background = surface.resolved(scheme: scheme, highContrast: highContrast)
            for (tier, text) in [
                ("primary", Brand.Palette.textPrimary),
                ("secondary", Brand.Palette.textSecondary),
                ("tertiary", VitrineTokens.Text.tertiaryPalette),
            ] {
                let ratio = Brand.Contrast.ratio(
                    text.resolved(scheme: scheme, highContrast: highContrast), on: background)
                #expect(
                    ratio >= Brand.Contrast.aaNormal,
                    "\(tier) on \(surfaceName) is \(ratio):1 in \(scheme)/\(highContrast)")
            }
        }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func solidStageRendersFlatPixelsWhereasGlassStageRendersLitPixels(
        scheme: ColorScheme
    ) throws {
        func renderStage(appearance: SurfaceAppearance) throws -> NSBitmapImageRep {
            let view = StageLighting(
                geometry: PreviewCardGeometry(),
                stageSize: CGSize(width: 240, height: 180),
                tint: StageTint(leading: .indigo, trailing: .cyan),
                confirmation: CopyConfirmation()
            )
            .frame(width: 240, height: 180)
            .environment(\.colorScheme, scheme)
            .environment(\.surfaceAppearance, appearance)

            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            let cgImage = try #require(renderer.cgImage)
            return NSBitmapImageRep(cgImage: cgImage)
        }

        let solid = try renderStage(appearance: .solid)
        let glass = try renderStage(appearance: .glass)

        // Solid stage is uniform across top and corner; glass stage lights the top center
        // unless host accessibility overrides glass surfaces to solid.
        let solidTopCenter = try #require(solid.colorAt(x: 120, y: 12))
        let solidCorner = try #require(solid.colorAt(x: 8, y: 170))
        #expect(solidTopCenter == solidCorner)

        let hostForcesSolid =
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let glassTopCenter = try #require(glass.colorAt(x: 120, y: 12))
        let glassCorner = try #require(glass.colorAt(x: 8, y: 170))
        if hostForcesSolid {
            #expect(glassTopCenter == glassCorner)
        } else {
            #expect(glassTopCenter != glassCorner)
            #expect(
                try #require(solid.tiffRepresentation) != (try #require(glass.tiffRepresentation)))
        }
    }

    @Test func generalSettingsExposesSurfaceAppearancePicker() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let source = try String(
            contentsOf: root.appendingPathComponent("Vitrine/Settings/GeneralSettingsView.swift"),
            encoding: .utf8)
        for identifier in [
            "surface-appearance-picker", "surface-appearance-glass", "surface-appearance-solid",
        ] {
            #expect(source.contains("\"\(identifier)\""), "missing \(identifier)")
        }
    }

    private final class OffscreenPanel: NSPanel {
        override func orderFrontRegardless() {}
    }

    @Test func hudAndCopyPreviewControllersPassSurfaceAppearance() throws {
        var hudReads = 0
        let hudController = CaptureHUDController(
            postAnnouncement: { _ in },
            makePanel: { OffscreenPanel() },
            surfaceAppearance: {
                hudReads += 1
                return .solid
            })
        defer { hudController.dismiss() }
        hudController.present(Notifier.confirmation("Copied"), animate: false)
        let hudHosting = try #require(
            hudController.panel?.contentViewController as? NSHostingController<CaptureHUDView>)
        #expect(hudHosting.rootView.surfaceAppearance == .solid)
        #expect(hudReads == 1)

        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let image = try #require(rep.representation(using: .png, properties: [:]))

        let copyController = CopyPreviewController(
            postAnnouncement: { _ in },
            makePanel: { OffscreenPanel() },
            surfaceAppearance: { .solid })
        copyController.holdsUntilDismissed = true
        defer { copyController.dismiss() }
        copyController.present(CopyPreview.Item(png: image, reopen: {}))
        let hosting = try #require(
            copyController.panel?.contentViewController as? NSHostingController<CopyPreviewView>)
        #expect(hosting.rootView.surfaceAppearance == .solid)
    }
}
