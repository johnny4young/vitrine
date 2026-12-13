import Foundation
import Testing

@testable import Vitrine

@Suite("Vitrine links")
struct VitrineLinksTests {
    @Test func staticExternalURLsAreCentralizedAndValid() throws {
        #expect(
            try #require(VitrineLinks.githubRepository).absoluteString
                == "https://github.com/johnny4young/vitrine")
        #expect(
            try #require(VitrineLinks.polarActivationEndpoint).absoluteString
                == "https://api.polar.sh/v1/customer-portal/license-keys/activate")
        #expect(
            try #require(VitrineLinks.polarDeactivationEndpoint).absoluteString
                == "https://api.polar.sh/v1/customer-portal/license-keys/deactivate")
        #expect(
            try #require(VitrineLinks.proPage).absoluteString
                == "https://vitrineframe.app/#pro")
    }

    @Test func polarCheckoutUsesConfiguredHTTPSURLOrFallsBackToProPage() throws {
        #expect(
            try #require(
                VitrineLinks.polarCheckout(
                    configuredURL: "https://buy.polar.sh/polar_cl_example")
            ).absoluteString == "https://buy.polar.sh/polar_cl_example")

        for fallbackInput in [
            nil,
            "",
            "  ",
            "$(VITRINE_POLAR_CHECKOUT_URL)",
            "http://buy.polar.sh/insecure",
            "/relative",
        ] {
            #expect(
                try #require(VitrineLinks.polarCheckout(configuredURL: fallbackInput))
                    .absoluteString == "https://vitrineframe.app/#pro")
        }
    }

    @Test func trustedParserRejectsRelativeInsecureAndCredentialedURLs() {
        for invalid in [
            "",
            "/relative",
            "vitrine.example/path",
            "http://example.com/path",
            "https:///missing-host",
            "https://user:secret@example.com/path",
        ] {
            #expect(VitrineLinks.trustedHTTPSURL(invalid) == nil)
        }

        #expect(
            VitrineLinks.trustedHTTPSURL("HTTPS://example.com/path")?.absoluteString
                == "HTTPS://example.com/path")
    }
}
