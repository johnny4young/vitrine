import Foundation
import Observation

/// The single source of truth for Vitrine PRO state, the open-core monetization
/// gate. The gate lives at the **edges** (UI actions, CLI/Shortcuts entry points) and
/// never touches the render core (`ExportManager`, `SnapshotCanvas`) or the golden suite,
/// so every shipped feature keeps producing the same output with or without a license.
///
/// PRO state is provider-backed and **offline**: the boot path reads the provider's cached
/// flag instantly (no flicker, no network), and `refresh()` updates it asynchronously. The
/// provider is injectable (the same pattern as `PresetStore` / `SoftwareUpdater`), so the
/// StoreKit (App Store) and license-key (direct-download) providers live behind the same
/// interface without changing call sites, and tests drive a fake.
///
/// `WKWebView`-free and network-free by itself: nothing here logs or transmits anything
/// about purchases; the privacy rule extends to entitlement checks.
@Observable
final class Entitlements {
    /// The app-wide entitlement state, constructed by the composition root
    /// (``AppEnvironment``) and reached here as a thin forwarder so existing call sites and
    /// the non-view action layer are unchanged.
    static var shared: Entitlements { AppEnvironment.shared.entitlements }

    /// Whether the PRO tier is unlocked. Published so SwiftUI surfaces (the "PRO" badge,
    /// the paywall gate) update the moment it changes. Private setter: only a provider
    /// refresh moves it.
    private(set) var isPro: Bool

    private let provider: EntitlementProvider

    #if VITRINE_DIRECT_DOWNLOAD
        /// The remote seat-release boundary. Production uses Polar; a Debug-only
        /// UI fixture injects a deterministic local deactivator so automation never handles
        /// a real credential or contacts the network.
        private let licenseDeactivationService: LicenseDeactivationService
        /// `nil` builds the production service per activation, so the signing key is not
        /// held for the whole session.
        private let licenseActivationService: LicenseActivationService?

        /// Invalidates older suspended license operations when a newer user action begins.
        private var licenseOperationGeneration = 0

        /// Actor reentrancy must not allocate a second remote seat while the first awaits.
        private var licenseActivationInFlight = false

        /// Whether a seat release started from Settings is still running. It is owned
        /// here, not by the About view, so switching panes neither cancels it nor drops
        /// its result.
        private(set) var isDeactivatingLicense = false
        /// The finished seat release the About pane has not shown yet.
        private(set) var unacknowledgedDeactivationOutcome: LicenseDeactivationOutcome?

        /// Bumped whenever license state changes so SwiftUI views observing
        /// `directLicenseManagementState` invalidate even when `isPro` stays `true`
        /// (for example `.migrated` → `.active`).
        private var licenseStateRevision = 0
    #endif

    /// Seeds `isPro` from the provider's cached flag — instant and offline, so the first
    /// frame already reflects the last known state with no flash.
    #if VITRINE_DIRECT_DOWNLOAD
        init(
            provider: EntitlementProvider,
            licenseActivationService: LicenseActivationService? = nil,
            licenseDeactivationService: LicenseDeactivationService = LicenseDeactivationService(
                deactivator: PolarValidator())
        ) {
            self.provider = provider
            self.licenseActivationService = licenseActivationService
            self.licenseDeactivationService = licenseDeactivationService
            self.isPro = provider.cachedIsPro
        }
    #else
        init(provider: EntitlementProvider) {
            self.provider = provider
            self.isPro = provider.cachedIsPro
        }
    #endif

    /// Builds the app-wide entitlement graph. Debug UI automation can opt into a complete,
    /// secret-free managed-license fixture; every other launch follows the real build channel.
    static func makeDefault(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Entitlements {
        #if DEBUG && VITRINE_DIRECT_DOWNLOAD
            if let fixture = ManagedLicenseUITestFixture.makeEntitlements(
                environment: environment)
            {
                return fixture
            }
        #endif
        #if DEBUG && !VITRINE_DIRECT_DOWNLOAD
            if let fixture = ManagedStoreUITestFixture.makeEntitlements(environment: environment) {
                return fixture
            }
        #endif
        return Entitlements(provider: defaultProvider(environment: environment))
    }

    /// Whether `feature` is available. PRO unlocks as a single tier in v1, so every
    /// feature follows `isPro`; the per-feature signature keeps call sites honest and
    /// leaves room for finer gating later without churn.
    func isUnlocked(_ feature: ProFeature) -> Bool { isPro }

    /// Re-resolves the live entitlement from the provider (e.g. after a purchase, a
    /// restore, or a periodic re-validation) and publishes any change.
    func refresh() async {
        let current = await provider.currentIsPro()
        if current != isPro { isPro = current }
        #if VITRINE_DIRECT_DOWNLOAD
            licenseStateRevision &+= 1
        #endif
    }

    /// Begins live entitlement updates: re-resolves the entitlement now, and on the
    /// App Store build observes out-of-band `Transaction.updates` — a refund (revokes the
    /// transaction → `isPro` flips to `false`) or a purchase on another device — so PRO
    /// re-locks/unlocks without a relaunch. Call once at launch. Idempotent enough for the
    /// app-lifetime shared instance; the observation task is owned by the provider.
    func startLiveUpdates() {
        (provider as? any LiveEntitlementProvider)?.startObservingUpdates { [weak self] in
            Task { await self?.refresh() }
        }
        Task { await refresh() }
    }

    /// Storefront-localized price, when the active provider has a purchase offer.
    /// Direct-download providers do not invent a checkout price.
    func purchaseDisplayPrice() async -> String? {
        await provider.purchaseDisplayPrice()
    }

    /// Starts a PRO purchase and reports the outcome (so the paywall can surface a failure
    /// instead of silently clearing), refreshing after. Delegates to the active provider —
    /// the StoreKit provider buys; the license-key/free/debug providers no-op.
    @discardableResult
    func purchase() async -> PurchaseOutcome {
        let outcome = await provider.purchase()
        await refresh()
        return outcome
    }

    /// Restore Purchases (an App Store requirement): asks the provider to restore, then
    /// refreshes so a prior purchase re-grants on a clean install. Returns whether PRO is
    /// unlocked afterward, so the caller can say when there was nothing to restore.
    @discardableResult
    func restorePurchases() async -> Bool {
        _ = await provider.restore()
        await refresh()
        return isPro
    }

    #if VITRINE_DIRECT_DOWNLOAD
        /// The direct-download license state Settings can manage without revealing secrets.
        var directLicenseManagementState: DirectLicenseManagementState {
            _ = licenseStateRevision
            guard let provider = provider as? LicenseKeyProvider else { return .unavailable }
            if provider.activationRecordForDeactivation != nil {
                return isPro ? .active : .cleanupNeeded
            }
            if provider.migratedSeatReference != nil {
                return .migrated
            }
            return provider.hasLegacyActivation ? .legacy : .unavailable
        }

        /// Activates a Polar license key on the direct-download build (
        /// embedded-key activation model), reporting why an attempt did not unlock PRO.
        ///
        /// Validates the key once online via `LicenseActivationService`, which on success mints
        /// a locally-signed token; that token is handed to the `LicenseKeyProvider`, which
        /// persists it to the Keychain and mirrors it to the CLI file, and a `refresh()`
        /// publishes the unlock. A build without the injected signing key cannot mint a token,
        /// so it reports `notConfigured` and stays free (the open-source / pre-key state).
        func activate(licenseKey: String) async -> LicenseActivationResult {
            let service =
                licenseActivationService
                ?? LicenseActivationService(
                    validator: PolarValidator(), signingKey: LicenseSigningKey.embedded)
            return await activate(licenseKey: licenseKey, using: service)
        }

        /// Injectable form used by deterministic tests. A recoverable record always wins over
        /// a new activation attempt: contacting the provider first could consume another seat
        /// before the old instance is released.
        func activate(
            licenseKey: String,
            using service: LicenseActivationService
        ) async -> LicenseActivationResult {
            guard !licenseActivationInFlight else { return .busy }
            guard let licenseProvider = provider as? LicenseKeyProvider else {
                return .notConfigured
            }
            guard licenseProvider.activationRecordForDeactivation == nil else {
                return .recordedSeatNeedsRelease
            }
            licenseActivationInFlight = true
            defer { licenseActivationInFlight = false }

            licenseOperationGeneration += 1
            let generation = licenseOperationGeneration
            let outcome = await service.activate(licenseKey: licenseKey)
            guard generation == licenseOperationGeneration else { return .busy }
            let result: LicenseActivationResult
            switch outcome {
            case .activated(let signedToken, let record):
                let persisted = licenseProvider.setActivation(
                    signedToken: signedToken,
                    record: record)
                await refresh()
                return persisted && isPro ? .activated : .persistenceFailed
            case .invalidKey: result = .invalidKey
            case .activationLimitReached: result = .limitReached
            case .network: result = .network
            case .notConfigured: result = .notConfigured
            }
            await refresh()
            return result
        }

        /// Releases this machine's direct-download seat and clears entitlement state only
        /// after a conclusive provider verdict. Network and refusal outcomes preserve PRO.
        func deactivateLicense() async -> LicenseDeactivationOutcome {
            await deactivateLicense(using: licenseDeactivationService)
        }

        /// Starts a seat release that outlives the view that asked for it. The outcome is
        /// kept until `acknowledgeDeactivationOutcome()`.
        @discardableResult
        func startLicenseDeactivation(
            using service: LicenseDeactivationService? = nil
        ) -> Task<Void, Never>? {
            guard !isDeactivatingLicense else { return nil }
            isDeactivatingLicense = true
            unacknowledgedDeactivationOutcome = nil
            let service = service ?? licenseDeactivationService
            return Task {
                let outcome = await deactivateLicense(using: service)
                unacknowledgedDeactivationOutcome = outcome
                isDeactivatingLicense = false
            }
        }

        func acknowledgeDeactivationOutcome() {
            unacknowledgedDeactivationOutcome = nil
        }

        /// Injectable form used by deterministic tests. The full record is captured before
        /// suspension and compared again during cleanup, because actor state may change at
        /// every `await`.
        func deactivateLicense(
            using service: LicenseDeactivationService
        ) async -> LicenseDeactivationOutcome {
            guard let provider = provider as? LicenseKeyProvider,
                let record = provider.activationRecordForDeactivation
            else { return .notActivated }

            licenseOperationGeneration += 1
            let generation = licenseOperationGeneration
            let remoteOutcome = await service.deactivate(record: record)
            guard generation == licenseOperationGeneration else { return .superseded }
            guard remoteOutcome.permitsLocalCleanup else { return remoteOutcome }

            let cleanup = provider.clearActivation(ifMatching: record)
            await refresh()
            switch cleanup {
            case .cleared: return remoteOutcome
            case .superseded: return .superseded
            case .failed: return .localCleanupFailed
            }
        }

        /// Releases the previous Mac's migrated seat and activates this Mac using `licenseKey`.
        func reactivateMigratedLicense(licenseKey: String) async -> LicenseActivationResult {
            let activationService =
                licenseActivationService
                ?? LicenseActivationService(
                    validator: PolarValidator(), signingKey: LicenseSigningKey.embedded)
            return await reactivateMigratedLicense(
                licenseKey: licenseKey,
                deactivationService: licenseDeactivationService,
                activationService: activationService)
        }

        /// Injectable form for deterministic tests: deactivates the migrated `instanceID`
        /// first so the license's seat budget is not wasted, then activates this Mac cleanly.
        /// Keeps migrated state intact on any error so a typo or transient network drop
        /// never wipes PRO or blocks retrying.
        func reactivateMigratedLicense(
            licenseKey: String,
            deactivationService: LicenseDeactivationService,
            activationService: LicenseActivationService
        ) async -> LicenseActivationResult {
            guard !licenseActivationInFlight, !isDeactivatingLicense else { return .busy }
            guard activationService.signingKey != nil else { return .notConfigured }
            guard let licenseProvider = provider as? LicenseKeyProvider,
                let seat = licenseProvider.migratedSeatReference
            else { return .notConfigured }
            let trimmedKey = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                let oldRecord = LicenseActivationRecord(
                    licenseKey: trimmedKey,
                    licenseID: seat.licenseID,
                    instanceID: seat.instanceID)
            else { return .invalidKey }

            licenseActivationInFlight = true
            defer { licenseActivationInFlight = false }

            licenseOperationGeneration += 1
            let generation = licenseOperationGeneration
            let releaseOutcome = await deactivationService.deactivate(record: oldRecord)
            guard generation == licenseOperationGeneration else { return .busy }
            switch releaseOutcome {
            case .deactivated, .alreadyInactive:
                break
            case .network:
                return .network
            case .refused, .notActivated, .superseded, .localCleanupFailed:
                return .invalidKey
            }

            let outcome = await activationService.activate(licenseKey: trimmedKey)
            guard generation == licenseOperationGeneration else { return .busy }
            switch outcome {
            case .activated(let signedToken, let newRecord):
                // Reject a different license key when deactivation returned `.alreadyInactive`
                // (Polar returns the same 404 for a mismatched key and a removed seat), so the
                // previous Mac's seat is never silently orphaned.
                if releaseOutcome == .alreadyInactive, newRecord.licenseID != seat.licenseID {
                    _ = await deactivationService.deactivate(record: newRecord)
                    return .invalidKey
                }
                let persisted = licenseProvider.setActivation(
                    signedToken: signedToken,
                    record: newRecord)
                await refresh()
                return persisted && isPro ? .activated : .persistenceFailed
            case .invalidKey: return .invalidKey
            case .activationLimitReached: return .limitReached
            case .network: return .network
            case .notConfigured: return .notConfigured
            }
        }

        /// Releases the previous Mac's migrated seat without activating this Mac, removing
        /// the migrated container token and seat reference atomically. Requires a confirmed
        /// `.deactivated` verdict (HTTP 204) because Polar returns the same 404 for a mistyped
        /// user-entered key and an already-removed seat.
        func deactivateMigratedLicense(
            licenseKey: String,
            using service: LicenseDeactivationService? = nil
        ) async -> LicenseDeactivationOutcome {
            guard !licenseActivationInFlight, !isDeactivatingLicense else { return .superseded }
            guard let licenseProvider = provider as? LicenseKeyProvider,
                let seat = licenseProvider.migratedSeatReference
            else { return .notActivated }
            let trimmedKey = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard
                let record = LicenseActivationRecord(
                    licenseKey: trimmedKey,
                    licenseID: seat.licenseID,
                    instanceID: seat.instanceID)
            else { return .refused }

            licenseActivationInFlight = true
            defer { licenseActivationInFlight = false }

            licenseOperationGeneration += 1
            let generation = licenseOperationGeneration
            let deactivationService = service ?? licenseDeactivationService
            let remoteOutcome = await deactivationService.deactivate(record: record)
            guard generation == licenseOperationGeneration else { return .superseded }
            // Treat `.alreadyInactive` as `.refused` here: with a user-typed key, Polar's 404
            // ResourceNotFound cannot distinguish a typo from a previously released seat.
            guard remoteOutcome == .deactivated else {
                return remoteOutcome == .alreadyInactive ? .refused : remoteOutcome
            }

            let cleanup = licenseProvider.clearMigratedActivation(ifMatching: seat)
            await refresh()
            switch cleanup {
            case .cleared: return remoteOutcome
            case .superseded: return .superseded
            case .failed: return .localCleanupFailed
            }
        }
    #endif

    /// The provider backing `shared`, chosen per build. The App Store build resolves PRO
    /// from the StoreKit non-consumable IAP; the direct-download build resolves
    /// from a locally stored signed license token and is free until activation
    /// succeeds. In a **Debug** build only, `VITRINE_PRO_UNLOCK=1` swaps in
    /// `DebugUnlockProvider` so PRO can be exercised locally — that override is compiled
    /// out of release, so a shipped binary has no path to PRO through it.
    static func defaultProvider(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> EntitlementProvider {
        #if DEBUG
            if environment["VITRINE_PRO_UNLOCK"] == "1" {
                return DebugUnlockProvider()
            }
            // The app host for unit/UI tests must not touch the developer's real Keychain
            // or StoreKit account at launch. Tests that need PRO inject their own provider;
            // the shared app singleton stays deterministically locked.
            if environment["XCTestConfigurationFilePath"] != nil
                || environment["VITRINE_USER_DEFAULTS_SUITE"] != nil
            {
                return FreeProvider()
            }
        #endif
        #if VITRINE_DIRECT_DOWNLOAD
            // Direct-download build: PRO resolves from a locally-stored, signed license
            // token, verified offline. Free until a token is activated.
            return LicenseKeyProvider()
        #else
            // App Store build: PRO resolves from the StoreKit non-consumable IAP.
            return StoreKitProvider()
        #endif
    }
}

#if VITRINE_DIRECT_DOWNLOAD
    /// Why a paywall activation did or did not unlock PRO, each with its own guidance.
    enum LicenseActivationResult: Equatable {
        case activated
        case invalidKey
        case limitReached
        case network
        case notConfigured
        /// An earlier seat is still recorded and must be released in Settings first.
        case recordedSeatNeedsRelease
        /// Another activation is already in progress.
        case busy
        /// The provider accepted the key but this Mac could not store the license.
        case persistenceFailed

        var succeeded: Bool { self == .activated }

        /// The paywall's explanation, or `nil` on success.
        var message: String? {
            switch self {
            case .activated:
                nil
            case .invalidKey:
                String(localized: "That license key couldn't be activated. Check it and try again.")
            case .limitReached:
                String(
                    localized:
                        "This license is already active on its maximum number of Macs. Deactivate it on another Mac, then try again."
                )
            case .network:
                String(
                    localized:
                        "The license service couldn't be reached. Check your internet connection and try again."
                )
            case .notConfigured:
                String(localized: "This build of Vitrine can't activate licenses.")
            case .recordedSeatNeedsRelease:
                String(
                    localized:
                        "This Mac still has a recorded license seat. Release it in Settings ▸ About, then try again."
                )
            case .busy:
                String(localized: "An activation is already in progress.")
            case .persistenceFailed:
                String(
                    localized:
                        "The license was accepted, but Vitrine couldn't store it on this Mac. Try again."
                )
            }
        }
    }

    /// Secret-free state for the About pane's direct-download license section.
    enum DirectLicenseManagementState: Equatable {
        case unavailable
        case active
        /// A valid token and non-secret seat reference migrated from another Mac without its
        /// device-only Keychain record; the user can reactivate here and release the previous Mac.
        case migrated
        /// A valid token issued before instance records were introduced.
        case legacy
        /// A provider seat exists but local entitlement persistence/cleanup needs retrying.
        case cleanupNeeded
    }
#endif

/// A gated PRO capability. Each case carries its own paywall copy so the
/// `PaywallSheet` reads its title and blurb straight from the feature the user
/// tried to use.
enum ProFeature: String, CaseIterable, Sendable {
    /// User logo + handle + accent color + watermark applied in one click.
    case brandKit
    /// One capture exported to many platform sizes in a single pass.
    case multiSizeExport
    /// A long snippet split into numbered slides for a carousel post.
    /// Unlocks with the same tier as everything else; a distinct case so the paywall
    /// describes the feature the user actually tapped.
    case carouselExport
    /// The `vitrine` CLI, Shortcuts, and folder batch rendering.
    case automation
    /// The richer browser and device frames for beautified images. The plain image
    /// and macOS window frame stay free.
    case advancedFrames

    /// The paywall headline for this feature.
    var paywallTitle: String {
        switch self {
        case .brandKit: String(localized: "Brand Kit")
        case .multiSizeExport: String(localized: "Multi-size export")
        case .carouselExport: String(localized: "Carousel export")
        case .automation: String(localized: "Automation")
        case .advancedFrames: String(localized: "Image frames")
        }
    }

    /// The one-line paywall description of what the feature adds.
    var paywallBlurb: String {
        switch self {
        case .brandKit:
            String(localized: "Add your logo, handle, and accent color to every snapshot.")
        case .multiSizeExport:
            String(localized: "Export one capture to every platform size in a single pass.")
        case .carouselExport:
            String(localized: "Split a long snippet into numbered slides for a carousel post.")
        case .automation:
            String(
                localized: "Unlock the vitrine command line, Shortcuts, and folder batch rendering."
            )
        case .advancedFrames:
            String(localized: "Frame screenshots in a browser window and more.")
        }
    }
}

/// Resolves the current PRO entitlement for a build. Implementations are the
/// real StoreKit and license-key providers, plus the free default and
/// the test/dev fakes. `cachedIsPro` must be a synchronous, offline read (used at boot);
/// `currentIsPro()` may do async work (a StoreKit query, a token re-check).
protocol EntitlementProvider {
    /// The last known PRO state, readable instantly and offline at launch.
    var cachedIsPro: Bool { get }
    /// The freshly-resolved PRO state, awaited on a refresh.
    func currentIsPro() async -> Bool
    /// Starts a purchase (the App Store IAP). Providers without a purchase flow no-op.
    func purchase() async -> PurchaseOutcome
    /// Storefront-localized price; nil when no offer is available.
    func purchaseDisplayPrice() async -> String?
    /// Restores prior purchases (the App Store requirement). Providers without one no-op.
    func restore() async -> Bool
}

/// An entitlement provider that can report out-of-band state changes, such as
/// StoreKit transactions completed on another device or later revoked.
protocol LiveEntitlementProvider: EntitlementProvider {
    func startObservingUpdates(onChange: @escaping @MainActor () -> Void)
}

extension EntitlementProvider {
    /// Default no-ops, so only the StoreKit provider implements a real purchase/restore and
    /// `Entitlements` need not downcast to it.
    func purchaseDisplayPrice() async -> String? { nil }
    func purchase() async -> PurchaseOutcome { .cancelled }
    func restore() async -> Bool { cachedIsPro }
}

/// The always-free provider used by tests, unsupported build flavors, and providers without
/// a purchase/license flow.
struct FreeProvider: EntitlementProvider {
    var cachedIsPro: Bool { false }
    func currentIsPro() async -> Bool { false }
}

#if DEBUG
    /// A Debug-only local unlock: PRO is always on. Compiled **only** into Debug
    /// builds (`#if DEBUG`), so it is physically absent from any release binary — the
    /// "bypass locally, never in releases" guarantee. Activated via `VITRINE_PRO_UNLOCK=1`
    /// in `Entitlements.defaultProvider()`. Tests inject their own fake instead of this.
    struct DebugUnlockProvider: EntitlementProvider {
        var cachedIsPro: Bool { true }
        func currentIsPro() async -> Bool { true }
    }
#endif
