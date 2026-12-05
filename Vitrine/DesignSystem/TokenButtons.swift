import SwiftUI
import VitrineRendering

// The shared chrome components of the current designed surfaces.
// Every visual value here resolves through `VitrineTokens`; the shapes and
// measurements mirror the design-system component classes one to one, so the
// Settings window, the editor inspector, and the menu-bar panel all read as the
// same design system.

// MARK: - Buttons

/// The signature gradient call-to-action (`.cta`): white semibold
/// label on the brand gradient, accent halo, a contrast-bounded brightness lift on hover and a
/// 0.98 press scale. The one filled button of a window; every other action is an
/// ``OutlineButton``.
struct GradientCTAButton<Label: View>: View {
    var fillsWidth = false
    var verticalPadding = VitrineTokens.Spacing.xs
    @ViewBuilder var label: Label
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                label
            }
            .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .padding(.vertical, verticalPadding)
            .padding(.horizontal, 18)
            .background(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                    .fill(VitrineTokens.Gradients.callToAction)
            )
            // Keyboard focus ring (Full Keyboard Access): an accent halo shown only
            // while focused, so the unfocused CTA is unchanged.
            .overlay(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                    .inset(by: -2.5)
                    .stroke(isFocused ? VitrineTokens.Line.focusRing : .clear, lineWidth: 3)
            )
            // No accent shadow when disabled — a glowing, full-color capsule must not
            // read as the active primary action when it does nothing.
            .brandShadow(isEnabled ? VitrineTokens.Chrome.ctaShadow : Brand.ShadowStyle.none)
            .brightness(isHovered ? VitrineTokens.Chrome.ctaHoverBrightness : 0)
            .contentShape(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
            )
            // Dim + desaturate the gradient when disabled so the state is visible
            // (a custom-painted background does not honor `.disabled()` on its own).
            .saturation(isEnabled ? 1 : 0)
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressScaleButtonStyle())
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
    }
}

/// Scales the pressed control to 0.98 — the universal press affordance.
struct PressScaleButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(
                DecorativeScaleEffect(
                    isActive: configuration.isPressed, scale: 0.98, reduceMotion: reduceMotion))
    }
}

/// The outline button: every action that is not the window's one filled
/// ``GradientCTAButton``. A destructive role tints the label and border red.
struct OutlineButton: View {
    let title: Text
    var role: ButtonRole?
    var fillsWidth = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    private static var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
    }

    var body: some View {
        Button(role: role, action: action) {
            title
                .font(.system(size: VitrineTokens.FontSize.body, weight: .medium))
                .foregroundStyle(
                    role == .destructive
                        ? VitrineTokens.Accent.destructiveText : VitrineTokens.Text.primary
                )
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .padding(.vertical, 7)
                .padding(.horizontal, VitrineTokens.Spacing.sm)
                .background(
                    Self.shape.fill(isHovered ? VitrineTokens.Chrome.toolHoverFill : .clear)
                )
                .overlay(Self.shape.strokeBorder(border, lineWidth: Brand.Stroke.hairline))
                .overlay(
                    Self.shape
                        .inset(by: -2.5)
                        .stroke(isFocused ? VitrineTokens.Line.focusRing : .clear, lineWidth: 2)
                )
                .contentShape(Self.shape)
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(PressScaleButtonStyle())
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
    }

    private var border: Color {
        if role == .destructive { return VitrineTokens.Accent.destructiveText.opacity(0.7) }
        return isHovered ? VitrineTokens.Text.tertiary : VitrineTokens.Line.border
    }
}

/// A bordered 30×30 icon button on a glass panel (`.ibtn`): hairline border,
/// secondary glyph that lifts to primary on hover.
struct GlassIconButton: View {
    let systemImage: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(
                    isHovered ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary
                )
                .frame(width: 30, height: 30)
                .overlay(
                    RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                        .strokeBorder(
                            isFocused
                                ? VitrineTokens.Line.focusRing
                                : (isHovered
                                    ? VitrineTokens.Text.tertiary : VitrineTokens.Line.border),
                            lineWidth: isFocused ? Brand.Stroke.focus : Brand.Stroke.hairline
                        )
                )
                // The keyboard focus ring (Full Keyboard Access): a soft accent glow,
                // shown only while focused so the unfocused look is unchanged.
                .background(
                    RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                        .inset(by: -1.5)
                        .stroke(isFocused ? VitrineTokens.Line.focusGlow : .clear, lineWidth: 3)
                )
                .contentShape(
                    RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                )
                // A `.plain` button over a hand-drawn border does not dim on its own;
                // fade it so a disabled icon button reads as inert.
                .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .focused($isFocused)
        .onHover { isHovered = $0 }
        .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
    }
}

// MARK: - Prominent actions

extension View {
    /// The filled system button on a fill its white label stays readable on. It cannot
    /// share `Accent.systemText`, which lightens in dark appearance.
    func accentProminentButtonStyle() -> some View {
        buttonStyle(.borderedProminent)
            .tint(VitrineTokens.Accent.systemProminentFill)
    }
}

extension View {
    /// A native bordered button without the window's accent tint, which is meant for
    /// switches and sliders: chrome actions stay neutral.
    func neutralBorderedButtonStyle() -> some View {
        buttonStyle(.bordered).tint(nil)
    }

    /// A borderless button in a text tier instead of the accent. A fixed label colour
    /// loses the system's disabled dimming, so this fades the label itself.
    func neutralBorderlessButtonStyle(_ color: Color = VitrineTokens.Text.secondary) -> some View {
        modifier(NeutralBorderlessButton(color: color))
    }
}

private struct NeutralBorderlessButton: ViewModifier {
    let color: Color
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderless)
            .foregroundStyle(color.opacity(isEnabled ? 1 : 0.4))
    }
}

// MARK: - Menus

extension View {
    /// For a `Menu` whose label draws its own chrome: a borderless menu flattens that
    /// label to a tinted glyph, dropping its border and background. Plain chrome has no
    /// focus ring of its own, so this draws one for Full Keyboard Access.
    func customLabelMenu(cornerRadius: CGFloat = VitrineTokens.Radius.control) -> some View {
        modifier(CustomLabelMenu(cornerRadius: cornerRadius))
    }
}

private struct CustomLabelMenu: ViewModifier {
    let cornerRadius: CGFloat

    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .focused($isFocused)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .inset(by: -1.5)
                    .stroke(isFocused ? VitrineTokens.Line.focusRing : .clear, lineWidth: 2)
                    .allowsHitTesting(false)
            }
    }
}

/// The label of a bordered 30×30 toolbar menu, matching ``GlassIconButton``.
struct GlassIconMenuLabel: View {
    let systemImage: String

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isHovered ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary)
            .frame(width: 30, height: 30)
            .overlay(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
                    .strokeBorder(
                        isHovered ? VitrineTokens.Text.tertiary : VitrineTokens.Line.border,
                        lineWidth: Brand.Stroke.hairline)
            )
            .contentShape(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.control, style: .continuous)
            )
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { isHovered = $0 }
            .motionSensitiveAnimation(.easeInOut(duration: 0.12), value: isHovered)
    }
}
