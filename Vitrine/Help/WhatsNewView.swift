import AppKit
import SwiftUI
import VitrineRendering

/// The version-aware "What's New" surface.
///
/// It shows the newest bundled release note (`ReleaseNotes.latest`) — a headline
/// and a short list of highlights — entirely offline. Like onboarding, it is
/// version-gated and skippable: it appears at most once per new version, never on
/// a clean first run (onboarding owns that), and dismissing it records the version
/// as seen so it does not return until the next upgrade.
///
/// The content is static text, so it is keyboard- and VoiceOver-accessible by
/// construction and introduces no motion, respecting Reduced Motion.
struct WhatsNewView: View {
    @Bindable var settings: AppSettings

    /// Routes cross-window actions through the AppKit composition boundary.
    let navigation: WhatsNewNavigation

    /// The release note to present. Injected so previews and tests can supply a
    /// fixture; in the app it is `ReleaseNotes.latest`.
    let note: ReleaseNote

    /// Closes the hosting window. Injected by the window controller.
    var onDismiss: () -> Void

    var body: some View {
        // Mirror HelpView: scroll the content so that at large Dynamic Type sizes the
        // header and highlights can overflow without clipping the footer ("Continue" /
        // "Open Help") off-screen, keeping the surface readable and dismissable. The
        // footer is pinned below the scrolling content so the primary actions stay
        // reachable at every text size.
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Brand.Spacing.lg) {
                    header
                    highlights
                }
                .padding(Brand.Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // A hairline divider sets the action row apart as a footer so the buttons
            // never crowd the highlights card above them, at any window size.
            Divider()
            footer
                .padding(.horizontal, Brand.Spacing.xl)
                .padding(.top, Brand.Spacing.md)
                .padding(.bottom, Brand.Spacing.lg)
        }
        .frame(width: 520)
        .frame(minHeight: 420)
        .background(VitrineTokens.Surface.window)
        .tint(VitrineTokens.Accent.systemText)
        .environment(\.surfaceAppearance, settings.surfaceAppearance)
        .accessibilityContainerIdentifier("whats-new-view")
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .center, spacing: VitrineTokens.Spacing.sm) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("What's New")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.primary)
                Text("\(note.localizedHeadline) · Version \(note.version)")
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .foregroundStyle(VitrineTokens.Text.secondary)
            }
        }
        // The mark is decorative; read the title, headline, and version together.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("whats-new-header")
    }

    private var highlights: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(note.localizedLedHighlights.enumerated()), id: \.offset) { _, highlight in
                HStack(alignment: .top, spacing: VitrineTokens.Spacing.sm) {
                    Circle()
                        .fill(VitrineTokens.Chrome.selectionInk)
                        .frame(width: 18, height: 18)
                        .overlay(
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(VitrineTokens.Chrome.selectedLabel)
                        )
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                    Text(highlight)
                        .font(.system(size: VitrineTokens.FontSize.body))
                        .foregroundStyle(VitrineTokens.Text.primary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 18)
        .padding(.horizontal, VitrineTokens.Spacing.xl - 12)
        .background(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.lg, style: .continuous)
                .fill(VitrineTokens.Surface.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: VitrineTokens.Radius.lg, style: .continuous)
                .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
        )
        // The list reads as one "what changed" region, then each highlight as a row.
        .accessibilityElement(children: .contain)
        .accessibilityLabel("What's new in version \(note.version)")
        .accessibilityIdentifier("whats-new-highlights")
    }

    private var footer: some View {
        HStack(spacing: Brand.Spacing.sm) {
            Button("Open Help") {
                openHelp()
            }
            .help("Open Vitrine Help")
            .accessibilityIdentifier("whats-new-help-button")
            Spacer()
            Button("Continue") { finish() }
                .accentProminentButtonStyle()
                .keyboardShortcut(.defaultAction)
                .help("Dismiss and continue")
                .accessibilityIdentifier("whats-new-continue-button")
        }
    }

    // MARK: - Actions

    /// Records that the user has seen the notes for this bundled version so the
    /// surface does not reappear until the next upgrade. Both "Continue"
    /// and "Open Help" mark it seen — being skippable means dismissing is a
    /// first-class outcome, not a penalty.
    private func markSeen() {
        settings.lastSeenWhatsNewVersion = note.version
    }

    private func finish() {
        markSeen()
        onDismiss()
    }

    func openHelp() {
        markSeen()
        navigation.showHelp()
        onDismiss()
    }
}

extension ReleaseNote {
    var localizedHeadline: String { Self.localized(headline) }
    /// Each highlight as one run of text, led by its bold phrase when the note has one.
    var localizedLedHighlights: [AttributedString] {
        highlights.enumerated().map { index, highlight in
            Self.ledHighlight(
                lead: leads.indices.contains(index) ? Self.localized(leads[index]) : nil,
                text: Self.localized(highlight))
        }
    }

    static func ledHighlight(lead: String?, text: String) -> AttributedString {
        guard let lead else { return AttributedString(text) }
        var phrase = AttributedString(lead)
        phrase.inlinePresentationIntent = .stronglyEmphasized
        return phrase + AttributedString(" " + text)
    }

    /// Looks the English text up as a String Catalog key, falling back to English.
    /// `localizedString(forKey:)` never parses format specifiers, so a literal `%` stays literal.
    static func localized(_ english: String, in bundle: Bundle = .main) -> String {
        bundle.localizedString(forKey: english, value: english, table: nil)
    }
}

/// Owns and presents the version-gated "What's New" window.
///
/// Mirrors `WelcomeWindowController`: the version gate lives in
/// `presentIfNewVersion`, which the app lifecycle calls after onboarding so the
/// two first-launch surfaces never both appear.
final class WhatsNewWindowController: NSObject, NSWindowDelegate {
    static let shared = WhatsNewWindowController()

    let navigation: WhatsNewNavigation
    private var window: NSWindow?

    /// The settings the on-screen window was created against, retained so any
    /// dismissal path can stamp the seen version (see `windowWillClose`).
    private var presentedSettings: AppSettings?

    /// The note the on-screen window is showing, retained so a title-bar close can
    /// record its version as seen even though the buttons are what call `markSeen`.
    private var presentedNote: ReleaseNote?

    init(navigation: WhatsNewNavigation = .live) {
        self.navigation = navigation
        super.init()
    }

    /// Shows "What's New" only when the newest bundled notes are newer than what
    /// the user last saw. On a clean first run it shows nothing and
    /// instead records the current version as seen, so onboarding owns the first
    /// launch and the *next* upgrade is what surfaces notes.
    ///
    /// - Returns: whether the window was presented, which the launch path can use
    ///   to avoid stacking it over another just-opened window.
    @discardableResult
    func presentIfNewVersion(settings: AppSettings) -> Bool {
        guard let latest = ReleaseNotes.latest else { return false }

        if settings.lastSeenWhatsNewVersion == nil {
            // Clean first run: onboarding owns it. Stamp the current version as seen
            // so What's New starts surfacing only from the next upgrade onward.
            settings.lastSeenWhatsNewVersion = latest.version
            return false
        }

        guard
            ReleaseNotes.shouldPresent(
                latest: latest, lastSeenVersion: settings.lastSeenWhatsNewVersion)
        else { return false }

        show(settings: settings, note: latest)
        return true
    }

    /// Shows (creating if needed) and focuses the window for `note`. Public so a
    /// launch hook can force it open for manual and UI testing, independent of the
    /// gate.
    func show(settings: AppSettings, note: ReleaseNote? = ReleaseNotes.latest) {
        guard let note else { return }
        presentedSettings = settings
        presentedNote = note
        if window == nil {
            let hosting = NSHostingController(
                rootView: makeRootView(settings: settings, note: note))
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "What's New in Vitrine")
            // A compact release-notes surface, not a working window — but resizable
            // and miniaturizable (like the sibling Help window) so a user at a large
            // Dynamic Type size can grow it to reach the scrolled content and footer.
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setAccessibilityIdentifier("whats-new-window")
            // Stamp the version as seen on any dismissal, including the title-bar
            // close button — closing must be equivalent to "Continue".
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        AppActivation.bringForward()
    }

    /// Closes the window without releasing the controller, so a later forced
    /// `show()` can re-present it.
    private func close() {
        window?.close()
    }

    func makeRootView(settings: AppSettings, note: ReleaseNote) -> WhatsNewView {
        WhatsNewView(
            settings: settings,
            navigation: navigation,
            note: note,
            onDismiss: { [weak self] in self?.close() })
    }

    /// Records the presented version as seen on *any* dismissal — the title-bar
    /// close button, Cmd-W, or a programmatic `close()` — so closing the window is
    /// equivalent to "Continue" and the same notes never re-present. The
    /// "Continue"/"Open Help" buttons also call `markSeen`; stamping here makes the
    /// outcome consistent regardless of how the user dismisses.
    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        if let note = presentedNote {
            presentedSettings?.lastSeenWhatsNewVersion = note.version
        }
        presentedSettings = nil
        presentedNote = nil
    }
}

#if DEBUG
    #Preview("What's New") {
        WhatsNewView(
            settings: .shared,
            navigation: .noOp,
            note: ReleaseNotes.latest
                ?? ReleaseNote(version: "0.0.0", headline: "Preview", highlights: ["A highlight."]),
            onDismiss: {})
    }
#endif
