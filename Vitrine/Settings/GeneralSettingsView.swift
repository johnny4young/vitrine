import AppKit
import SwiftUI
import VitrineDomain

/// General pane: how new captures start, the hotkey, what it triggers, launch at login,
/// plus a "Reset all settings" action that restores defaults.
struct GeneralSettingsView: View {
    @Bindable var settings: AppSettings
    var presets: PresetStore
    var themes: CustomThemeStore
    var brandKit: BrandKitStore
    var workspaceRecipes: WorkspaceRecipeStore
    @Bindable var recents: RecentsStore
    @State private var launchAtLogin = LaunchAtLoginModel()
    @State private var showResetConfirmation = false
    @ChromeSurfaceResolution private var surface

    /// Where the `vitrine` CLI is currently linked, if anywhere.
    @State private var cliInstalledAt: URL?
    /// A failed install attempt's reason; drives the fallback alert.
    @State private var cliInstallError: CLIToolInstaller.FailureReason?
    /// The folder the most recent failed in-app CLI install attempted, so the
    /// failure alert's fallback command targets that exact folder.
    @State private var cliInstallFailedDirectory: URL?

    /// The startup file the shell helpers were just added to, if any. Unlike the
    /// CLI link this can't be detected on appear — the sandbox can't read
    /// `~/.zshrc` without a grant — so it is set only after the user grants the
    /// file through the open panel.
    @State private var shellIntegrationAddedAt: URL?
    /// A failed shell-integration install's message; drives its fallback alert.
    @State private var shellIntegrationError: String?
    /// The shell of the file last chosen for the integration, so the fallback command
    /// matches that file rather than `$SHELL`.
    @State private var shellIntegrationShell: ShellInit.Shell?

    var body: some View {
        SettingsPaneScroll {
            DefaultLookCard(settings: settings)

            TokenGroup(title: Text("Capture")) {
                GlobalHotkeySettingsRows(settings: settings)
                TokenRow(label: Text("Hotkey runs")) {
                    TokenSegmentedPicker(
                        options: [
                            (HotkeyAction.quickCapture, Text("Capture")),
                            (HotkeyAction.openEditor, Text("Editor")),
                        ],
                        selection: $settings.hotkeyAction
                    )
                    .accessibilityLabel("Hotkey runs")
                }
                TokenRow(label: Text("Launch at login")) {
                    LaunchAtLoginToggle(
                        model: launchAtLogin, title: "Launch at login",
                        identifier: "launch-at-login-toggle")
                }
            }

            TokenGroup(title: Text("App")) {
                TokenRow(
                    label: Text("Surface appearance"),
                    caption: surfaceAppearanceCaption
                ) {
                    TokenSegmentedPicker(
                        options: [
                            (SurfaceAppearance.glass, Text("Glass")),
                            (SurfaceAppearance.solid, Text("Solid")),
                        ],
                        selection: $settings.surfaceAppearance,
                        optionIdentifiers: [
                            "surface-appearance-glass",
                            "surface-appearance-solid",
                        ]
                    )
                    .help("Choose translucent glass chrome or flat solid surfaces across Vitrine.")
                    .accessibilityLabel("Surface appearance")
                    .accessibilityIdentifier("surface-appearance-picker")
                }

                TokenRow(
                    label: Text("App language"),
                    caption: Text("Vitrine reopens in the selected language next launch")
                ) {
                    TokenSegmentedPicker(
                        options: AppLanguage.allCases.map {
                            ($0, Text(verbatim: $0.displayName))
                        },
                        selection: $settings.appLanguage
                    )
                    .accessibilityLabel("App language")
                    .accessibilityIdentifier("app-language-picker")
                }

                // Shown only once the choice differs from the language the app is
                // running in, so the user can apply it now instead of quitting and
                // reopening a Dock-less menu-bar agent by hand.
                if settings.languageChangePendingRelaunch {
                    TokenRow {
                        Button("Relaunch to Apply") { AppRelauncher.relaunch() }
                            .neutralBorderedButtonStyle()
                            .accessibilityIdentifier("relaunch-to-apply-button")
                    }
                }

                // The DMG-install counterpart of the Homebrew cask's `binary`
                // stanza: link the embedded CLI onto PATH from here.
                if let cli = CLIToolInstaller.embeddedCLI {
                    TokenRow(label: Text("Command-line tool"), caption: cliToolCaption) {
                        HStack(spacing: VitrineTokens.Spacing.xs) {
                            Button("Install…") { installCLITool(cli) }
                                .help(
                                    "Link the vitrine command onto your PATH so scripts can render images."
                                )
                                .accessibilityIdentifier("install-cli-button")
                            Button("Copy Command") {
                                copyToClipboard(CLIToolInstaller.terminalCommand(for: cli))
                            }
                            .help(
                                "Copy the equivalent Terminal command, for system folders that need sudo."
                            )
                            .accessibilityLabel("Copy command-line tool command")
                            .accessibilityIdentifier("copy-cli-command-button")
                        }
                        .neutralBorderedButtonStyle()
                        .fixedSize()
                    }

                    // One-click counterpart of pasting the `eval` line by hand:
                    // adds the vgrab helper to the shell startup file.
                    TokenRow(
                        label: Text("Shell integration"), caption: shellIntegrationCaption
                    ) {
                        HStack(spacing: VitrineTokens.Spacing.xs) {
                            Button("Set Up…") { installShellIntegration() }
                                .help(
                                    "Add the vgrab helper to your shell startup file."
                                )
                                .accessibilityIdentifier("install-shell-integration-button")
                            Button("Copy Command") {
                                copyToClipboard(
                                    ShellIntegrationInstaller.terminalCommand(
                                        for: shellIntegrationShell ?? resolvedShell))
                            }
                            .help("Copy the equivalent Terminal command.")
                            .accessibilityLabel("Copy shell integration command")
                            .accessibilityIdentifier("copy-shell-command-button")
                        }
                        .neutralBorderedButtonStyle()
                        .fixedSize()
                    }
                }

                TokenRow(
                    label: Text("Reset"),
                    caption: Text("Restores Vitrine's style, export, and input preferences")
                ) {
                    Button("Reset All Settings…", role: .destructive) {
                        showResetConfirmation = true
                    }
                    .buttonStyle(.bordered)
                    // An inherited tint would otherwise paint it like any other action.
                    .tint(VitrineTokens.Accent.destructiveText)
                    .accessibilityIdentifier("reset-all-settings-button")
                }
            }

            TokenGroup(title: Text("History")) {
                TokenRow(label: Text("Keep recent captures"), caption: historyCaption) {
                    Toggle("Keep recent captures", isOn: $recents.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .help(
                            "Turning this off stops new history writes. Existing captures stay until you delete them."
                        )
                        .accessibilityIdentifier("history-enabled-toggle")
                }
                HistoryNotices(recents: recents)
            }
        }
        .onAppear { refreshCLIInstallStatus() }
        .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
        ) { _ in
            refreshCLIInstallStatus()
        }
        .onReceive(
            NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
        ) { _ in
            refreshCLIInstallStatus()
        }
        .alert(
            "Couldn't Install the Command",
            isPresented: Binding(
                get: { cliInstallError != nil }, set: { if !$0 { cliInstallError = nil } })
        ) {
            // `sudo ln -s` fails the same way when a regular file is in the way.
            if cliInstallError?.needsAdministrator == true {
                Button("Copy Command") {
                    if let cli = CLIToolInstaller.embeddedCLI {
                        copyToClipboard(
                            CLIToolInstaller.terminalCommand(
                                for: cli, into: cliInstallFailedDirectory))
                    }
                    cliInstallError = nil
                }
            }
            Button("OK", role: .cancel) { cliInstallError = nil }
        } message: {
            Text(verbatim: cliInstallError?.message ?? "")
        }
        .alert(
            "Couldn't Add the Shell Integration",
            isPresented: Binding(
                get: { shellIntegrationError != nil },
                set: { if !$0 { shellIntegrationError = nil } })
        ) {
            Button("Copy Command") {
                copyToClipboard(
                    ShellIntegrationInstaller.terminalCommand(
                        for: shellIntegrationShell ?? resolvedShell))
                shellIntegrationError = nil
            }
            Button("OK", role: .cancel) { shellIntegrationError = nil }
        } message: {
            Text(
                "\(shellIntegrationError ?? "") Run the copied command in Terminal to add it by hand."
            )
        }
        .accessibilityIdentifier("settings-general-pane")
        .confirmationDialog(
            "Reset all settings to their defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset", role: .destructive) {
                SettingsResetCoordinator(
                    settings: settings,
                    presets: presets,
                    themes: themes,
                    brandKit: brandKit,
                    workspaceRecipes: workspaceRecipes
                ).reset()
                launchAtLogin.refresh()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This cannot be undone. Your recent languages, saved presets, custom themes, workspace recipe associations, Brand Kit, and working social card are also cleared."
            )
        }
    }

    /// Explains when macOS accessibility keeps glass surfaces solid.
    private var surfaceAppearanceCaption: Text? {
        let resolved = _surface.resolve(preference: settings.surfaceAppearance)
        guard resolved.preference == .glass, resolved.usesSolidSurfaces else { return nil }
        return Text("System accessibility keeps surfaces solid")
    }

    // MARK: - History

    /// What Recents keeps, and where.
    private var historyCaption: Text {
        guard let summary = recents.storage.summary else { return Text("On this Mac only") }
        return Text("\(summary), on this Mac only")
    }

    // MARK: - Command-line tool

    /// The CLI row's caption: where the link lives once installed, otherwise
    /// what installing gets you.
    private var cliToolCaption: Text {
        if let cliInstalledAt {
            return Text("Linked at \(cliInstalledAt.path)")
        }
        return Text("Render images from scripts with the vitrine command")
    }

    /// Runs the sandbox-true install flow: the user picks the destination
    /// folder (the panel's grant is what authorizes the write), then the
    /// symlink is created inside it. A refusal (e.g. root-owned
    /// /usr/local/bin) surfaces the copyable Terminal fallback.
    private func installCLITool(_ cli: URL) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = String(
            localized:
                "Choose a folder on your PATH for the vitrine command — for example /opt/homebrew/bin."
        )
        panel.prompt = String(localized: "Install")
        panel.directoryURL = CLIToolInstaller.knownBinDirectories.first {
            FileManager.default.fileExists(atPath: $0.path)
        }
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        switch CLIToolInstaller.install(cli, into: directory) {
        case .installed(let link):
            cliInstalledAt = link
            cliInstallError = nil
            cliInstallFailedDirectory = nil
        case .failed(let reason):
            cliInstallError = reason
            // Remembered so the failure alert's "Copy Command" targets the very
            // folder this install just attempted, not an unrelated default prefix.
            cliInstallFailedDirectory = directory
        }
    }

    // MARK: - Shell integration (vgrab)

    /// The shell the integration targets, resolved from `$SHELL` (zsh otherwise) —
    /// matching what `vitrine shell-init` emits for the same environment.
    private var resolvedShell: ShellInit.Shell {
        ShellInit.resolveShell(nil) ?? .zsh
    }

    /// The shell-integration row's caption: which file it was added to once done,
    /// otherwise what setting it up gets you.
    private var shellIntegrationCaption: Text {
        if let shellIntegrationAddedAt {
            return Text("Added to \(shellIntegrationAddedAt.path)")
        }
        return Text("Add the vgrab helper to your shell")
    }

    /// Sandbox-true setup: the user picks their startup file (the panel's grant is
    /// what authorizes the write), then the eval line is appended idempotently. A
    /// refusal surfaces the copyable Terminal fallback.
    private func installShellIntegration() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        panel.message = String(
            localized:
                "Choose your shell startup file (for example .zshrc) to add the vgrab helper."
        )
        panel.prompt = String(localized: "Add")
        guard panel.runModal() == .OK, let file = panel.url else { return }
        let shell = ShellIntegrationInstaller.shell(for: file, fallback: resolvedShell)
        shellIntegrationShell = shell
        switch ShellIntegrationInstaller.install(shell, into: file) {
        case .installed(let url), .alreadyInstalled(let url):
            shellIntegrationAddedAt = url
            shellIntegrationError = nil
        case .failed(let message):
            shellIntegrationError = message
        }
    }

    private func refreshCLIInstallStatus() {
        if let cli = CLIToolInstaller.embeddedCLI {
            cliInstalledAt = CLIToolInstaller.installedLocation(of: cli)
        }
    }

    /// Places `command` on the general pasteboard (the Copy Command actions).
    private func copyToClipboard(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }
}
