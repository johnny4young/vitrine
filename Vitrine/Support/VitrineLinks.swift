import Foundation

/// Static external URLs used by Vitrine.
///
/// Keeping these links in one Foundation-only place avoids duplicate URL literals
/// across AppKit/SwiftUI surfaces and keeps the constants reusable by future
/// platform-specific front ends.
enum VitrineLinks {
    nonisolated static let githubRepository = trustedHTTPSURL(
        "https://github.com/johnny4young/vitrine")
    nonisolated static let polarActivationEndpoint = trustedHTTPSURL(
        "https://api.polar.sh/v1/customer-portal/license-keys/activate")
    nonisolated static let polarDeactivationEndpoint = trustedHTTPSURL(
        "https://api.polar.sh/v1/customer-portal/license-keys/deactivate")
    nonisolated static let proPage = trustedHTTPSURL(
        "https://vitrineframe.app/#pro")

    /// Checkout URL for direct-download PRO, injected via `VitrinePolarCheckoutURL` at
    /// release time and falling back to the public PRO section on vitrineframe.app.
    nonisolated static var polarCheckout: URL? {
        polarCheckout(
            configuredURL: Bundle.main.object(forInfoDictionaryKey: "VitrinePolarCheckoutURL")
                as? String)
    }

    nonisolated static func polarCheckout(configuredURL: String?) -> URL? {
        if let raw = configuredURL?.trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty,
            !raw.hasPrefix("$("),
            let url = trustedHTTPSURL(raw)
        {
            return url
        }
        return proPage
    }

    /// Parses a credential-free absolute HTTPS URL without terminating the process.
    ///
    /// `URL(string:)` also accepts relative references, so a non-`nil` `URL` alone is not a
    /// sufficient trust boundary for provider endpoints. Invalid static configuration stays
    /// unavailable and lets each caller fail closed instead of crashing during type
    /// initialization.
    nonisolated static func trustedHTTPSURL(_ rawValue: String) -> URL? {
        guard let components = URLComponents(string: rawValue),
            components.scheme?.lowercased() == "https",
            components.host?.isEmpty == false,
            components.user == nil,
            components.password == nil
        else { return nil }
        return components.url
    }
}
