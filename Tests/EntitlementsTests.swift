import CryptoKit
import Foundation
import SwiftUI
import Testing
import VitrineDomain
import os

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
        struct KeychainLocked: Error {}

        final class InMemoryTokenStore: LicenseTokenStore {
            private(set) var token: String?
            var rejectsClear = false
            var rejectsWrite = false
            var readsFail = false
            var onWrite: (() -> Void)?

            init(token: String? = nil) {
                self.token = token
            }

            func read() throws -> String? {
                if readsFail { throw KeychainLocked() }
                return token
            }
            func write(_ token: String?) -> Bool {
                if token == nil, rejectsClear { return false }
                if token != nil, rejectsWrite { return false }
                self.token = token
                onWrite?()
                return true
            }
        }

        final class InMemoryActivationRecordStore: LicenseActivationRecordStore {
            private(set) var record: LicenseActivationRecord?
            var rejectsClear = false
            var rejectsWrite = false
            var losesWrites = false
            var readsFail = false
            var onWrite: (() -> Void)?

            init(record: LicenseActivationRecord? = nil) {
                self.record = record
            }

            func read() throws -> LicenseActivationRecord? {
                if readsFail { throw KeychainLocked() }
                return record
            }
            func write(_ record: LicenseActivationRecord?) -> Bool {
                if record == nil, rejectsClear { return false }
                if record != nil, rejectsWrite { return false }
                self.record = losesWrites ? nil : record
                onWrite?()
                return true
            }
        }

        nonisolated struct StubDeactivator: LicenseKeyDeactivator {
            let result: Result<Void, LicenseDeactivationError>

            func deactivate(licenseKey: String, instanceID: String) async throws {
                try result.get()
            }
        }

        actor RecordingDeactivator: LicenseKeyDeactivator {
            struct Call: Equatable {
                let licenseKey: String
                let instanceID: String
            }

            private(set) var calls: [Call] = []
            private let failure: LicenseDeactivationError?

            init(failure: LicenseDeactivationError? = nil) {
                self.failure = failure
            }

            func deactivate(licenseKey: String, instanceID: String) async throws {
                calls.append(Call(licenseKey: licenseKey, instanceID: instanceID))
                if let failure { throw failure }
            }
        }

        /// Answers like Polar for one queued benefit id per activation. No request leaves the
        /// process, and only one test uses it because `URLProtocol` state is static.
        nonisolated final class PolarStub: URLProtocol, @unchecked Sendable {
            struct Call: Equatable, Sendable {
                let route: String
                let key: String?
                let activationID: String?
            }

            struct State: Sendable {
                var benefitIDs: [String] = []
                var calls: [Call] = []
                var activationCount = 0
            }

            static let state = OSAllocatedUnfairLock(initialState: State())

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func stopLoading() {}

            override func startLoading() {
                guard let url = request.url else { return }
                let body =
                    (try? JSONSerialization.jsonObject(with: bodyData())) as? [String: Any]
                let call = Call(
                    route: url.lastPathComponent,
                    key: body?["key"] as? String,
                    activationID: body?["activation_id"] as? String)
                let (status, reply) = Self.state.withLock { state in
                    state.calls.append(call)
                    guard call.route == "activate", !state.benefitIDs.isEmpty else {
                        return (204, "")
                    }
                    state.activationCount += 1
                    let benefitID = state.benefitIDs.removeFirst()
                    return (
                        200,
                        """
                        {"id":"act-\(state.activationCount)","license_key_id":"lk",
                         "license_key":{"id":"lk","organization_id":"org",
                         "benefit_id":"\(benefitID)","status":"granted","expires_at":null}}
                        """
                    )
                }
                guard
                    let response = HTTPURLResponse(
                        url: url, statusCode: status, httpVersion: nil, headerFields: nil)
                else { return }
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(reply.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }

            /// URLSession hands a protocol the body as a stream; `httpBody` is `nil` here.
            private func bodyData() -> Data {
                guard let stream = request.httpBodyStream else { return Data() }
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 1024)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
                    data.append(contentsOf: buffer[0..<count])
                }
                return data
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
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: provider,
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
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
            #expect(await deactivator.calls.isEmpty)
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
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: provider,
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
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
            // A recorded seat stays releasable from Settings; an unrecorded one would be lost.
            #expect(
                await deactivator.calls
                    == (failure == "record"
                        ? [.init(licenseKey: "LOCAL-KEY", instanceID: "local-instance")] : []))
            // Persisted recovery state prevents retries from allocating another seat.
            if failure != "record" {
                _ = await entitlements.activate(licenseKey: "ANOTHER-KEY", using: service)
                #expect(await validator.callCount == 1)
            }
        }

        @Test(arguments: ["unreadable record", "vanished record", "mismatched signing key"])
        func anUnrecordedSeatIsReleased(failure: String) async {
            let key = Curve25519.Signing.PrivateKey()
            let recordStore = InMemoryActivationRecordStore()
            recordStore.losesWrites = failure == "vanished record"
            let signingKey =
                failure == "mismatched signing key" ? Curve25519.Signing.PrivateKey() : key
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: InMemoryTokenStore(), activationRecordStore: recordStore,
                    verifier: LicenseVerifier(publicKey: key.publicKey),
                    cliTokenFile: CLITokenFile(url: tempTokenURL())),
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
            let validator = ControlledValidator()
            let attempt = Task {
                await entitlements.activate(
                    licenseKey: "KEY",
                    using: LicenseActivationService(validator: validator, signingKey: signingKey))
            }
            await validator.waitUntilStarted()
            recordStore.readsFail = failure == "unreadable record"
            await validator.succeed()

            #expect(await attempt.value == .persistenceFailed)
            #expect(!entitlements.isPro)
            #expect(recordStore.record == nil)
            #expect(
                await deactivator.calls == [.init(licenseKey: "KEY", instanceID: "first-instance")])
        }

        @Test(arguments: [false, true])
        func aStoredSeatIsKeptWhenReadsFailAfterwards(tokenIsStored: Bool) async {
            let key = Curve25519.Signing.PrivateKey()
            let tokenStore = InMemoryTokenStore()
            let recordStore = InMemoryActivationRecordStore()
            let lockKeychain = {
                tokenStore.readsFail = true
                recordStore.readsFail = true
            }
            if tokenIsStored {
                tokenStore.onWrite = lockKeychain
            } else {
                recordStore.onWrite = lockKeychain
            }
            let cliURL = tempTokenURL()
            defer { try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent()) }
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: tokenStore, activationRecordStore: recordStore,
                    verifier: LicenseVerifier(publicKey: key.publicKey),
                    cliTokenFile: CLITokenFile(url: cliURL)),
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
            let validator = RecordingValidator(
                result: .success(
                    LicenseActivation(
                        licenseID: "LOCAL", instanceID: "stored", status: "granted")))
            let service = LicenseActivationService(validator: validator, signingKey: key)

            #expect(
                await entitlements.activate(licenseKey: "KEY", using: service)
                    == .persistenceFailed)
            #expect(
                await entitlements.activate(licenseKey: "KEY", using: service)
                    == .storageUnreadable)
            tokenStore.onWrite = nil
            recordStore.onWrite = nil
            tokenStore.readsFail = false
            recordStore.readsFail = false

            // The next attempt finds what was stored, and Settings can release it right away.
            #expect(
                await entitlements.activate(licenseKey: "KEY", using: service)
                    == (tokenIsStored ? .activated : .recordedSeatNeedsRelease))
            #expect(await validator.callCount == 1)
            #expect(entitlements.isPro == tokenIsStored)
            #expect(FileManager.default.fileExists(atPath: cliURL.path) == tokenIsStored)
            #expect(
                entitlements.directLicenseManagementState
                    == (tokenIsStored ? .active : .cleanupNeeded))
            #expect(await deactivator.calls.isEmpty)
            #expect(await entitlements.deactivateLicense() == .deactivated)
            #expect(await deactivator.calls == [.init(licenseKey: "KEY", instanceID: "stored")])
        }

        @Test(arguments: [false, true])
        func anUnreadableKeychainAtLaunchIsNotAMissingLicense(tokenIsReadable: Bool) async throws {
            let fixture = try activeFixture(licenseID: "L1")
            fixture.tokenStore.readsFail = !tokenIsReadable
            fixture.recordStore.readsFail = true
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: fixture.tokenStore, activationRecordStore: fixture.recordStore,
                    verifier: LicenseVerifier(publicKey: fixture.key.publicKey),
                    cliTokenFile: CLITokenFile(url: fixture.cliTokenURL)),
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
            let validator = RecordingValidator(result: .failure(.invalidKey))

            #expect(entitlements.isPro == tokenIsReadable)
            #expect(entitlements.directLicenseManagementState == .unavailable)
            #expect(
                await entitlements.activate(
                    licenseKey: "KEY",
                    using: LicenseActivationService(validator: validator, signingKey: fixture.key))
                    == .storageUnreadable)
            #expect(await entitlements.deactivateLicense() == .storageUnreadable)
            #expect(await validator.callCount == 0)
            #expect(await deactivator.calls.isEmpty)

            fixture.tokenStore.readsFail = false
            fixture.recordStore.readsFail = false
            await entitlements.refresh()
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .active)
        }

        @Test func anUnreadableLegacyTokenStopsANewActivation() async throws {
            let fixture = try activeFixture(licenseID: "LEGACY")
            #expect(fixture.recordStore.write(nil))
            fixture.tokenStore.readsFail = true
            let entitlements = Entitlements(provider: fixture.provider)
            let validator = RecordingValidator(result: .failure(.invalidKey))

            #expect(
                await entitlements.activate(
                    licenseKey: "KEY",
                    using: LicenseActivationService(validator: validator, signingKey: fixture.key))
                    == .storageUnreadable)
            #expect(await validator.callCount == 0)
        }

        @Test func aRefreshKeepsPROWhileTheKeychainIsUnreadable() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            fixture.tokenStore.readsFail = true
            fixture.recordStore.readsFail = true

            await entitlements.refresh()

            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .active)
        }

        /// The Keychain can refuse to read an item and still delete it.
        @Test func aTokenThatCannotBeReadIsStillDeleted() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            let deactivator = RecordingDeactivator()
            fixture.tokenStore.readsFail = true

            #expect(
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(deactivator: deactivator)) == .deactivated)

            #expect(
                await deactivator.calls == [.init(licenseKey: "KEY-L1", instanceID: "instance-L1")])
            #expect(fixture.tokenStore.token == nil)
            #expect(fixture.recordStore.record == nil)
            for current in [entitlements, relaunched(fixture)] {
                await current.refresh()
                #expect(!current.isPro)
                #expect(current.directLicenseManagementState == .unavailable)
                #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
            }
        }

        /// The seat is already free, so a remembered token must not keep PRO on without it.
        @Test func anUnreadableTokenThatCannotBeDeletedRelocksAndCanBeRetried() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            let released = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .success(())))
            fixture.tokenStore.readsFail = true
            fixture.tokenStore.rejectsClear = true

            #expect(await entitlements.deactivateLicense(using: released) == .localCleanupFailed)

            let nextLaunch = relaunched(fixture)
            for current in [entitlements, nextLaunch] {
                #expect(!current.isPro)
                #expect(current.directLicenseManagementState == .cleanupNeeded)
                #expect(fixture.recordStore.record == fixture.record)
                #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
            }
            fixture.tokenStore.rejectsClear = false
            #expect(
                await nextLaunch.deactivateLicense(
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .failure(.alreadyInactive))))
                    == .alreadyInactive)
            #expect(fixture.tokenStore.token == nil)
            #expect(fixture.recordStore.record == nil)
        }

        @Test func aRememberedTokenNeverRestoresTheCLIFile() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            #expect(
                await relaunched(fixture).deactivateLicense(
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .success(())))) == .deactivated)

            for unreadable in [true, false] {
                fixture.tokenStore.readsFail = unreadable
                await entitlements.refresh()
                #expect(entitlements.isPro == unreadable)
                #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
            }
        }

        @Test func reopeningSettingsReadsTheLicenseAgain() async throws {
            let previousTab = AppDefaults.current.string(forKey: SettingsTab.storageKey)
            defer { AppDefaults.current.set(previousTab, forKey: SettingsTab.storageKey) }
            SettingsTab.about.select()
            let fixture = try activeFixture(licenseID: "L1")
            fixture.tokenStore.readsFail = true
            let entitlements = relaunched(fixture)
            let settings = SettingsWindowManager(
                environment: AppEnvironment(defaults: testDefaults(), entitlements: entitlements))
            defer { settings.window?.close() }
            settings.show()
            let firstWindow = try #require(settings.window)
            // Lets the refreshes of the first opening finish while the license is unreadable.
            try await Task.sleep(for: .milliseconds(300))
            #expect(!entitlements.isPro)

            firstWindow.close()
            fixture.tokenStore.readsFail = false
            settings.show()

            #expect(settings.window === firstWindow)
            for _ in 0..<100 where !entitlements.isPro {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .active)
        }

        @Test func aCleanupThatCannotReadTheRecordCanBeRetried() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            let controlled = ControlledDeactivator()
            let release = Task {
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(deactivator: controlled))
            }
            await controlled.waitUntilStarted()
            fixture.recordStore.readsFail = true
            await controlled.succeed()

            #expect(await release.value == .localCleanupFailed)
            #expect(fixture.recordStore.record == fixture.record)
            #expect(entitlements.directLicenseManagementState == .active)
            #expect(FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))

            fixture.recordStore.readsFail = false
            #expect(
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .failure(.alreadyInactive))))
                    == .alreadyInactive)
            #expect(!entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .unavailable)
        }

        @Test func aFinishedDeactivationRelocksEvenIfTheKeychainThenLocks() async throws {
            let fixture = try activeFixture(licenseID: "L1")
            let entitlements = Entitlements(provider: fixture.provider)
            fixture.recordStore.onWrite = {
                fixture.tokenStore.readsFail = true
                fixture.recordStore.readsFail = true
            }

            #expect(
                await entitlements.deactivateLicense(
                    using: LicenseDeactivationService(
                        deactivator: StubDeactivator(result: .success(()))))
                    == .deactivated)

            #expect(!entitlements.isPro)
            #expect(entitlements.directLicenseManagementState == .unavailable)
            #expect(!FileManager.default.fileExists(atPath: fixture.cliTokenURL.path))
        }

        @Test func aSiblingAppKeyReleasesItsSeatAndLeavesTheRightKeyUsable() async {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PolarStub.self]
            let polar = PolarValidator(
                organizationID: "org", expectedBenefitID: "vitrine",
                endpoint: URL(string: "https://polar.invalid/activate"),
                deactivationEndpoint: URL(string: "https://polar.invalid/deactivate"),
                session: URLSession(configuration: configuration))
            PolarStub.state.withLock { $0.benefitIDs = ["sibling", "vitrine"] }
            let key = Curve25519.Signing.PrivateKey()
            let tokenStore = InMemoryTokenStore()
            let recordStore = InMemoryActivationRecordStore()
            let cliURL = tempTokenURL()
            defer { try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent()) }
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: tokenStore, activationRecordStore: recordStore,
                    verifier: LicenseVerifier(publicKey: key.publicKey),
                    cliTokenFile: CLITokenFile(url: cliURL)),
                licenseDeactivationService: LicenseDeactivationService(deactivator: polar))
            let service = LicenseActivationService(validator: polar, signingKey: key)

            #expect(
                await entitlements.activate(licenseKey: "  sibling-key \n", using: service)
                    == .differentProduct)

            let siblingCalls: [PolarStub.Call] = [
                .init(route: "activate", key: "sibling-key", activationID: nil),
                .init(route: "deactivate", key: "sibling-key", activationID: "act-1"),
            ]
            #expect(PolarStub.state.withLock { $0.calls } == siblingCalls)
            #expect(!entitlements.isPro)
            #expect(tokenStore.token == nil)
            #expect(recordStore.record == nil)
            #expect(!FileManager.default.fileExists(atPath: cliURL.path))

            #expect(
                await entitlements.activate(licenseKey: "vitrine-key", using: service)
                    == .activated)
            #expect(
                PolarStub.state.withLock { $0.calls }
                    == siblingCalls + [
                        .init(route: "activate", key: "vitrine-key", activationID: nil)
                    ])
            #expect(recordStore.record?.instanceID == "act-2")
        }

        @Test(arguments: [
            (UnusableSeat.Reason.differentProduct, LicenseActivationResult.differentProduct),
            (.invalidLicense, .invalidKey),
            (.unreadableResponse, .network),
        ])
        func anUnusableSeatIsReleasedAndExplained(
            reason: UnusableSeat.Reason, expected: LicenseActivationResult
        ) async {
            let deactivator = RecordingDeactivator()
            let (entitlements, service) = rejectedSeat(reason: reason, deactivator: deactivator)

            #expect(await entitlements.activate(licenseKey: "KEY", using: service) == expected)
            #expect(
                await deactivator.calls == [.init(licenseKey: "KEY", instanceID: "seat-instance")])
        }

        @Test(arguments: [
            LicenseDeactivationError.network("offline"), .refused("no"), .alreadyInactive,
            .notConfigured,
        ])
        func aFailedReleaseKeepsTheResultAndIsNotRetried(failure: LicenseDeactivationError) async {
            let deactivator = RecordingDeactivator(failure: failure)
            let (entitlements, service) = rejectedSeat(
                reason: .differentProduct, deactivator: deactivator)

            #expect(
                await entitlements.activate(licenseKey: "KEY", using: service)
                    == .differentProduct)
            #expect(await deactivator.calls.count == 1)
        }

        @Test func aRetryWaitsUntilTheRejectedSeatIsReleased() async {
            let deactivator = ControlledDeactivator()
            let (entitlements, service) = rejectedSeat(
                reason: .differentProduct, deactivator: deactivator)
            let first = Task { await entitlements.activate(licenseKey: "KEY", using: service) }
            await deactivator.waitUntilStarted()
            let retryValidator = RecordingValidator(result: .failure(.invalidKey))

            let retry = await entitlements.activate(
                licenseKey: "KEY",
                using: LicenseActivationService(
                    validator: retryValidator, signingKey: Curve25519.Signing.PrivateKey()))
            await deactivator.succeed()

            #expect(retry == .busy)
            #expect(await retryValidator.callCount == 0)
            #expect(await first.value == .differentProduct)
        }

        /// A free app whose next activation creates `seat-instance` and cannot keep it.
        private func rejectedSeat(
            reason: UnusableSeat.Reason, deactivator: any LicenseKeyDeactivator
        ) -> (Entitlements, LicenseActivationService) {
            let key = Curve25519.Signing.PrivateKey()
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: InMemoryTokenStore(),
                    activationRecordStore: InMemoryActivationRecordStore(),
                    verifier: LicenseVerifier(publicKey: key.publicKey),
                    cliTokenFile: CLITokenFile(url: tempTokenURL())),
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
            let seat = UnusableSeat(instanceID: "seat-instance", reason: reason)
            let validator = RecordingValidator(result: .failure(.unusableSeat(seat)))
            return (entitlements, LicenseActivationService(validator: validator, signingKey: key))
        }

        @Test(arguments: [false, true])
        func aSeatRecordedMeanwhileSurvivesTheReleaseOfThisAttempt(
            deactivationIntervenes: Bool
        ) async throws {
            let key = Curve25519.Signing.PrivateKey()
            let recordStore = InMemoryActivationRecordStore()
            let deactivator = RecordingDeactivator()
            let entitlements = Entitlements(
                provider: LicenseKeyProvider(
                    store: InMemoryTokenStore(), activationRecordStore: recordStore,
                    verifier: LicenseVerifier(publicKey: key.publicKey),
                    cliTokenFile: CLITokenFile(url: tempTokenURL())),
                licenseDeactivationService: LicenseDeactivationService(deactivator: deactivator))
            let otherRecord = try #require(
                LicenseActivationRecord(
                    licenseKey: "OTHER-KEY", licenseID: "OTHER", instanceID: "other-instance"))
            let validator = ControlledValidator()
            let attempt = Task {
                await entitlements.activate(
                    licenseKey: "FIRST-KEY",
                    using: LicenseActivationService(validator: validator, signingKey: key))
            }
            await validator.waitUntilStarted()
            #expect(recordStore.write(otherRecord))
            if deactivationIntervenes {
                #expect(
                    await entitlements.deactivateLicense(
                        using: LicenseDeactivationService(
                            deactivator: StubDeactivator(result: .failure(.refused("no")))))
                        == .refused)
            }
            await validator.succeed()

            #expect(await attempt.value == (deactivationIntervenes ? .busy : .persistenceFailed))
            #expect(
                await deactivator.calls
                    == [.init(licenseKey: "FIRST-KEY", instanceID: "first-instance")])
            #expect(recordStore.record == otherRecord)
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
            #expect(provider.setActivation(signedToken: token, record: record) == .stored)
            #expect(provider.cachedIsPro)
            #expect(try provider.activationRecordForDeactivation == record)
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

            #expect(provider.setActivation(signedToken: token, record: record) == .notStored)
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
            #expect(try provider.activationRecordForDeactivation == oldRecord)

            let newToken = try LicenseSigner.sign(
                LicenseToken(licenseID: "NEW", issuedAt: .now), with: key)
            let newRecord = try #require(
                LicenseActivationRecord(
                    licenseKey: "NEW-KEY", licenseID: "NEW", instanceID: "new-instance"))
            #expect(
                provider.setActivation(signedToken: newToken, record: newRecord) == .notStored)
            #expect(try provider.activationRecordForDeactivation == oldRecord)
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
            #expect(try fixture.provider.activationRecordForDeactivation == fixture.record)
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
            #expect(try fixture.provider.activationRecordForDeactivation == nil)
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
            #expect(try fixture.provider.activationRecordForDeactivation == fixture.record)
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
                    record: newRecord) == .stored)

            await controlled.succeed()
            #expect(await task.value == .superseded)
            #expect(fixture.provider.cachedIsPro)
            #expect(try fixture.provider.activationRecordForDeactivation == newRecord)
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
            let differentProduct = LicenseActivationResult.differentProduct.message
            #expect(differentProduct != nil)
            #expect(differentProduct != LicenseActivationResult.invalidKey.message)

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
            #expect(provider.setActivation(signedToken: token, record: record) == .stored)
            return ActiveFixture(
                key: key,
                tokenStore: tokenStore,
                recordStore: recordStore,
                provider: provider,
                record: record,
                cliTokenURL: cliTokenURL)
        }

        /// A new process over the same Keychain items and CLI file.
        private func relaunched(_ fixture: ActiveFixture) -> Entitlements {
            Entitlements(
                provider: LicenseKeyProvider(
                    store: fixture.tokenStore, activationRecordStore: fixture.recordStore,
                    verifier: LicenseVerifier(publicKey: fixture.key.publicKey),
                    cliTokenFile: CLITokenFile(url: fixture.cliTokenURL)))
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
