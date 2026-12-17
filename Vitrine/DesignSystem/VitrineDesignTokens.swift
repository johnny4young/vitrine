import AppKit
import SwiftUI
import VitrineDomain
import VitrineRendering

/// The flat token namespace for the current designed app chrome.
///
/// `VitrineTokens` centralizes the design-system values and re-exports the existing
/// `Brand` palette where the two overlap, so current and older surfaces
/// resolve identical values from one source of truth. Every color is adaptive:
/// it carries the light and dark palette and resolves at draw time, so views
/// never branch on the appearance themselves — and never hard-code a hex.
///
/// The exported code card does NOT read these tokens: its look is part of the
/// rendered image and must never flip with the app appearance. Export content
/// keeps using `Brand.Shadow` / `Brand.Palette.exportedCardBorder`.
enum VitrineTokens {

    // MARK: - Brand accent (violet → azure)

    /// Accent roles from `tokens/colors.css`. Base and secondary re-export the
    /// brand palette; hover/press/contrast are the interaction steps the
    /// current design uses for custom buttons and chips.
    enum Accent {
        /// `--accent` — #4F46E5 light / #7C8CFF dark (re-exported brand accent).
        static let base = Brand.Palette.accent.color
        /// The accent for focus rings, native controls and links. It follows the
        /// user's macOS accent when they picked a specific one in System Settings →
        /// Appearance → Accent color, and otherwise — on the default "Multicolor" — keeps
        /// Vitrine's brand accent. We resolve this ourselves rather than use
        /// `Color.accentColor`/`.controlAccentColor` directly: the app ships a brand
        /// `AccentColor` asset, and `.controlAccentColor` reports the macOS *default blue*
        /// on Multicolor, which would silently drop the brand identity for everyone who
        /// never chose an accent.
        static var system: Color { system(brand: base) }
        nonisolated static func system(brand: Color) -> Color {
            !forcesBrandAccent
                && usesSystemAccentOverride(
                    accentColorValue: UserDefaults.standard.object(forKey: "AppleAccentColor"))
                ? Color(nsColor: .controlAccentColor) : brand
        }
        /// The `--brand-accent` Debug hook, so screenshot tours match on any Mac.
        #if DEBUG
            nonisolated private static let forcesBrandAccent =
                ProcessInfo.processInfo.arguments.contains("--brand-accent")
        #else
            nonisolated private static let forcesBrandAccent = false
        #endif
        /// Whether a stored `AppleAccentColor` value means the user chose a specific
        /// macOS accent (vs. the default "Multicolor", where the key is absent → `nil`).
        /// macOS stores an integer once set (0–6, or `-1` for graphite). Kept a pure
        /// function of the value so it is unit-testable — a `UserDefaults(suiteName:)`
        /// still cascades to the global domain, so the real key cannot be hidden in a
        /// test by removing it from a suite.
        nonisolated static func usesSystemAccentOverride(accentColorValue: Any?) -> Bool {
            accentColorValue != nil
        }
        /// The tint for control labels and fills: the system accent, stepped toward
        /// the appearance's text color only as far as 4.5:1 on a settings group needs.
        /// A bright macOS accent such as green otherwise measures about 2.3:1 as text.
        static let systemText = Color(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: systemTextProvider(
                    brand: base, window: Surface.window, group: Chrome.tile)))

        /// The tint for a destructive control's label: system red, stepped the same way.
        static let destructiveText = Color(
            nsColor: NSColor(
                name: nil,
                dynamicProvider: legibleTextProvider(
                    accent: { .systemRed }, window: Surface.window, group: Chrome.tile)))

        /// The fill for `.borderedProminent`, whose label AppKit always draws white: the
        /// system accent, darkened only as far as that label needs.
        static let systemProminentFill = Color(
            nsColor: NSColor(name: nil, dynamicProvider: systemProminentFillProvider(brand: base)))

        private nonisolated static func systemProminentFillProvider(
            brand: Color
        ) -> @Sendable (NSAppearance) -> NSColor {
            { appearance in
                var fill = NSColor.black
                appearance.performAsCurrentDrawingAppearance {
                    fill = legibleText(accent: NSColor(system(brand: brand)), on: .white)
                }
                return fill
            }
        }

        private nonisolated static func systemTextProvider(
            brand: Color, window: Color, group: Color
        ) -> @Sendable (NSAppearance) -> NSColor {
            legibleTextProvider(
                accent: { NSColor(system(brand: brand)) }, window: window, group: group)
        }

        private nonisolated static func legibleTextProvider(
            accent: @escaping @Sendable () -> NSColor, window: Color, group: Color
        ) -> @Sendable (NSAppearance) -> NSColor {
            { appearance in
                var label = NSColor.black
                appearance.performAsCurrentDrawingAppearance {
                    label = legibleText(
                        accent: accent(),
                        on: composite(NSColor(group), over: NSColor(window)))
                }
                return label
            }
        }

        /// `accent` unchanged when it already reads on `background`, otherwise the
        /// smallest step toward black or white that does.
        nonisolated static func legibleText(accent: NSColor, on background: NSColor) -> NSColor {
            let accent = accent.usingColorSpace(.sRGB) ?? accent
            let backdrop = Color(nsColor: background)
            let target: NSColor = Text.readable(on: backdrop) == .black ? .black : .white
            func reads(_ color: NSColor) -> Bool {
                Brand.Contrast.ratio(Color(nsColor: color), on: backdrop) >= Brand.Contrast.aaNormal
            }
            if reads(accent) { return accent }
            for step in 1...20 {
                let candidate =
                    accent.blended(withFraction: Double(step) / 20, of: target) ?? accent
                if reads(candidate) { return candidate }
            }
            return target
        }

        /// The opaque sRGB result of drawing translucent `top` over `bottom`.
        nonisolated static func composite(_ top: NSColor, over bottom: NSColor) -> NSColor {
            Brand.Contrast.composite(top, over: bottom)
        }

        /// `--accent-secondary` — the gradient's far stop (re-exported).
        static let secondary = Brand.Palette.accentSecondary.color
        /// `--accent-contrast` — text and glyphs over accent fills.
        static let contrast = Brand.BrandColor(
            light: Color(hex: "#FFFFFF"),
            dark: Color(hex: "#15161C")
        ).color
    }

    // MARK: - Surfaces (the neutral "display case")

    /// Backdrop and container fills from `tokens/colors.css`.
    enum Surface {
        /// `--stage` — preview stage + window wash (re-exported brand stage).
        static let stage = Brand.Palette.stage.color
        /// The gallery wall behind the stage (re-exported).
        static let wall = Brand.Palette.wall.color
        /// Panels on the wall (re-exported).
        static let panel = Brand.Palette.panel.color
        /// `--window` — the macOS window chrome base.
        static let windowPalette = Brand.BrandColor(
            light: Color(hex: "#ECECEE"),
            dark: Color(hex: "#1C1D24"),
            lightHighContrast: Color(hex: "#F2F2F5"),
            darkHighContrast: Color(hex: "#14151B")
        )
        static let window = windowPalette.color
        /// `--surface-card` — raised cards and popovers.
        static let cardPalette = Brand.BrandColor(
            light: Color(hex: "#FFFFFF"),
            dark: Color(hex: "#22232B"),
            lightHighContrast: Color(hex: "#FFFFFF"),
            darkHighContrast: Color(hex: "#1C1D24")
        )
        static let card = cardPalette.color
        /// `--surface-inset` — grouped-list inset fill.
        static let insetPalette = Brand.BrandColor(
            light: Color(hex: "#F4F5F7"),
            dark: Color(hex: "#1A1B22"),
            lightHighContrast: Color(hex: "#FFFFFF"),
            darkHighContrast: Color(hex: "#111218")
        )
        static let inset = insetPalette.color
        /// `--surface-row` — list row fill.
        static let rowPalette = Brand.BrandColor(
            light: Color(hex: "#FFFFFF"),
            dark: Color(hex: "#25262F"),
            lightHighContrast: Color(hex: "#FFFFFF"),
            darkHighContrast: Color(hex: "#1E1F27")
        )
        static let row = rowPalette.color
    }

    // MARK: - Stage light

    /// The editor stage as a lit case: the wall, the light from the top, the floor and the
    /// reflection under the card. Editor chrome only; no export reads it.
    struct StageLight: Equatable {
        let wall: Color
        let light: Color
        /// Nil where the light has no visible source.
        let lamp: Color?
        /// The cone's peak opacity while a copy lights the stage.
        let coneOpacity: Double
        let floorTop: Color
        let floorBottom: Color
        let floorLine: Color
        let contactShadow: Color
        let haloOpacity: Double
        let reflectionOpacity: Double
        /// The stage's dimension lines, and the brighter ticks that end them.
        let measureLine: Color
        let measureTick: Color

        /// Dark: the gallery wall under a cool lamp.
        static let gallery = StageLight(
            wall: Brand.Palette.wall.dark,
            light: Color(hex: "#CDD2F0"),
            lamp: Color(hex: "#E4E8FF"),
            coneOpacity: 0.3,
            floorTop: Color(hex: "#0F1016"),
            floorBottom: Color(hex: "#07080B"),
            floorLine: .white.opacity(0.2),
            contactShadow: .black.opacity(0.75),
            haloOpacity: 0.1,
            reflectionOpacity: 0.24,
            measureLine: .white.opacity(0.28),
            measureTick: .white.opacity(0.45))

        /// Light: the shipped light stage under daylight, with no lamp.
        static let daylight = StageLight(
            wall: Brand.Palette.stage.light,
            light: .white,
            lamp: nil,
            coneOpacity: 0.95,
            floorTop: Color(hex: "#E5E6EC"),
            floorBottom: Brand.Palette.stage.light,
            floorLine: Brand.Palette.textPrimary.light.opacity(0.1),
            contactShadow: .black.opacity(0.16),
            haloOpacity: 0.06,
            reflectionOpacity: 0.18,
            measureLine: Brand.Palette.textPrimary.light.opacity(0.28),
            measureTick: Brand.Palette.textPrimary.light.opacity(0.45))

        static func resolved(for scheme: ColorScheme) -> StageLight {
            scheme == .dark ? gallery : daylight
        }
    }

    // MARK: - Text

    /// Text tiers from `tokens/colors.css`.
    enum Text {
        /// `--text-primary` (re-exported).
        static let primary = Brand.Palette.textPrimary.color
        /// `--text-secondary` — captions, secondary labels (re-exported).
        static let secondary = Brand.Palette.textSecondary.color
        /// Quiet labels and placeholders still need normal-text contrast on chrome.
        static let tertiaryPalette = Brand.BrandColor(
            light: Color(hex: "#5F616F"),
            dark: Color(hex: "#9A9DAD"),
            lightHighContrast: Color(hex: "#454855"),
            darkHighContrast: Color(hex: "#CBD0DE")
        )
        static let tertiary = tertiaryPalette.color

        /// A readable label or caret without changing its opaque sRGB background.
        nonisolated static func readable(on fill: Color) -> Color {
            Brand.Contrast.ratio(.black, on: fill) >= Brand.Contrast.ratio(.white, on: fill)
                ? .black : .white
        }
    }

    // MARK: - Check results

    /// The glyph beside a check: passed, or worth a look. The words beside it stay neutral.
    enum Status {
        static let okPalette = Brand.BrandColor(
            light: Color(hex: "#1E7A4C"),
            dark: Color(hex: "#5EE0A0"),
            lightHighContrast: Color(hex: "#145C38"),
            darkHighContrast: Color(hex: "#8AF0BE")
        )
        static let ok = okPalette.color
        static let warningPalette = Brand.BrandColor(
            light: Color(hex: "#8A5A00"),
            dark: Color(hex: "#FFC857"),
            lightHighContrast: Color(hex: "#6B4500"),
            darkHighContrast: Color(hex: "#FFD98A")
        )
        static let warning = warningPalette.color
        /// A flagged row's badge: one amber in both appearances, with dark ink (11:1).
        static let badgeFill = warningPalette.dark
        static let badgeInk = Color(hex: "#1A1B22")
    }

    // MARK: - Hairlines & separators

    /// Thin lines from `tokens/colors.css`. Low-opacity so they read as glass.
    enum Line {
        /// `--border` — card / preview hairline (re-exported).
        static let border = Brand.Palette.border.color
        /// `--separator` — row separators inside lists.
        static let separatorPalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.09),
            dark: Color(hex: "#FFFFFF").opacity(0.08),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.28),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.24)
        )
        static let separator = separatorPalette.color
        /// `--focus-ring` — the 1.5 pt accent focus stroke. Follows the system accent, like
        /// the selections it surrounds.
        static var focusRing: Color { Accent.system }
        /// `--ring-focus` — the soft outer glow behind the focus stroke.
        static var focusGlow: Color { Accent.system.opacity(0.35) }
        /// The keyboard-focus halo outside a miniature tile's white selection outline.
        static var focusHalo: Color { Accent.system.opacity(0.55) }
    }

    // MARK: - Gradients (135°, topLeading → bottomTrailing)

    /// Gradient tokens from `tokens/gradients.css`. The signature and wash
    /// re-export `Brand.Gradient`; the preset gradients re-export
    /// `GradientPreset` so chips and canvases share the exact same stops.
    enum Gradients {
        /// `--grad-signature` — the violet→azure brand identity.
        static let signature = Brand.Gradient.signature
        /// Deeper brand stops behind a fixed white label in either appearance.
        /// Export presets and decorative brand fills keep the original gradient.
        static let callToAction = LinearGradient(
            colors: [Brand.Palette.accent.lightHighContrast, Color(hex: "#06566D")],
            startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Spacing (4-pt scale, re-exported)

    /// `tokens/spacing.css` — identical to `Brand.Spacing`.
    enum Spacing {
        static let xxs = Brand.Spacing.xxs
        static let xs = Brand.Spacing.xs
        static let sm = Brand.Spacing.sm
        static let md = Brand.Spacing.md
        static let lg = Brand.Spacing.lg
        /// 32 pt — also the default export padding.
        static let xl = Brand.Spacing.xl
        static let xxl = Brand.Spacing.xxl
    }

    // MARK: - Corner radius (continuous style)

    /// `tokens/elevation.css` radii, re-exported.
    enum Radius {
        static let sm = Brand.Radius.sm
        static let md = Brand.Radius.md
        static let lg = Brand.Radius.lg
        static let xl = Brand.Radius.xl
        /// The exported code-card corner radius.
        static let card = Brand.Radius.card
        /// Buttons and icon buttons.
        static let control: CGFloat = 9
    }

    // MARK: - Chrome component fills

    /// Component-level fills shared across the app's design system.
    /// These are the low-opacity washes the current designed chrome layers over
    /// `Surface.window` — kept here so views never spell out a raw rgba.
    enum Chrome {
        /// A small hover lift that keeps white CTA labels above normal-text contrast.
        static let ctaHoverBrightness = 0.02

        /// `.tile` — the grouped-form card fill.
        static let tilePalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.035),
            dark: Color(hex: "#FFFFFF").opacity(0.04),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.055),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.07)
        )
        static let tile = tilePalette.color
        /// `.side` — the settings sidebar wash.
        static let sidebarPalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.025),
            dark: Color(hex: "#FFFFFF").opacity(0.03),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.05),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.06)
        )
        static let sidebar = sidebarPalette.color
        /// `.seg` — the pill segmented-control track.
        static let segmentTrackPalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.06),
            dark: Color(hex: "#FFFFFF").opacity(0.06),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.10),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.12)
        )
        static let segmentTrack = segmentTrackPalette.color
        /// `.dfield` — bordered inline text-field fill.
        static let fieldFillPalette = Brand.BrandColor(
            light: Color(hex: "#F7F8FA").opacity(0.88),
            dark: Color(hex: "#FFFFFF").opacity(0.05),
            lightHighContrast: Color(hex: "#FFFFFF"),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.10)
        )
        static let fieldFill = fieldFillPalette.color
        /// Selection, as an outline or a fill: white over the dark wall, ink in Daylight.
        /// Chrome carries no brand or accent colour, so the capture stays the only
        /// coloured thing on screen.
        static let selectionInk = selectionInkPalette.color
        static let selectionInkPalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22"),
            dark: Color(hex: "#FFFFFF")
        )
        /// The label on a ``selectionInk`` fill.
        static let selectedLabel = selectedLabelPalette.color
        static let selectedLabelPalette = Brand.BrandColor(
            light: Color(hex: "#FFFFFF"),
            dark: Color(hex: "#101116")
        )
        /// The guide a dragged mark shows on a snap target. One hue in both appearances,
        /// because it sits over the user's capture, not the app's chrome.
        static let snapGuide = Color(hex: "#FF2D95")
        /// The transparency checker's two cells: light grey on a light stage.
        static let checkerBase = Brand.BrandColor(
            light: Color(hex: "#F7F8FA"),
            dark: Color(white: 0.2)
        ).color
        static let checkerSquare = Brand.BrandColor(
            light: Color(hex: "#E4E5EA"),
            dark: Color(white: 0.28)
        ).color
        /// An annotation tool under the pointer.
        static let toolHoverFillPalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.08),
            dark: Color(hex: "#FFFFFF").opacity(0.08),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.16),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.18)
        )
        static let toolHoverFill = toolHoverFillPalette.color
        /// The edge that keeps a white annotation color visible on light chrome, and a
        /// near-black one on dark chrome: on the toolbar, and in its palette.
        static let colorDotEdgePalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.24),
            dark: Color(hex: "#FFFFFF").opacity(0.55),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.5),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.8)
        )
        static let colorDotEdge = colorDotEdgePalette.color
        static let paletteDotEdgePalette = Brand.BrandColor(
            light: Color(hex: "#1A1B22").opacity(0.24),
            dark: Color(hex: "#FFFFFF").opacity(0.25),
            lightHighContrast: Color(hex: "#1A1B22").opacity(0.5),
            darkHighContrast: Color(hex: "#FFFFFF").opacity(0.5)
        )
        static let paletteDotEdge = paletteDotEdgePalette.color

        /// The selected segment's lift (`0 1px 3px rgba(0,0,0,0.3)`).
        static let segmentShadow = Brand.ShadowStyle(
            color: .black.opacity(0.3), radius: 1.5, x: 0, y: 1)
        /// The gradient CTA's accent halo (`0 4px 14px rgba(79,70,229,0.45)`).
        static let ctaShadow = Brand.ShadowStyle(
            color: Color(hex: "#4F46E5").opacity(0.45), radius: 7, x: 0, y: 4)
        /// Pair with adaptive chrome text; an opaque fill keeps the contrast
        /// independent of the preview's user-selected ambient background.
        static let statusCapsule = Surface.card
        /// The sticky style-header drop (`0 10px 18px -14px rgba(0,0,0,0.55)`);
        /// SwiftUI has no shadow spread, so this is the closest tight underline.
        static let stickyHeaderShadow = Brand.ShadowStyle(
            color: .black.opacity(0.28), radius: 5, x: 0, y: 6)
    }

    // MARK: - Type scale (macOS-native points)

    /// `tokens/typography.css` — the UI type scale plus the default code size.
    enum FontSize {
        /// 28 — welcome / about hero.
        static let largeTitle: CGFloat = 28
        /// 17 — the largest control label.
        static let title: CGFloat = 17
        /// 15 — group headers, emphasized labels.
        static let headline: CGFloat = 15
        /// 13 — the macOS control body size.
        static let body: CGFloat = 13
        /// 12 — secondary labels.
        static let subhead: CGFloat = 12
        /// 11 — captions, badges, footnotes.
        static let caption: CGFloat = 11
    }

    // MARK: - Typography roles

    /// Three voices: SF Pro for every control, Bodoni Moda Italic for the caption that
    /// names the piece, Geist Mono for every measure.
    enum Typography {
        /// Bodoni's hairlines break up below this size.
        static let displayMinimumSize: CGFloat = 22

        static func displaySize(_ size: CGFloat) -> CGFloat { max(size, displayMinimumSize) }

        /// The caption voice, never under ``displayMinimumSize``.
        static func display(size: CGFloat) -> Font {
            let size = displaySize(size)
            return ChromeFont.font(
                ChromeFont.display, size: size,
                fallback: .system(size: size, weight: .medium, design: .serif).italic())
        }

        /// The regular measure face, for code that lays its text out itself.
        static func measureFont(size: CGFloat) -> NSFont {
            NSFont(name: ChromeFont.measureRegular, size: size)
                ?? .monospacedSystemFont(ofSize: size, weight: .regular)
        }

        /// The measure voice: sizes, file sizes, shortcuts.
        static func measure(size: CGFloat, weight: MeasureWeight = .regular) -> Font {
            switch weight {
            case .regular: Font(measureFont(size: size))
            case .medium:
                ChromeFont.font(
                    ChromeFont.measureMedium, size: size,
                    fallback: .system(size: size, weight: .medium, design: .monospaced))
            }
        }

        enum MeasureWeight {
            case regular, medium
        }
    }
}
