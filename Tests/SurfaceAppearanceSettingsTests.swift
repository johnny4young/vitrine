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

    /// Popovers, panes, bars and the dock share one solid fill; only sheets take the window's.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func solidPopoversAndPanesShareOneFill(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let fill = NSColor(VitrineTokens.Surface.solidChrome).usingColorSpace(.sRGB)
            for role in ChromeSurfaceRole.allCases where role != .sheet {
                #expect(NSColor(role.solidColor).usingColorSpace(.sRGB) == fill, "\(role)")
            }
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func solidChromeRolesAreOpaque(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            for role in ChromeSurfaceRole.allCases {
                let bg = NSColor(role.solidColor).usingColorSpace(.sRGB)
                #expect(bg?.alphaComponent == 1, "\(role) must be opaque in \(name.rawValue)")
            }

            // Chrome that sits on the stage stays visibly off it.
            for role in ChromeSurfaceRole.allCases where role != .sheet {
                let separation = Brand.Contrast.ratio(
                    role.solidColor, on: VitrineTokens.Surface.stage)
                #expect(
                    separation >= 1.1,
                    "\(role) is \(separation):1 off the stage in \(name.rawValue)")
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

        // Solid stage is uniform across top and corner; glass stage lights the top center.
        // ImageRenderer uses a fresh SwiftUI environment independent of host Reduce Transparency.
        let solidTopCenter = try #require(solid.colorAt(x: 120, y: 12))
        let solidCorner = try #require(solid.colorAt(x: 8, y: 170))
        #expect(solidTopCenter == solidCorner)

        let glassTopCenter = try #require(glass.colorAt(x: 120, y: 12))
        let glassCorner = try #require(glass.colorAt(x: 8, y: 170))
        #expect(glassTopCenter != glassCorner)
        #expect(
            try #require(solid.tiffRepresentation) != (try #require(glass.tiffRepresentation)))
    }

    private func pixel(_ view: some View, x: Int, y: Int) throws -> NSColor {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let rep = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        return try #require(rep.colorAt(x: x, y: y))
    }

    /// Popovers ignore `presentationBackground`, so the solid fill must sit on the content.
    @Test func solidPresentationSurfaceFillsItsContent() throws {
        func corner(_ appearance: SurfaceAppearance) throws -> NSColor {
            try pixel(
                Color.clear.frame(width: 20, height: 20)
                    .chromePresentationSurface(.popover)
                    .environment(\.surfaceAppearance, appearance),
                x: 2, y: 2)
        }
        #expect(try corner(.solid).alphaComponent == 1)
        #expect(try corner(.glass).alphaComponent == 0)
    }

    /// An always-opaque popover keeps its own fill under glass and the shared one under solid.
    @Test func glassFilledPopoverIsOpaqueInBothModes() throws {
        func corner(_ appearance: SurfaceAppearance) throws -> NSColor {
            try pixel(
                Color.clear.frame(width: 20, height: 20)
                    .chromePresentationSurface(.popover, glassFill: .red)
                    .environment(\.surfaceAppearance, appearance),
                x: 2, y: 2)
        }
        let glass = try #require(try corner(.glass).usingColorSpace(.sRGB))
        #expect(glass.alphaComponent == 1 && glass.redComponent > glass.greenComponent)
        #expect(try corner(.solid).alphaComponent == 1)
    }

    /// The HUD panel sits outside every window tree, so its own root carries the setting.
    @Test func captureHUDCarriesTheSurfaceSettingToItsChrome() throws {
        func card(_ appearance: SurfaceAppearance) throws -> NSColor {
            try pixel(
                CaptureHUDView(
                    feedback: Notifier.confirmation("Copied"), animate: false,
                    surfaceAppearance: appearance
                ) { _ in },
                x: 4, y: 12)
        }
        #expect(try card(.solid).alphaComponent == 1)
        #expect(try card(.solid) != (try card(.glass)))
    }

    /// The flat stage still answers a copy, with a solid strip where the lamp hangs.
    @Test func flatStageShowsTheCopySignalOnlyWhileCopied() throws {
        func topCenter(copied: Bool) throws -> NSColor {
            let confirmation = CopyConfirmation()
            if copied { confirmation.record(.copied) }
            return try pixel(
                StageLighting(
                    geometry: PreviewCardGeometry(),
                    stageSize: CGSize(width: 240, height: 180),
                    tint: nil,
                    confirmation: confirmation
                )
                .frame(width: 240, height: 180)
                .environment(\.surfaceAppearance, .solid),
                x: 120, y: 1)
        }
        #expect(try topCenter(copied: true) != (try topCenter(copied: false)))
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
