import AppKit
import SwiftUI

/// About pane: version, links, copyright, and a privacy-safe diagnostics
/// export for bug reports.
struct AboutSettingsView: View {
    @Bindable var settings: AppSettings
    let entitlements: Entitlements

    @State private var diagnosticsExportFailed = false

    #if VITRINE_DIRECT_DOWNLOAD
        @State private var showsDeactivationConfirmation = false
        @State private var showsDeactivationResult = false
        @State private var deactivationResultMessage = ""
        @State private var showsMigratedRecoverySheet = false
        @State private var pendingMigratedDeactivationOutcome: LicenseDeactivationOutcome?
    #else
        @State private var isRestoring = false
        @State private var restoreMessage: String?
    #endif

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                // Identity cluster: who/what the app is.
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 76, height: 76)
                    .accessibilityHidden(true)
                Text(verbatim: "Vitrine")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .padding(.top, 10)
                // The version line's template is localized through the catalog;
                // the version value itself is a semver, inserted verbatim.
                Text("Version \(appVersion) · FSL-1.1-MIT")
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                Text("Turn code into beautiful images, from your menu bar.")
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(VitrineTokens.Text.secondary)
                if let repository = VitrineLinks.githubRepository {
                    Link("GitHub", destination: repository)
                        .font(.system(size: VitrineTokens.FontSize.body))
                        .foregroundStyle(VitrineTokens.Accent.systemText)
                        .padding(.top, 4)
                }

                #if VITRINE_DIRECT_DOWNLOAD
                    let licenseState = entitlements.directLicenseManagementState
                    if licenseState != .unavailable {
                        licenseManagement(state: licenseState)
                            .padding(.top, 14)
                    }
                #else
                    storePurchase
                        .padding(.top, 14)
                #endif

                if SoftwareUpdater.isSupported {
                    Button("Check for Updates…") {
                        SoftwareUpdater.shared.checkForUpdates()
                    }
                    .neutralBorderedButtonStyle()
                    .accessibilityIdentifier("about-check-for-updates-button")
                    .padding(.top, 14)
                }

                Button("Export Diagnostics…") {
                    if DiagnosticsExporter.exportWithSavePanel(settings: settings) == .failed {
                        diagnosticsExportFailed = true
                    }
                }
                .neutralBorderedButtonStyle()
                .accessibilityIdentifier("export-diagnostics-button")
                .help(
                    "Save a privacy-safe report (no code or clipboard contents) to a file you choose."
                )
                .padding(.top, 14)

                // A stable legal/brand string, shown verbatim like the "Vitrine"
                // wordmark above so it bypasses the String Catalog.
                Text(verbatim: "© 2026 johnny4young · FSL-1.1-MIT")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 30 + 22)
            .padding(.horizontal, 26)
            .padding(.bottom, 28)
        }
        .accessibilityIdentifier("settings-about-pane")
        .alert("Diagnostics Not Saved", isPresented: $diagnosticsExportFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(
                "Vitrine couldn't write the diagnostics file. Choose another location and try again."
            )
        }
        #if VITRINE_DIRECT_DOWNLOAD
            .confirmationDialog(
                "Deactivate Vitrine PRO on this Mac?",
                isPresented: $showsDeactivationConfirmation
            ) {
                Button("Deactivate This Mac", role: .destructive) {
                    entitlements.startLicenseDeactivation()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This releases one license seat and removes PRO access from this Mac.")
            }
            .alert("License Deactivation", isPresented: $showsDeactivationResult) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(deactivationResultMessage)
            }
            .sheet(
                isPresented: $showsMigratedRecoverySheet,
                onDismiss: {
                    if let outcome = pendingMigratedDeactivationOutcome {
                        pendingMigratedDeactivationOutcome = nil
                        presentDeactivationOutcome(outcome)
                    }
                }
            ) {
                MigratedLicenseRecoverySheet(entitlements: entitlements) { outcome in
                    pendingMigratedDeactivationOutcome = outcome
                }
            }
            // Shown when the release finishes, or on return if the user left the pane.
            .onAppear { presentDeactivationOutcomeIfNeeded() }
            .onChange(of: entitlements.unacknowledgedDeactivationOutcome) {
                presentDeactivationOutcomeIfNeeded()
            }
        #endif
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    #if VITRINE_DIRECT_DOWNLOAD
        private func licenseManagement(state: DirectLicenseManagementState) -> some View {
            VStack(spacing: 8) {
                Divider()
                    .frame(width: 360)
                    .padding(.bottom, 6)
                Text("License")
                    .font(.system(size: VitrineTokens.FontSize.body, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.primary)

                switch state {
                case .active:
                    Text("Vitrine PRO is active on this Mac.")
                        .foregroundStyle(VitrineTokens.Text.secondary)
                    Button("Deactivate This Mac…") {
                        showsDeactivationConfirmation = true
                    }
                    .neutralBorderedButtonStyle()
                    .disabled(entitlements.isDeactivatingLicense)
                    .accessibilityIdentifier("deactivate-license-button")
                    deactivationProgress
                case .migrated:
                    Text(
                        "Vitrine PRO was migrated from another Mac. Reactivate here to release the previous Mac's seat."
                    )
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    Button("Reactivate on This Mac…") {
                        showsMigratedRecoverySheet = true
                    }
                    .neutralBorderedButtonStyle()
                    .accessibilityIdentifier("migrated-license-recover-button")
                case .legacy:
                    Text(
                        "Vitrine PRO is active. This activation predates in-app seat management; use your purchase portal or support to release it."
                    )
                    .foregroundStyle(VitrineTokens.Text.secondary)
                case .cleanupNeeded:
                    Text(
                        "This Mac has an incomplete license change. Release its recorded seat before activating again."
                    )
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    Button("Release Recorded Seat…") {
                        showsDeactivationConfirmation = true
                    }
                    .neutralBorderedButtonStyle()
                    .disabled(entitlements.isDeactivatingLicense)
                    .accessibilityIdentifier("deactivate-license-button")
                    deactivationProgress
                case .unavailable:
                    EmptyView()
                }
            }
            .font(.system(size: VitrineTokens.FontSize.body))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 400)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("License management")
            .accessibilityIdentifier("license-management-section")
        }

        @ViewBuilder private var deactivationProgress: some View {
            if entitlements.isDeactivatingLicense {
                ProgressView("Releasing the seat…")
                    .controlSize(.small)
                    .accessibilityIdentifier("deactivate-license-progress")
            }
        }

        private func presentDeactivationOutcomeIfNeeded() {
            guard let outcome = entitlements.unacknowledgedDeactivationOutcome else { return }
            entitlements.acknowledgeDeactivationOutcome()
            presentDeactivationOutcome(outcome)
        }

        private func presentDeactivationOutcome(_ outcome: LicenseDeactivationOutcome) {
            deactivationResultMessage =
                switch outcome {
                case .deactivated:
                    String(localized: "Vitrine PRO was deactivated on this Mac.")
                case .alreadyInactive:
                    String(
                        localized:
                            "The provider had already released this seat. Local PRO access was removed."
                    )
                case .notActivated:
                    String(localized: "There is no recorded license seat to deactivate.")
                case .network:
                    String(
                        localized:
                            "Vitrine PRO remains active because the license service could not be reached. Try again."
                    )
                case .refused:
                    String(
                        localized:
                            "Vitrine PRO remains active because the provider did not confirm deactivation."
                    )
                case .superseded:
                    String(
                        localized:
                            "The license changed while deactivation was in progress. The newer activation was kept."
                    )
                case .localCleanupFailed:
                    String(
                        localized:
                            "The seat was released, but local license cleanup did not finish. Try again."
                    )
                }
            showsDeactivationResult = true
        }
    #else
        /// The App Store build's PRO status, with Restore reachable without a gated action.
        private var storePurchase: some View {
            VStack(spacing: 8) {
                Divider()
                    .frame(width: 360)
                    .padding(.bottom, 6)
                Text(
                    entitlements.isPro
                        ? "Vitrine PRO is active on this Mac."
                        : "Vitrine PRO is not active on this Mac."
                )
                .foregroundStyle(VitrineTokens.Text.secondary)
                .accessibilityIdentifier("store-pro-status")
                if !entitlements.isPro {
                    RestorePurchasesButton(
                        entitlements: entitlements, isWorking: $isRestoring,
                        notice: $restoreMessage
                    )
                    .neutralBorderedButtonStyle()
                    .accessibilityIdentifier("store-restore-button")
                }
                if let restoreMessage {
                    Text(verbatim: restoreMessage)
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                }
            }
            .font(.system(size: VitrineTokens.FontSize.body))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 400)
        }
    #endif
}
