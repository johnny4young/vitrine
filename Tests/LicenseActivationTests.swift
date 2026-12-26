import CryptoKit
import Foundation
import Testing
import VitrineDomain
import os

@testable import Vitrine

#if VITRINE_DIRECT_DOWNLOAD
    /// Direct-download license activation (embedded-key activation model): the Polar response
    /// parser, the activation service's local minting, and the end-to-end handoff from the app's
    /// activation to the `vitrine` CLI's offline check — all driven by a throwaway **development**
    /// keypair, never the network or the production key.
    @Suite("License activation")
    @MainActor
    struct LicenseActivationTests {
        private nonisolated static let testOrgID = "org-vitrine-test-uuid"
        private nonisolated static let testBenefitID = "benefit-vitrine-pro-uuid"

        /// A canned validator so the service is tested without the Polar network.
        nonisolated struct StubValidator: LicenseKeyValidator {
            var result: Result<LicenseActivation, LicenseActivationError>
            func activate(
                licenseKey: String, instanceName: String
            ) async throws -> LicenseActivation {
                try result.get()
            }
        }

        actor InstanceNameValidator: LicenseKeyValidator {
            private(set) var receivedName: String?

            func activate(
                licenseKey: String, instanceName: String
            ) async throws -> LicenseActivation {
                receivedName = instanceName
                return LicenseActivation(
                    licenseID: "LOCAL", instanceID: "local-instance", status: "granted")
            }
        }

        @Test func newActivationsUseAGenericSeatName() async {
            let validator = InstanceNameValidator()
            let service = LicenseActivationService(
                validator: validator, signingKey: Curve25519.Signing.PrivateKey())
            #expect((await service.activate(licenseKey: "LOCAL-KEY")).didActivate)
            #expect(await validator.receivedName == "Vitrine")
        }

        /// A validator that would fail the outcome if the service tried to call it.
        nonisolated struct UnexpectedValidator: LicenseKeyValidator {
            func activate(
                licenseKey: String, instanceName: String
            ) async throws -> LicenseActivation {
                throw LicenseActivationError.network("unexpected validation call")
            }
        }

        nonisolated struct StubDeactivator: LicenseKeyDeactivator {
            var result: Result<Void, LicenseDeactivationError>

            func deactivate(licenseKey: String, instanceID: String) async throws {
                try result.get()
            }
        }

        /// An in-memory token store so the provider round-trip never touches the real Keychain.
        final class InMemoryTokenStore: LicenseTokenStore {
            private var token: String?
            func read() -> String? { token }
            func write(_ token: String?) -> Bool {
                self.token = token
                return true
            }
        }

        final class InMemoryActivationRecordStore: LicenseActivationRecordStore {
            private var record: LicenseActivationRecord?
            func read() -> LicenseActivationRecord? { record }
            func write(_ record: LicenseActivationRecord?) -> Bool {
                self.record = record
                return true
            }
        }

        private func tempTokenURL() -> URL {
            FileManager.default.temporaryDirectory
                .appendingPathComponent("vitrine-activation-test-\(UUID().uuidString)")
                .appendingPathComponent("pro-license.token", isDirectory: false)
        }

        // MARK: - Polar configuration

        @Test func polarConfigurationRejectsEmptyAndUnexpandedValues() {
            #expect(PolarConfiguration.normalizedValue(nil) == nil)
            #expect(PolarConfiguration.normalizedValue("") == nil)
            #expect(PolarConfiguration.normalizedValue("  \n ") == nil)
            #expect(PolarConfiguration.normalizedValue("$(VITRINE_POLAR_ORGANIZATION_ID)") == nil)
            #expect(PolarConfiguration.normalizedValue("  org-123  ") == "org-123")
        }

        // MARK: - Polar response parsing

        @Test func parsesASuccessfulActivation() throws {
            let json = Data(
                """
                {"id":"act-1","license_key_id":"lk-42","label":"Vitrine",
                 "license_key":{"id":"lk-42","organization_id":"\(Self.testOrgID)",
                                "benefit_id":"\(Self.testBenefitID)",
                                "status":"granted","expires_at":null}}
                """.utf8)
            let activation = try PolarValidator.parse(
                status: 200,
                data: json,
                expectedOrganizationID: Self.testOrgID,
                expectedBenefitID: Self.testBenefitID)
            #expect(
                activation
                    == LicenseActivation(
                        licenseID: "lk-42", instanceID: "act-1", status: "granted"))
        }

        @Test func parsesARealPolarResponseShape() throws {
            let json = Data(
                """
                {"id":"d6097f9f-7154-4b57-a7b9-5616c3efb037",
                 "license_key_id":"5f6a7b8c-1111-2222-3333-444455556666",
                 "label":"Vitrine",
                 "meta":{},
                 "created_at":"2026-01-01T00:00:00.000000Z",
                 "modified_at":null,
                 "license_key":{"id":"5f6a7b8c-1111-2222-3333-444455556666",
                                "organization_id":"\(Self.testOrgID)",
                                "customer_id":"cust-1",
                                "benefit_id":"\(Self.testBenefitID)",
                                "key":"VITRINE-XXXX-XXXX-XXXX",
                                "display_key":"****-XXXX",
                                "status":"granted",
                                "limit_activations":3,
                                "usage":1,
                                "limit_usage":null,
                                "validations":1,
                                "last_validated_at":"2026-01-01T00:00:00.000000Z",
                                "expires_at":"2027-01-01T00:00:00Z"}}
                """.utf8)
            let activation = try PolarValidator.parse(
                status: 200,
                data: json,
                expectedOrganizationID: Self.testOrgID,
                expectedBenefitID: Self.testBenefitID,
                now: Date(timeIntervalSince1970: 1_767_225_600))
            #expect(
                activation
                    == LicenseActivation(
                        licenseID: "5f6a7b8c-1111-2222-3333-444455556666",
                        instanceID: "d6097f9f-7154-4b57-a7b9-5616c3efb037",
                        status: "granted"))

            let fractionalJSON = Data(
                String(decoding: json, as: UTF8.self)
                    .replacingOccurrences(
                        of: "2027-01-01T00:00:00Z", with: "2027-01-01T00:00:00.000000Z"
                    ).utf8)
            let fractionalActivation = try PolarValidator.parse(
                status: 200,
                data: fractionalJSON,
                expectedOrganizationID: Self.testOrgID,
                expectedBenefitID: Self.testBenefitID,
                now: Date(timeIntervalSince1970: 1_767_225_600))
            #expect(fractionalActivation == activation)
        }

        @Test func parseMapsTheActivationLimitToATypedError() {
            for detail in [
                "License key activation limit reached.",
                "License key activation limit already reached",
            ] {
                let json = Data(#"{"error":"NotPermitted","detail":"\#(detail)"}"#.utf8)
                #expect(throws: LicenseActivationError.activationLimitReached) {
                    try PolarValidator.parse(
                        status: 403,
                        data: json,
                        expectedOrganizationID: Self.testOrgID,
                        expectedBenefitID: Self.testBenefitID)
                }
            }
            let fastAPI422 = Data(
                #"{"detail":[{"loc":["body","key"],"msg":"Field required","type":"missing"}]}"#.utf8
            )
            #expect(throws: LicenseActivationError.server("Field required")) {
                try PolarValidator.parse(
                    status: 422,
                    data: fastAPI422,
                    expectedOrganizationID: Self.testOrgID,
                    expectedBenefitID: Self.testBenefitID)
            }
        }

        @Test func parseMapsAnUnknownKeyToInvalidKey() {
            let json = Data(#"{"error":"ResourceNotFound","detail":"License key not found."}"#.utf8)
            #expect(throws: LicenseActivationError.invalidKey) {
                try PolarValidator.parse(
                    status: 404,
                    data: json,
                    expectedOrganizationID: Self.testOrgID,
                    expectedBenefitID: Self.testBenefitID)
            }
        }

        private nonisolated static func activationBody(
            id: String = "act-1",
            orgID: String = testOrgID,
            benefitID: String = testBenefitID,
            status: String = "granted",
            expiresAt: String? = nil,
            licenseKeyID: String = "lk-42",
            outerLicenseKeyID: String = "lk-42"
        ) -> String {
            let expiresField = expiresAt.map { "\"\($0)\"" } ?? "null"
            return """
                {"id":"\(id)","license_key_id":"\(outerLicenseKeyID)","label":"Vitrine",
                 "license_key":{"id":"\(licenseKeyID)","organization_id":"\(orgID)",
                                "benefit_id":"\(benefitID)",
                                "status":"\(status)","expires_at":\(expiresField)}}
                """
        }

        @Test(arguments: [
            (activationBody(benefitID: "sibling-benefit"), UnusableSeat.Reason.differentProduct),
            (activationBody(id: " act-1 ", benefitID: "sibling-benefit"), .differentProduct),
            (activationBody(orgID: "other-org-uuid"), .invalidLicense),
            (activationBody(orgID: "other-org", benefitID: "other-benefit"), .invalidLicense),
            (activationBody(benefitID: " "), .invalidLicense),
            (activationBody(status: "revoked"), .invalidLicense),
            (activationBody(status: "disabled"), .invalidLicense),
            (activationBody(expiresAt: "2025-01-01T00:00:00Z"), .invalidLicense),
            (activationBody(expiresAt: "2025-01-01T00:00:00.000000Z"), .invalidLicense),
            (activationBody(expiresAt: "not-a-timestamp"), .invalidLicense),
            (activationBody(outerLicenseKeyID: "lk-other"), .invalidLicense),
            (activationBody(licenseKeyID: "", outerLicenseKeyID: ""), .invalidLicense),
            (#"{"id":"act-1","license_key":{}}"#, .unreadableResponse),
        ])
        func parseKeepsTheIDOfARejectedSeat(body: String, reason: UnusableSeat.Reason) {
            #expect(
                throws: LicenseActivationError.unusableSeat(
                    UnusableSeat(instanceID: "act-1", reason: reason))
            ) {
                try PolarValidator.parse(
                    status: 200,
                    data: Data(body.utf8),
                    expectedOrganizationID: Self.testOrgID,
                    expectedBenefitID: Self.testBenefitID,
                    now: Date(timeIntervalSince1970: 1_770_000_000))
            }
        }

        @Test func parseWithoutAnActivationIDHasNoSeatToRelease() {
            let unreadable = LicenseActivationError.network("Unreadable response (HTTP 200).")
            for (body, error) in [
                (Self.activationBody(id: " "), LicenseActivationError.invalidKey),
                ("not json", unreadable),
                ("{}", unreadable),
                (#"{"id":" "}"#, unreadable),
            ] {
                #expect(throws: error) {
                    try PolarValidator.parse(
                        status: 200,
                        data: Data(body.utf8),
                        expectedOrganizationID: Self.testOrgID,
                        expectedBenefitID: Self.testBenefitID)
                }
            }
        }

        @Test func parseRejectsServerErrorsAsNetwork() {
            #expect(throws: LicenseActivationError.network("License service error (HTTP 503).")) {
                try PolarValidator.parse(
                    status: 503,
                    data: Data(),
                    expectedOrganizationID: Self.testOrgID,
                    expectedBenefitID: Self.testBenefitID)
            }
        }

        @Test func productionValidatorUsesAPrivateBoundedSession() {
            let validator = PolarValidator()
            #expect(validator.session !== URLSession.shared)
            #expect(
                validator.session.configuration.requestCachePolicy
                    == .reloadIgnoringLocalCacheData)
            #expect(
                validator.session.configuration.timeoutIntervalForRequest
                    == PolarValidator.requestTimeout)
            #expect(
                validator.session.configuration.timeoutIntervalForResource
                    == PolarValidator.requestTimeout)
        }

        @Test func missingActivationConfigFailsClosedBeforeNetworking() async {
            let signingKey = Curve25519.Signing.PrivateKey()

            var missingEndpoint = PolarValidator(
                organizationID: Self.testOrgID,
                expectedBenefitID: Self.testBenefitID)
            missingEndpoint.endpoint = nil
            #expect(
                await LicenseActivationService(
                    validator: missingEndpoint, signingKey: signingKey
                ).activate(licenseKey: "KEY") == .notConfigured)

            let missingOrg = PolarValidator(
                organizationID: nil,
                expectedBenefitID: Self.testBenefitID)
            #expect(
                await LicenseActivationService(
                    validator: missingOrg, signingKey: signingKey
                ).activate(licenseKey: "KEY") == .notConfigured)

            let missingBenefit = PolarValidator(
                organizationID: Self.testOrgID,
                expectedBenefitID: nil)
            #expect(
                await LicenseActivationService(
                    validator: missingBenefit, signingKey: signingKey
                ).activate(licenseKey: "KEY") == .notConfigured)
        }

        @Test func parseTreatsNonResourceNotFound404AsNetwork() {
            for body in [#"{"detail":"Not Found"}"#, "<html>Not found</html>", ""] {
                #expect(
                    throws: LicenseActivationError.network(
                        "Unexpected license service response (HTTP 404).")
                ) {
                    try PolarValidator.parse(
                        status: 404,
                        data: Data(body.utf8),
                        expectedOrganizationID: Self.testOrgID,
                        expectedBenefitID: Self.testBenefitID)
                }
            }
        }

        @Test func parseMatchesPolarUUIDsCaseInsensitively() throws {
            let body = Self.activationBody(
                orgID: Self.testOrgID.uppercased(),
                benefitID: Self.testBenefitID.uppercased(),
                licenseKeyID: "LK-42",
                outerLicenseKeyID: "lk-42")
            let activation = try PolarValidator.parse(
                status: 200,
                data: Data(body.utf8),
                expectedOrganizationID: Self.testOrgID.lowercased(),
                expectedBenefitID: Self.testBenefitID.lowercased())
            #expect(activation.licenseID == "LK-42")
            #expect(activation.instanceID == "act-1")
        }

        @Test func keychainStoresThrowOnCorruptOrNonUTF8Data() throws {
            let corruptRecordStore = KeychainLicenseActivationRecordStore(
                readData: { Data("{not valid json".utf8) })
            #expect(throws: Error.self) {
                _ = try corruptRecordStore.read()
            }

            let invalidUTF8TokenStore = KeychainLicenseStore(
                readData: { Data([0xFF, 0xFE, 0xFD]) })
            #expect(throws: KeychainLicenseReadError.invalidUTF8) {
                _ = try invalidUTF8TokenStore.read()
            }
        }

        @Test func activationRejectsOversizedKeysBeforeNetworking() async {
            struct FailingValidator: LicenseKeyValidator {
                func activate(
                    licenseKey _: String, instanceName _: String
                ) async throws
                    -> LicenseActivation
                {
                    Issue.record("oversized keys must be rejected before calling the validator")
                    throw LicenseActivationError.network("should not be called")
                }
            }
            let service = LicenseActivationService(
                validator: FailingValidator(),
                signingKey: Curve25519.Signing.PrivateKey())
            let oversized = String(
                repeating: "K", count: LicenseActivationRecord.maximumLicenseKeyLength + 1)
            #expect(await service.activate(licenseKey: oversized) == .invalidKey)
        }

        @Test func activationRequestUsesTheDedicatedBoundedJSONContract() throws {
            let endpoint = try #require(
                URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/activate"))
            let request = try PolarValidator.activationRequest(
                licenseKey: "KEY-123",
                organizationID: Self.testOrgID,
                label: "Vitrine",
                endpoint: endpoint)
            #expect(request.url == endpoint)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
            #expect(
                request.value(forHTTPHeaderField: "Polar-Version")
                    == PolarConfiguration.apiVersion)
            #expect(request.timeoutInterval == PolarValidator.requestTimeout)
            #expect(
                request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
                    == #"{"key":"KEY-123","label":"Vitrine","organization_id":"org-vitrine-test-uuid"}"#
            )
        }

        // MARK: - Polar deactivation

        @Test func parses204EmptyDeactivationAsSuccess() throws {
            try PolarValidator.parseDeactivation(status: 204, data: Data())
        }

        /// Polar answers a removed activation and a deleted key with this same body.
        @Test func parseDeactivationTreatsPolarNotFoundAsAlreadyInactive() {
            let notFound = Data(#"{"error":"ResourceNotFound","detail":"Not found"}"#.utf8)
            #expect(throws: LicenseDeactivationError.alreadyInactive) {
                try PolarValidator.parseDeactivation(status: 404, data: notFound)
            }
        }

        @Test func parseDeactivationKeepsTheSeatWhenPolarGaveNoVerdict() {
            // An unknown route, a proxy page, and an empty body say nothing about the seat.
            for body in [#"{"detail":"Not Found"}"#, "<html>Not found</html>", ""] {
                #expect(
                    throws: LicenseDeactivationError.network(
                        "Unexpected license service response (HTTP 404).")
                ) {
                    try PolarValidator.parseDeactivation(status: 404, data: Data(body.utf8))
                }
            }

            let fastAPI422 = Data(
                #"{"detail":[{"loc":["body","activation_id"],"msg":"Input should be a valid UUID"}]}"#
                    .utf8)
            #expect(throws: LicenseDeactivationError.refused("Input should be a valid UUID")) {
                try PolarValidator.parseDeactivation(status: 422, data: fastAPI422)
            }
        }

        @Test func parseDeactivationMapsServerErrorsToNetworkAnd4xxToRefused() {
            #expect(
                throws: LicenseDeactivationError.network("License service error (HTTP 502).")
            ) {
                try PolarValidator.parseDeactivation(status: 502, data: Data())
            }
            let refused = Data(#"{"error":"NotPermitted","detail":"Cannot deactivate."}"#.utf8)
            #expect(throws: LicenseDeactivationError.refused("Cannot deactivate.")) {
                try PolarValidator.parseDeactivation(status: 403, data: refused)
            }
        }

        @Test func rateLimitingIsRetryableAndNeverBlamesTheKey() {
            #expect(throws: LicenseActivationError.network("License service error (HTTP 429).")) {
                try PolarValidator.parse(
                    status: 429,
                    data: Data(#"{"detail":"Rate limit exceeded"}"#.utf8),
                    expectedOrganizationID: Self.testOrgID,
                    expectedBenefitID: Self.testBenefitID)
            }
            #expect(throws: LicenseDeactivationError.network("License service error (HTTP 429).")) {
                try PolarValidator.parseDeactivation(status: 429, data: Data())
            }
        }

        @Test func deactivationRequestUsesTheDedicatedBoundedJSONContract() throws {
            let endpoint = try #require(
                URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/deactivate"))
            let request = try PolarValidator.deactivationRequest(
                licenseKey: "KEY VALUE",
                organizationID: Self.testOrgID,
                activationID: "act-1",
                endpoint: endpoint)
            #expect(request.url == endpoint)
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
            #expect(
                request.value(forHTTPHeaderField: "Polar-Version")
                    == PolarConfiguration.apiVersion)
            #expect(request.timeoutInterval == PolarValidator.requestTimeout)
            #expect(
                request.httpBody.flatMap { String(data: $0, encoding: .utf8) }
                    == #"{"activation_id":"act-1","key":"KEY VALUE","organization_id":"org-vitrine-test-uuid"}"#
            )
        }

        @Test func missingDeactivationConfigPreservesTheSeatWithoutNetworking() async throws {
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY", licenseID: "lk-42", instanceID: "act-1"))

            var missingEndpoint = PolarValidator(
                organizationID: Self.testOrgID,
                expectedBenefitID: Self.testBenefitID)
            missingEndpoint.deactivationEndpoint = nil
            #expect(
                await LicenseDeactivationService(deactivator: missingEndpoint).deactivate(
                    record: record) == .refused)

            let missingOrg = PolarValidator(
                organizationID: nil,
                expectedBenefitID: Self.testBenefitID)
            #expect(
                await LicenseDeactivationService(deactivator: missingOrg).deactivate(
                    record: record) == .refused)
        }

        // MARK: - Activation service (local minting)

        @Test func serviceMintsAVerifiableTokenOnSuccess() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let service = LicenseActivationService(
                validator: StubValidator(
                    result: .success(
                        LicenseActivation(licenseID: "ORD-9", instanceID: "i", status: "granted"))),
                signingKey: key,
                now: { Date(timeIntervalSince1970: 1_700_000_000) })
            guard
                case .activated(let token, let record) =
                    await service.activate(licenseKey: " KEY ")
            else {
                Issue.record("expected .activated")
                return
            }
            // The minted token verifies against the matching public key and carries the id.
            #expect(LicenseVerifier(publicKey: key.publicKey).verify(token)?.licenseID == "ORD-9")
            #expect(
                record
                    == LicenseActivationRecord(
                        licenseKey: "KEY", licenseID: "ORD-9", instanceID: "i"))
        }

        @Test func activationRecordRejectsEmptyOversizedAndCorruptValues() throws {
            #expect(
                LicenseActivationRecord(licenseKey: " ", licenseID: "id", instanceID: "i")
                    == nil)
            #expect(
                LicenseActivationRecord(
                    licenseKey: String(
                        repeating: "K", count: LicenseActivationRecord.maximumLicenseKeyLength + 1),
                    licenseID: "id", instanceID: "i") == nil)
            #expect(
                LicenseActivationRecord(
                    licenseKey: "KEY",
                    licenseID: String(
                        repeating: "L", count: LicenseActivationRecord.maximumIdentifierLength + 1),
                    instanceID: "i") == nil)

            let valid = try #require(
                LicenseActivationRecord(
                    licenseKey: " KEY ", licenseID: " 42 ", instanceID: " inst "))
            let roundTrip = try JSONDecoder().decode(
                LicenseActivationRecord.self,
                from: JSONEncoder().encode(valid))
            #expect(
                roundTrip
                    == LicenseActivationRecord(
                        licenseKey: "KEY", licenseID: "42", instanceID: "inst"))

            let corrupt = Data(
                #"{"licenseKey":"","licenseID":"42","instanceID":"inst"}"#.utf8)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(LicenseActivationRecord.self, from: corrupt)
            }
        }

        @Test func deactivationServiceMapsRemoteOutcomes() async throws {
            let record = try #require(
                LicenseActivationRecord(
                    licenseKey: "KEY", licenseID: "42", instanceID: "inst"))
            let success = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .success(())))
            #expect(await success.deactivate(record: record) == .deactivated)

            let absent = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .failure(.alreadyInactive)))
            #expect(await absent.deactivate(record: record) == .alreadyInactive)

            let offline = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .failure(.network("offline"))))
            #expect(await offline.deactivate(record: record) == .network)

            let refused = LicenseDeactivationService(
                deactivator: StubDeactivator(result: .failure(.refused("no"))))
            #expect(await refused.deactivate(record: record) == .refused)
        }

        @Test func serviceRejectsBlankKeysWithoutCallingTheNetwork() async {
            let service = LicenseActivationService(
                validator: UnexpectedValidator(),
                signingKey: Curve25519.Signing.PrivateKey())
            #expect(await service.activate(licenseKey: " \n\t ") == .invalidKey)
        }

        @Test func serviceReportsNotConfiguredWithoutASigningKey() async {
            // A from-source build has no injected key → it cannot mint a token and stays free.
            let service = LicenseActivationService(
                validator: StubValidator(
                    result: .success(
                        LicenseActivation(licenseID: "x", instanceID: "i", status: "granted"))),
                signingKey: nil)
            #expect(await service.activate(licenseKey: "KEY") == .notConfigured)
        }

        @Test func servicePropagatesValidatorFailures() async {
            let key = Curve25519.Signing.PrivateKey()
            let invalid = LicenseActivationService(
                validator: StubValidator(result: .failure(.invalidKey)), signingKey: key)
            #expect(await invalid.activate(licenseKey: "BAD") == .invalidKey)

            let offline = LicenseActivationService(
                validator: StubValidator(result: .failure(.network("offline"))), signingKey: key)
            #expect(await offline.activate(licenseKey: "KEY") == .network)

            // A server-supplied refusal maps to `.invalidKey`; the refusal message is
            // external text and must not change the outcome (it is logged as a typed
            // reason + length only, never at `.public`).
            let refused = LicenseActivationService(
                validator: StubValidator(result: .failure(.server("Anything the server says"))),
                signingKey: key)
            #expect(await refused.activate(licenseKey: "KEY") == .invalidKey)
        }

        @Test func serviceReportsASeatItCannotKeep() async {
            let key = Curve25519.Signing.PrivateKey()
            let sibling = UnusableSeat(instanceID: "act-1", reason: .differentProduct)
            let rejected = LicenseActivationService(
                validator: StubValidator(result: .failure(.unusableSeat(sibling))), signingKey: key)
            #expect(await rejected.activate(licenseKey: "KEY") == .unusableSeat(sibling))

            let oversizedID = String(
                repeating: "L", count: LicenseActivationRecord.maximumIdentifierLength + 1)
            let unrecordable = LicenseActivationService(
                validator: StubValidator(
                    result: .success(
                        LicenseActivation(
                            licenseID: oversizedID, instanceID: "act-2", status: "granted"))),
                signingKey: key)
            #expect(
                await unrecordable.activate(licenseKey: "KEY")
                    == .unusableSeat(UnusableSeat(instanceID: "act-2", reason: .invalidLicense)))
        }

        // MARK: - Build-injected signing key

        @Test func signingKeyParsesAValidValueAndRejectsTheRest() {
            let real = Curve25519.Signing.PrivateKey()
            let validBase64 = real.rawRepresentation.base64EncodedString()
            #expect(
                LicenseSigningKey.key(fromBase64: validBase64)?.rawRepresentation
                    == real.rawRepresentation)
            #expect(
                LicenseSigningKey.key(fromBase64: " \n\(validBase64)\t")?.rawRepresentation
                    == real.rawRepresentation)
            #expect(LicenseSigningKey.key(fromBase64: nil) == nil)
            #expect(LicenseSigningKey.key(fromBase64: "") == nil)
            #expect(LicenseSigningKey.key(fromBase64: "$(VITRINE_LICENSE_SIGNING_KEY)") == nil)
            #expect(LicenseSigningKey.key(fromBase64: "not-base64!!") == nil)
            #expect(
                LicenseSigningKey.key(fromBase64: Data([1, 2, 3]).base64EncodedString()) == nil)
        }

        // MARK: - CLI token file

        @Test func cliTokenFileWritesThenRemoves() throws {
            let url = tempTokenURL()
            let file = CLITokenFile(url: url)
            file.write("a-token")
            #expect(try String(contentsOf: url, encoding: .utf8) == "a-token")
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            let permissions = try #require(attributes[.posixPermissions] as? NSNumber)
            #expect(permissions.intValue & 0o777 == 0o600)
            file.write(nil)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }

        @Test func paywallMasksTheLicenseCredential() throws {
            let source = try String(
                contentsOf: Self.repositoryRoot
                    .appendingPathComponent("Vitrine/Pro/ProGate.swift"),
                encoding: .utf8)
            #expect(source.contains(#"SecureField("Enter your license key""#))
            #expect(!source.contains(#"TextField("Enter your license key""#))
        }

        // MARK: - End-to-end: activation → CLI verdict

        @Test func activationFlowsThroughToTheCLIVerifier() async throws {
            let key = Curve25519.Signing.PrivateKey()
            let verifier = LicenseVerifier(publicKey: key.publicKey)
            let tokenURL = tempTokenURL()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: verifier,
                cliTokenFile: CLITokenFile(url: tokenURL))
            let service = LicenseActivationService(
                validator: StubValidator(
                    result: .success(
                        LicenseActivation(licenseID: "E2E", instanceID: "i", status: "granted"))),
                signingKey: key,
                now: { Date(timeIntervalSince1970: 1_700_000_000) })

            guard
                case .activated(let token, let record) =
                    await service.activate(licenseKey: "KEY")
            else {
                Issue.record("expected activation")
                return
            }
            #expect(provider.setActivation(signedToken: token, record: record) == .stored)
            #expect(provider.cachedIsPro)
            #expect(Self.cliUnlocks(tokenURL: tokenURL, verifier: verifier))

            #expect(provider.clearActivation(ifMatching: record) == .cleared)
            #expect(!Self.cliUnlocks(tokenURL: tokenURL, verifier: verifier))
        }

        @Test func polarValidatorReusesSharedEphemeralSession() {
            #expect(PolarValidator().session === PolarValidator().session)
        }

        @Test func paywallActivationDisablesWhitespaceAndNewlineOnlyKeys() {
            #expect(!PaywallActivationState.canActivate(licenseKey: "", isWorking: false))
            #expect(!PaywallActivationState.canActivate(licenseKey: "  \n\t ", isWorking: false))
            #expect(!PaywallActivationState.canActivate(licenseKey: "KEY-123", isWorking: true))
            #expect(PaywallActivationState.canActivate(licenseKey: " KEY-123\n", isWorking: false))
        }

        @Test func directLicenseManagementStatePublishesObservationChangesFromUnavailable() async {
            let key = Curve25519.Signing.PrivateKey()
            let provider = LicenseKeyProvider(
                store: InMemoryTokenStore(),
                activationRecordStore: InMemoryActivationRecordStore(),
                verifier: LicenseVerifier(publicKey: key.publicKey),
                cliTokenFile: CLITokenFile(url: tempTokenURL()))
            let service = LicenseActivationService(
                validator: StubValidator(
                    result: .success(
                        LicenseActivation(
                            licenseID: "OBS", instanceID: "inst-obs", status: "granted"))),
                signingKey: key,
                now: { Date(timeIntervalSince1970: 1_700_000_000) })
            let entitlements = Entitlements(provider: provider, licenseActivationService: service)

            #expect(entitlements.directLicenseManagementState == .unavailable)
            let observedChange = OSAllocatedUnfairLock(initialState: false)
            withObservationTracking {
                _ = entitlements.directLicenseManagementState
            } onChange: {
                observedChange.withLock { $0 = true }
            }

            let result = await entitlements.activate(licenseKey: "KEY-OBS")
            #expect(result == .activated)
            #expect(entitlements.directLicenseManagementState == .active)
            #expect(observedChange.withLock { $0 })
        }

        private static func cliUnlocks(tokenURL: URL, verifier: LicenseVerifier) -> Bool {
            guard let raw = try? String(contentsOf: tokenURL, encoding: .utf8) else { return false }
            return verifier.verify(raw.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        }

        private static var repositoryRoot: URL {
            URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
        }
    }
#endif
