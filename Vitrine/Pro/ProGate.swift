import SwiftUI

/// PRO gating UI: a view modifier that lets a feature's call site stay clean —
/// when locked it intercepts the action and presents the paywall (and shows a discreet
/// "PRO" badge); when unlocked it passes straight through. Nothing here nags or interrupts
/// the free flow: the paywall appears only when the user reaches for a PRO action.
extension View {
    /// Gates `action` behind `feature`. Tapping runs `action` when unlocked, or opens the
    /// paywall for `feature` when locked. A small "PRO" badge marks the locked state.
    func proGated(
        _ feature: ProFeature,
        entitlements: Entitlements,
        action: @escaping () -> Void
    ) -> some View {
        modifier(
            ProGateModifier(
                feature: feature,
                entitlements: entitlements,
                action: action
            ))
    }
}

private struct ProGateModifier: ViewModifier {
    let feature: ProFeature
    let entitlements: Entitlements
    let action: () -> Void
    @State private var showingPaywall = false

    func body(content: Content) -> some View {
        Button {
            if entitlements.isUnlocked(feature) {
                action()
            } else {
                showingPaywall = true
            }
        } label: {
            content.overlay(alignment: .topTrailing) {
                if !entitlements.isUnlocked(feature) { ProBadge().accessibilityHidden(true) }
            }
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: VitrineTokens.Radius.control, padding: 2)
        .accessibilityValue(entitlements.proRequirementValue(for: feature))
        .sheet(isPresented: $showingPaywall) {
            PaywallSheet(feature: feature, entitlements: entitlements)
        }
    }
}

extension Entitlements {
    /// Accessibility value for a gated control: announces the PRO requirement until unlocked.
    func proRequirementValue(for feature: ProFeature) -> Text {
        isUnlocked(feature) ? Text(verbatim: "") : Text("Requires PRO")
    }
}

/// A small "PRO" badge marking a locked affordance.
struct ProBadge: View {
    var body: some View {
        Text(verbatim: "PRO")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(VitrineTokens.Accent.contrast)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(VitrineTokens.Accent.base))
            .accessibilityLabel(Text("PRO feature"))
    }
}

/// The PRO upgrade sheet: reads the title and blurb from the `ProFeature` the user
/// reached for, then offers the per-build path to unlock — a StoreKit purchase + Restore on
/// the App Store build, or a license-key field on the direct-download build. Non-invasive:
/// it is only ever presented in response to a tap on a gated action, never on launch.
struct PaywallSheet: View {
    let feature: ProFeature
    let entitlements: Entitlements
    @Environment(\.dismiss) private var dismiss

    #if VITRINE_DIRECT_DOWNLOAD
        @State private var licenseKey = ""
        @State private var activation = PaywallActivationState()
    #else
        @State private var working = false
        @State private var purchaseFailed = false
        @State private var storeNotice: String?
        @State private var displayPrice: String?
        @State private var loadingPrice = true
        @State private var priceRequest = 0
    #endif

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(VitrineTokens.Accent.base)
                    .accessibilityHidden(true)
                Text(verbatim: "Vitrine PRO")
                    .font(.system(size: VitrineTokens.FontSize.headline, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.primary)
            }

            VStack(spacing: 6) {
                Text(feature.paywallTitle)
                    .font(.system(size: VitrineTokens.FontSize.subhead, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.primary)
                Text(feature.paywallBlurb)
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            unlockControls

            Button(action: { dismiss() }) {
                Text("Not now")
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.secondary)
            }
            .buttonStyle(.plain)
            .plainFocusRing(cornerRadius: VitrineTokens.Radius.sm, padding: 3)
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("pro-dismiss-button")

            #if VITRINE_DIRECT_DOWNLOAD
                Text(
                    "Perpetual PRO license + 1 year of included updates (optional renewal after 12 months). The free version keeps every feature it has today."
                )
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            #else
                Text("One-time purchase. The free version keeps every feature it has today.")
                    .font(.system(size: VitrineTokens.FontSize.caption))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            #endif
        }
        .padding(28)
        .frame(width: 380)
        .background(VitrineTokens.Surface.window)
        .chromePresentationSurface(.sheet)
        .onChange(of: entitlements.isPro) {
            #if VITRINE_DIRECT_DOWNLOAD
                if activation.dismissesOnUnlock(isPro: entitlements.isPro) { dismiss() }
            #else
                if entitlements.isPro { dismiss() }
            #endif
        }
        // `.contain` keeps the children's identifiers reachable under the root id. An
        // identifier on a bare VStack propagates down and hides the stable child controls.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pro-paywall-sheet")
        #if !VITRINE_DIRECT_DOWNLOAD
            .task(id: priceRequest) {
                loadingPrice = true
                let price = await entitlements.purchaseDisplayPrice()
                guard !Task.isCancelled else { return }
                displayPrice = price
                loadingPrice = false
            }
        #endif
    }

    @ViewBuilder
    private var unlockControls: some View {
        #if VITRINE_DIRECT_DOWNLOAD
            VStack(spacing: 10) {
                // The buy path: open the Polar checkout. The license key arrives by
                // email; pasting it in the field below activates PRO (verified offline after).
                if let checkout = VitrineLinks.polarCheckout {
                    Link(destination: checkout) {
                        Text("Get Vitrine PRO").frame(maxWidth: .infinity)
                    }
                    .accentProminentButtonStyle()
                    .controlSize(.large)
                    .accessibilityIdentifier("pro-get-license-button")
                }

                // A license key is a credential. Keep it masked so release QA recordings,
                // screenshots, and shoulder-surfing cannot expose the pasted value.
                SecureField("Enter your license key", text: $licenseKey)
                    .textFieldStyle(.roundedBorder)
                    .disabled(activation.isWorking)
                    .accessibilityIdentifier("pro-license-field")
                Button {
                    Task {
                        activation.begin()
                        let result = await entitlements.activate(licenseKey: licenseKey)
                        activation.finish(result, isPro: entitlements.isPro)
                        if result.succeeded { dismiss() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if activation.isWorking {
                            ProgressView()
                                .controlSize(.small)
                                .accessibilityIdentifier("pro-activation-progress")
                        }
                        Text("Activate")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                // The default action draws filled with a white label.
                .tint(VitrineTokens.Accent.systemProminentFill)
                .disabled(
                    !PaywallActivationState.canActivate(
                        licenseKey: licenseKey, isWorking: activation.isWorking)
                )
                .accessibilityIdentifier("pro-activate-button")
                .keyboardShortcut(.defaultAction)
                if let message = activation.failureMessage {
                    Text(verbatim: message)
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("pro-activation-error")
                }
            }
        #else
            VStack(spacing: 8) {
                if loadingPrice {
                    ProgressView("Loading price…")
                        .controlSize(.small)
                        .accessibilityIdentifier("pro-price-loading")
                } else if let displayPrice {
                    Text(verbatim: displayPrice)
                        .font(.headline)
                        .accessibilityIdentifier("pro-display-price")
                } else {
                    Text("Price unavailable. Try again or restore a previous purchase.")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("pro-price-unavailable")
                    Button("Retry") { priceRequest += 1 }
                        .accessibilityIdentifier("pro-price-retry")
                }
                Button {
                    Task {
                        working = true
                        purchaseFailed = false
                        storeNotice = nil
                        let outcome = await entitlements.purchase()
                        purchaseFailed = outcome == .failed
                        if outcome == .pending {
                            storeNotice = String(
                                localized:
                                    "Purchase pending approval. PRO unlocks as soon as it's approved."
                            )
                        }
                        working = false
                    }
                } label: {
                    Text("Get Vitrine PRO").frame(maxWidth: .infinity)
                }
                .accentProminentButtonStyle()
                .disabled(working || loadingPrice || displayPrice == nil)
                .accessibilityIdentifier("pro-buy-button")
                .keyboardShortcut(.defaultAction)
                RestorePurchasesButton(
                    entitlements: entitlements, isWorking: $working, notice: $storeNotice,
                    onStart: { purchaseFailed = false }
                )
                .buttonStyle(.link)
                .accessibilityIdentifier("pro-restore-button")
                if purchaseFailed {
                    Text("The purchase didn't complete. Please try again.")
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
                if let storeNotice {
                    Text(verbatim: storeNotice)
                        .font(.system(size: VitrineTokens.FontSize.caption))
                        .foregroundStyle(VitrineTokens.Text.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("pro-store-notice")
                }
            }
        #endif
    }
}

#if !VITRINE_DIRECT_DOWNLOAD
    /// Restore Purchases (an App Store requirement). The caller owns the state, which the
    /// paywall shares with buying, and shows the notice; style and identifier are its too.
    struct RestorePurchasesButton: View {
        let entitlements: Entitlements
        @Binding var isWorking: Bool
        @Binding var notice: String?
        var onStart: () -> Void = {}

        var body: some View {
            Button("Restore Purchases") {
                Task {
                    isWorking = true
                    notice = nil
                    onStart()
                    if !(await entitlements.restorePurchases()) {
                        notice = String(localized: "No previous purchase was found.")
                    }
                    isWorking = false
                }
            }
            .disabled(isWorking)
        }
    }
#endif

#if VITRINE_DIRECT_DOWNLOAD
    /// A token can survive a failed persistence rollback, so that attempt's own result keeps the
    /// paywall open. Any other unlock, including one from another window, closes it.
    struct PaywallActivationState {
        private(set) var isWorking = false
        private(set) var failureMessage: String?
        private var retainsPartialActivation = false

        var failed: Bool { failureMessage != nil }

        mutating func begin() {
            isWorking = true
            failureMessage = nil
            retainsPartialActivation = false
        }

        mutating func finish(_ result: LicenseActivationResult, isPro: Bool) {
            isWorking = false
            failureMessage = result.message
            retainsPartialActivation = !result.succeeded && isPro
        }

        func dismissesOnUnlock(isPro: Bool) -> Bool {
            isPro && !isWorking && !retainsPartialActivation
        }

        static func canActivate(licenseKey: String, isWorking: Bool) -> Bool {
            !isWorking && !licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
#endif
