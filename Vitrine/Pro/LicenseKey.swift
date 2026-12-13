import Foundation
import Security
import VitrineDomain

#if VITRINE_DIRECT_DOWNLOAD
    /// Secret provider data needed to release exactly one machine seat later.
    ///
    /// The raw key intentionally lives outside `LicenseToken`: the signed token is mirrored to
    /// a CLI-readable file, while this record stays device-only in the Keychain. The custom
    /// decoder rejects empty or unbounded values before they reach networking or UI state.
    struct LicenseActivationRecord: Codable, Equatable, Sendable {
        nonisolated static let maximumLicenseKeyLength = 512
        nonisolated static let maximumIdentifierLength = 128

        let licenseKey: String
        let licenseID: String
        let instanceID: String

        init?(licenseKey: String, licenseID: String, instanceID: String) {
            let key = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let license = licenseID.trimmingCharacters(in: .whitespacesAndNewlines)
            let instance = instanceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty,
                key.count <= Self.maximumLicenseKeyLength,
                !license.isEmpty,
                license.count <= Self.maximumIdentifierLength,
                !instance.isEmpty,
                instance.count <= Self.maximumIdentifierLength
            else { return nil }
            self.licenseKey = key
            self.licenseID = license
            self.instanceID = instance
        }

        private enum CodingKeys: String, CodingKey {
            case licenseKey, licenseID, instanceID
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let key = try container.decode(String.self, forKey: .licenseKey)
            let license = try container.decode(String.self, forKey: .licenseID)
            let instance = try container.decode(String.self, forKey: .instanceID)
            guard
                let validated = Self(
                    licenseKey: key,
                    licenseID: license,
                    instanceID: instance)
            else {
                throw DecodingError.dataCorrupted(
                    .init(
                        codingPath: decoder.codingPath,
                        debugDescription: "Invalid activation record bounds."))
            }
            self = validated
        }
    }

    /// Non-secret provider identifiers mirrored to a migratable container file so a Mac
    /// restored via macOS Migration Assistant can identify and release the previous Mac's
    /// seat after the user re-enters their license key. The raw license key is never stored
    /// here.
    struct LicenseSeatReference: Codable, Equatable, Sendable {
        let licenseID: String
        let instanceID: String

        init?(licenseID: String, instanceID: String) {
            let license = licenseID.trimmingCharacters(in: .whitespacesAndNewlines)
            let instance = instanceID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !license.isEmpty,
                license.count <= LicenseActivationRecord.maximumIdentifierLength,
                !instance.isEmpty,
                instance.count <= LicenseActivationRecord.maximumIdentifierLength
            else { return nil }
            self.licenseID = license
            self.instanceID = instance
        }

        init(_ record: LicenseActivationRecord) {
            self.licenseID = record.licenseID
            self.instanceID = record.instanceID
        }

        private enum CodingKeys: String, CodingKey {
            case licenseID, instanceID
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let license = try container.decode(String.self, forKey: .licenseID)
            let instance = try container.decode(String.self, forKey: .instanceID)
            guard let validated = Self(licenseID: license, instanceID: instance) else {
                throw DecodingError.dataCorrupted(
                    .init(
                        codingPath: decoder.codingPath,
                        debugDescription: "Invalid seat reference bounds."))
            }
            self = validated
        }
    }

    /// Where the signed PRO license token is persisted. The default is the
    /// **Keychain** (device-only, no iCloud sync) rather than `UserDefaults`, whose plist is
    /// world-readable by any process running as the user — making the token trivial to copy
    /// and replay across machines. Injectable so tests use an in-memory
    /// store without touching the real Keychain.
    protocol LicenseTokenStore {
        func read() -> String?
        /// True only when the underlying store confirmed no item exists (e.g. `errSecItemNotFound`),
        /// rather than a temporary Keychain lock or access error.
        var isItemDefinitelyMissing: Bool { get }
        @discardableResult func write(_ token: String?) -> Bool
    }

    extension LicenseTokenStore {
        var isItemDefinitelyMissing: Bool { read() == nil }
    }

    /// Device-only storage for the raw activation credential and provider instance id.
    protocol LicenseActivationRecordStore {
        func read() -> LicenseActivationRecord?
        var isItemDefinitelyMissing: Bool { get }
        @discardableResult func write(_ record: LicenseActivationRecord?) -> Bool
    }

    extension LicenseActivationRecordStore {
        var isItemDefinitelyMissing: Bool { read() == nil }
    }

    /// Shared Keychain byte primitive for the separate token and secret-record accounts.
    /// Updating in place avoids the delete-before-add window that could discard a working
    /// entitlement if `SecItemAdd` later failed.
    struct KeychainLicenseDataStore {
        enum ReadOutcome: Equatable {
            case found(Data)
            case notFound
            case unavailable
        }

        let account: String

        private let service = "com.johnny4young.vitrine.pro"

        private var baseQuery: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
        }

        static func classifyRead(status: OSStatus, item: CFTypeRef?) -> ReadOutcome {
            if status == errSecSuccess, let data = item as? Data { return .found(data) }
            if status == errSecItemNotFound { return .notFound }
            return .unavailable
        }

        func readOutcome() -> ReadOutcome {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            return Self.classifyRead(
                status: SecItemCopyMatching(query as CFDictionary, &item),
                item: item)
        }

        func read() -> Data? {
            guard case .found(let data) = readOutcome() else { return nil }
            return data
        }

        @discardableResult
        func write(_ data: Data?) -> Bool {
            guard let data else {
                let status = SecItemDelete(baseQuery as CFDictionary)
                return status == errSecSuccess || status == errSecItemNotFound
            }

            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(
                baseQuery as CFDictionary,
                attributes as CFDictionary)
            if updateStatus == errSecSuccess { return true }
            guard updateStatus == errSecItemNotFound else { return false }

            var add = baseQuery
            for (key, value) in attributes {
                add[key] = value
            }
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
    }

    /// Persists the token as a device-only generic-password Keychain item under the app's own
    /// default access group. Not a hard DRM boundary (a determined user can still export their
    /// own item), but it raises seat-sharing well above `cat`-ing a preferences plist.
    struct KeychainLicenseStore: LicenseTokenStore {
        private let dataStore = KeychainLicenseDataStore(account: "license-token")

        func read() -> String? {
            dataStore.read().flatMap { String(data: $0, encoding: .utf8) }
        }

        var isItemDefinitelyMissing: Bool {
            if case .notFound = dataStore.readOutcome() { return true }
            return false
        }

        @discardableResult
        func write(_ token: String?) -> Bool {
            dataStore.write(token?.data(using: .utf8))
        }
    }

    /// Stores the credential record under a separate device-only Keychain account. It is
    /// neither synced through iCloud nor mirrored to disk.
    struct KeychainLicenseActivationRecordStore: LicenseActivationRecordStore {
        private let dataStore = KeychainLicenseDataStore(account: "activation-record")

        func read() -> LicenseActivationRecord? {
            guard let data = dataStore.read() else { return nil }
            return try? JSONDecoder().decode(LicenseActivationRecord.self, from: data)
        }

        var isItemDefinitelyMissing: Bool {
            if case .notFound = dataStore.readOutcome() { return true }
            return false
        }

        @discardableResult
        func write(_ record: LicenseActivationRecord?) -> Bool {
            guard let record else { return dataStore.write(nil) }
            guard let data = try? JSONEncoder().encode(record) else { return false }
            return dataStore.write(data)
        }
    }

    /// Mirrors the signed activation token into the shared file the bundled `vitrine` CLI
    /// reads, so the CLI's offline PRO check agrees with the app without a StoreKit
    /// or IPC bridge. The sandboxed app writes inside its **own container's** Application
    /// Support; the non-sandboxed CLI reads that exact physical path via
    /// `CLIEntitlement.defaultTokenURL`. The `url` is injectable so tests use a temp file and
    /// never touch the real container.
    struct CLITokenFile {
        /// The app-side path: the (container) Application Support resolved through
        /// `.applicationSupportDirectory`, which inside the App Sandbox *is* the container —
        /// the same bytes `CLIEntitlement.defaultTokenURL` points the CLI at.
        static var appContainerURL: URL {
            let base =
                (try? FileManager.default.url(
                    for: .applicationSupportDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true))
                ?? FileManager.default.temporaryDirectory
            return base.appendingPathComponent("Vitrine/pro-license.token", isDirectory: false)
        }

        var url: URL = CLITokenFile.appContainerURL

        /// Reads a previously mirrored token from the container (bounded to 8 KB), or `nil`
        /// when missing, unreadable, or empty.
        func read() -> String? {
            guard let data = try? Data(contentsOf: url), data.count <= 8 * 1024,
                let raw = String(data: data, encoding: .utf8)
            else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        /// Writes the token `0600` (creating the directory), or removes the file on `nil` —
        /// so deactivation re-locks the CLI too. The result lets the provider avoid declaring
        /// a new activation complete while app and CLI entitlement state disagree.
        @discardableResult
        func write(_ token: String?) -> Bool {
            let fileManager = FileManager.default
            guard let token else {
                guard fileManager.fileExists(atPath: url.path) else { return true }
                do {
                    try fileManager.removeItem(at: url)
                    return true
                } catch {
                    return false
                }
            }
            do {
                try fileManager.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard let data = token.data(using: .utf8) else { return false }
                try data.write(to: url, options: [.atomic])
                try fileManager.setAttributes(
                    [.posixPermissions: 0o600], ofItemAtPath: url.path)
                return true
            } catch {
                return false
            }
        }
    }

    /// Persists the non-secret `LicenseSeatReference` (`licenseID`, `instanceID`) in the app
    /// container beside `CLITokenFile`. Because the container migrates with user data while
    /// `ThisDeviceOnly` Keychain items do not, this file lets a migrated Mac offer clean
    /// seat release / reactivation without storing raw license keys on disk.
    struct LicenseSeatReferenceFile {
        static func siblingURL(forCLITokenURL tokenURL: URL) -> URL {
            tokenURL.deletingLastPathComponent()
                .appendingPathComponent("pro-seat.json", isDirectory: false)
        }

        static var appContainerURL: URL {
            siblingURL(forCLITokenURL: CLITokenFile.appContainerURL)
        }

        var url: URL = LicenseSeatReferenceFile.appContainerURL

        func read() -> LicenseSeatReference? {
            guard let data = try? Data(contentsOf: url), data.count <= 4 * 1024 else {
                return nil
            }
            return try? JSONDecoder().decode(LicenseSeatReference.self, from: data)
        }

        @discardableResult
        func write(_ reference: LicenseSeatReference?) -> Bool {
            let fileManager = FileManager.default
            guard let reference else {
                guard fileManager.fileExists(atPath: url.path) else { return true }
                do {
                    try fileManager.removeItem(at: url)
                    return true
                } catch {
                    return false
                }
            }
            do {
                try fileManager.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(reference)
                try data.write(to: url, options: [.atomic])
                try fileManager.setAttributes(
                    [.posixPermissions: 0o600], ofItemAtPath: url.path)
                return true
            } catch {
                return false
            }
        }
    }

    enum LicenseActivationCleanupResult: Equatable {
        case cleared
        case superseded
        case failed
    }

    /// The direct-download entitlement provider: PRO is unlocked by a locally-stored,
    /// signed `LicenseToken`, verified offline against the embedded public key at every launch
    /// and by the CLI. `LicenseActivationService` performs the one-time online activation and
    /// hands the minted token here; this provider persists it and mirrors it to the CLI file.
    final class LicenseKeyProvider: EntitlementProvider {
        private let store: LicenseTokenStore
        private let activationRecordStore: LicenseActivationRecordStore
        private let verifier: LicenseVerifier
        private let cliTokenFile: CLITokenFile
        private let seatReferenceFile: LicenseSeatReferenceFile

        init(
            store: LicenseTokenStore = KeychainLicenseStore(),
            activationRecordStore: LicenseActivationRecordStore =
                KeychainLicenseActivationRecordStore(),
            verifier: LicenseVerifier = .embedded,
            cliTokenFile: CLITokenFile = CLITokenFile(),
            seatReferenceFile: LicenseSeatReferenceFile? = nil
        ) {
            self.store = store
            self.activationRecordStore = activationRecordStore
            self.verifier = verifier
            self.cliTokenFile = cliTokenFile
            self.seatReferenceFile =
                seatReferenceFile
                ?? LicenseSeatReferenceFile(
                    url: LicenseSeatReferenceFile.siblingURL(forCLITokenURL: cliTokenFile.url))
            adoptMigratedContainerTokenIfNeeded()
            backfillSeatReferenceIfNeeded()
        }

        /// Whether the stored token currently verifies — read instantly and offline at boot.
        var cachedIsPro: Bool { storedValidToken != nil }

        /// Re-verifies the stored token offline (no network). A lenient periodic provider
        /// re-validation (refund/deactivation) layers on later; the offline signature check is
        /// the fast path and the CLI's only path.
        func currentIsPro() async -> Bool { storedValidToken != nil }

        /// The currently manageable seat record. A record can survive a partial local write,
        /// allowing the user to release a remotely-consumed seat instead of orphaning it.
        var activationRecordForDeactivation: LicenseActivationRecord? {
            activationRecordStore.read()
        }

        /// Non-secret seat reference recovered from a migrated container when this Mac has a
        /// valid signed token and confirmed-missing device-only Keychain activation record.
        var migratedSeatReference: LicenseSeatReference? {
            guard activationRecordStore.isItemDefinitelyMissing,
                let token = storedValidToken,
                let reference = seatReferenceFile.read(),
                reference.licenseID == token.licenseID
            else { return nil }
            return reference
        }

        /// A valid pre-record activation remains PRO for compatibility, but cannot claim to
        /// know the provider instance id required for in-app seat release.
        var hasLegacyActivation: Bool {
            cachedIsPro && activationRecordStore.isItemDefinitelyMissing
                && migratedSeatReference == nil
        }

        /// Persists the secret record before the signed entitlement. Every value is validated
        /// and the token's traceable license id must match the provider record. A different
        /// recoverable record is never overwritten, because doing so would lose the only data
        /// capable of releasing its already-consumed remote seat.
        @discardableResult
        func setActivation(signedToken: String, record: LicenseActivationRecord) -> Bool {
            guard verifier.verify(signedToken)?.licenseID == record.licenseID else { return false }
            guard activationRecordStore.read().map({ $0 == record }) ?? true else { return false }
            guard activationRecordStore.write(record),
                activationRecordStore.read() == record
            else { return false }
            guard store.write(signedToken), storedValidToken?.licenseID == record.licenseID
            else {
                // Keep the record for remote seat recovery and clear any stale migrated
                // token or mirror so app and CLI stay locked until cleanup completes.
                _ = store.write(nil)
                _ = cliTokenFile.write(nil)
                _ = seatReferenceFile.write(nil)
                return false
            }
            guard cliTokenFile.write(signedToken) else {
                // Keep the record for remote seat recovery and attempt to relock the app
                // and remove any stale migrated mirror.
                _ = store.write(nil)
                _ = cliTokenFile.write(nil)
                _ = seatReferenceFile.write(nil)
                return false
            }
            // The non-secret seat reference only aids a future Migration Assistant transfer;
            // failing to write it must never abort an already-allocated paid activation.
            let seatReference = LicenseSeatReference(record)
            if !seatReferenceFile.write(seatReference) {
                _ = seatReferenceFile.write(nil)
            }
            return true
        }

        /// Clears only the exact record that initiated the remote request. After an `await`,
        /// a newer activation may exist; comparing the full record prevents the old response
        /// from deleting it. Token and CLI cleanup happen before the credential record so a
        /// failed cleanup can be retried without losing the provider instance id.
        func clearActivation(
            ifMatching expected: LicenseActivationRecord
        ) -> LicenseActivationCleanupResult {
            guard activationRecordStore.read() == expected else { return .superseded }
            let originalToken = store.read()
            let originalCLIToken = cliTokenFile.read() ?? originalToken
            let originalSeat = seatReferenceFile.read()
            if let token = originalToken,
                let currentLicenseID = verifier.verify(token)?.licenseID,
                currentLicenseID != expected.licenseID
            {
                return .superseded
            }

            guard cliTokenFile.write(nil) else { return .failed }
            guard seatReferenceFile.write(nil) else {
                if let originalCLIToken { _ = cliTokenFile.write(originalCLIToken) }
                return .failed
            }
            guard store.write(nil) else {
                if let originalCLIToken { _ = cliTokenFile.write(originalCLIToken) }
                if let originalSeat { _ = seatReferenceFile.write(originalSeat) }
                return .failed
            }
            guard activationRecordStore.write(nil) else { return .failed }
            return .cleared
        }

        /// Clears a migrated container activation atomically once the previous Mac's seat has
        /// been released remotely.
        func clearMigratedActivation(
            ifMatching expected: LicenseSeatReference
        ) -> LicenseActivationCleanupResult {
            guard activationRecordStore.read() == nil, migratedSeatReference == expected else {
                return .superseded
            }
            let originalToken = store.read() ?? cliTokenFile.read()
            guard cliTokenFile.write(nil) else { return .failed }
            guard seatReferenceFile.write(nil) else {
                if let originalToken { _ = cliTokenFile.write(originalToken) }
                return .failed
            }
            guard store.write(nil) else {
                if let originalToken { _ = cliTokenFile.write(originalToken) }
                _ = seatReferenceFile.write(expected)
                return .failed
            }
            return .cleared
        }

        /// When macOS Migration Assistant copies the container without `ThisDeviceOnly`
        /// Keychain items, adopt a valid signed `CLITokenFile` back into the Keychain so the
        /// app and CLI stay in agreement instead of dropping the GUI straight to Free.
        private func adoptMigratedContainerTokenIfNeeded() {
            guard store.isItemDefinitelyMissing, activationRecordStore.isItemDefinitelyMissing
            else { return }
            guard let migratedToken = cliTokenFile.read(),
                verifier.verify(migratedToken) != nil
            else { return }
            _ = store.write(migratedToken)
        }

        /// Backfills `pro-seat.json` for users who activated on an earlier build before the
        /// non-secret seat reference existed, so a future Migration Assistant transfer works.
        private func backfillSeatReferenceIfNeeded() {
            guard let record = activationRecordStore.read(),
                let token = storedValidToken,
                token.licenseID == record.licenseID
            else { return }
            let expected = LicenseSeatReference(record)
            if seatReferenceFile.read() != expected {
                _ = seatReferenceFile.write(expected)
            }
        }

        private var storedValidToken: LicenseToken? {
            if let token = store.read() {
                return verifier.verify(token)
            }
            // Read-only fallback to a valid migrated container token when both Keychain items
            // are confirmed missing (never mutating Keychain inside a getter).
            guard store.isItemDefinitelyMissing,
                activationRecordStore.isItemDefinitelyMissing,
                let migratedToken = cliTokenFile.read()
            else { return nil }
            return verifier.verify(migratedToken)
        }
    }
#endif
