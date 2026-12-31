# Vitrine — Visual Design System

> Vitrine should feel like a polished **display case**, not a generic settings app. The
> app chrome and the exported images share one recognizable identity. This document is
> the contract for that identity: the tokens, the brand vocabulary, and the do/don't
> rules every contributor follows.

Render-facing `Brand` tokens live in
[`VitrineRendering/DesignSystem/`](../VitrineRendering/DesignSystem); app-chrome
`VitrineTokens` live in [`Vitrine/DesignSystem/`](../Vitrine/DesignSystem). They are the
single source of truth — views read them instead of hardcoding numbers or colors.

## Brand identity

- **Name:** Vitrine (French for *display case / showcase*).
- **Signature color:** a violet → azure accent (`Brand.Palette.accent` →
  `Brand.Palette.accentSecondary`).
- **Signature gradient:** `Brand.Gradient.signature` (violet → azure, top-leading to
  bottom-trailing). The export preset `GradientPreset.aurora` uses the *same* colors and
  direction, so a rendered screenshot is unmistakably "Vitrine". `aurora` is the default
  canvas background.
- **App mark:** code chevrons inside the four corners of a case, drawn once in
  `BrandMarkGeometry` (24-unit grid, 1.6 round strokes). `BrandMark` draws it in the text
  colour in chrome and with the signature gradient only where it stands in for a capture
  (social cards, Recents placeholders); the menu-bar item and its helper use
  `BrandMarkGeometry.templateImage()`, so AppKit tints it.
- **App icon:** the lit case: a violet → azure case with the chevrons, under one cone of
  light, on a dark tile with a thin floor. `scripts/make-appicon.swift` (`make icon`) draws
  every size, enlarges the case below 64 px, and writes the 512 px render to
  `site/public/vitrine-icon.png` too (a repository test checks they match).
- **Silhouette:** soft, continuous rounded rectangles; thin, low-opacity strokes that
  read as glass rather than heavy outlines; offset shadows for gentle elevation.

## Tokens

All tokens are namespaced under `Brand` (see `DesignTokens.swift`).

| Group | Token | Value | Use |
| --- | --- | --- | --- |
| Spacing | `Brand.Spacing.xxs … .xxl` | 4 / 8 / 12 / 16 / 24 / 32 / 48 | gaps, padding, stacks |
| Radius | `Brand.Radius.sm … .xl` | 6 / 10 / 14 / 20 | chips, previews, panels, framing |
| Radius | `Brand.Radius.card` | 8 | the code card (default `SnapshotConfig.cornerRadius`) |
| Stroke | `Brand.Stroke.hairline` / `.focus` | 1 / 1.5 | borders, focus rings |
| Shadow | `Brand.Shadow.card` | blur 12, y 6, 18% black | in-app cards/thumbnails |
| Shadow | `Brand.Shadow.elevated` | blur 20, y 8, 35% black | the exported code card |
| Surface | `Brand.Surface.glass` / `.raised` | `Material.bar` / `.regular` | translucent chrome / raised cards |
| Color | `Brand.Palette.*` | see below | accent, stage, text, border |

### Color palette and appearances

Every `Brand.BrandColor` carries explicit **light**, **dark**, **light high-contrast**,
and **dark high-contrast** variants. Use `.color` in views — it resolves the right
variant for the current appearance automatically. The accent and neutral stage are also
mirrored in the asset catalog (`AccentColor`, `BrandStage`) with the same four variants.
Chrome carries no brand colour: the user's capture is the only coloured thing on screen.
Selection is neutral (see Controls), and the signature gradient appears only on the one
filled button of a window. The user's macOS accent stays where macOS puts it: keyboard
focus rings, native controls (switches, sliders) and text links, through
`VitrineTokens.Accent.system` and `systemText`, not `Color.accentColor`, which is the
brand violet asset. Overlays drawn over the capture (safe-area and snap guides, drag
handles) keep their guide colours.

| Token | Role |
| --- | --- |
| `accent` / `accentSecondary` | brand accent + gradient far stop |
| `system` / `systemText` | user's macOS accent, for focus and native controls; its legible text tint |
| `stage` | the neutral backdrop behind previews (the "display case") |
| `wall` | the gallery wall: the darkest chrome surface, so the stage recedes |
| `panel` | panels on the wall: inspector, sheets, grouped controls |
| `textPrimary` / `textSecondary` | body and caption text on app surfaces |
| `border` | hairline border for cards and previews |

Check glyphs (`VitrineTokens.Status.ok` / `.warning`) mark a passed or flagged check beside
its words, as in the stage caption's secrets and alternative-text line. They are not brand
colour, and a test keeps them at 3:1 on the stage in all four appearances.

Contrast is enforced by tests (`Tests/DesignTokenTests.swift`): primary text on the stage
clears WCAG **AA (4.5:1)** and secondary text clears **AA (4.5:1)** in all
four appearances, and high-contrast never lowers the ratio.

| Surface | Dark | Light (Daylight) | Increased contrast |
| --- | --- | --- | --- |
| `wall` | #07080C | #ECEDF2 | dark deepens to #000000 |
| `panel` | #101116 | #FFFFFF | unchanged |

The wall and panel mirror into `BrandWall` / `BrandPanel` in the asset catalog. Every text
tier (primary, secondary, tertiary) clears 4.5:1 on both in all four appearances, and the
published pairs are tested as floors: light text on the dark panel 17.3:1, secondary
8.3:1, tertiary 7.0:1; ink on the light wall 14.7:1, secondary 5.6:1.

### The lit stage

The editor draws its stage as a lit case (`StageLighting`, values in
`VitrineTokens.StageLight`): the dark `wall`, one light cone from a lamp at the top,
a floor line just under the card with a short reflection in the background's colours, and a
glow of those colours around the card. Everything is a gradient behind the stage, so no
export, share link or CLI render draws it. Light appearance keeps the shipped #ECEDF2 stage
under a white cone with no lamp. Reduce Transparency or Increase Contrast show the flat
`stage` token instead. A successful copy brightens the cone over 320 ms beside the Copy
button's check and dims it when the check clears; under Reduce Motion it lands at once.
`StageLayout` places the floor and the caption from the same fitted card frame, and a test
keeps caption text at 4.5:1 and check glyphs at 3:1 on the wall and floor.

The card's top and right edges are measured (`StageMeasures`): a one-pixel line 20 pt off
each edge in `measureLine`, ticks across its ends in `measureTick`, broken around the output
width or height in the medium measure voice. The fit keeps 64 pt beside the card and 44 pt
above and below it so the labels stay on the stage. When a destination changes the lines
move with the card's spring and the numbers count to the new size; other refits move them
with the card's ease and set the numbers at once, as Reduce Motion does for both. Increase
Contrast draws the lines at tick strength and the numbers in primary text.

The inspector's Canvas section repeats that drawing in miniature (`FrameDiagram`): the card in
its own fill (`cardBackgroundColor`) on a neutral chrome canvas, so every label sits on chrome,
with the side and top padding from `canvasInsets` and the corner radius in the measure voice,
which follows the same Increase Contrast rule. Insets draw at half size between 14 pt and a
cap, so a label always fits and the card never vanishes.

## Typography

Three voices, as `VitrineTokens.Typography`:

| Role | Face | Use |
| --- | --- | --- |
| Controls | SF Pro (system), 17 / 15 / 13 | every control and label |
| Display | Bodoni Moda Italic 500 | the caption that names the piece, window titles, big numerals; never under 22 pt (`display(size:)` clamps) |
| Measure | Geist Mono 400 / 500 | dimensions, file sizes, shortcuts (`measure(size:weight:)`) |

`CaptionTitle` and `MeasureText` apply the display and measure roles. The chrome faces
(Bodoni Moda Italic, Geist Mono Medium) live in `Vitrine/Resources/ChromeFonts/`, outside
the `Fonts/` folder that `ATSApplicationFontsPath` registers (subfolders included) and the
CLI stages. `ChromeFont` builds them straight from their files and never registers them, so
no font name resolves to them and a chrome face never reaches an exported image. Regular Geist Mono is the
bundled code font.

## Controls

- **One filled button per window:** `GradientCTAButton`. Everything else is an outline:
  `OutlineButton` (with a destructive role) and `GlassIconButton`. Native bordered buttons
  use `neutralBorderedButtonStyle()`, so the window's accent tint reaches only switches,
  sliders and links. The export sheets confirm with `GradientCTAButton`;
  `accentProminentButtonStyle()` is kept for the default action of other sheets and dialogs,
  as macOS draws it.
- **Selection is neutral, never a colour.** `Chrome.selectionInk` is white in dark and ink
  #1A1B22 in Daylight. `Selection.swift` draws it three ways: `selectionOutline` a gap
  outside tiles, cards and slides (space reserved in every state), `selectionRing` on the
  edge of chips and dots, and `insetSelection` for swatches, whose fill shrinks inside the
  ring. Selected segments, sidebar rows and tools fill with the ink behind
  `Chrome.selectedLabel`. Keyboard focus is a separate accent ring or halo, so a focused
  selected item shows both. Tests keep both tokens hue-free and measure the label (4.5:1)
  and the outline (3:1) in all four appearances.
- **Style choices are miniatures of the capture**, never a word in a grey box:
  `MiniatureTileChrome` draws rest (hairline), hover (lifted, brighter hairline), selected (the
  selection outline with a gap) and keyboard focus (accent halo outside the outline). Its footprint is
  the same in every state, and hover lift is dropped under Reduce Motion.

## Do / Don't

**Spacing & radii**

- ✅ Do: `.padding(Brand.Spacing.lg)`, `RoundedRectangle(cornerRadius: Brand.Radius.md, style: .continuous)`.
- ❌ Don't: `.padding(24)`, `RoundedRectangle(cornerRadius: 10)`. Bare numbers drift over
  time and break the rhythm.

**Color**

- ✅ Do: `.foregroundStyle(Brand.Palette.textSecondary.color)`; use `.tint` / semantic
  system colors for standard controls so they stay macOS-native.
- ❌ Don't: invent one-off hex colors in a view (e.g. `Color(hex: "#5B5D6B")`). Add a
  semantic token instead, or reuse an existing one.
- ❌ Don't: hardcode a single color for both light and dark. Use a `BrandColor` so every
  appearance — including high contrast — is covered.

**Brand mark & gradient**

- ✅ Do: render the app mark with `BrandMark` (or `BrandMarkGeometry` outside SwiftUI), and
  keep `Brand.Gradient.signature` for the case: captures, social cards and the one primary
  button.
- ❌ Don't: redraw the mark, substitute an SF Symbol for it, or paste the gradient stops
  inline. Name them once (`BrandMarkGeometry`, `Brand.Gradient`) so surfaces can't diverge.

**Native first**

- ✅ Do: keep standard macOS controls (`Form`, `Picker`, `Toggle`, `.formStyle(.grouped)`)
  and let tokens style the *surfaces around* them.
- ❌ Don't: reskin native controls into custom buttons just to apply brand color. The
  brand shows in layout, surfaces, the mark, and exports — not by fighting AppKit.

**Materials**

- ✅ Do: use `Brand.Surface.glass` / `.raised` (SwiftUI `Material`) for translucent
  chrome so vibrancy and Reduce Transparency are respected by the system.
- ❌ Don't: fake glass with a fixed translucent `Color`; it ignores accessibility
  settings and looks wrong against different desktops.

## Visual QA checklist

Run before shipping any change that touches UI chrome, the canvas, or exports:

- [ ] App chrome uses tokens for repeated spacing, radii, shadows, and accent — no new
      bare numbers or one-off hex colors (grep the diff).
- [ ] A rendered screenshot (run the **Sample gallery** test, or use the app) reads as
      "Vitrine": the `aurora` preset and accent share the brand vocabulary.
- [ ] Light mode and Dark mode both look correct (toggle in System Settings ▸ Appearance).
- [ ] Increase Contrast on (System Settings ▸ Accessibility ▸ Display) keeps text legible
      and borders visible; nothing washes out.
- [ ] Empty states show the `BrandMark`, the menu-bar extra shows the same mark as a
      template image, and About shows the app icon.
- [ ] Empty editor state shows the brand mark plus a "Paste Code" action.
- [ ] Native controls still feel native — no reskinned `Picker`/`Toggle`/buttons.
- [ ] `make lint && make build && make test` are green (contrast + token tests included).

## Accessible chrome feedback

App labels, including tertiary section headings and placeholders, meet normal-text
contrast on the window, card, inset, and row fills. The tertiary palette has explicit
increased-contrast variants. `ChromeContrastTests` measures resolved normal appearances
and declared high-contrast variants separately: constructing a high-contrast NSAppearance
without the actual system setting does not qualify the native increased-contrast UI.

The floating preview status uses an opaque adaptive card fill, so its text contrast
does not depend on the user-selected ambient gradient. Nonempty code input pairs syntax
colors with their own theme background and a readable caret; empty input keeps the chrome
onboarding surface. This does not recolor the export or override custom palettes.

CTA controls use `VitrineTokens.Gradients.callToAction`, deeper stops from the existing
violet/azure palette behind a fixed white label. Unlike decorative brand fills, this role
keeps those stops in both appearances. Its hover brightness is bounded and pixel-tested.
`Brand.Gradient.signature`, export presets, and export typography are unchanged.

Reduce Motion removes decorative press/hover scaling and animated layout/background
changes in the editor, inspector, menu, Settings, and social-card editor. Functional fit
scaling still sizes the preview correctly; only interpolation is suppressed. Controls
retain their focus, color and action feedback. Use `motionSensitiveAnimation(_:value:)`
for decorative `.animation` changes. A theme change fades over 220 ms and a destination
change eases the card's frame over a 240 ms spring, with the stage's marks unclickable until
it ends. Under Reduce Motion both land at once.
Neither reaches an export: they wrap `SnapshotCanvas` on the stage, and `ImageRenderer`
paths render it directly. `DecorativeScaleEffectTests` measures
rendered pixels for both policy values; controls read the system's read-only environment.
Native Reduce Motion / Increase Contrast / VoiceOver journeys remain separate acceptance
checks, not conclusions inferred from those unit tests.
