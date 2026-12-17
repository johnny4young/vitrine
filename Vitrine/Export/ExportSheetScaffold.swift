import SwiftUI

/// The chrome of a single-column export sheet: a bold title over a subtitle, a body of
/// choices, an optional red failure note, and a footer of Cancel · live progress · the
/// gradient confirm button, on a fixed-width window surface. The carousel sheet uses it;
/// the multi-size sheet lays out its own wall and rail.
///
/// The accessibility identifiers are passed in per sheet rather than derived, so the
/// existing UI tests keep addressing the exact ids they always have.
struct ExportSheetScaffold<Body: View>: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey?
    /// The sheet's fixed width.
    let width: CGFloat
    /// The root accessibility id; applied with `.contain` so the body's own ids survive.
    let rootIdentifier: String

    /// A short failure message shown in red above the footer, or `nil` when the last
    /// action succeeded (or none has run).
    let failureNote: String?

    /// Live "completed/total" while an export runs; `nil` when idle.
    let progress: (completed: Int, total: Int)?

    let cancelIdentifier: String
    let cancelDisabled: Bool
    let onCancel: () -> Void

    let confirmTitle: LocalizedStringKey
    let confirmIdentifier: String
    /// Off when the sheet can only explain why there is nothing to confirm.
    var showsConfirm = true
    let confirmDisabled: Bool
    let onConfirm: () -> Void

    /// The sheet's distinct body between the header
    /// and the failure note.
    @ViewBuilder let content: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: VitrineTokens.FontSize.headline, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: VitrineTokens.FontSize.subhead))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            content

            if let failureNote {
                Text(verbatim: failureNote)
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            footer
        }
        .padding(24)
        .frame(width: width)
        .background(VitrineTokens.Surface.window)
        .chromePresentationSurface(VitrineTokens.Surface.window)
        // A plain VStack is not an accessibility element, so an id put directly on it
        // propagates down and clobbers every child's id. `.contain` makes the root a
        // real container element so the body keeps its own ids, which is why the sheets
        // share this chrome instead of duplicating the modifier order.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(rootIdentifier)
    }

    private var footer: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .disabled(cancelDisabled)
                .accessibilityIdentifier(cancelIdentifier)
            Spacer()
            if let progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: "\(progress.completed)/\(progress.total)")
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                        .monospacedDigit()
                }
            }
            if showsConfirm {
                GradientCTAButton {
                    Text(confirmTitle)
                } action: {
                    onConfirm()
                }
                .disabled(confirmDisabled)
                .accessibilityIdentifier(confirmIdentifier)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
    }
}
