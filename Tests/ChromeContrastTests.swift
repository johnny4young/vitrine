import AppKit
import SwiftUI
import Testing
import VitrineRendering

@testable import Vitrine

@Suite("App chrome contrast")
struct ChromeContrastTests {
    @Test(arguments: [
        NSAppearance.Name.aqua, .darkAqua,
    ])
    func brightSystemAccentsReadAsTextOnASettingsGroup(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let group = VitrineTokens.Accent.composite(
                NSColor(VitrineTokens.Chrome.tile), over: NSColor(VitrineTokens.Surface.window))
            for accent: NSColor in [
                .systemGreen, .systemYellow, .systemOrange, .systemPink, .systemTeal, .systemGray,
                .systemIndigo, .systemPurple, .systemBlue, .systemRed,
            ] {
                let text = VitrineTokens.Accent.legibleText(accent: accent, on: group)
                let ratio = Brand.Contrast.ratio(Color(nsColor: text), on: Color(nsColor: group))
                #expect(
                    ratio >= Brand.Contrast.aaNormal, "\(accent): \(ratio):1 in \(name.rawValue)")
            }
        }
    }

    @Test(arguments: [
        NSAppearance.Name.aqua, .darkAqua,
    ])
    func whiteProminentLabelReadsOnTheFill(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let ratio = Brand.Contrast.ratio(.white, on: VitrineTokens.Accent.systemProminentFill)
            #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1 in \(name.rawValue)")
        }
    }

    @Test(arguments: [
        NSAppearance.Name.aqua, .darkAqua,
    ])
    func accentAndDestructiveTintsReadOnASettingsGroup(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let group = VitrineTokens.Accent.composite(
                NSColor(VitrineTokens.Chrome.tile), over: NSColor(VitrineTokens.Surface.window))
            for tint in [VitrineTokens.Accent.systemText, VitrineTokens.Accent.destructiveText] {
                let ratio = Brand.Contrast.ratio(tint, on: Color(nsColor: group))
                #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1 in \(name.rawValue)")
            }
        }
    }

    /// The tool row: the stage at 0.6 over the window, under the hover tint. Variants are
    /// resolved directly because AppKit normalizes a constructed increased-contrast appearance.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func hoveredToolInkMeetsAAOnTheTint(scheme: ColorScheme, highContrast: Bool) throws {
        let appearance = try #require(NSAppearance(named: scheme == .dark ? .darkAqua : .aqua))
        appearance.performAsCurrentDrawingAppearance {
            let row = VitrineTokens.Accent.composite(
                NSColor(
                    Brand.Palette.stage.resolved(scheme: scheme, highContrast: highContrast)
                        .opacity(0.6)),
                over: NSColor(VitrineTokens.Surface.window))
            let tinted = VitrineTokens.Accent.composite(
                NSColor(
                    VitrineTokens.Chrome.toolHoverFillPalette.resolved(
                        scheme: scheme, highContrast: highContrast)),
                over: row)
            for ink in [Brand.Palette.textPrimary, Brand.Palette.textSecondary] {
                let ratio = Brand.Contrast.ratio(
                    ink.resolved(scheme: scheme, highContrast: highContrast),
                    on: Color(nsColor: tinted))
                #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1 on \(tinted)")
            }
        }
    }

    /// 3:1 is WCAG's floor for non-text indicators, which `aaLarge` shares.
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func selectedSwatchRingReadsOnEverySurfaceItSitsOn(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let group = VitrineTokens.Accent.composite(
                NSColor(VitrineTokens.Chrome.tile), over: NSColor(VitrineTokens.Surface.window))
            let surfaces = [
                VitrineTokens.Surface.window, VitrineTokens.Surface.card,
                VitrineTokens.Surface.inset, Color(nsColor: group),
            ]
            for surface in surfaces {
                let ratio = Brand.Contrast.ratio(
                    VitrineTokens.Chrome.selectionInk, on: surface)
                #expect(ratio >= Brand.Contrast.aaLarge, "\(ratio):1 in \(name.rawValue)")
            }
        }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func theCheckerCellsDiffer(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let ratio = Brand.Contrast.ratio(
                VitrineTokens.Chrome.checkerBase, on: VitrineTokens.Chrome.checkerSquare)
            #expect(ratio > 1.1, "\(ratio):1 in \(name.rawValue)")
        }
    }

    /// The palette holds white and near-black. Each must keep an edge on matching chrome,
    /// and an edge the user asked to strengthen meets the 3:1 non-text floor.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func annotationColorDotsKeepAnEdge(scheme: ColorScheme, highContrast: Bool) {
        let dot = scheme == .light ? Color.white : Color(hex: "#1C1C1E")
        for edge in [
            VitrineTokens.Chrome.colorDotEdgePalette, VitrineTokens.Chrome.paletteDotEdgePalette,
        ] {
            let drawn = VitrineTokens.Accent.composite(
                NSColor(edge.resolved(scheme: scheme, highContrast: highContrast)),
                over: NSColor(dot))
            let ratio = Brand.Contrast.ratio(Color(nsColor: drawn), on: dot)
            #expect(ratio >= (highContrast ? Brand.Contrast.aaLarge : 1.5), "\(ratio):1")
        }
    }

    @Test func anAccentThatAlreadyReadsStaysUnchanged() {
        let accent = NSColor(srgbRed: 0.1, green: 0.1, blue: 0.5, alpha: 1)
        let text = VitrineTokens.Accent.legibleText(accent: accent, on: .white)
        #expect(text == accent)
    }

    @Test(arguments: [
        NSAppearance.Name.aqua, .darkAqua,
    ])
    func normalSizeChromeLabelsMeetAA(_ name: NSAppearance.Name) throws {
        let appearance = try #require(NSAppearance(named: name))
        appearance.performAsCurrentDrawingAppearance {
            let texts = [
                ("primary", VitrineTokens.Text.primary),
                ("secondary", VitrineTokens.Text.secondary),
                ("tertiary", VitrineTokens.Text.tertiary),
            ]
            let surfaces = [
                ("window", VitrineTokens.Surface.window),
                ("panel", VitrineTokens.Surface.panel),
                ("card", VitrineTokens.Surface.card),
                ("inset", VitrineTokens.Surface.inset),
                ("row", VitrineTokens.Surface.row),
                ("status", VitrineTokens.Chrome.statusCapsule),
                ("stage", VitrineTokens.Surface.stage),
            ]
            for (_, background) in surfaces {
                #expect(NSColor(background).alphaComponent == 1)
            }
            for (tier, text) in texts {
                for (surface, background) in surfaces {
                    let ratio = Brand.Contrast.ratio(text, on: background)
                    #expect(
                        ratio >= Brand.Contrast.aaNormal,
                        "\(tier) on \(surface) is \(ratio):1 in \(name.rawValue)")
                }
            }
        }
    }
    /// Constructing an increased-contrast NSAppearance is normalized by AppKit
    /// unless the real system setting is enabled. Test declared variants directly;
    /// the native Increase Contrast journey remains a separate acceptance gate.
    @Test(arguments: [ColorScheme.light, .dark])
    func declaredHighContrastLabelsMeetAA(_ scheme: ColorScheme) throws {
        let appearance = try #require(NSAppearance(named: scheme == .dark ? .darkAqua : .aqua))
        appearance.performAsCurrentDrawingAppearance {
            for palette in [
                Brand.Palette.textPrimary, Brand.Palette.textSecondary,
                VitrineTokens.Text.tertiaryPalette,
            ] {
                for surface in [
                    VitrineTokens.Surface.window, VitrineTokens.Surface.card,
                    VitrineTokens.Surface.inset, VitrineTokens.Surface.row,
                ] {
                    let normal = Brand.Contrast.ratio(
                        palette.resolved(scheme: scheme, highContrast: false), on: surface)
                    let high = Brand.Contrast.ratio(
                        palette.resolved(scheme: scheme, highContrast: true), on: surface)
                    #expect(high >= 4.5)
                    #expect(high >= normal)
                }
            }
        }
    }

    /// Solid chrome stays off the stage and keeps labels readable in every appearance.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func solidChromeSeparatesFromTheStageAndCarriesLabels(scheme: ColorScheme, highContrast: Bool) {
        let chrome = VitrineTokens.Surface.solidChromePalette.resolved(
            scheme: scheme, highContrast: highContrast)
        let stage = Brand.Palette.stage.resolved(scheme: scheme, highContrast: highContrast)
        let separation = Brand.Contrast.ratio(chrome, on: stage)
        #expect(separation >= 1.1, "\(separation):1 off the stage in \(scheme), \(highContrast)")
        for palette in [
            Brand.Palette.textPrimary, Brand.Palette.textSecondary,
            VitrineTokens.Text.tertiaryPalette,
        ] {
            let ratio = Brand.Contrast.ratio(
                palette.resolved(scheme: scheme, highContrast: highContrast), on: chrome)
            #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1 in \(scheme), \(highContrast)")
        }
    }

    /// Check glyphs sit beside their words on the stage, so they need the 3:1 of a graphic.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func checkGlyphsReadOnTheStage(scheme: ColorScheme, highContrast: Bool) {
        let stage = Brand.Palette.stage.resolved(scheme: scheme, highContrast: highContrast)
        for palette in [VitrineTokens.Status.okPalette, VitrineTokens.Status.warningPalette] {
            let glyph = palette.resolved(scheme: scheme, highContrast: highContrast)
            let ratio = Brand.Contrast.ratio(glyph, on: stage)
            #expect(ratio >= Brand.Contrast.aaLarge, "\(ratio):1 in \(scheme), \(highContrast)")
        }
    }

    /// The CTA stops are fixed, so one rendering covers both appearances.
    @Test(arguments: [false, true])
    func whiteCTALabelMeetsAAAcrossRenderedGradient(hovered: Bool) throws {
        let hoverBrightness = hovered ? VitrineTokens.Chrome.ctaHoverBrightness : 0
        let renderer = ImageRenderer(
            content:
                Rectangle().fill(VitrineTokens.Gradients.callToAction)
                .frame(width: 200, height: 40)
                .brightness(hoverBrightness))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let pixels = NSBitmapImageRep(cgImage: image)
        var minimum = Double.infinity
        for index in 0...10 {
            let color = try #require(pixels.colorAt(x: index * 199 / 10, y: index * 39 / 10))
            minimum = min(minimum, Brand.Contrast.ratio(.white, on: Color(nsColor: color)))
        }
        #expect(
            minimum >= 4.5,
            "White CTA text reaches only \(minimum):1 at brightness \(hoverBrightness)")
    }

    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func selectedLabelReadsOnTheSelectionFill(scheme: ColorScheme, highContrast: Bool) {
        let ratio = Brand.Contrast.ratio(
            VitrineTokens.Chrome.selectedLabelPalette.resolved(
                scheme: scheme, highContrast: highContrast),
            on: VitrineTokens.Chrome.selectionInkPalette.resolved(
                scheme: scheme, highContrast: highContrast))
        #expect(ratio >= Brand.Contrast.aaNormal, "\(ratio):1")
    }

    /// The outline sits on the wall and on panels, not only on the older window fills.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func selectionOutlineReadsOnTheWallAndPanel(scheme: ColorScheme, highContrast: Bool) {
        let ink = VitrineTokens.Chrome.selectionInkPalette.resolved(
            scheme: scheme, highContrast: highContrast)
        for surface in [Brand.Palette.wall, Brand.Palette.panel, Brand.Palette.stage] {
            let ratio = Brand.Contrast.ratio(
                ink, on: surface.resolved(scheme: scheme, highContrast: highContrast))
            #expect(ratio >= Brand.Contrast.aaLarge, "\(ratio):1")
        }
    }

    /// Chrome carries no brand or accent hue: selection is neutral in every appearance.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func selectionTokensCarryNoHue(scheme: ColorScheme, highContrast: Bool) throws {
        for palette in [
            VitrineTokens.Chrome.selectionInkPalette, VitrineTokens.Chrome.selectedLabelPalette,
        ] {
            let color = try #require(
                NSColor(palette.resolved(scheme: scheme, highContrast: highContrast))
                    .usingColorSpace(.sRGB))
            let channels = [color.redComponent, color.greenComponent, color.blueComponent]
            let spread = try #require(channels.max()) - (try #require(channels.min()))
            #expect(spread < 0.05, "\(color) is not neutral")
        }
    }

    /// SwiftUI's display-link renderer resolves dynamic colors off the main thread.
    @Test func accentColorsResolveOffTheMainThread() async {
        for color in [
            VitrineTokens.Accent.systemText, VitrineTokens.Accent.systemProminentFill,
        ] {
            let label = NSColor(color)
            let resolved = await Task.detached {
                (offMain: pthread_main_np() == 0, color: label.usingColorSpace(.sRGB))
            }.value
            #expect(resolved.offMain)
            #expect(resolved.color != nil)
        }
    }

    @Test
    func selectedLabelMeetsAAAcrossOpaqueRGBFills() {
        for red in stride(from: 0.0, through: 1.0, by: 0.1) {
            for green in stride(from: 0.0, through: 1.0, by: 0.1) {
                for blue in stride(from: 0.0, through: 1.0, by: 0.1) {
                    let fill = Color(.sRGB, red: red, green: green, blue: blue)
                    let label = VitrineTokens.Text.readable(on: fill)
                    #expect(Brand.Contrast.ratio(label, on: fill) >= 4.5)
                }
            }
        }
    }

    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func selectedBrandLabelMeetsAAWithoutChangingTheFill(
        scheme: ColorScheme, highContrast: Bool
    ) {
        let fill = Brand.Palette.accent.resolved(scheme: scheme, highContrast: highContrast)
        let label = VitrineTokens.Text.readable(on: fill)
        #expect(Brand.Contrast.ratio(label, on: fill) >= 4.5)
    }

    /// Composite chrome tiles, sidebars, and text wells must preserve AA text contrast
    /// across all appearances, including Light Mode and Increased Contrast.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func chromeLabelsMeetAAOnSettingsTilesAndFieldWells(
        scheme: ColorScheme, highContrast: Bool
    ) {
        let window = NSColor(
            VitrineTokens.Surface.windowPalette.resolved(scheme: scheme, highContrast: highContrast)
        )
        let tile = VitrineTokens.Accent.composite(
            NSColor(
                VitrineTokens.Chrome.tilePalette.resolved(
                    scheme: scheme, highContrast: highContrast)),
            over: window)
        let sidebar = VitrineTokens.Accent.composite(
            NSColor(
                VitrineTokens.Chrome.sidebarPalette.resolved(
                    scheme: scheme, highContrast: highContrast)),
            over: window)
        let field = VitrineTokens.Accent.composite(
            NSColor(
                VitrineTokens.Chrome.fieldFillPalette.resolved(
                    scheme: scheme, highContrast: highContrast)),
            over: tile)

        for (name, surface) in [("tile", tile), ("sidebar", sidebar), ("field", field)] {
            for (tier, text) in [
                ("primary", Brand.Palette.textPrimary),
                ("secondary", Brand.Palette.textSecondary),
                ("tertiary", VitrineTokens.Text.tertiaryPalette),
            ] {
                let ratio = Brand.Contrast.ratio(
                    text.resolved(scheme: scheme, highContrast: highContrast),
                    on: Color(nsColor: surface))
                #expect(
                    ratio >= Brand.Contrast.aaNormal,
                    "\(tier) on \(name) is \(ratio):1 in \(scheme)/\(highContrast)")
            }
        }
    }

    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func secondaryTextReadsOnSegmentTrackInAllAppearances(
        scheme: ColorScheme, highContrast: Bool
    ) {
        let window = NSColor(
            VitrineTokens.Surface.windowPalette.resolved(scheme: scheme, highContrast: highContrast)
        )
        let tile = VitrineTokens.Accent.composite(
            NSColor(
                VitrineTokens.Chrome.tilePalette.resolved(
                    scheme: scheme, highContrast: highContrast)),
            over: window)
        let track = VitrineTokens.Accent.composite(
            NSColor(
                VitrineTokens.Chrome.segmentTrackPalette.resolved(
                    scheme: scheme, highContrast: highContrast)),
            over: tile)
        let ratio = Brand.Contrast.ratio(
            Brand.Palette.textSecondary.resolved(scheme: scheme, highContrast: highContrast),
            on: Color(nsColor: track))
        #expect(
            ratio >= Brand.Contrast.aaNormal,
            "secondary on segment track is \(ratio):1 in \(scheme)/\(highContrast)")
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func highContrastStrengthensSeparatorsTilesTracksAndFields(_ scheme: ColorScheme) throws {
        for (name, palette) in [
            ("separator", VitrineTokens.Line.separatorPalette),
            ("tile", VitrineTokens.Chrome.tilePalette),
            ("sidebar", VitrineTokens.Chrome.sidebarPalette),
            ("segmentTrack", VitrineTokens.Chrome.segmentTrackPalette),
            ("fieldFill", VitrineTokens.Chrome.fieldFillPalette),
            ("border", Brand.Palette.border),
        ] {
            let base = try #require(
                NSColor(palette.resolved(scheme: scheme, highContrast: false))
                    .usingColorSpace(.sRGB))
            let high = try #require(
                NSColor(palette.resolved(scheme: scheme, highContrast: true))
                    .usingColorSpace(.sRGB))
            #expect(
                high.alphaComponent > base.alphaComponent,
                "\(name) high-contrast alpha did not increase in \(scheme)")
        }
    }

    /// The inset well must stay distinguishable from the cards and rows around it.
    @Test(arguments: [ColorScheme.light, .dark], [false, true])
    func insetStaysDistinctFromCardsAndRows(scheme: ColorScheme, highContrast: Bool) {
        let inset = VitrineTokens.Surface.insetPalette.resolved(
            scheme: scheme, highContrast: highContrast)
        for (name, palette) in [
            ("card", VitrineTokens.Surface.cardPalette), ("row", VitrineTokens.Surface.rowPalette),
        ] {
            let raised = palette.resolved(scheme: scheme, highContrast: highContrast)
            #expect(
                Brand.Contrast.ratio(inset, on: raised) > 1.03,
                "inset matches \(name) in \(scheme)/\(highContrast)")
        }
    }

}

@MainActor
@Suite("Paywall composition")
struct PaywallCompositionTests {
    private struct StaticProvider: EntitlementProvider {
        let cachedIsPro: Bool
        func currentIsPro() async -> Bool { cachedIsPro }
    }

    private func clickCenter(of view: NSView, in window: NSWindow) throws {
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(
                try #require(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                        clickCount: 1, pressure: 1)))
        }
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !predicate(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Evaluates the body that holds the buy control, which adopts the accent fill.
    @Test func paywallComposesAtItsFixedWidth() {
        let host = NSHostingView(
            rootView: PaywallSheet(
                feature: .brandKit, entitlements: Entitlements(provider: FreeProvider())))
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width == 380)
        #expect(host.fittingSize.height > 0)
    }

    @Test func proGatedControlRunsActionOnlyWhenUnlockedAndComposesInBothStates() async throws {
        let locked = Entitlements(provider: StaticProvider(cachedIsPro: false))
        let unlocked = Entitlements(provider: StaticProvider(cachedIsPro: true))
        var lockedCalls = 0
        var unlockedCalls = 0

        let lockedHost = NSHostingView(
            rootView: Text(verbatim: "Use Brand Kit")
                .padding(8)
                .proGated(.brandKit, entitlements: locked) { lockedCalls += 1 })
        let unlockedHost = NSHostingView(
            rootView: Text(verbatim: "Use Brand Kit")
                .padding(8)
                .proGated(.brandKit, entitlements: unlocked) { unlockedCalls += 1 })

        lockedHost.layoutSubtreeIfNeeded()
        unlockedHost.layoutSubtreeIfNeeded()
        #expect(lockedHost.fittingSize.width > 0)
        #expect(lockedHost.fittingSize.height > 0)
        #expect(unlockedHost.fittingSize.width > 0)
        #expect(unlockedHost.fittingSize.height > 0)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 120), styleMask: [.titled],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            for sheet in window.sheets { window.endSheet(sheet) }
            window.orderOut(nil)
        }

        unlockedHost.frame = NSRect(x: 0, y: 0, width: 240, height: 60)
        window.contentView = unlockedHost
        window.orderFrontRegardless()
        unlockedHost.layoutSubtreeIfNeeded()
        try clickCenter(of: unlockedHost, in: window)
        await waitUntil { unlockedCalls > 0 }
        #expect(unlockedCalls == 1)
        #expect(window.sheets.isEmpty)

        lockedHost.frame = NSRect(x: 0, y: 0, width: 240, height: 60)
        window.contentView = lockedHost
        lockedHost.layoutSubtreeIfNeeded()
        try clickCenter(of: lockedHost, in: window)
        await waitUntil { !window.sheets.isEmpty }
        #expect(lockedCalls == 0)
        #expect(window.sheets.count == 1)
    }
}
