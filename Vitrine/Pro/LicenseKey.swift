import Foundation
import Security
import VitrineDomain
import os

#if VITRINE_DIRECT_DOWNLOAD
    /// Secret provider data needed to release exactly one machine seat later.
    ///
    /// The raw key intentionally lives outside `LicenseToken`: the signed token is mirrored to
    /// a CLI-readable file, while this record stays in the Keychain. The custom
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

    /// Where the signed PRO license token is persisted. The default is the
    /// **Keychain** (no iCloud sync) rather than `UserDefaults`, whose plist is
    /// world-readable by any process running as the user — making the token trivial to copy
    /// and replay across machines. Injectable so tests use an in-memory
    /// store without touching the real Keychain.
    protocol LicenseTokenStore {
        /// Returns `nil` when there is no token, and throws when the store cannot be read.
        func read() throws -> String?
        @discardableResult func write(_ token: String?) -> Bool
    }

    /// Storage for the raw activation credential and provider instance id.
    protocol LicenseActivationRecordStore {
        /// Returns `nil` when there is no usable record, and throws when the store cannot be read.
        func read() throws -> LicenseActivationRecord?
        @discardableResult func write(_ record: LicenseActivationRecord?) -> Bool
    }

    /// Shared Keychain byte primitive for the separate token and secret-record accounts.
    /// Updating in place avoids the delete-before-add window that could discard a working
    /// entitlement if `SecItemAdd` later failed.
    private struct KeychainLicenseDataStore {
        let account: String

        private let service = "com.johnny4young.vitrine.pro"

        private var baseQuery: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
        }

        func read() throws -> Data? {
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound { return nil }
            guard status == errSecSuccess else {
                Log.settings.error(
                    "The license Keychain could not be read (status \(status, privacy: .public))")
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
            return item as? Data
        }

        @discardableResult
        func write(_ data: Data?) -> Bool {
            guard let data else {
                let status = SecItemDelete(baseQuery as CFDictionary)
                guard status == errSecSuccess || status == errSecItemNotFound else {
                    Log.settings.error(
                        "The license Keychain item could not be removed (status \(status, privacy: .public))"
                    )
                    return false
                }
                return true
            }

            // macOS ignores the accessibility attribute without the data-protection keychain,
            // so it does not keep the item on this Mac.
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]
            let updateStatus = SecItemUpdate(
                baseQuery as CFDictionary,
                attributes as CFDictionary)
            if updateStatus == errSecSuccess { return true }
            guard updateStatus == errSecItemNotFound else {
                Log.settings.error(
                    "The license Keychain item could not be updated (status \(updateStatus, privacy: .public))"
                )
                return false
            }

            var add = baseQuery
            for (key, value) in attributes {
                add[key] = value
            }
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            if addStatus != errSecSuccess {
                Log.settings.error(
                    "The license Keychain item could not be added (status \(addStatus, privacy: .public))"
                )
                return false
            }
            return true
        }
    }

    enum KeychainLicenseReadError: Error, Equatable {
        case invalidUTF8
    }

    /// Persists the token as a generic-password Keychain item. Not a hard DRM boundary (a
    /// determined user can still export their own item), but it raises seat-sharing well above
    /// `cat`-ing a preferences plist.
    struct KeychainLicenseStore: LicenseTokenStore {
        private let readData: () throws -> Data?
        private let writeData: (Data?) -> Bool

        init() {
            let dataStore = KeychainLicenseDataStore(account: "license-token")
            self.readData = { try dataStore.read() }
            self.writeData = { dataStore.write($0) }
        }

        init(
            readData: @escaping () throws -> Data?,
            writeData: @escaping (Data?) -> Bool = { _ in true }
        ) {
            self.readData = readData
            self.writeData = writeData
        }

        func read() throws -> String? {
            guard let data = try readData() else { return nil }
            guard let token = String(data: data, encoding: .utf8) else {
                Log.settings.error("The license token in Keychain is not valid UTF-8")
                throw KeychainLicenseReadError.invalidUTF8
            }
            return token
        }

        @discardableResult
        func write(_ token: String?) -> Bool {
            writeData(token?.data(using: .utf8))
        }
    }

    /// Stores the credential record under a separate Keychain account. It is
    /// neither synced through iCloud nor mirrored to disk.
    struct KeychainLicenseActivationRecordStore: LicenseActivationRecordStore {
        private let readData: () throws -> Data?
        private let writeData: (Data?) -> Bool

        init() {
            let dataStore = KeychainLicenseDataStore(account: "activation-record")
            self.readData = { try dataStore.read() }
            self.writeData = { dataStore.write($0) }
        }

        init(
            readData: @escaping () throws -> Data?,
            writeData: @escaping (Data?) -> Bool = { _ in true }
        ) {
            self.readData = readData
            self.writeData = writeData
        }

        func read() throws -> LicenseActivationRecord? {
            guard let data = try readData() else { return nil }
            do {
                return try JSONDecoder().decode(LicenseActivationRecord.self, from: data)
            } catch {
                Log.settings.error("The license activation record in Keychain could not be decoded")
                throw error
            }
        }

        @discardableResult
        func write(_ record: LicenseActivationRecord?) -> Bool {
            guard let record else { return writeData(nil) }
            guard let data = try? JSONEncoder().encode(record) else { return false }
            return writeData(data)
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
                    let nsError = error as NSError
                    Log.settings.error(
                        "Failed to remove CLI token file (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))"
                    )
                    return false
                }
            }
            let directory = url.deletingLastPathComponent()
            let temporaryURL = directory.appendingPathComponent(
                ".pro-license.\(UUID().uuidString).tmp", isDirectory: false)
            do {
                try fileManager.createDirectory(
                    at: directory, withIntermediateDirectories: true)
                guard let data = token.data(using: .utf8) else { return false }
                guard
                    fileManager.createFile(
                        atPath: temporaryURL.path,
                        contents: data,
                        attributes: [.posixPermissions: 0o600])
                else {
                    Log.settings.error("Failed to stage 0600 CLI token file")
                    return false
                }
                guard Darwin.rename(temporaryURL.path, url.path) == 0 else {
                    let err = errno
                    try? fileManager.removeItem(at: temporaryURL)
                    Log.settings.error(
                        "Failed to publish CLI token file (errno \(err, privacy: .public))")
                    return false
                }
                return true
            } catch {
                try? fileManager.removeItem(at: temporaryURL)
                let nsError = error as NSError
                Log.settings.error(
                    "Failed to write CLI token file (\(nsError.domain, privacy: .public) \(nsError.code, privacy: .public))"
                )
                return false
            }
        }
    }

    enum LicenseActivationStorageResult: Equatable {
        case stored
        /// Part of the activation is stored, or may be, so its seat must be kept.
        case incomplete
        /// None of the activation is stored, so its seat can be released.
        case notStored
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
        /// Kept while the Keychain cannot be read, so a refresh does not relock a valid license.
        private var lastValidToken: String?

        init(
            store: LicenseTokenStore = KeychainLicenseStore(),
            activationRecordStore: LicenseActivationRecordStore =
                KeychainLicenseActivationRecordStore(),
            verifier: LicenseVerifier = .embedded,
            cliTokenFile: CLITokenFile = CLITokenFile()
        ) {
            self.store = store
            self.activationRecordStore = activationRecordStore
            self.verifier = verifier
            self.cliTokenFile = cliTokenFile
        }

        /// Whether the stored token currently verifies — read instantly and offline at boot.
        var cachedIsPro: Bool { validToken != nil }

        /// Re-verifies the stored token offline (no network). A lenient periodic provider
        /// re-validation (refund/deactivation) layers on later; the offline signature check is
        /// the fast path and the CLI's only path.
        func currentIsPro() async -> Bool {
            guard let token = validToken else { return false }
            // An activation cut short after the token write never reached the CLI. A remembered
            // token may belong to a license removed since.
            if !FileManager.default.fileExists(atPath: cliTokenFile.url.path),
                (try? store.read()) == token
            {
                cliTokenFile.write(token)
            }
            return true
        }

        /// The currently manageable seat record. A record can survive a partial local write,
        /// allowing the user to release a remotely-consumed seat instead of orphaning it.
        /// `nil` means that there is none: an unreadable record, or an unreadable token without a
        /// record, throws instead, because either one can belong to a seat this Mac already holds.
        var activationRecordForDeactivation: LicenseActivationRecord? {
            get throws {
                if let record = try activationRecordStore.read() { return record }
                _ = try store.read()
                return nil
            }
        }

        /// Persists the secret record before the signed entitlement. Every value is validated
        /// and the token's traceable license id must match the provider record. A different
        /// recoverable record is never overwritten, because doing so would lose the only data
        /// capable of releasing its already-consumed remote seat. A store that cannot be read
        /// may hold such a record, so it is not written either.
        func setActivation(
            signedToken: String, record: LicenseActivationRecord
        ) -> LicenseActivationStorageResult {
            guard verifier.verify(signedToken)?.licenseID == record.licenseID
            else { return .notStored }
            var resultIfUnreadable = LicenseActivationStorageResult.notStored
            do {
                if let existing = try activationRecordForDeactivation, existing != record {
                    return .notStored
                }
                guard activationRecordStore.write(record) else { return .notStored }
                resultIfUnreadable = .incomplete
                guard try activationRecordForDeactivation == record else { return .notStored }
                guard store.write(signedToken), try store.read() == signedToken
                else { return .incomplete }
            } catch {
                return resultIfUnreadable
            }
            guard cliTokenFile.write(signedToken) else {
                // Keep the record for remote seat recovery and attempt to relock the app.
                // Cleanup can also fail; return failure even if a valid token survives.
                _ = removeToken()
                return .incomplete
            }
            return .stored
        }

        /// Clears only the exact record that initiated the remote request. After an `await`,
        /// a newer activation may exist; comparing the full record prevents the old response
        /// from deleting it. Token and CLI cleanup happen before the credential record so a
        /// failed cleanup can be retried without losing the provider instance id. An unreadable
        /// record is a failed cleanup, not a newer activation; an unreadable token is deleted.
        func clearActivation(
            ifMatching expected: LicenseActivationRecord
        ) -> LicenseActivationCleanupResult {
            // The seat is free, so PRO must not stay on without reading the token again.
            lastValidToken = nil
            do {
                guard try activationRecordForDeactivation == expected else { return .superseded }
            } catch {
                return .failed
            }
            let originalToken = try? store.read()
            if let token = originalToken,
                let currentLicenseID = verifier.verify(token)?.licenseID,
                currentLicenseID != expected.licenseID
            {
                return .superseded
            }

            guard cliTokenFile.write(nil) else { return .failed }
            guard removeToken() else {
                if let originalToken { _ = cliTokenFile.write(originalToken) }
                return .failed
            }
            guard activationRecordStore.write(nil) else { return .failed }
            return .cleared
        }

        private var validToken: String? {
            do {
                lastValidToken = try store.read().flatMap {
                    verifier.verify($0) == nil ? nil : $0
                }
            } catch {}
            return lastValidToken
        }

        private func removeToken() -> Bool {
            guard store.write(nil) else { return false }
            lastValidToken = nil
            return true
        }
    }
#endif
