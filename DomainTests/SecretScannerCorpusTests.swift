import Foundation
import Testing
import VitrineDomain

/// Synthetic corpus: no live credentials or provider requests.
struct SecretScannerCorpusTests {
    @Test(arguments: [
        "tokenizer = WordPieceTokenizer()",
        "passwordField = NSSecureTextField()",
        "let secretStore = ApplicationSecretStorage()",
        "let bearer = AuthenticationTokenProvider(argument: 1)",
        "let value = ordinaryLongIdentifierWithoutCredentials",
        "// token: short-example",
    ])
    func ignoresCodeExpressions(_ source: String) {
        #expect(SecretScanner.scan(source).isEmpty)
    }

    @Test(arguments: [
        "API_KEY", "myApiKey", "client-secret", "secret_key", "ACCESS_TOKEN", "password", "passwd",
        "pwd", "bearer",
    ])
    func preservesQuotedAndBareAssignedValues(_ name: String) {
        let secret = String(repeating: "a", count: 24)
        for source in [
            "\(name)=\(secret)", "\"\(name)\": \"\(secret)\"", "\(name) = '\(secret)()'",
        ] {
            #expect(SecretScanner.scan(source).contains { $0.kind == "assigned-secret" })
        }
    }

    @Test func rejectedExpressionDoesNotHideALaterAssignmentOrProviderToken() {
        let secret = String(repeating: "a", count: 24)
        #expect(
            SecretScanner.secretLines(in: "tokenizer = WordPieceTokenizer(); password = \(secret)")
                == [1])
        #expect(
            SecretScanner.secretLines(in: "password = EnvironmentPasswordProvider(\"\(secret)\")")
                == [1])
        // This generated punctuation-only fixture is never used for authentication.
        // Even a short quoted argument must prevent the constructor exemption.
        let shortLiteral = String(repeating: "!", count: 4)
        #expect(
            SecretScanner.secretLines(
                in: "password = EnvironmentPasswordProvider(\"\(shortLiteral)\")") == [1]
        )
        #expect(
            SecretScanner.secretLines(
                in: "const password = decryptPasswordValue(`\(shortLiteral)`)") == [1])
        let provider = "gh" + "p_" + String(repeating: "x", count: 36)
        #expect(
            SecretScanner.scan("passwordField = NSSecureTextField(\"\(provider)\")").contains {
                $0.kind == "github-token"
            })
    }

    @Test func punctuationAndNumericValuesAreNotMistakenForCalls() {
        for value in [
            String(repeating: "1", count: 24), String(repeating: "a-", count: 12),
            String(repeating: "a/", count: 12),
        ] {
            #expect(SecretScanner.secretLines(in: "API_KEY=" + value + "()") == [1])
        }
    }

    @Test func onlyTypeNamesDirectlyFollowedByACallAreExempt() {
        for source in [
            "token=" + String(repeating: "Ab", count: 10) + " (expires in 3600s)",
            "let accessToken = SecureTokenProviderFactory (configuration)",
            "password=" + String(repeating: "ab1", count: 7) + "()",
            "API_KEY=" + String(repeating: "A", count: 20) + "()",
        ] {
            #expect(SecretScanner.secretLines(in: source) == [1], "\(source)")
        }
    }

    @Test func providerMinimumLengthsAndWordBoundariesRemainIntact() {
        let github = "gh" + "p_"
        #expect(SecretScanner.scan(github + String(repeating: "a", count: 35)).isEmpty)
        #expect(SecretScanner.scan("x" + github + String(repeating: "a", count: 36)).isEmpty)
        #expect(SecretScanner.scan(github + String(repeating: "a", count: 36) + "_suffix").isEmpty)
        let aws = "AK" + "IA"
        #expect(SecretScanner.scan(aws + String(repeating: "A", count: 17)).isEmpty)
    }

    @Test func unicodeAndCRLFPreserveRowsAndPEMCoverage() {
        let header = "-----BEGIN " + "RSA PRIVATE KEY-----"
        let footer = "-----END " + "RSA PRIVATE KEY-----"
        let source = [
            "let emoji = \"🔐 café\"", "密码: password = " + String(repeating: "a", count: 24), header,
            String(repeating: "b", count: 64), "", footer, "safe",
        ].joined(separator: "\r\n")
        #expect(SecretScanner.secretLines(in: source) == [2, 3, 4, 5, 6])
    }

    // Values are assembled at run time so no fixture reads as a credential.
    private static let value = "Zq8sLm2V" + "x9Rt4Kp7" + "Wn3BqQ"

    @Test func detectsWalrusAndHashRocketAssignments() {
        #expect(SecretScanner.secretLines(in: "dbPassword := \"\(Self.value)\"") == [1])
        #expect(SecretScanner.secretLines(in: "'api_key' => '\(Self.value)'") == [1])
        #expect(SecretScanner.secretLines(in: ":access_token => \"\(Self.value)\",") == [1])
    }

    @Test func detectsBearerCredentialsInHeaders() {
        let header = "curl -H \"Authorization: " + "Bearer " + Self.value + "\" https://example.com"
        #expect(SecretScanner.scan(header).contains { $0.kind == "bearer-token" })
        #expect(SecretScanner.scan("Use a bearer $TOKEN header").isEmpty)
    }

    @Test func detectsCredentialsEmbeddedInURLs() {
        let url = "DATABASE_URL=" + "postgres" + "://admin:" + Self.value + "@db/app"
        #expect(SecretScanner.scan(url).contains { $0.kind == "url-credentials" })
        #expect(SecretScanner.scan("ssh://deploy@example.com:22/repo").isEmpty)
        #expect(SecretScanner.scan("https://example.com:8080/path").isEmpty)
    }

    @Test func coversAnArmoredPGPPrivateKeyBlock() {
        let source = [
            "-----BEGIN PGP " + "PRIVATE KEY BLOCK-----", "",
            String(repeating: "c", count: 64), "=AbCd",
            "-----END PGP " + "PRIVATE KEY BLOCK-----", "after",
        ].joined(separator: "\n")
        #expect(SecretScanner.secretLines(in: source) == [1, 2, 3, 4, 5])
    }

    @Test func longDottedLinesStayFastUnderTheURLRule() {
        let line = String(repeating: "a.b-", count: 262_144) + "://x"
        let start = ContinuousClock.now
        #expect(SecretScanner.scan(line).isEmpty)
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func everyBuiltInRuleHasPositiveCorpusCoverage() {
        let syntheticCorpus: [(kind: String, sample: String)] = [
            ("aws-access-key", "AK" + "IA" + String(repeating: "A", count: 16)),
            ("github-token", "gh" + "p_" + String(repeating: "a", count: 36)),
            ("gitlab-token", "gl" + "pat-" + String(repeating: "a", count: 20)),
            ("huggingface-token", "hf" + "_" + String(repeating: "a", count: 34)),
            ("npm-token", "npm" + "_" + String(repeating: "a", count: 36)),
            ("slack-token", "xox" + "b-" + String(repeating: "a", count: 12)),
            (
                "slack-app-token",
                "xapp" + "-1-A0123456789-1234567890123-" + String(repeating: "a", count: 32)
            ),
            ("pypi-token", "pypi" + "-AgE" + String(repeating: "a", count: 50)),
            (
                "sendgrid-key",
                "SG" + "." + String(repeating: "a", count: 22) + "."
                    + String(repeating: "b", count: 43)
            ),
            ("digitalocean-token", "dop" + "_v1_" + String(repeating: "a", count: 64)),
            ("onepassword-token", "ops" + "_eyJ" + String(repeating: "a", count: 20)),
            ("google-api-key", "AI" + "za" + String(repeating: "a", count: 35)),
            ("stripe-key", "sk" + "_live_" + String(repeating: "a", count: 24)),
            ("openai-key", "sk" + "-" + String(repeating: "a", count: 24)),
            (
                "jwt",
                "ey" + "JhbGciOiJIUzI1NiJ9." + "ey" + "JzdWIiOiIxMjM0NTY3ODkwIn0."
                    + "SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"
            ),
            ("private-key", "-----BEGIN " + "PRIVATE KEY-----"),
            ("bearer-token", "Bearer " + Self.value),
            ("url-credentials", "postgres" + "://admin:" + Self.value + "@db/app"),
            (
                "webhook-url",
                "https://" + "hooks.slack.com/services/T00000000/B00000000/"
                    + String(repeating: "A", count: 24)
            ),
        ]

        let coveredKinds = Set(syntheticCorpus.map(\.kind))
        for kind in SecretScanner.builtInRuleKinds {
            #expect(coveredKinds.contains(kind), "Built-in rule \(kind) is missing a corpus sample")
        }

        for (kind, sample) in syntheticCorpus {
            #expect(
                SecretScanner.scan(sample).contains { $0.kind == kind && $0.line == 1 },
                "Standalone sample did not match \(kind)")
            #expect(
                SecretScanner.scan("let value = \"\(sample)\"").contains {
                    $0.kind == kind && $0.line == 1
                },
                "Neutral assignment sample did not match \(kind)")
        }
    }

    @Test func detectsIncomingWebhookURLsAcrossProvidersAndGenericWebhookHosts() {
        // 20-char Slack secret exercises the Slack branch directly (too short for the 24-char generic rule).
        let slackHook =
            "https://" + "hooks.slack.com/services/T12345678/B12345678/"
            + String(repeating: "Z", count: 20)
        let discordHook =
            "https://" + "discord.com/api/webhooks/123456789012345678/"
            + String(repeating: "x", count: 36)
        let discordVersioned =
            "https://" + "ptb.discord.com/api/v10/webhooks/123456789012345678/"
            + String(repeating: "y", count: 36)
        let teamsHook =
            "https://" + "contoso.webhook.office.com/webhookb2/"
            + String(repeating: "a", count: 32) + "@tenant/IncomingWebhook/abc/def"
        let genericHook =
            "https://" + "webhooks.example.com:8443/v1.0/incoming/A1"
            + String(repeating: "k", count: 26)

        let hex = String(repeating: "0a1b2c3d", count: 4)
        let others = [
            "hooks.slack.com/triggers/T12345678/1234567890123/\(hex)",
            "hooks.slack.com/workflows/T12345678/A12345678/123456789012345678/\(hex)",
            "hooks.zapier" + ".com/hooks/catch/1234567/b2abcde/",
            "hook.eu1.make.com/\(hex)",
            "prod-12.westus.logic.azure.com:443/workflows/\(hex)/triggers/manual/paths/invoke"
                + "?api-version=2016-06-01&sig=\(hex)",
            "webhook.site/0a1b2c3d-0a1b-0a1b-0a1b-0a1b2c3d4e5f",
        ].map { "https://" + $0 }

        for hook in [slackHook, discordHook, discordVersioned, teamsHook, genericHook] + others {
            #expect(SecretScanner.scan(hook).contains { $0.kind == "webhook-url" }, "\(hook)")
        }

        // Plain docs and long slugs, dated or versioned ones included, must not trigger.
        for benign in [
            "https://hooks.example.com/docs/getting-started",
            "https://webhooks.example.com/docs/getting-started-with-webhooks",
            "https://hooks.slack.com/docs/configuring-incoming-webhooks",
            "https://webhooks.example.com/docs/getting-started-with-webhooks-v2",
            "https://hooks.example.com/docs/release-notes-2026-12-13",
            "https://webhooks.example.com/docs/ConfiguringIncomingWebhooks.html",
            "https://hooks.example.com/releases/hooks-cli-darwin-arm64-v1.tar.gz",
            "https://example.com/articles/AbCdEfGhIjKlMnOpQrStUvWx012345",
            "https://discord.com/developers/docs/resources/webhook",
        ] {
            #expect(SecretScanner.scan(benign).isEmpty, "\(benign)")
        }
    }

    @Test func detectsTrailingHyphenTokensStandardBase64AndDigitalOceanVariants() {
        let gitlabTrailingHyphen = "gl" + "pat-" + String(repeating: "a", count: 19) + "-"
        #expect(
            SecretScanner.scan("\"\(gitlabTrailingHyphen)\"").contains {
                $0.kind == "gitlab-token"
            })

        let sendgridTrailingHyphen =
            "SG" + "." + String(repeating: "a", count: 22) + "."
            + String(repeating: "b", count: 42) + "-"
        #expect(
            SecretScanner.scan("\"\(sendgridTrailingHyphen)\"").contains {
                $0.kind == "sendgrid-key"
            })
        // Overlong SendGrid-like string must not match.
        let sendgridOverlong = sendgridTrailingHyphen + "-extra"
        #expect(SecretScanner.scan(sendgridOverlong).isEmpty)

        let onePasswordBase64 =
            "ops" + "_eyJ" + "ab+cd/ef" + String(repeating: "g", count: 16) + "=="
        #expect(
            SecretScanner.scan(onePasswordBase64).contains { $0.kind == "onepassword-token" })

        let googleTrailingHyphen = "AI" + "za" + String(repeating: "a", count: 34) + "-"
        #expect(
            SecretScanner.scan("\"\(googleTrailingHyphen)\"").contains {
                $0.kind == "google-api-key"
            })

        let installationToken =
            "gh" + "s_123456_" + "ey" + "JhbGciOiJSUzI1NiJ9." + "ey" + "JpYXQiOjF9.c2ln"
        #expect(SecretScanner.scan(installationToken).contains { $0.kind == "github-token" })

        for prefix in ["pat", "dt", "rt", "cbt", "ptt", "ft", "oas", "soat", "imt", "agent"] {
            let token = "gl" + prefix + "-" + String(repeating: "a", count: 20)
            #expect(SecretScanner.scan(token).contains { $0.kind == "gitlab-token" }, "\(prefix)")
        }

        for prefix in ["dop_v1_", "doo_v1_", "dor_v1_"] {
            let token = prefix + String(repeating: "a", count: 64)
            #expect(SecretScanner.scan(token).contains { $0.kind == "digitalocean-token" })
        }
    }

    @Test(arguments: [
        "npm_config_cache=/tmp/npm",
        "npm_package_version=1.2.3",
        "hf_hub_download(repo_id='org/model')",
        "let label = \"SG.short.example\"",
        "let badGitLab = \"glpat-short\"",
        "let badPypi = \"pypi-AgEshort\"",
        "let badDO = \"dop_v1_nothex123\"",
        "let badOps = \"ops_eyJshort\"",
    ])
    func similarIdentifiersAndShortPrefixesAreNotFlagged(_ source: String) {
        #expect(SecretScanner.scan(source).isEmpty, "Unexpected match for \(source)")
    }

    @Test(arguments: [
        "https://hooks.example.com" + String(repeating: "/ab", count: 100_000),
        String(repeating: "https://a.logic.azure.com/x", count: 10_000),
    ])
    func adversarialWebhookLinesStayFastWithoutBacktracking(_ line: String) {
        let start = ContinuousClock.now
        #expect(SecretScanner.scan(line).isEmpty)
        #expect(start.duration(to: .now) < .seconds(3))
    }

    @Test func repeatedOnePasswordPrefixesStayFast() {
        let token = "ops" + "_eyJ" + String(repeating: "a", count: 21) + "/"
        let line = String(repeating: token, count: 3_000) + "=x"
        let start = ContinuousClock.now
        #expect(SecretScanner.scan(line).contains { $0.kind == "onepassword-token" })
        #expect(start.duration(to: .now) < .seconds(3))
    }
}

/// Generous wall-clock ceiling catches pathological regex growth, not microsecond
/// noise. Each megabyte-scale input must be scanned fully, including its tail.
struct SecretScannerPerformanceTests {
    @Test(arguments: ["identifier", "keywords", "assignments", "provider-near-match"])
    func adversarialLinesStayWithinBudget(_ shape: String) {
        let body: String
        switch shape {
        case "identifier": body = String(repeating: "a", count: 1_048_576)
        case "keywords": body = String(repeating: "secret", count: 174_763) + " = !"
        case "assignments":
            body = String(repeating: "tokenizer = WordPieceTokenizer(); ", count: 32_768)
        default: body = "eyJ" + String(repeating: "A", count: 1_048_576)
        }
        let source = body + "\npassword = " + String(repeating: "z", count: 24)
        _ = SecretScanner.scan("warmup")
        let start = ContinuousClock.now
        let lines = SecretScanner.secretLines(in: source)
        let elapsed = start.duration(to: .now)
        #expect(lines == [2], "scan the whole input; do not skip the secret after a long line")
        #expect(elapsed < .seconds(3), "scanner exceeded the 3-second hard ceiling: \(elapsed)")
        print("SECRET SCAN \(shape) bytes=\(source.utf8.count) elapsed=\(elapsed)")
    }

    @Test func secretsAtTheEndOfVeryLongLinesAreNotSkipped() {
        let prefix = String(repeating: "a", count: 1_048_576) + " "
        let generic = prefix + "API_KEY=" + String(repeating: "z", count: 24)
        let provider = prefix + "gh" + "p_" + String(repeating: "x", count: 36)
        #expect(SecretScanner.secretLines(in: generic) == [1])
        #expect(SecretScanner.scan(provider).contains { $0.kind == "github-token" && $0.line == 1 })
    }
    @Test func veryLongValuesRemainDetectable() {
        let value = String(repeating: "a", count: 1_048_576)
        #expect(SecretScanner.secretLines(in: "password = " + value) == [1])
        for (prefix, kind) in [
            ("gh" + "p_", "github-token"), ("github" + "_pat_", "github-token"),
            ("xoxb" + "-", "slack-token"), ("sk" + "_live_", "stripe-key"),
            ("sk" + "-proj-", "openai-key"),
        ] {
            #expect(SecretScanner.scan(prefix + value).contains { $0.kind == kind })
        }
        #expect(
            SecretScanner.scan("eyJ" + value + ".eyJ" + value + ".signature").contains {
                $0.kind == "jwt"
            })
    }
}
