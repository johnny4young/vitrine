import Darwin
import Foundation

/// Detects likely secrets — API keys, tokens, private keys — in captured code, so the
/// editor can offer one-click opaque redaction before a snapshot is shared.
///
/// Pure and deterministic: it scans text line by line and reports the 1-based line
/// numbers that contain a match plus a short `kind` label, so the result is trivial to
/// unit-test and maps directly onto the canvas's row-based rendering. This is a
/// conservative heuristic, not proof that text contains no secrets. It never drops
/// long lines, and private-key blocks retain complete line coverage.
public enum SecretScanner {
    /// One detected secret: the 1-based line it sits on and a short kind label.
    public struct Match: Equatable {
        public let line: Int
        public let kind: String
    }

    private struct Rule {
        let kind: String
        let regex: NSRegularExpression
        /// UTF-8 literal needles checked before invoking ICU so megabyte-scale lines skip
        /// non-matching rules without NSString bridging or regex backtracking.
        let anyNeedles: [[UInt8]]
        let allNeedles: [[UInt8]]
        let asciiCaseInsensitiveNeedle: [UInt8]?

        func mightMatch(_ utf8: UnsafeBufferPointer<UInt8>) -> Bool {
            if let ci = asciiCaseInsensitiveNeedle,
                !SecretScanner.utf8ContainsASCIIInsensitive(utf8, lowercaseNeedle: ci)
            {
                return false
            }
            for needle in allNeedles where !SecretScanner.utf8Contains(utf8, needle: needle) {
                return false
            }
            if !anyNeedles.isEmpty,
                !anyNeedles.contains(where: { SecretScanner.utf8Contains(utf8, needle: $0) })
            {
                return false
            }
            return true
        }
    }

    private static func utf8Contains(
        _ buffer: UnsafeBufferPointer<UInt8>, needle: [UInt8]
    ) -> Bool {
        guard let base = buffer.baseAddress, !needle.isEmpty, buffer.count >= needle.count else {
            return needle.isEmpty
        }
        return needle.withUnsafeBytes { needleBytes in
            guard let needleBase = needleBytes.baseAddress else { return false }
            return memmem(base, buffer.count, needleBase, needle.count) != nil
        }
    }

    /// Scans `buffer` for an ASCII-letter-only `lowercaseNeedle` case-insensitively without
    /// NSString bridging or Unicode collation overhead.
    private static func utf8ContainsASCIIInsensitive(
        _ buffer: UnsafeBufferPointer<UInt8>, lowercaseNeedle: [UInt8]
    ) -> Bool {
        let count = lowercaseNeedle.count
        guard count > 0, buffer.count >= count else { return count == 0 }
        let first = lowercaseNeedle[0]
        let limit = buffer.count - count
        var index = 0
        while index <= limit {
            if (buffer[index] | 0x20) == first {
                var matched = true
                for offset in 1..<count
                where (buffer[index + offset] | 0x20) != lowercaseNeedle[offset] {
                    matched = false
                    break
                }
                if matched { return true }
            }
            index += 1
        }
        return false
    }

    /// Incoming webhook URLs carry their secret in the path or, for Power Automate, in `sig`.
    private static let webhookShapes = [
        #"hooks\.slack\.com/services/T[A-Z0-9]{8}[A-Z0-9]*/B[A-Z0-9]{8}[A-Z0-9]*/[A-Z0-9]{20}"#,
        #"hooks\.slack\.com/(?:workflows|triggers)/T[A-Z0-9]{8}[A-Z0-9]*/[A-Z0-9]+/[A-Z0-9/]{20}"#,
        #"(?:(?:ptb|canary)\.)?discord(?:app)?\.com/api/(?:v\d{1,2}/)?webhooks/\d{16}\d*/[A-Z0-9_\-]{32}"#,
        #"[a-z0-9-]+\.webhook\.office\.com/webhookb2/[A-Z0-9_\-@]{32}"#,
        #"[a-z0-9.-]+\.(?:logic\.azure|powerplatform)\.com(?::\d{1,5})?/[^\s"'<>]{0,1000}[?&]sig=[A-Z0-9_%\-]{20}"#,
        #"hooks\.zapier\.com/hooks/catch/\d+/[a-z0-9]{5}"#,
        #"hook\.(?:[a-z0-9-]+\.)?(?:make|integromat)\.com/[a-z0-9]{20}"#,
        // Any other webhook host needs an unbroken run with a letter and a digit, or a UUID,
        // because hyphenated documentation slugs often carry a version or a date.
        #"(?:hooks|webhooks?)\.[a-z0-9.-]+(?::\d{1,5})?/(?:[A-Z0-9_.\-]+/){0,6}(?:(?=[A-Z]*\d)(?=\d*[A-Z])[A-Z0-9]{24}|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})"#,
    ]

    /// Provider shapes remain independent of assignment syntax: a token inside a
    /// constructor argument must still be detected even when the call is benign.
    /// Minimum-length runs use `{n}` + `*`, equivalent to `{n,}` but avoiding
    /// ICU's counted-loop stack exhaustion on very long token values.
    ///
    /// Rule catalog reviewed 2026-12-13 against published provider token formats
    /// (AWS, GitHub, GitLab, Hugging Face, npm, Slack, PyPI, SendGrid, DigitalOcean,
    /// 1Password, Google, Stripe, OpenAI, JWT, PEM/PGP, RFC 6750 Bearer, URLs, and
    /// incoming webhook URLs).
    private static let rules: [Rule] = [
        ("aws-access-key", #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, ["AKIA", "ASIA"], [], nil),
        (
            "github-token",
            #"\b(?:(?:gh[pousr]_[A-Za-z0-9]{36}[A-Za-z0-9]*|github_pat_[A-Za-z0-9_]{40}[A-Za-z0-9_]*)\b|ghs_\d+_eyJ[A-Za-z0-9_\-]{10})"#,
            ["ghp_", "gho_", "ghu_", "ghs_", "ghr_", "github_pat_"],
            [],
            nil
        ),
        (
            "gitlab-token",
            #"\bgl(?:pat|dt|rt|cbt|ptt|ft|oas|soat|imt|agent)-[A-Za-z0-9_\-]{20}"#,
            [
                "glpat-", "gldt-", "glrt-", "glcbt-", "glptt-", "glft-", "gloas-", "glsoat-",
                "glimt-", "glagent-",
            ],
            [],
            nil
        ),
        ("huggingface-token", #"\bhf_[A-Za-z0-9]{34}[A-Za-z0-9]*\b"#, ["hf_"], [], nil),
        ("npm-token", #"\bnpm_[A-Za-z0-9]{36}[A-Za-z0-9]*\b"#, ["npm_"], [], nil),
        (
            "slack-token",
            #"\bxox[baprs]-[A-Za-z0-9-]{10}[A-Za-z0-9-]*\b"#,
            ["xoxb-", "xoxa-", "xoxp-", "xoxr-", "xoxs-"],
            [],
            nil
        ),
        (
            "slack-app-token",
            #"\bxapp-\d-[A-Z0-9]+-\d+-[a-f0-9]{32}[a-f0-9]*\b"#,
            ["xapp-"],
            [],
            nil
        ),
        (
            "pypi-token",
            #"\bpypi-AgE[A-Za-z0-9_\-]{50}[A-Za-z0-9_\-]*(?![A-Za-z0-9_\-])"#,
            ["pypi-AgE"],
            [],
            nil
        ),
        (
            "sendgrid-key",
            #"\bSG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}(?![A-Za-z0-9_\-])"#,
            ["SG."],
            [],
            nil
        ),
        ("digitalocean-token", #"\bdo[por]_v1_[a-f0-9]{64}\b"#, ["_v1_"], [], nil),
        (
            "onepassword-token",
            #"\bops_eyJ[A-Za-z0-9+/_\-]{20}"#,
            ["ops_eyJ"],
            [],
            nil
        ),
        ("google-api-key", #"\bAIza[0-9A-Za-z_\-]{35}(?![0-9A-Za-z_\-])"#, ["AIza"], [], nil),
        (
            "stripe-key",
            #"\b(?:sk|rk|pk)_(?:live|test)_[0-9A-Za-z]{16}[0-9A-Za-z]*\b"#,
            ["_live_", "_test_"],
            [],
            nil
        ),
        ("openai-key", #"\bsk-[A-Za-z0-9_\-]{20}[A-Za-z0-9_\-]*\b"#, ["sk-"], [], nil),
        ("jwt", #"\beyJ[A-Za-z0-9_\-]+\.eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\b"#, [".eyJ"], [], nil),
        (
            "private-key",
            #"-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE KEY(?: BLOCK)?-----"#,
            ["PRIVATE KEY"],
            [],
            nil
        ),
        (
            "bearer-token",
            #"(?i)\bbearer[^\S\r\n]+[A-Za-z0-9._~+/-]{16}[A-Za-z0-9._~+/-]*"#,
            [],
            [],
            "bearer"
        ),
        // A scheme starts only after a non-scheme character, so a long dotted or
        // hyphenated line is not retried at every position.
        (
            "url-credentials",
            #"(?i)(?<![a-z0-9+.-])[a-z][a-z0-9+.-]{0,31}://[^/\s:@]+:[^@\s/]{6}[^@\s/]*@"#,
            [],
            ["://", "@"],
            nil
        ),
        (
            "webhook-url",
            #"(?i)(?<![a-z0-9+.-])https://(?:"# + webhookShapes.joined(separator: "|") + ")",
            [],
            ["://"],
            nil
        ),
    ].map { kind, pattern, anyNeedles, allNeedles, ciNeedle in
        Rule(
            kind: kind,
            regex: expression(pattern),
            anyNeedles: anyNeedles.map { Array($0.utf8) },
            allNeedles: allNeedles.map { Array($0.utf8) },
            asciiCaseInsensitiveNeedle: ciNeedle.map { Array($0.utf8) })
    }

    /// All built-in provider and URL rule kinds, exposed so corpus tests verify every rule
    /// remains exercised.
    public static var builtInRuleKinds: [String] { rules.map(\.kind) }

    /// Tokenize an assignment before inspecting its name. The boundary and
    /// whole identifier prevent retries at every suffix of a long name; keyword
    /// matching must not nest inside overlapping greedy quantifiers. Keep the
    /// simple greedy quantifier: ICU's possessive form exhausts its matching stack
    /// on megabyte identifiers and can silently omit subsequent assignments.
    private static let assignment = expression(
        #"(?<![A-Za-z0-9_-])([A-Za-z0-9_-]+)["']?[^\S\r\n]*(?::=|=>|[:=])[^\S\r\n]*(["']?)([A-Za-z0-9+/_-]{16}[A-Za-z0-9+/_-]*)"#
    )
    private static let secretName = expression(
        #"(?i)(?:api[_-]?key|secret|token|password|passwd|pwd|access[_-]?key|client[_-]?secret|bearer)"#
    )
    private static let typeName = expression(#"^[A-Z][A-Za-z0-9_]*[a-z][A-Za-z0-9_]*$"#)

    static func expression(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure("Invalid built-in secret detection expression: \(error)")
        }
    }

    private static func containsAssignedSecret(_ line: String, range: NSRange) -> Bool {
        let source = line as NSString
        // A call may still contain a literal credential of any length. Find its
        // final quote once instead of rescanning every suffix on a dense line.
        let quote = source.rangeOfCharacter(
            from: CharacterSet(charactersIn: "\"'`"), options: .backwards)
        let lastQuote = quote.location == NSNotFound ? -1 : quote.location
        var detected = false
        assignment.enumerateMatches(in: line, range: range) { match, _, stop in
            guard let match else { return }
            let name = source.substring(with: match.range(at: 1))
            guard
                secretName.firstMatch(
                    in: name, range: NSRange(location: 0, length: (name as NSString).length)) != nil
            else {
                return
            }
            let valueRange = match.range(at: 3)
            let value = source.substring(with: valueRange)
            let next = NSMaxRange(valueRange)
            // A type name directly followed by '(' is a constructor call, not its
            // runtime value, unless later quoted content may need protection. A space
            // before '(' reads as prose. Never exempt quoted values or issuer patterns.
            if match.range(at: 2).length == 0,
                lastQuote < next,
                typeName.firstMatch(
                    in: value, range: NSRange(location: 0, length: valueRange.length)) != nil,
                next < source.length, source.character(at: next) == UInt16(UInt8(ascii: "("))
            {
                return
            }
            detected = true
            stop.pointee = true
        }
        return detected
    }

    /// Personal data rather than credentials: worth a look before sharing, but not a reason
    /// to refuse history or video. Only scans that ask for it report these kinds.
    public static let personalDataKinds: Set<String> = [
        "email-address", "ip-address", "card-number",
    ]

    /// Every detected secret in line order (a line may match more than one rule).
    /// `includingPersonalData` adds email addresses, IP addresses and card numbers.
    ///
    /// Per-line and stateless, with one deliberate exception: a PEM or armored PGP private
    /// key spans many lines but only its `-----BEGIN … PRIVATE KEY-----` banner matches the rule
    /// above, so the scanner carries a flag across lines and also reports every line of
    /// the block — the base64 key material and the `-----END …` banner (through EOF when
    /// the block is never closed). Without this, one-click redaction would cover the
    /// banner and leave the actual key bytes legible.
    public static func scan(_ text: String, includingPersonalData: Bool = false) -> [Match] {
        scan(text, includingPersonalData: includingPersonalData, readingPastJoiners: true)
    }

    /// `readingPastJoiners: false` reads only the text as typed.
    public static func scan(
        _ text: String, includingPersonalData: Bool = false, readingPastJoiners: Bool
    ) -> [Match] {
        var matches: [Match] = []
        var insidePrivateKeyBlock = false
        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            var line = rawLine
            var found = kinds(in: &line, includingPersonalData: includingPersonalData)
            // A second reading can only add: dropping a scalar may also glue a secret to the
            // word before it.
            if readingPastJoiners, var plain = line.droppingJoiningScalars() {
                let more = kinds(in: &plain, includingPersonalData: includingPersonalData)
                found += more.filter { !found.contains($0) }
            }
            let matchedPrivateKeyBanner = found.contains("private-key")
            matches += found.map { Match(line: index + 1, kind: $0) }
            let closesBlock = line.contains("-----END") && line.contains("PRIVATE KEY")
            if insidePrivateKeyBlock {
                if !matchedPrivateKeyBanner {
                    matches.append(Match(line: index + 1, kind: "private-key"))
                }
                if closesBlock { insidePrivateKeyBlock = false }
            } else if matchedPrivateKeyBanner && !closesBlock {
                insidePrivateKeyBlock = true
            }
        }
        return matches
    }

    private static func kinds(in line: inout String, includingPersonalData: Bool) -> [String] {
        var hasAssignmentOperator = false
        let candidateRules: [Rule] = line.withUTF8 { utf8 in
            if let base = utf8.baseAddress, !utf8.isEmpty {
                hasAssignmentOperator =
                    memchr(base, Int32(UInt8(ascii: "=")), utf8.count) != nil
                    || memchr(base, Int32(UInt8(ascii: ":")), utf8.count) != nil
            }
            return rules.filter { $0.mightMatch(utf8) }
        }
        guard !candidateRules.isEmpty || hasAssignmentOperator || includingPersonalData else {
            return []
        }
        let range = NSRange(location: 0, length: (line as NSString).length)
        var kinds = candidateRules.filter { $0.regex.firstMatch(in: line, range: range) != nil }
            .map(\.kind)
        if hasAssignmentOperator && containsAssignedSecret(line, range: range) {
            kinds.append("assigned-secret")
        }
        if includingPersonalData { kinds += PersonalData.kinds(in: line, range: range) }
        return kinds
    }

    /// The 1-based line numbers that contain at least one likely secret, sorted + unique.
    public static func secretLines(in text: String, includingPersonalData: Bool = false) -> [Int] {
        Array(Set(scan(text, includingPersonalData: includingPersonalData).map(\.line))).sorted()
    }
}
