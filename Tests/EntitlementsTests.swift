import AppKit
import CryptoKit
import Foundation
import SwiftUI
import Testing
import VitrineDomain

@testable import Vitrine

/// the PRO entitlement core: provider-backed `isPro`, per-feature unlock, async
/// refresh, and the guardrail that the local Debug unlock can never ship.
@Suite("PRO entitlement core")
@MainActor
struct EntitlementsTests {
    /// The injectable fake the test contract needs: a controllable provider with separate
    /// cached (boot) and live (refresh) values.
    final class FakeProvider: EntitlementProvider {
        var cachedIsPro: Bool
        var liveIsPro: Bool
        init(cached: Bool, live: Bool? = nil) {
            self.cachedIsPro = cached
            self.liveIsPro = live ?? cached
        }
        func currentIsPro() async -> Bool { liveIsPro }
    }

    final class LiveFakeProvider: @MainActor LiveEntitlementProvider {
        var cachedIsPro: Bool
        var liveIsPro: Bool
        private(set) var refreshCount = 0
        private var onChange: (@MainActor () -> Void)?

        init(cached: Bool, live: Bool? = nil) {
            self.cachedIsPro = cached
            self.liveIsPro = live ?? cached
        }

        func currentIsPro() async -> Bool {
            refreshCount += 1
            return liveIsPro
        }

        func startObservingUpdates(onChange: @escaping @MainActor () -> Void) {
            self.onChange = onChange
        }

        func sendUpdate() {
            onChange?()
        }
    }

    @Test func bootSeedsIsProFromTheCachedFlag() {
        #expect(Entitlements(provider: FakeProvider(cached: true)).isPro)
        #expect(!Entitlements(provider: FakeProvider(cached: false)).isPro)
    }

    @Test func everyFeatureFollowsTheProFlag() {
        let pro = Entitlements(provider: FakeProvider(cached: true))
        let free = Entitlements(provider: FakeProvider(cached: false))
        for feature in ProFeature.allCases {
            #expect(pro.isUnlocked(feature))
            #expect(!free.isUnlocked(feature))
        }
    }

    @Test func refreshPublishesTheLiveProviderValue() async {
        let entitlements = Entitlements(provider: FakeProvider(cached: false, live: true))
        #expect(!entitlements.isPro)  // seeded from the cached flag at boot
        await entitlements.refresh()
        #expect(entitlements.isPro)  // updated to the live value
    }

    @Test func liveUpdatesRefreshTheOwningEntitlementGraph() async {
        let provider = LiveFakeProvider(cached: false)
        let entitlements = Entitlements(provider: provider)

        entitlements.startLiveUpdates()
        #expect(await eventually { provider.refreshCount == 1 })
        #expect(!entitlements.isPro)

        provider.liveIsPro = true
        provider.sendUpdate()

        #expect(await eventually { entitlements.isPro })
        #expect(provider.refreshCount == 2)
    }

    @Test func gatedControlsAnnounceThePROrequirementUntilUnlocked() {
        let locked = Entitlements(provider: FakeProvider(cached: false))
        let unlocked = Entitlements(provider: FakeProvider(cached: true))
        for feature in ProFeature.allCases {
            #expect(locked.proRequirementValue(for: feature) == Text("Requires PRO"))
            #expect(unlocked.proRequirementValue(for: feature) == Text(verbatim: ""))
        }
    }

    @Test func theFreeProviderLocksEverything() async {
        let entitlements = Entitlements(provider: FreeProvider())
        #expect(!entitlements.isPro)
        await entitlements.refresh()
        #expect(!entitlements.isPro)
    }

    @Test func everyFeatureHasNonEmptyPaywallCopy() {
        for feature in ProFeature.allCases {
            #expect(!feature.paywallTitle.isEmpty)
            #expect(!feature.paywallBlurb.isEmpty)
        }
    }

    /// Guardrail: the local PRO unlock must be Debug-only so it can never ship.
    /// Source-scan the entitlement file to prove `DebugUnlockProvider` is wrapped in a
    /// `#if DEBUG` block — a release compile therefore contains no unlock path at all.
    @Test func debugUnlockProviderIsCompiledOutOfRelease() throws {
        let source = try String(
            contentsOf: Self.repoFile("Vitrine", "Pro", "Entitlements.swift"), encoding: .utf8)
        let lines = source.components(separatedBy: "\n")
        let declIndex = try #require(
            lines.firstIndex { $0.contains("struct DebugUnlockProvider") },
            "DebugUnlockProvider should be present in the source")
        let nearestConditional = lines[..<declIndex].last {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("#if")
        }
        #expect(
            nearestConditional?.contains("#if DEBUG") == true,
            "DebugUnlockProvider must be inside #if DEBUG so it never ships in a release build")
    }

    #if DEBUG && VITRINE_DIRECT_DOWNLOAD
        @Test func managedLicenseUIFixtureRequiresExplicitIsolation() {
            #expect(
                ManagedLicenseUITestFixture.makeEntitlements(environment: [:]) == nil)
            #expect(
                ManagedLicenseUITestFixture.makeEntitlements(
                    environment: [
                        ManagedLicenseUITestFixture.environmentKey: "1"
                    ]) == nil)
            #expect(
                ManagedLicenseUITestFixture.makeEntitlements(
                    environment: ["VITRINE_USER_DEFAULTS_SUITE": "isolated"]) == nil)
            #expect(
                ManagedLicenseUITestFixture.makeEntitlements(
                    environment: [
                        ManagedLicenseUITestFixture.environmentKey: "1",
                        "VITRINE_USER_DEFAULTS_SUITE": "   ",
                    ]) == nil)
        }

        @Test func failedActivationUIFixtureRetainsThePartialTokenWithoutReportingSuccess()
            async throws
        {
            #expect(
                ManagedLicenseUITestFixture.makeEntitlements(environment: [
                    ManagedLicenseUITestFixture.environmentKey: "activation-persistence-failure"
                ]) == nil)
            let entitlements = try #require(
                ManagedLicenseUITestFixture.makeEntitlements(environment: [
                    ManagedLicenseUITestFixture.environmentKey: "activation-persistence-failure",
                    "VITRINE_USER_DEFAULTS_SUITE": "isolated-activation-failure-test",
                ]))
            #expect(!entitlements.isPro)
            #expect(!(await entitlements.activate(licenseKey: "vitrine-ui-test-key")).succeeded)
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .active)
        }

        @Test func paywallKeepsOnlyAPartialActivationFailureOpenAfterUnlock() {
            // A failure while locked (a refused concurrent request, a bad key) must not keep
            // the sheet open once another activation unlocks PRO.
            var lockedFailure = PaywallActivationState()
            lockedFailure.begin()
            #expect(!lockedFailure.dismissesOnUnlock(isPro: true))
            lockedFailure.finish(.invalidKey, isPro: false)
            #expect(lockedFailure.failed)
            #expect(lockedFailure.dismissesOnUnlock(isPro: true))

            var partial = PaywallActivationState()
            partial.begin()
            partial.finish(.persistenceFailed, isPro: true)
            #expect(!partial.dismissesOnUnlock(isPro: true))
            partial.begin()
            #expect(!partial.failed)
            partial.finish(.activated, isPro: true)
            #expect(partial.dismissesOnUnlock(isPro: true))
        }

        @Test func aPartialActivationTellsTheUserTheLicenseWasNotStored() {
            #expect(
                LicenseActivationResult.persistenceFailed.message
                    == String(
                        localized:
                            "The license was accepted, but Vitrine couldn't store it on this Mac. Try again."
                    ))
        }

        @Test func managedLicenseUIFixtureRejectsAnUnknownKey() async throws {
            let entitlements = try #require(
                ManagedLicenseUITestFixture.makeEntitlements(environment: [
                    ManagedLicenseUITestFixture.environmentKey: "activation-success",
                    "VITRINE_USER_DEFAULTS_SUITE": "isolated-activation-invalid-key-test",
                ]))
            #expect(await entitlements.activate(licenseKey: "not-the-fixture-key") == .invalidKey)
            #expect(!entitlements.isPro)
        }

        @Test func managedLicenseUIFixtureRelocksThroughTheDefaultService() async {
            let entitlements = Entitlements.makeDefault(
                environment: [
                    ManagedLicenseUITestFixture.environmentKey: "1",
                    "VITRINE_USER_DEFAULTS_SUITE": "isolated-managed-license-test",
                ])

            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .active)
            #expect(await entitlements.deactivateLicense() == .deactivated)
            #expect(!entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .unavailable)
        }

        @Test func managedLicenseUIFixtureCannotDriftIntoProductionOrRealCredentials() throws {
            let fixture = try String(
                contentsOf: Self.repoFile(
                    "Vitrine", "Pro", "ManagedLicenseUITestFixture.swift"),
                encoding: .utf8)
            let environmentRoot = try String(
                contentsOf: Self.repoFile("Vitrine", "App", "AppEnvironment.swift"),
                encoding: .utf8)
            let uiTests = try String(
                contentsOf: Self.repoFile("UITests", "VitrineUITests.swift"), encoding: .utf8)

            #expect(fixture.hasPrefix("#if DEBUG && VITRINE_DIRECT_DOWNLOAD"))
            #expect(fixture.contains("VITRINE_MANAGED_LICENSE_UI_TEST"))
            #expect(fixture.contains("VITRINE_USER_DEFAULTS_SUITE"))
            #expect(fixture.contains("KeychainLicenseStore") == false)
            #expect(fixture.contains("KeychainLicenseActivationRecordStore") == false)
            #expect(fixture.contains("PolarValidator") == false)
            #expect(fixture.contains("URLSession") == false)
            #expect(environmentRoot.contains("entitlements ?? Entitlements.makeDefault()"))
            #expect(uiTests.contains("VITRINE_MANAGED_LICENSE_UI_TEST"))
        }
    #endif

    private static func repoFile(_ components: String...) -> URL {
        components.reduce(
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()  // Tests/
                .deletingLastPathComponent()  // repo root
        ) { $0.appendingPathComponent($1) }
    }

    private func eventually(_ predicate: () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if predicate() { return true }
            await Task.yield()
        }
        return predicate()
    }
}

/// The App Store StoreKit provider. StoreKit itself is still certified with an Xcode
/// `.storekit` configuration before distribution; the injected client keeps the provider's
/// caching, purchase, restore, and observer lifecycle deterministic in the normal suite.
@Suite("StoreKit PRO provider")
@MainActor
struct StoreKitProviderTests {
    private final class ClientSpy {
        struct FixtureError: Error {}

        var displayPrice: String?
        var priceError: Error?
        var priceProductIDs: [String] = []
        var currentResults: [Bool] = []
        var purchaseResult: StoreKitClient.PurchaseResult = .failed
        var purchaseError: Error?
        var syncError: Error?

        var currentProductIDs: [String] = []
        var purchaseProductIDs: [String] = []
        var syncCount = 0
        var updateHandlers: [@MainActor () -> Void] = []
        var updateTasks: [Task<Void, Never>] = []

        var client: StoreKitClient {
            StoreKitClient(
                displayPrice: { productID in
                    self.priceProductIDs.append(productID)
                    if let error = self.priceError { throw error }
                    return self.displayPrice
                },
                currentIsPro: { productID in
                    self.currentProductIDs.append(productID)
                    return self.currentResults.isEmpty ? false : self.currentResults.removeFirst()
                },
                purchase: { productID in
                    self.purchaseProductIDs.append(productID)
                    if let purchaseError = self.purchaseError { throw purchaseError }
                    return self.purchaseResult
                },
                sync: {
                    self.syncCount += 1
                    if let syncError = self.syncError { throw syncError }
                },
                observeUpdates: { handler in
                    self.updateHandlers.append(handler)
                    let task = Task<Void, Never> {
                        try? await Task.sleep(for: .seconds(60))
                    }
                    self.updateTasks.append(task)
                    return task
                })
        }
    }

    #if DEBUG
        @Test func managedStoreFixtureRequiresExplicitIsolation() async throws {
            #expect(ManagedStoreUITestFixture.makeEntitlements(environment: [:]) == nil)
            #expect(
                ManagedStoreUITestFixture.makeEntitlements(environment: [
                    ManagedStoreUITestFixture.environmentKey: "price-retry"
                ]) == nil)
            let suite = "StorePriceFixture-\(UUID().uuidString)"
            let entitlements = try #require(
                ManagedStoreUITestFixture.makeEntitlements(
                    environment: [
                        ManagedStoreUITestFixture.environmentKey: "price-retry",
                        "VITRINE_USER_DEFAULTS_SUITE": suite,
                    ], defaults: testDefaults()))
            #expect(await entitlements.purchaseDisplayPrice() == nil)
            #expect(await entitlements.purchaseDisplayPrice() == "12,34 €")
            #expect(!entitlements.isPro)
            #expect(await entitlements.purchase() == .cancelled)
            #expect(!entitlements.isPro)
            await entitlements.restorePurchases()
            #expect(entitlements.isPro)
        }

        @Test func managedStoreFixtureScenariosControlThePriceOffer() async throws {
            func fixture(_ scenario: String) -> Entitlements? {
                ManagedStoreUITestFixture.makeEntitlements(
                    environment: [
                        ManagedStoreUITestFixture.environmentKey: scenario,
                        "VITRINE_USER_DEFAULTS_SUITE": "StorePriceFixture-\(UUID().uuidString)",
                    ], defaults: testDefaults())
            }
            #expect(fixture("price-unknown") == nil)
            let available = try #require(fixture("price-available"))
            #expect(await available.purchaseDisplayPrice() == "12,34 €")
            let unavailable = try #require(fixture("price-unavailable"))
            #expect(await unavailable.purchaseDisplayPrice() == nil)
            #expect(await unavailable.purchaseDisplayPrice() == nil)
        }
    #endif

    @Test(arguments: ["12,34 €", "CHF 12.34", "¥1,234"])
    func storefrontPriceIsPreservedWithoutInventingOrReformattingIt(price: String) async {
        let spy = ClientSpy()
        spy.displayPrice = price
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)
        let entitlements = Entitlements(provider: provider)
        #expect(await entitlements.purchaseDisplayPrice() == price)
        #expect(spy.priceProductIDs == [StoreKitProvider.productID])
        #expect(spy.purchaseProductIDs.isEmpty)
        #expect(!entitlements.isPro)
    }

    @Test func missingOrFailedPriceNeverFallsBackToAnInventedAmount() async {
        let spy = ClientSpy()
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)
        #expect(await provider.purchaseDisplayPrice() == nil)
        spy.priceError = ClientSpy.FixtureError()
        #expect(await provider.purchaseDisplayPrice() == nil)
        #expect(await Entitlements(provider: FreeProvider()).purchaseDisplayPrice() == nil)
        #expect(spy.purchaseProductIDs.isEmpty)
    }

    @Test func startsFromTheOfflineCacheAndExposesTheConfiguredProduct() {
        let defaults = testDefaults()
        defaults.set(true, forKey: "proStoreKitCachedIsPro")
        let provider = StoreKitProvider(defaults: defaults, client: ClientSpy().client)

        #expect(provider.cachedIsPro)
        #expect(StoreKitProvider.productID == "com.johnny4young.vitrine.pro")
    }

    @Test func currentEntitlementReplacesTheOfflineCache() async {
        let defaults = testDefaults()
        let spy = ClientSpy()
        spy.currentResults = [true, false]
        let provider = StoreKitProvider(defaults: defaults, client: spy.client)

        #expect(await provider.currentIsPro())
        #expect(provider.cachedIsPro)
        #expect(await provider.currentIsPro() == false)
        #expect(!provider.cachedIsPro)
        #expect(spy.currentProductIDs == [StoreKitProvider.productID, StoreKitProvider.productID])
    }

    @Test(arguments: [false, true])
    func completedPurchaseTrustsOnlyTheRefreshedEntitlement(isVerified: Bool) async {
        let spy = ClientSpy()
        spy.purchaseResult = .completed
        spy.currentResults = [isVerified]
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)

        let outcome = await provider.purchase()

        #expect(outcome == (isVerified ? .unlocked : .failed))
        #expect(spy.purchaseProductIDs == [StoreKitProvider.productID])
        #expect(spy.currentProductIDs == [StoreKitProvider.productID])
        #expect(provider.cachedIsPro == isVerified)
    }

    @Test(arguments: [
        (StoreKitClient.PurchaseResult.userCancelled, PurchaseOutcome.cancelled),
        (.pending, .pending),
    ])
    func cancellationAndPendingDoNotUnlock(
        result: StoreKitClient.PurchaseResult, expected: PurchaseOutcome
    ) async {
        let spy = ClientSpy()
        spy.purchaseResult = result
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)

        #expect(await provider.purchase() == expected)
        #expect(spy.currentProductIDs.isEmpty)
    }

    @Test func storeKitFailureAndThrownErrorFailWithoutUnlocking() async {
        let spy = ClientSpy()
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)

        #expect(await provider.purchase() == .failed)
        spy.purchaseError = ClientSpy.FixtureError()
        #expect(await provider.purchase() == .failed)
        #expect(spy.currentProductIDs.isEmpty)
        #expect(!provider.cachedIsPro)
    }

    @Test(arguments: [false, true])
    func restoreRefreshesAfterSyncEvenWhenSyncFails(syncFails: Bool) async {
        let spy = ClientSpy()
        spy.currentResults = [true]
        if syncFails { spy.syncError = ClientSpy.FixtureError() }
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)

        #expect(await provider.restore())
        #expect(spy.syncCount == 1)
        #expect(spy.currentProductIDs == [StoreKitProvider.productID])
        #expect(provider.cachedIsPro)
    }

    @Test func replacingTheUpdateObserverCancelsTheOldTask() async throws {
        let spy = ClientSpy()
        let provider = StoreKitProvider(defaults: testDefaults(), client: spy.client)
        var firstChanges = 0
        var secondChanges = 0

        provider.startObservingUpdates { firstChanges += 1 }
        let firstTask = try #require(spy.updateTasks.first)
        provider.startObservingUpdates { secondChanges += 1 }

        #expect(firstTask.isCancelled)
        #expect(spy.updateTasks.count == 2)
        #expect(spy.updateHandlers.count == 2)
        spy.updateHandlers[1]()
        #expect(firstChanges == 0)
        #expect(secondChanges == 1)
    }

    @Test func releasingTheProviderCancelsItsUpdateObserver() throws {
        let spy = ClientSpy()
        var provider: StoreKitProvider? = StoreKitProvider(
            defaults: testDefaults(), client: spy.client)
        weak let releasedProvider = provider
        provider?.startObservingUpdates {}
        let task = try #require(spy.updateTasks.first)

        provider = nil

        #expect(releasedProvider == nil)
        #expect(task.isCancelled)
    }
}

/// the direct-download license-key provider: offline Ed25519 token verification,
/// tamper rejection, and the local activate/deactivate round-trip. The external published-DMG
/// activation journey is certified separately by the release QA runbook; these pin the offline
/// crypto the CLI also relies on.
@Suite("License key PRO provider")
@MainActor
struct LicenseKeyTests {
    @Test func aMintedTokenVerifiesAndTamperingIsRejected() throws {
        let key = Curve25519.Signing.PrivateKey()
        let verifier = LicenseVerifier(publicKey: key.publicKey)
        let token = try LicenseSigner.sign(
            LicenseToken(
                licenseID: "ABC-123", issuedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            with: key)
        #expect(verifier.verify(token)?.licenseID == "ABC-123")
        // A tampered token and a token signed by a different key are both refused.
        #expect(verifier.verify("tampered." + token) == nil)
        let wrongKey = LicenseVerifier(publicKey: Curve25519.Signing.PrivateKey().publicKey)
        #expect(wrongKey.verify(token) == nil)
    }

    @Test func swappedPayloadsAndMalformedTokensNeverVerify() throws {
        let key = Curve25519.Signing.PrivateKey()
        let verifier = LicenseVerifier(publicKey: key.publicKey)
        let first = try LicenseSigner.sign(
            LicenseToken(licenseID: "FIRST", issuedAt: .now), with: key)
        let second = try LicenseSigner.sign(
            LicenseToken(licenseID: "SECOND", issuedAt: .now), with: key)
        let firstParts = first.split(separator: ".")
        let secondParts = second.split(separator: ".")
        for token in [
            "", ".", "invalid", "!.!", first + ".extra",
            String(firstParts[0]) + "." + String(secondParts[1]),
            String(secondParts[0]) + "." + String(firstParts[1]),
            "." + String(firstParts[1]), String(firstParts[0]) + ".",
        ] {
            #expect(verifier.verify(token) == nil)
        }
        let malformedPayload = Data("{}".utf8)
        let signedMalformed =
            malformedPayload.base64EncodedString() + "."
            + (try key.signature(for: malformedPayload)).base64EncodedString()
        #expect(verifier.verify(signedMalformed) == nil)
    }

    @Test func embeddedVerifierRejectsForeignTokens() throws {
        // No foreign-signed token validates against the embedded production public key, so a
        // forged or hand-edited token cannot unlock PRO. Only a token the
        // app minted with the matching, build-injected private key verifies.
        let foreignKey = Curve25519.Signing.PrivateKey()
        let token = try LicenseSigner.sign(
            LicenseToken(
                licenseID: "FOREIGN", issuedAt: Date(timeIntervalSince1970: 1_700_000_000)),
            with: foreignKey)
        #expect(LicenseVerifier.embedded.verify(token) == nil)
    }

    @Test func embeddedPublicKeyIsThePinnedProductionKey() throws {
        // The embedded verifier must be the fixed production public key: silent key
        // drift would lock out paying users because their
        // real-key-signed tokens would stop verifying), so pin the exact bytes here.
        // Update this literal only alongside a deliberate key rotation.
        #expect(
            try #require(LicenseVerifier.embedded.publicKey).rawRepresentation
                .base64EncodedString()
                == "GBiLsURlP+jwJGvfAJUAxTACaZbObIVBnBurkOQ+Fd0=")
    }

    @Test func malformedConfiguredPublicKeyRejectsEveryTokenWithoutTerminating() throws {
        let signer = Curve25519.Signing.PrivateKey()
        let token = try LicenseSigner.sign(
            LicenseToken(licenseID: "LOCAL", issuedAt: .now), with: signer)
        let verifier = LicenseVerifier(publicKeyBase64: "not-a-public-key")

        #expect(verifier.publicKey == nil)
        #expect(verifier.verify(token) == nil)
    }

    #if VITRINE_DIRECT_DOWNLOAD
        /// An in-memory token store so the provider round-trip is tested without touching the
        /// real Keychain (the Keychain store itself is exercised manually).
        final class InMemoryTokenStore: LicenseTokenStore {
            private(set) var token: String?
            var rejectsClear = false
            var rejectsWrite = false

            init(token: String? = nil) {
                self.token = token
            }

            func read() -> String? { token }
            func write(_ token: String?) -> Bool {
                if token == nil, rejectsClear { return false }
                if token != nil, rejectsWrite { return false }
                self.token = token
                return true
            }
        }

        final class InMemoryActivationRecordStore: LicenseActivationRecordStore {
            private(set) var record: LicenseActivationRecord?
            var rejectsClear = false
            var rejectsWrite = false

            init(record: LicenseActivationRecord? = nil) {
                self.record = record
            }

            func read() -> LicenseActivationRecord? { record }
            func write(_ record: LicenseActivationRecord?) -> Bool {
                if record == nil, rejectsClear { return false }
                if record != nil, rejectsWrite { return false }
                self.record = record
                return true
            }
        }

        nonisolated struct StubDeactivator: LicenseKeyDeactivator {
            let result: Result<Void, LicenseDeactivationError>

            func deactivate(licenseKey: String, instanceID: String) async throws {
                try result.get()
            }
        }

        actor RecordingValidator: LicenseKeyValidator {
            private(set) var callCount = 0
            let result: Result<LicenseActivation, LicenseActivationError>

            init(result: Result<LicenseActivation, LicenseActivationError>) {
                self.result = result
            }

            func activate(
                licenseKey: String, instanceName: String
            ) async throws -> LicenseActivation {
                callCount += 1
                return try result.get()
            }
        }

        actor ControlledValidator: LicenseKeyValidator {
            private var didStart = false
            private var startWaiter: CheckedContinuation<Void, Never>?
            private var response: CheckedContinuation<LicenseActivation, Error>?

            func activate(
                licenseKey: String, instanceName: String
            ) async throws -> LicenseActivation {
                didStart = true
                startWaiter?.resume()
                startWaiter = nil
                return try await withCheckedThrowingContinuation { response = $0 }
            }

            func waitUntilStarted() async {
                if didStart { return }
                await withCheckedContinuation { startWaiter = $0 }
            }

            func succeed() {
                response?.resume(
                    returning: LicenseActivation(
                        licenseID: "FIRST", instanceID: "first-instance", status: "active"))
                response = nil
            }
        }

        @Test func defaultActivationWithoutASigningKeyStaysFree() async throws {
            // The production service must stop before contacting the provider on a host
            // without an injected key; fail loudly rather than reach the network.
            try #require(LicenseSigningKey.embedded == nil)
            let cliURL = tempTokenURL()
            defer { try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent()) }
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(), activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: Curve25519.Signing.PrivateKey().publicKey),
                cliTokenFile: CLITokenFile(url: cliURL))
            let entitlements = Entitlements(provider: provider)
            #expect(await entitlements.activate(licenseKey: "ANY-KEY") == .notConfigured)
            #expect(!entitlements.isPro)
        }

        @Test func concurrentActivationDoesNotConsumeAnotherSeat() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let tokenStore = InMemoryTokenStore()
            let recordStore = InMemoryActivationRecordStore()
            let cliURL = tempTokenURL()
            defer { try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent()) }
            let provider = LicenseKeyProvider(
                store: tokenStore, activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliURL))
            let entitlements = Entitlements(provider: provider)
            let firstValidator = ControlledValidator()
            let first = Task {
                await entitlements.activate(
                    licenseKey: "FIRST-KEY",
                    using:
                        LicenseActivationService(validator: firstValidator, signingKey: key))
            }
            await firstValidator.waitUntilStarted()
            let secondValidator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "SECOND", instanceID: "second-instance", status: "active")))
            let second = await entitlements.activate(
                licenseKey: "SECOND-KEY",
                using:
                    LicenseActivationService(validator: secondValidator, signingKey: key))
            // Release the suspended operation before assertions can throw.
            await firstValidator.succeed()
            let firstSucceeded = await first.value
            #expect(second == .busy)
            #expect(await secondValidator.callCount == 0)
            #expect(firstSucceeded == .activated)
            #expect(recordStore.record?.licenseID == "FIRST")
            #expect(provider.cachedIsPro)
            let mirrored = try String(contentsOf: cliURL, encoding: .utf8)
            #expect(
                LicenseVerifier(publicKey: key.publicKey).verify(mirrored)?.licenseID == "FIRST")
        }

        actor ControlledDeactivator: LicenseKeyDeactivator {
            private var didStart = false
            private var startWaiter: CheckedContinuation<Void, Never>?
            private var response: CheckedContinuation<Void, Error>?

            func deactivate(licenseKey: String, instanceID: String) async throws {
                didStart = true
                startWaiter?.resume()
                startWaiter = nil
                try await withCheckedThrowingContinuation { continuation in
                    response = continuation
                }
            }

            func waitUntilStarted() async {
                if didStart { return }
                await withCheckedContinuation { continuation in
                    startWaiter = continuation
                }
            }

            func succeed() {
                response?.resume(returning: ())
                response = nil
            }
        }

        @Test(arguments: ["record", "token", "mirror", "mirror-and-rollback"])
        func failedPersistenceDoesNotReportCompletedActivation(failure: String) async throws {
            let key = Curve25519.Signing.PrivateKey()
            let tokenStore = InMemoryTokenStore()
            let recordStore = InMemoryActivationRecordStore()
            tokenStore.rejectsWrite = failure == "token"
            tokenStore.rejectsClear = failure == "mirror-and-rollback"
            recordStore.rejectsWrite = failure == "record"
            let cliURL = tempTokenURL()
            let parent = cliURL.deletingLastPathComponent()
            defer { try? FileManager.default.removeItem(at: parent) }
            if failure.hasPrefix("mirror") {
                // A regular file cannot serve as the mirror's parent directory.
                try Data("not a directory".utf8).write(to: parent)
            }
            let provider = LicenseKeyProvider(
                store: tokenStore, activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliURL))
            let entitlements = Entitlements(provider: provider)
            let validator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "LOCAL", instanceID: "local-instance", status: "active")))
            let service = LicenseActivationService(validator: validator, signingKey: key)
            let completed = await entitlements.activate(licenseKey: "LOCAL-KEY", using: service)
            #expect(completed == .persistenceFailed)
            #expect(!FileManager.default.fileExists(atPath: cliURL.path))
            #expect((recordStore.record != nil) == (failure != "record"))
            #expect((tokenStore.token != nil) == (failure == "mirror-and-rollback"))
            #expect(entitlements.isPro == provider.cachedIsPro)
            // Persisted recovery state prevents retries from allocating another seat.
            if failure != "record" {
                _ = await entitlements.activate(licenseKey: "ANOTHER-KEY", using: service)
                #expect(await validator.callCount == 1)
            }
        }

        @Test func failedActivationReleasesTheInFlightGuardForRetry() async {
            let key = Curve25519.Signing.PrivateKey()
            let cliURL = tempTokenURL()
            defer { try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent()) }
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(), activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliURL))
            let entitlements = Entitlements(provider: provider)
            let failed = RecordingValidator(result: .failure(.network("simulated offline")))
            #expect(
                await entitlements.activate(
                    licenseKey: "LOCAL-KEY",
                    using:
                        LicenseActivationService(validator: failed, signingKey: key)) == .network)
            let retry = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "RETRY", instanceID: "retry-instance", status: "active")))
            #expect(
                await entitlements.activate(
                    licenseKey: "LOCAL-KEY",
                    using:
                        LicenseActivationService(validator: retry, signingKey: key)) == .activated)
            #expect(await failed.callCount == 1)
            #expect(await retry.callCount == 1)
        }

        @Test func providerUnlocksWithAValidTokenAndClearsOnDeactivation() throws {
            let key = Curve25519.Signing.PrivateKey()
            let recordStore = InMemoryActivationRecordStore()
            let cliTokenURL = tempTokenURL()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliTokenURL))
            #expect(!provider.cachedIsPro)
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: "L1", issuedAt: Date(timeIntervalSince1970: 1_700_000_000)),
                with: key)
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY", licenseID: "L1", instanceID: "instance-1"))
            #expect(provider.setActivation(signedToken: token, record: record))
            #expect(provider.cachedIsPro)
            #expect(provider.activationRecordForDeactivation == record)
            #expect(FileManager.default.fileExists(atPath: cliTokenURL.path))
            #expect(provider.clearActivation(ifMatching: record) == .cleared)
            #expect(!provider.cachedIsPro)
            #expect(recordStore.record == nil)
            #expect(!FileManager.default.fileExists(atPath: cliTokenURL.path))
        }

        @Test func providerRejectsATokenFromAnotherLicense() throws {
            let key = Curve25519.Signing.PrivateKey()
            let recordStore = InMemoryActivationRecordStore()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tempTokenURL()))
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: "OTHER", issuedAt: .now), with: key)
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY", licenseID: "L1", instanceID: "instance-1"))

            #expect(!provider.setActivation(signedToken: token, record: record))
            #expect(!provider.cachedIsPro)
            #expect(recordStore.record == nil)
        }

        @Test func recoverableSeatRecordCannotBeOverwrittenOrConsumeAnotherSeat() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let oldRecord = try #require(
                LicenseActivationRecord(
                    licenseKey: "OLD-KEY", licenseID: "OLD", instanceID: "old-instance"))
            let recordStore = InMemoryActivationRecordStore(record: oldRecord)
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tempTokenURL()))
            let entitlements = Entitlements(provider: provider)
            let validator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "NEW", instanceID: "new-instance", status: "active")))
            let service = LicenseActivationService(
                validator: validator,
                signingKey: key)

            #expect(!entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .cleanupNeeded)
            let activationSucceeded = await entitlements.activate(
                licenseKey: "NEW-KEY", using: service)
            #expect(activationSucceeded == .recordedSeatNeedsRelease)
            #expect(await validator.callCount == 0)
            #expect(provider.activationRecordForDeactivation == oldRecord)

            let newToken = try LicenseSigner.sign(
                LicenseToken(licenseID: "NEW", issuedAt: .now), with: key)
            let newRecord = try #require(
                LicenseActivationRecord(
                    licenseKey: "NEW-KEY", licenseID: "NEW", instanceID: "new-instance"))
            #expect(!provider.setActivation(signedToken: newToken, record: newRecord))
            #expect(provider.activationRecordForDeactivation == oldRecord)
        }

        @Test func legacyTokenRemainsProWithoutInventingASeatRecord() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: "LEGACY", issuedAt: .now), with: key)
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(token: token),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tempTokenURL()))
            let entitlements = Entitlements(provider: provider)

            #expect(entitlements.isPro)
            #expect(provider.hasLegacyActivation)
            #expect(entitlements.directLicenseManagementState == .legacy)
            #expect(
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .success(()))))
                    == .notActivated)
            #expect(entitlements.isPro)
        }

        @Test(arguments: [
            LicenseDeactivationError.network("offline"),
            .refused("provider refusal"),
        ])
        func inconclusiveDeactivationPreservesEveryLocalCredential(
            failure: LicenseDeactivationError
        ) async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)

            let outcome = await entitlements.deactivateLicense(
                using: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(failure))))

            #expect(outcome == (failure == .network("offline") ? .network : .refused))
            #expect(entitlements.isPro)
            #expect(fixture.provider.activationRecordForDeactivation == fixture.record)
            #expect(FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
        }

        @Test(arguments: [false, true])
        func conclusiveDeactivationRelocksAppAndCLI(alreadyInactive: Bool) async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            let result: Result<Void, LicenseDeactivationError> =
                alreadyInactive
                ? .failure(.alreadyInactive)
                : .success(())

            let outcome = await entitlements.deactivateLicense(
                using: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: result)))

            #expect(outcome == (alreadyInactive ? .alreadyInactive : .deactivated))
            #expect(!entitlements.isPro)
            #expect(fixture.provider.activationRecordForDeactivation == nil)
            #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
        }

        @Test func localCleanupFailurePreservesARecoverableRecord() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            fixture.tokenStore.rejectsClear = true
            let entitlements = Entitlements(provider: fixture.provider)

            let outcome = await entitlements.deactivateLicense(
                using: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .success(()))))

            #expect(outcome == .localCleanupFailed)
            #expect(entitlements.isPro)
            #expect(fixture.provider.activationRecordForDeactivation == fixture.record)
            #expect(FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
        }

        @Test func suspendedDeactivationCannotClearANewerActivation() async throws {
            let fixture = try activeFixture(licenseID: "OLD")
            let entitlements = Entitlements(provider: fixture.provider)
            let controlled = ControlledDeactivator()
            let task = Task {
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(deactivator: controlled))
            }
            await controlled.waitUntilStarted()

            let key = fixture.key
            let newToken = try LicenseSigner.sign(
                LicenseToken(licenseID: "NEW", issuedAt: .now), with: key)
            let newRecord = try #require(
                LicenseActivationRecord(
                    licenseKey: "NEW-KEY", licenseID: "NEW", instanceID: "new-instance"))
            // Simulate an out-of-band recovery removing the old record while its request is
            // suspended. The provider can then accept a genuinely newer activation, and the
            // stale response must still compare-and-refuse rather than clearing it.
            #expect(fixture.recordStore.write(nil))
            #expect(
                fixture.provider.setActivation(
                    signedToken: newToken,
                    record: newRecord))

            await controlled.succeed()
            #expect(await task.value == .superseded)
            #expect(fixture.provider.cachedIsPro)
            #expect(fixture.provider.activationRecordForDeactivation == newRecord)
        }

        @Test func aboutPaneUsesAConfirmingLicenseJourneyThatOutlivesThePane() throws {
            let root = try String(
                contentsOf: Self.repoFile("Vitrine", "Settings", "SettingsRootView.swift"),
                encoding: .utf8)
            let about = try String(
                contentsOf: Self.repoFile("Vitrine", "Settings", "AboutSettingsView.swift"),
                encoding: .utf8)
            #expect(root.contains("entitlements: environment.entitlements"))
            #expect(about.contains(".confirmationDialog("))
            #expect(about.contains("entitlements.startLicenseDeactivation()"))
            #expect(about.contains("unacknowledgedDeactivationOutcome"))
            #expect(about.contains("deactivate-license-button"))
            #expect(about.contains("SecureField") == false)
        }

        @Test func startedDeactivationKeepsItsOutcomeUntilAcknowledged() async throws {
            let fixture = try activeFixture(licenseID: "PANE")
            let entitlements = Entitlements(provider: fixture.provider)
            let service = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .success(())))

            let task = try #require(entitlements.startLicenseDeactivation(using: service))
            #expect(entitlements.isDeactivatingLicense)
            #expect(entitlements.startLicenseDeactivation(using: service) == nil)
            await task.value

            #expect(!entitlements.isDeactivatingLicense)
            #expect(entitlements.unacknowledgedDeactivationOutcome == .deactivated)
            entitlements.acknowledgeDeactivationOutcome()
            #expect(entitlements.unacknowledgedDeactivationOutcome == nil)
        }

        @Test func activationReportsWhyItDidNotUnlock() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(), activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tempTokenURL()))
            let entitlements = Entitlements(provider: provider)
            let limited = RecordingValidator(result: .failure(.activationLimitReached))
            #expect(
                await entitlements.activate(
                    licenseKey: "KEY",
                    using: LicenseActivationService(validator: limited, signingKey: key))
                    == .limitReached)
            #expect(LicenseActivationResult.limitReached.message != nil)
            #expect(LicenseActivationResult.activated.message == nil)

            let recorded = try activeFixture(licenseID: "SEAT")
            let unrelated = RecordingValidator(result: .failure(.invalidKey))
            let withSeat = Entitlements(provider: recorded.provider)
            // An active seat is recorded, so activation stops before the provider.
            #expect(
                await withSeat.activate(
                    licenseKey: "OTHER",
                    using: LicenseActivationService(validator: unrelated, signingKey: key))
                    == .recordedSeatNeedsRelease)
            #expect(await unrelated.callCount == 0)
        }

        @Test func activationMirrorsNonSecretSeatReferenceAndClearsItAtomically() throws {
            let fixture = try activeFixture(licenseID: "SEAT-REF")
            let seatURL = LicenseSeatReferenceFile.siblingURL(forCLITokenURL: fixture.cliTokenURL)
            let rawJSON = try String(contentsOf: seatURL, encoding: .utf8)
            #expect(rawJSON.contains("SEAT-REF"))
            #expect(rawJSON.contains("instance-SEAT-REF"))
            // Raw license key must never be written to the migratable container file.
            #expect(!rawJSON.contains(fixture.record.licenseKey))

            #expect(fixture.provider.clearActivation(ifMatching: fixture.record) == .cleared)
            #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
            #expect(!FileManager.default.fileExists(atPath: seatURL.path))
            #expect(!fixture.provider.cachedIsPro)
        }

        @Test func migratedContainerTokenIsAdoptedAndCanReactivateAndReleasePreviousMac()
            async throws
        {
            // Simulate Old Mac activating PRO, then Migration Assistant copying only the
            // container files (`pro-license.token` and `pro-seat.json`) to a New Mac with
            // empty device-only Keychain stores.
            let oldMac = try activeFixture(licenseID: "MIG-1")
            let newMacTokenStore = InMemoryTokenStore()
            let newMacRecordStore = InMemoryActivationRecordStore()
            let newMacProvider = LicenseKeyProvider(
                store: newMacTokenStore,
                activationRecordStore: newMacRecordStore,
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            let newMacEntitlements = Entitlements(provider: newMacProvider)

            // App adopts the valid container token so GUI and CLI stay in agreement.
            #expect(newMacEntitlements.isPro)
            #expect(newMacTokenStore.read() != nil)
            #expect(newMacEntitlements.directLicenseManagementState == .migrated)
            #expect(
                newMacProvider.migratedSeatReference
                    == LicenseSeatReference(
                        licenseID: "MIG-1", instanceID: "instance-MIG-1"))

            // Tampered container token must never be adopted when Keychain is empty.
            let tamperedURL = tempTokenURL()
            #expect(CLITokenFile(url: tamperedURL).write("not-a-valid-token"))
            let tamperedProvider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: tamperedURL))
            #expect(!tamperedProvider.cachedIsPro)

            // Reactivating on the new Mac releases the old instanceID first, then activates
            // this Mac and persists the new Keychain record and updated seat reference.
            let deactivator = RecordingDeactivator(result: .success(()))
            let validator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "MIG-1", instanceID: "instance-NEW-MAC", status: "granted")))
            let result = await newMacEntitlements.reactivateMigratedLicense(
                licenseKey: "KEY-MIG-1",
                deactivationService: LicenseDeactivationService(deactivator: deactivator),
                activationService: LicenseActivationService(
                    validator: validator, signingKey: oldMac.key))

            #expect(result == .activated)
            #expect(await deactivator.releasedInstances == ["instance-MIG-1"])
            #expect(await validator.callCount == 1)
            #expect(newMacEntitlements.isPro)
            #expect(newMacEntitlements.directLicenseManagementState == .active)
            #expect(
                newMacProvider.activationRecordForDeactivation?.instanceID == "instance-NEW-MAC")
            let seatURL = LicenseSeatReferenceFile.siblingURL(forCLITokenURL: oldMac.cliTokenURL)
            #expect(
                LicenseSeatReferenceFile(url: seatURL).read()
                    == LicenseSeatReference(licenseID: "MIG-1", instanceID: "instance-NEW-MAC"))
        }

        @Test func migratedDeactivationClearsBothKeychainAndContainerFilesAtomically() async throws
        {
            let oldMac = try activeFixture(licenseID: "MIG-REL")
            let newMacTokenStore = InMemoryTokenStore()
            let newMacProvider = LicenseKeyProvider(
                store: newMacTokenStore,
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            let entitlements = Entitlements(provider: newMacProvider)
            #expect(entitlements.directLicenseManagementState == .migrated)

            // Network error preserves migrated PRO state and container files.
            let offlineOutcome = await entitlements.deactivateMigratedLicense(
                licenseKey: "KEY-MIG-REL",
                using: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(.network("offline")))))
            #expect(offlineOutcome == .network)
            #expect(entitlements.isPro)
            #expect(FileManager.default.fileExists(atPath: oldMac.cliTokenURL.path))

            // Successful release clears Keychain token, CLI token file, and seat reference.
            let deactivator = RecordingDeactivator(result: .success(()))
            let outcome = await entitlements.deactivateMigratedLicense(
                licenseKey: "KEY-MIG-REL",
                using: LicenseDeactivationService(deactivator: deactivator))
            #expect(outcome == .deactivated)
            #expect(await deactivator.releasedInstances == ["instance-MIG-REL"])
            #expect(!entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .unavailable)
            #expect(newMacTokenStore.read() == nil)
            #expect(!FileManager.default.fileExists(atPath: oldMac.cliTokenURL.path))
            let seatURL = LicenseSeatReferenceFile.siblingURL(forCLITokenURL: oldMac.cliTokenURL)
            #expect(!FileManager.default.fileExists(atPath: seatURL.path))
        }

        @Test func migratedTypoAndTransientFailuresPreserveProAndAllowRetry() async throws {
            let oldMac = try activeFixture(licenseID: "MIG-SAFE")
            let newMacTokenStore = InMemoryTokenStore()
            let newMacProvider = LicenseKeyProvider(
                store: newMacTokenStore,
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            let entitlements = Entitlements(provider: newMacProvider)
            let seatURL = LicenseSeatReferenceFile.siblingURL(forCLITokenURL: oldMac.cliTokenURL)

            // 1. Typo on "Release Previous Mac" hitting Polar 404 (alreadyInactive) must NOT wipe PRO.
            let typoRelease = await entitlements.deactivateMigratedLicense(
                licenseKey: "WRONG-KEY",
                using: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(.alreadyInactive))))
            #expect(typoRelease == .refused)
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .migrated)
            #expect(FileManager.default.fileExists(atPath: seatURL.path))

            // 2. Typo on "Reactivate Here" (alreadyInactive + invalidKey) must NOT wipe PRO.
            let typoReactivate = await entitlements.reactivateMigratedLicense(
                licenseKey: "WRONG-KEY",
                deactivationService: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(.alreadyInactive))),
                activationService: LicenseActivationService(
                    validator: RecordingValidator(result: .failure(.invalidKey)),
                    signingKey: oldMac.key))
            #expect(typoReactivate == .invalidKey)
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .migrated)

            // 3. Different valid license key when old seat returned alreadyInactive must not orphan old seat.
            let otherDeactivator = RecordingDeactivator(result: .failure(.alreadyInactive))
            let otherKeyResult = await entitlements.reactivateMigratedLicense(
                licenseKey: "OTHER-LICENSE-KEY",
                deactivationService: LicenseDeactivationService(deactivator: otherDeactivator),
                activationService: LicenseActivationService(
                    validator: RecordingValidator(
                        result: .success(
                            LicenseActivation(
                                licenseID: "OTHER-ID", instanceID: "other-inst", status: "granted")
                        )),
                    signingKey: oldMac.key))
            #expect(otherKeyResult == .invalidKey)
            #expect(entitlements.directLicenseManagementState == .migrated)
            #expect(
                await otherDeactivator.releasedInstances == ["instance-MIG-SAFE", "other-inst"])

            // 4. Missing signing key returns .notConfigured before touching the deactivator.
            let unconfiguredDeactivator = RecordingDeactivator(result: .success(()))
            let noSignerResult = await entitlements.reactivateMigratedLicense(
                licenseKey: "KEY-MIG-SAFE",
                deactivationService: LicenseDeactivationService(
                    deactivator: unconfiguredDeactivator),
                activationService: LicenseActivationService(
                    validator: RecordingValidator(result: .failure(.invalidKey)),
                    signingKey: nil))
            #expect(noSignerResult == .notConfigured)
            #expect(await unconfiguredDeactivator.releasedInstances.isEmpty)

            // 5. Step-1 release succeeds, Step-2 network drops -> migrated state survives so retry works.
            let dropResult = await entitlements.reactivateMigratedLicense(
                licenseKey: "KEY-MIG-SAFE",
                deactivationService: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .success(()))),
                activationService: LicenseActivationService(
                    validator: RecordingValidator(result: .failure(.network("offline"))),
                    signingKey: oldMac.key))
            #expect(dropResult == .network)
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .migrated)

            let retryResult = await entitlements.reactivateMigratedLicense(
                licenseKey: "KEY-MIG-SAFE",
                deactivationService: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(.alreadyInactive))),
                activationService: LicenseActivationService(
                    validator: RecordingValidator(
                        result: .success(
                            LicenseActivation(
                                licenseID: "MIG-SAFE", instanceID: "instance-RETRY",
                                status: "granted"))),
                    signingKey: oldMac.key))
            #expect(retryResult == .activated)
            #expect(entitlements.directLicenseManagementState == .active)
        }

        @Test
        func existingActiveInstallBackfillsSeatReferenceAndBestEffortWriteNeverBlocksActivation()
            throws
        {
            // Simulate upgrading from an earlier build that has Keychain token + record + CLI file,
            // but no pro-seat.json yet.
            let old = try activeFixture(licenseID: "UPG-1")
            let seatURL = LicenseSeatReferenceFile.siblingURL(forCLITokenURL: old.cliTokenURL)
            try FileManager.default.removeItem(at: seatURL)
            #expect(!FileManager.default.fileExists(atPath: seatURL.path))

            let upgraded = LicenseKeyProvider(
                store: old.tokenStore,
                activationRecordStore: old.recordStore,
                verifier: LicenseVerifier(publicKey: old.key.publicKey),
                cliTokenFile: CLITokenFile(url: old.cliTokenURL))
            #expect(upgraded.cachedIsPro)
            #expect(
                LicenseSeatReferenceFile(url: seatURL).read()
                    == LicenseSeatReference(licenseID: "UPG-1", instanceID: "instance-UPG-1"))

            // An unwritable seatReferenceFile path must NOT roll back an otherwise valid activation.
            let key = Curve25519.Signing.PrivateKey()
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: "BEST-EFFORT", issuedAt: .now), with: key)
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY-BE", licenseID: "BEST-EFFORT", instanceID: "inst-BE"))
            let cliURL = tempTokenURL()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliURL),
                seatReferenceFile: LicenseSeatReferenceFile(
                    url: URL(fileURLWithPath: "/dev/null/pro-seat.json")))
            #expect(provider.setActivation(signedToken: token, record: record))
            #expect(provider.cachedIsPro)
            #expect(FileManager.default.fileExists(atPath: cliURL.path))
        }

        @Test func migratedRecoverySheetAndErrorPathsStayCovered() async throws {
            let oldMac = try activeFixture(licenseID: "MIG-COV")
            let newMacProvider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            let activationService = LicenseActivationService(
                validator: RecordingValidator(
                    result: .success(
                        LicenseActivation(
                            licenseID: "MIG-COV", instanceID: "inst-new", status: "granted"))),
                signingKey: oldMac.key)
            let entitlements = Entitlements(
                provider: newMacProvider,
                licenseActivationService: activationService,
                licenseDeactivationService: LicenseDeactivationService(
                    deactivator: StubDeactivator(result: .failure(.network("offline")))))

            // Convenience overload exercises injected services and deactivation failure branches.
            #expect(await entitlements.reactivateMigratedLicense(licenseKey: "KEY-COV") == .network)
            #expect(
                await entitlements.reactivateMigratedLicense(
                    licenseKey: "KEY-COV",
                    deactivationService: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .failure(.refused("rejected")))),
                    activationService: activationService) == .invalidKey)
            #expect(
                await entitlements.reactivateMigratedLicense(
                    licenseKey: "   ",
                    deactivationService: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .success(()))),
                    activationService: activationService) == .invalidKey)

            // Invalid/empty seat reference JSON fails decoding cleanly.
            let invalidJSON = Data(#"{"licenseID":"","instanceID":"abc"}"#.utf8)
            #expect(throws: DecodingError.self) {
                _ = try JSONDecoder().decode(LicenseSeatReference.self, from: invalidJSON)
            }

            // Every deactivation outcome maps to a non-empty recovery error message.
            for outcome: LicenseDeactivationOutcome in [
                .network, .localCleanupFailed, .notActivated, .superseded, .refused,
            ] {
                #expect(!MigratedLicenseRecoverySheet.failureMessage(for: outcome).isEmpty)
            }

            let failedReactivation = await MigratedLicenseRecoverySheet.runReactivation(
                licenseKey: "KEY-COV", entitlements: entitlements)
            #expect(!failedReactivation.succeeded)
            #expect(failedReactivation.failureMessage != nil)

            let failedRelease = await MigratedLicenseRecoverySheet.runRelease(
                licenseKey: "KEY-COV", entitlements: entitlements)
            #expect(failedRelease.outcome == .network)
            #expect(failedRelease.failureMessage != nil)

            // Host the recovery sheet so its SwiftUI hierarchy lays out cleanly.
            let sheet = MigratedLicenseRecoverySheet(entitlements: entitlements)
            let hosting = NSHostingView(rootView: sheet)
            hosting.frame = NSRect(x: 0, y: 0, width: 380, height: 340)
            let window = NSWindow(
                contentRect: hosting.frame,
                styleMask: [.titled],
                backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            #expect(hosting.fittingSize.width > 0)
            window.contentView = nil
            window.close()
        }

        @Test func migratedEdgeCasesAndRollbackPathsHold() async throws {
            let oldMac = try activeFixture(licenseID: "MIG-EDGE")

            // Read-only container fallback when Keychain write fails on migration adoption.
            let failingStore = FailingWriteTokenStore()
            let fallbackProvider = LicenseKeyProvider(
                store: failingStore,
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            #expect(fallbackProvider.cachedIsPro)
            #expect(fallbackProvider.migratedSeatReference?.licenseID == "MIG-EDGE")

            // clearMigratedActivation rejects mismatched seats and rolls back if Keychain clear fails.
            let wrongSeat = try #require(
                LicenseSeatReference(licenseID: "OTHER", instanceID: "inst-x"))
            #expect(fallbackProvider.clearMigratedActivation(ifMatching: wrongSeat) == .superseded)
            let realSeat = try #require(fallbackProvider.migratedSeatReference)
            #expect(fallbackProvider.clearMigratedActivation(ifMatching: realSeat) == .failed)
            #expect(CLITokenFile(url: oldMac.cliTokenURL).read() != nil)
            #expect(
                LicenseSeatReferenceFile(
                    url: LicenseSeatReferenceFile.siblingURL(forCLITokenURL: oldMac.cliTokenURL)
                ).read() == realSeat)

            // Reject a different license key when old seat deactivation returns .alreadyInactive.
            let differentKeyValidator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "DIFFERENT-LIC", instanceID: "inst-other", status: "granted")))
            let deactivator = RecordingDeactivator(result: .failure(.alreadyInactive))
            let newMacProvider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                cliTokenFile: CLITokenFile(url: oldMac.cliTokenURL))
            let entitlements = Entitlements(provider: newMacProvider)
            let mismatchResult = await entitlements.reactivateMigratedLicense(
                licenseKey: "KEY-OTHER",
                deactivationService: LicenseDeactivationService(deactivator: deactivator),
                activationService: LicenseActivationService(
                    validator: differentKeyValidator, signingKey: oldMac.key))
            #expect(mismatchResult == .invalidKey)
            #expect(
                await deactivator.releasedInstances == [oldMac.record.instanceID, "inst-other"])

            // Activation error branches during migrated reactivation keep migrated state intact.
            for (validatorResult, expected):
                (
                    Result<LicenseActivation, LicenseActivationError>, LicenseActivationResult
                ) in [
                    (.failure(.invalidKey), .invalidKey),
                    (.failure(.activationLimitReached), .limitReached),
                    (.failure(.network("down")), .network),
                ]
            {
                let res = await entitlements.reactivateMigratedLicense(
                    licenseKey: "KEY-EDGE",
                    deactivationService: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .success(()))),
                    activationService: LicenseActivationService(
                        validator: RecordingValidator(result: validatorResult),
                        signingKey: oldMac.key))
                #expect(res == expected)
            }

            // deactivateMigratedLicense refuses blank keys and unconfirmed 404s, and reports
            // .notActivated when no migrated seat is present.
            #expect(await entitlements.deactivateMigratedLicense(licenseKey: "  ") == .refused)
            #expect(
                await entitlements.deactivateMigratedLicense(
                    licenseKey: "KEY-EDGE",
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .failure(.alreadyInactive))))
                    == .refused)
            let freshEntitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: InMemoryTokenStore(),
                    activationRecordStore: InMemoryActivationRecordStore(),
                    verifier: LicenseVerifier(publicKey: oldMac.key.publicKey),
                    cliTokenFile: CLITokenFile(url: tempTokenURL())))
            #expect(
                await freshEntitlements.deactivateMigratedLicense(licenseKey: "KEY-EDGE")
                    == .notActivated)
        }

        private final class FailingWriteTokenStore: LicenseTokenStore {
            func read() -> String? { nil }
            var isItemDefinitelyMissing: Bool { true }
            func write(_ token: String?) -> Bool { false }
        }

        private final class FailingClearTokenStore: LicenseTokenStore {
            var token: String?
            init(_ token: String?) { self.token = token }
            func read() -> String? { token }
            var isItemDefinitelyMissing: Bool { token == nil }
            func write(_ token: String?) -> Bool {
                guard let token else { return false }
                self.token = token
                return true
            }
        }

        @Test func keychainClassificationAndPersistenceRollbacksHold() throws {
            let sample = Data("tok".utf8)
            #expect(
                KeychainLicenseDataStore.classifyRead(
                    status: errSecSuccess, item: sample as CFTypeRef) == .found(sample))
            #expect(
                KeychainLicenseDataStore.classifyRead(status: errSecItemNotFound, item: nil)
                    == .notFound)
            #expect(
                KeychainLicenseDataStore.classifyRead(status: errSecAuthFailed, item: nil)
                    == .unavailable)

            // CLITokenFile.read ignores empty/whitespace and oversized files.
            let emptyTokenURL = tempTokenURL()
            try FileManager.default.createDirectory(
                at: emptyTokenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "   \n".write(to: emptyTokenURL, atomically: true, encoding: .utf8)
            #expect(CLITokenFile(url: emptyTokenURL).read() == nil)
            try Data(repeating: 0x41, count: 9 * 1024).write(to: emptyTokenURL)
            #expect(CLITokenFile(url: emptyTokenURL).read() == nil)

            // LicenseSeatReferenceFile container path and error-handling branches.
            #expect(LicenseSeatReferenceFile.appContainerURL.lastPathComponent == "pro-seat.json")
            let missingSeatFile = LicenseSeatReferenceFile(url: tempTokenURL())
            #expect(missingSeatFile.write(nil))
            let blockerDir = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "vitrine-seat-blocker-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: blockerDir, withIntermediateDirectories: true)
            let seatRef = try #require(
                LicenseSeatReference(licenseID: "LIC-ERR", instanceID: "inst-err"))
            let dirSeatFile = LicenseSeatReferenceFile(url: blockerDir)
            #expect(!dirSeatFile.write(seatRef))
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o555], ofItemAtPath: blockerDir.path)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: blockerDir.path)
                try? FileManager.default.removeItem(at: blockerDir)
            }
            let lockedChild = blockerDir.appendingPathComponent("locked-seat.json")
            #expect(!LicenseSeatReferenceFile(url: lockedChild).write(seatRef))

            // setActivation rolls back stale mirrors when Keychain token write fails.
            let key = Curve25519.Signing.PrivateKey()
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: "LIC-RB", issuedAt: .now), with: key)
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY-RB", licenseID: "LIC-RB", instanceID: "inst-rb"))
            let tokenURL1 = tempTokenURL()
            let rbProvider1 = LicenseKeyProvider(
                store: FailingWriteTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tokenURL1))
            #expect(!rbProvider1.setActivation(signedToken: token, record: record))
            #expect(rbProvider1.activationRecordForDeactivation == record)

            // setActivation rolls back Keychain token when CLI mirror write fails.
            let cliBlocker = FileManager.default.temporaryDirectory
                .appendingPathComponent(
                    "vitrine-cli-blocker-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(
                at: cliBlocker, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: cliBlocker) }
            let tokenStore2 = InMemoryTokenStore()
            let rbProvider2 = LicenseKeyProvider(
                store: tokenStore2,
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliBlocker))
            #expect(!rbProvider2.setActivation(signedToken: token, record: record))
            #expect(tokenStore2.read() == nil)

            // clearActivation restores CLI token and seat reference if Keychain clear fails.
            let tokenURL3 = tempTokenURL()
            let failingClearStore = FailingClearTokenStore(nil)
            let recordStore3 = InMemoryActivationRecordStore()
            let rbProvider3 = LicenseKeyProvider(
                store: failingClearStore,
                activationRecordStore: recordStore3,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tokenURL3))
            #expect(rbProvider3.setActivation(signedToken: token, record: record))
            #expect(rbProvider3.clearActivation(ifMatching: record) == .failed)
            #expect(CLITokenFile(url: tokenURL3).read() == token)
            #expect(
                LicenseSeatReferenceFile(
                    url: LicenseSeatReferenceFile.siblingURL(forCLITokenURL: tokenURL3)
                ).read() == LicenseSeatReference(record))

            // clearActivation restores CLI token when seat file removal fails.
            let unremovableSeatDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("vitrine-seat-unrm-\(UUID().uuidString)", isDirectory: true)
            let unremovableSeatFile = unremovableSeatDir.appendingPathComponent("pro-seat.json")
            try FileManager.default.createDirectory(
                at: unremovableSeatDir, withIntermediateDirectories: true)
            let seatData = try JSONEncoder().encode(LicenseSeatReference(record))
            try seatData.write(to: unremovableSeatFile)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o555], ofItemAtPath: unremovableSeatDir.path)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o755], ofItemAtPath: unremovableSeatDir.path)
                try? FileManager.default.removeItem(at: unremovableSeatDir)
            }
            let tokenURL4 = tempTokenURL()
            try FileManager.default.createDirectory(
                at: tokenURL4.deletingLastPathComponent(), withIntermediateDirectories: true)
            try token.write(to: tokenURL4, atomically: true, encoding: .utf8)
            let recordStore4 = InMemoryActivationRecordStore()
            _ = recordStore4.write(record)
            let tokenStore4 = InMemoryTokenStore()
            _ = tokenStore4.write(token)
            let rbProvider4 = LicenseKeyProvider(
                store: tokenStore4,
                activationRecordStore: recordStore4,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tokenURL4),
                seatReferenceFile: LicenseSeatReferenceFile(url: unremovableSeatFile))
            #expect(rbProvider4.clearActivation(ifMatching: record) == .failed)
            #expect(CLITokenFile(url: tokenURL4).read() == token)

            // clearMigratedActivation restores CLI token when seat file removal fails.
            let tokenURL5 = tempTokenURL()
            try FileManager.default.createDirectory(
                at: tokenURL5.deletingLastPathComponent(), withIntermediateDirectories: true)
            try token.write(to: tokenURL5, atomically: true, encoding: .utf8)
            let migProvider5 = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tokenURL5),
                seatReferenceFile: LicenseSeatReferenceFile(url: unremovableSeatFile))
            #expect(
                migProvider5.clearMigratedActivation(ifMatching: LicenseSeatReference(record))
                    == .failed)
            #expect(CLITokenFile(url: tokenURL5).read() == token)
        }

        private actor RecordingDeactivator: LicenseKeyDeactivator {
            let result: Result<Void, LicenseDeactivationError>
            private(set) var releasedInstances: [String] = []

            init(result: Result<Void, LicenseDeactivationError>) {
                self.result = result
            }

            func deactivate(licenseKey: String, instanceID: String) async throws {
                releasedInstances.append(instanceID)
                try result.get()
            }
        }

        private struct ActiveFixture {
            let key: Curve25519.Signing.PrivateKey
            let tokenStore: InMemoryTokenStore
            let recordStore: InMemoryActivationRecordStore
            let provider: LicenseKeyProvider
            let record: LicenseActivationRecord
            let cliTokenURL: URL
        }

        private func activeFixture(licenseID: String) throws -> ActiveFixture {
            let key = Curve25519.Signing.PrivateKey()
            let tokenStore = InMemoryTokenStore()
            let recordStore = InMemoryActivationRecordStore()
            let cliTokenURL = tempTokenURL()
            let provider = LicenseKeyProvider(
                store: tokenStore,
                activationRecordStore: recordStore,
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: cliTokenURL))
            let token = try LicenseSigner.sign(
                LicenseToken(licenseID: licenseID, issuedAt: .now), with: key)
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY-\(licenseID)",
                    licenseID: licenseID,
                    instanceID: "instance-\(licenseID)"))
            #expect(provider.setActivation(signedToken: token, record: record))
            return ActiveFixture(
                key: key,
                tokenStore: tokenStore,
                recordStore: recordStore,
                provider: provider,
                record: record,
                cliTokenURL: cliTokenURL)
        }

        private func tempTokenURL() -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent("vitrine-provider-test-\(UUID().uuidString)")
                .appendingPathComponent("pro-license.token", isDirectory: false)
        }

        private static func repoFile(_ components: String...) -> URL {
            components.reduce(
                URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
            ) { $0.appendingPathComponent($1) }
        }
    #endif
}
