import CryptoKit
import Foundation
import VitrineDomain
import os

#if VITRINE_DIRECT_DOWNLOAD
    /// One-time online license activation for the direct-download build.
    ///
    /// Flow (the official app signs locally): the user pastes a Polar license key →
    /// `LicenseActivationService` validates it once against the Polar Customer Portal License
    /// Keys API → on success the app mints its **own** `LicenseToken`, signs it with a private
    /// key **injected at build time** (`LicenseSigningKey.embedded`), and hands the signed token
    /// to the `LicenseKeyProvider` (which persists it to the Keychain and writes the CLI's
    /// shared token file). Every later check — relaunch and the `vitrine` CLI — verifies that
    /// token **offline** against the embedded public key, so the runtime gate never touches the
    /// network again and is provider-independent.
    ///
    /// Honor/convenience model, not anti-fork DRM: a build compiled from source without the
    /// injected signing key (`LicenseSigningKey.embedded == nil`) simply cannot mint a token,
    /// so it stays free — exactly the "free unless the release private key is injected"
    /// posture. The signature only stops a hand-edited token and lets the CLI trust the app's
    /// activation offline.

    /// Build-time Polar Customer Portal identifiers injected into `Info.plist`.
    /// Empty or unexpanded values stay `nil` so unconfigured builds fail closed.
    nonisolated enum PolarConfiguration {
        static let organizationIDInfoPlistKey = "VitrinePolarOrganizationID"
        static let benefitIDInfoPlistKey = "VitrinePolarBenefitID"

        static var organizationID: String? {
            normalizedValue(
                Bundle.main.object(forInfoDictionaryKey: organizationIDInfoPlistKey) as? String)
        }

        static var benefitID: String? {
            normalizedValue(
                Bundle.main.object(forInfoDictionaryKey: benefitIDInfoPlistKey) as? String)
        }

        static func normalizedValue(_ raw: String?) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmed.isEmpty,
                !trimmed.hasPrefix("$(")
            else { return nil }
            return trimmed
        }
    }

    /// The bits a successful Polar activation yields that the app needs to mint a token
    /// and to later deactivate the seat.
    struct LicenseActivation: Equatable {
        /// The license identifier (Polar license-key id), carried into the token so a
        /// stored token is traceable to its purchase. Never a secret.
        let licenseID: String
        /// The activation id Polar returns, needed to deactivate this specific seat later.
        let instanceID: String
        /// The license status as Polar reports it (e.g. `granted`).
        let status: String
    }

    /// A typed activation failure, so the paywall can tell "wrong key" from "no internet"
    /// instead of one generic message.
    enum LicenseActivationError: Error, Equatable, Sendable {
        /// This build has no valid activation endpoint or Polar product pins, so no credential
        /// may be sent.
        case notConfigured
        /// Polar rejected the key (unknown, disabled, revoked, expired, or wrong product).
        case invalidKey
        /// The key is valid but already activated on its maximum number of machines.
        case activationLimitReached
        /// The request never reached a verdict (transport, timeout, or an undecodable body).
        case network(String)
        /// Polar returned an explicit error message.
        case server(String)
    }

    /// Validates a license key against a provider (Polar in production, a fake in
    /// tests). Abstracted so `LicenseActivationService` is unit-testable without the network.
    ///
    /// `nonisolated`, like `LicenseKeyDeactivator`: every conformer is isolation-agnostic (a
    /// `nonisolated struct` in production, structs and actors in tests). Without the keyword,
    /// Swift 6 gives the protocol this module's default `MainActor` isolation, and an actor
    /// cannot conform to a main-actor-isolated protocol.
    nonisolated protocol LicenseKeyValidator: Sendable {
        /// Activates `licenseKey` for a named instance (the user's machine), returning the
        /// activation details or throwing a `LicenseActivationError`.
        func activate(licenseKey: String, instanceName: String) async throws -> LicenseActivation
    }

    /// Typed remote failures keep local cleanup policy out of the HTTP client.
    enum LicenseDeactivationError: Error, Equatable, Sendable {
        /// This build has no valid deactivation endpoint or Polar pins, so the seat stays active.
        case notConfigured
        /// The specific activation is already absent, so local cleanup is safe and idempotent.
        case alreadyInactive
        /// The request never reached a provider verdict.
        case network(String)
        /// The provider reached a verdict but would not release this activation.
        case refused(String)
    }

    /// Releases a previously recorded provider activation. The raw key crosses only this
    /// boundary and is never exposed to defaults, diagnostics, or the CLI token file.
    /// `nonisolated` for the same reason as `LicenseKeyValidator`.
    nonisolated protocol LicenseKeyDeactivator: Sendable {
        func deactivate(licenseKey: String, instanceID: String) async throws
    }

    /// The production validator: a thin client for the Polar Customer Portal License Keys API
    /// (`POST /v1/customer-portal/license-keys/activate` and `…/deactivate`). The license key
    /// is itself the credential, so no Polar API secret is embedded in the app. Response parsing
    /// is a pure, testable function (`parse(status:data:expectedOrganizationID:expectedBenefitID:now:)`)
    /// exercised with canned payloads.
    nonisolated struct PolarValidator: LicenseKeyValidator, LicenseKeyDeactivator {
        /// Pinned Polar organization and benefit UUIDs for Vitrine PRO. Because the same Polar
        /// organization can host multiple products, both pins must match the activation response
        /// before minting a token. Unconfigured builds (`nil`) fail closed before networking.
        var organizationID: String? = PolarConfiguration.organizationID
        var expectedBenefitID: String? = PolarConfiguration.benefitID

        /// The activation endpoint. Overridable so a test or a self-host can repoint it.
        var endpoint = VitrineLinks.polarActivationEndpoint
        /// Kept separate from activation so tests and alternate deployments cannot
        /// accidentally send credentials to the wrong route.
        var deactivationEndpoint = VitrineLinks.polarDeactivationEndpoint
        /// Bound the one online activation attempt so a stalled network does not leave the
        /// paywall spinner waiting indefinitely.
        nonisolated static let requestTimeout: TimeInterval = 20
        /// The session used for the one activation request.
        var session: URLSession = Self.defaultSession()
        /// Injectable clock for expiration checks.
        var now: @Sendable () -> Date = { Date() }

        func activate(
            licenseKey: String, instanceName: String
        ) async throws -> LicenseActivation {
            guard let endpoint,
                let orgID = PolarConfiguration.normalizedValue(organizationID),
                let benefitID = PolarConfiguration.normalizedValue(expectedBenefitID)
            else {
                throw LicenseActivationError.notConfigured
            }
            let request = try Self.activationRequest(
                licenseKey: licenseKey,
                organizationID: orgID,
                label: instanceName,
                endpoint: endpoint)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                throw LicenseActivationError.network(error.localizedDescription)
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return try Self.parse(
                status: status,
                data: data,
                expectedOrganizationID: orgID,
                expectedBenefitID: benefitID,
                now: now())
        }

        func deactivate(licenseKey: String, instanceID: String) async throws {
            guard let deactivationEndpoint,
                let orgID = PolarConfiguration.normalizedValue(organizationID),
                PolarConfiguration.normalizedValue(expectedBenefitID) != nil
            else {
                throw LicenseDeactivationError.notConfigured
            }
            let request = try Self.deactivationRequest(
                licenseKey: licenseKey,
                organizationID: orgID,
                activationID: instanceID,
                endpoint: deactivationEndpoint)
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                throw LicenseDeactivationError.network(error.localizedDescription)
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            try Self.parseDeactivation(status: status, data: data)
        }

        /// A privacy-scoped session for license activation. The license key is a credential,
        /// so this one-off request should not share website cookies or caches with the rest of
        /// the process.
        nonisolated static func defaultSession() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = requestTimeout
            configuration.timeoutIntervalForResource = requestTimeout
            return URLSession(configuration: configuration)
        }

        /// Builds the activation request as a pure value so its route, headers, timeout, and
        /// JSON body remain regression-tested without network interception.
        nonisolated static func activationRequest(
            licenseKey: String, organizationID: String, label: String, endpoint: URL
        ) throws -> URLRequest {
            let payload = PolarActivateRequest(
                key: licenseKey,
                organizationID: organizationID,
                label: label)
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try sortedJSONEncoder().encode(payload)
            request.timeoutInterval = requestTimeout
            return request
        }

        /// Builds the deactivation request as a pure value so its route, headers, timeout, and
        /// JSON body remain regression-tested without network interception.
        nonisolated static func deactivationRequest(
            licenseKey: String, organizationID: String, activationID: String, endpoint: URL
        ) throws -> URLRequest {
            let payload = PolarDeactivateRequest(
                key: licenseKey,
                organizationID: organizationID,
                activationID: activationID)
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.httpBody = try sortedJSONEncoder().encode(payload)
            request.timeoutInterval = requestTimeout
            return request
        }

        /// Maps a Polar activation response to a `LicenseActivation` or a typed error.
        /// Pure and `nonisolated` so tests can drive it with canned bytes off the main actor.
        nonisolated static func parse(
            status: Int,
            data: Data,
            expectedOrganizationID: String,
            expectedBenefitID: String,
            now: Date = Date()
        ) throws -> LicenseActivation {
            if status == 0 || status >= 500 {
                throw LicenseActivationError.network("License service error (HTTP \(status)).")
            }
            guard (200...299).contains(status) else {
                let message = extractErrorMessage(from: data)
                if let message, isLimitMessage(message) {
                    throw LicenseActivationError.activationLimitReached
                }
                if status == 404 {
                    throw LicenseActivationError.invalidKey
                }
                if let message {
                    throw LicenseActivationError.server(message)
                }
                throw LicenseActivationError.invalidKey
            }

            guard let decoded = try? JSONDecoder().decode(PolarActivateResponse.self, from: data)
            else {
                throw LicenseActivationError.network("Unreadable response (HTTP \(status)).")
            }

            // Pin both organization_id and benefit_id so keys from sibling products in the
            // same Polar organization cannot unlock Vitrine PRO.
            let activationID = decoded.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let licenseKey = decoded.licenseKey
            let licenseID = licenseKey.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !activationID.isEmpty,
                !licenseID.isEmpty,
                licenseID == decoded.licenseKeyID.trimmingCharacters(in: .whitespacesAndNewlines),
                licenseKey.status == "granted",
                licenseKey.organizationID == expectedOrganizationID,
                licenseKey.benefitID == expectedBenefitID
            else {
                throw LicenseActivationError.invalidKey
            }

            if let expiresAtRaw = licenseKey.expiresAt?.trimmingCharacters(
                in: .whitespacesAndNewlines), !expiresAtRaw.isEmpty
            {
                guard let expiresAt = parseISO8601(expiresAtRaw), expiresAt > now else {
                    throw LicenseActivationError.invalidKey
                }
            }

            return LicenseActivation(
                licenseID: licenseID,
                instanceID: activationID,
                status: licenseKey.status)
        }

        /// Maps a Polar deactivation response. Polar returns `204 No Content` with an empty
        /// body on success and `404` when the activation or key is already absent.
        nonisolated static func parseDeactivation(status: Int, data: Data) throws {
            if (200...299).contains(status) {
                return
            }
            if status == 0 || status >= 500 {
                throw LicenseDeactivationError.network("License service error (HTTP \(status)).")
            }
            let message = extractErrorMessage(from: data)
            if status == 404 {
                if let message, isMissingKeyOnlyMessage(message) {
                    throw LicenseDeactivationError.refused(message)
                }
                throw LicenseDeactivationError.alreadyInactive
            }
            if let message, isAlreadyInactiveMessage(message) {
                throw LicenseDeactivationError.alreadyInactive
            }
            throw LicenseDeactivationError.refused(message ?? "Deactivation was refused.")
        }

        private nonisolated static func sortedJSONEncoder() -> JSONEncoder {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return encoder
        }

        private nonisolated static func parseISO8601(_ raw: String) -> Date? {
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: raw) { return date }
            let basic = ISO8601DateFormatter()
            basic.formatOptions = [.withInternetDateTime]
            return basic.date(from: raw)
        }

        private nonisolated static func isLimitMessage(_ message: String) -> Bool {
            let normalized = message.lowercased()
            return normalized.contains("limit") || normalized.contains("maximum")
        }

        private nonisolated static func isAlreadyInactiveMessage(_ message: String) -> Bool {
            let normalized = message.lowercased()
            let namesSeat =
                normalized.contains("activation") || normalized.contains("instance")
            let saysAbsent =
                normalized.contains("not found")
                || normalized.contains("inactive")
                || normalized.contains("already deactivated")
            return namesSeat && saysAbsent
        }

        private nonisolated static func isMissingKeyOnlyMessage(_ message: String) -> Bool {
            let normalized = message.lowercased()
            return normalized.contains("license key")
                && normalized.contains("not found")
                && !normalized.contains("activation")
                && !normalized.contains("instance")
        }

        private nonisolated static func extractErrorMessage(from data: Data) -> String? {
            guard !data.isEmpty,
                let decoded = try? JSONDecoder().decode(PolarErrorResponse.self, from: data)
            else { return nil }
            let message = decoded.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            return message?.isEmpty == false ? message : nil
        }

        private struct PolarActivateRequest: Encodable {
            let key: String
            let organizationID: String
            let label: String

            enum CodingKeys: String, CodingKey {
                case key, label
                case organizationID = "organization_id"
            }
        }

        private struct PolarDeactivateRequest: Encodable {
            let key: String
            let organizationID: String
            let activationID: String

            enum CodingKeys: String, CodingKey {
                case key
                case organizationID = "organization_id"
                case activationID = "activation_id"
            }
        }

        private struct PolarActivateResponse: Decodable {
            let id: String
            let licenseKeyID: String
            let licenseKey: PolarLicenseKey

            struct PolarLicenseKey: Decodable {
                let id: String
                let organizationID: String
                let benefitID: String
                let status: String
                let expiresAt: String?

                enum CodingKeys: String, CodingKey {
                    case id, status
                    case organizationID = "organization_id"
                    case benefitID = "benefit_id"
                    case expiresAt = "expires_at"
                }
            }

            enum CodingKeys: String, CodingKey {
                case id
                case licenseKeyID = "license_key_id"
                case licenseKey = "license_key"
            }
        }

        private struct PolarErrorResponse: Decodable {
            let error: String?
            let detail: DetailValue?

            var message: String? {
                if let text = detail?.text, !text.isEmpty { return text }
                return error
            }

            enum DetailValue: Decodable {
                case string(String)
                case items([Item])

                struct Item: Decodable { let msg: String? }

                var text: String? {
                    switch self {
                    case .string(let value): return value
                    case .items(let items):
                        let joined = items.compactMap(\.msg).joined(separator: "; ")
                        return joined.isEmpty ? nil : joined
                    }
                }

                init(from decoder: any Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    if let value = try? container.decode(String.self) {
                        self = .string(value)
                    } else if let items = try? container.decode([Item].self) {
                        self = .items(items)
                    } else {
                        self = .string("")
                    }
                }
            }
        }
    }

    /// The outcome of an activation attempt, surfaced to the UI.
    enum ActivationOutcome: Equatable {
        /// Activated; carries the locally-signed token and the secret seat record to persist.
        case activated(signedToken: String, record: LicenseActivationRecord)
        /// Polar rejected the key.
        case invalidKey
        /// The key is valid but its activation limit is reached.
        case activationLimitReached
        /// Couldn't reach a verdict (offline / transport).
        case network
        /// This build has no embedded signing key or Polar configuration, so it can't mint a
        /// token — it is a free build by construction.
        case notConfigured

        /// Whether PRO should now be unlocked.
        var didActivate: Bool { if case .activated = self { true } else { false } }
    }

    /// Orchestrates activation: validate against the provider → mint a locally-signed
    /// `LicenseToken` → return it for persistence. The validator and signing key are injected
    /// so the whole flow is unit-tested with a fake validator and a development key, never the
    /// network or the production key.
    struct LicenseActivationService {
        let validator: LicenseKeyValidator
        /// The build-injected signing key, or `nil` on a from-source build (→ `notConfigured`).
        let signingKey: Curve25519.Signing.PrivateKey?
        /// The activation label shown in the Polar dashboard for this seat.
        var instanceName: String = LicenseActivationService.defaultInstanceName
        /// Injectable clock so the minted token's `issuedAt` is deterministic under test.
        var now: () -> Date = { Date() }

        /// Validates `licenseKey`, and on success mints and signs a token locally.
        func activate(licenseKey: String) async -> ActivationOutcome {
            guard let signingKey else { return .notConfigured }
            let key = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return .invalidKey }
            do {
                let activation = try await validator.activate(
                    licenseKey: key, instanceName: instanceName)
                let token = LicenseToken(licenseID: activation.licenseID, issuedAt: now())
                let signed = try LicenseSigner.sign(token, with: signingKey)
                guard
                    let record = LicenseActivationRecord(
                        licenseKey: key,
                        licenseID: activation.licenseID,
                        instanceID: activation.instanceID)
                else { return .invalidKey }
                return .activated(signedToken: signed, record: record)
            } catch LicenseActivationError.invalidKey {
                return .invalidKey
            } catch LicenseActivationError.activationLimitReached {
                return .activationLimitReached
            } catch LicenseActivationError.notConfigured {
                return .notConfigured
            } catch LicenseActivationError.server(let message) {
                // Log a typed reason plus a derived length only — the server-supplied
                // message is external, untrusted text and must never be logged at
                // `.public` (Log.swift privacy rule).
                Log.settings.error(
                    "License activation refused by server (message length \(message.count, privacy: .public))"
                )
                return .invalidKey
            } catch {
                return .network
            }
        }

        /// New seats use a generic name rather than disclosing the user's computer name.
        /// Existing provider activations are never renamed or reactivated by this default.
        static let defaultInstanceName = "Vitrine"
    }

    /// The remote verdict surfaced to entitlement coordination and Settings.
    enum LicenseDeactivationOutcome: Equatable, Sendable {
        case deactivated
        case alreadyInactive
        case notActivated
        case network
        case refused
        /// A different activation replaced the requested record while the network awaited.
        case superseded
        /// The provider released the seat, but local token cleanup must be retried.
        case localCleanupFailed

        var permitsLocalCleanup: Bool {
            self == .deactivated || self == .alreadyInactive
        }
    }

    /// Resolves only the remote half of deactivation. Entitlement coordination owns the
    /// record comparison and local cleanup so actor reentrancy cannot clear a newer seat.
    struct LicenseDeactivationService {
        let deactivator: LicenseKeyDeactivator

        func deactivate(record: LicenseActivationRecord) async -> LicenseDeactivationOutcome {
            do {
                try await deactivator.deactivate(
                    licenseKey: record.licenseKey,
                    instanceID: record.instanceID)
                return .deactivated
            } catch LicenseDeactivationError.alreadyInactive {
                return .alreadyInactive
            } catch LicenseDeactivationError.notConfigured {
                return .refused
            } catch LicenseDeactivationError.refused(let message) {
                Log.settings.error(
                    "License deactivation refused by server (message length \(message.count, privacy: .public))"
                )
                return .refused
            } catch {
                return .network
            }
        }
    }

#endif
