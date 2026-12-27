import Foundation
import Testing

@testable import VitrineDomain

/// A combining mark, variation selector, joiner or prepending sign fuses with its neighbor into
/// one `Character`, so what decides masking has to look past it.
struct JoiningScalarRedactionTests {
    static let marks = ["\u{0301}", "\u{FE0F}", "\u{200D}", "\u{0600}"]

    private func has(_ text: String, _ part: String) -> Bool {
        Data(text.utf8).range(of: Data(part.utf8)) != nil
    }

    /// Frame one clones with a password in the URL; frame two clears and prints it again.
    private func replay(clone url: String, then line: String) throws -> CastPlayback.Timeline {
        let cast = """
            {"version": 2, "width": 100, "height": 24}
            [0.0, "o", "git clone \(url)\\r\\n"]
            [1.0, "o", "\\u001b[2J\\u001b[H\(line)\\r\\n"]
            """
        return CastPlayback.replay(try #require(AsciinemaCast.recording(from: cast)))
    }

    @Test(arguments: marks)
    func aJoiningScalarInAURLDoesNotUnmaskItsPassword(mark: String) throws {
        // Assembled at run time so no fixture reads as a credential.
        let password = "Zq8sLm2V" + "x9Rt4Kp7"
        for url in [
            "https://bob:\(password)@\(mark)github.com/acme/app.git",
            "https://bob:\(password)\(mark)@github.com/acme/app.git",
            "https:/\(mark)/bob:\(password)@github.com/acme/app.git",
        ] {
            let timeline = try replay(clone: url, then: "password was \(password)")

            #expect(timeline.frames.count == 2)
            for frame in timeline.frames {
                #expect(!has(frame.plainLines.joined(separator: "\n"), password))
                #expect(!frame.redactedLineRanges.isEmpty)
            }
        }
    }

    @Test func anAccentAfterAShortSecretDoesNotShowIt() throws {
        let password = "Zq8" + "sLm"
        let timeline = try replay(
            clone: "https://bob:\(password)@github.com/a.git", then: "was \(password)\u{0301}")

        for frame in timeline.frames {
            #expect(!has(frame.plainLines.joined(separator: "\n"), password))
        }
    }

    /// Covered: a mark beside the name's `=`, before the value, or after a digit inside it.
    /// Not covered, here or before: a mark that spells an accented letter, such as U+0301 after
    /// the `N` of `API_TOKEN` or after a letter inside the value.
    @Test(arguments: marks)
    func aJoiningScalarDoesNotHideAnAssignedSecret(mark: String) {
        let head = "hunter2"
        let tail = "correcthorse99"
        for line in [
            "API_TOKEN=\(mark)\(head)\(tail)", "API_TOKEN=\"\(mark)\(head)\(tail)\"",
            "API_TOKEN\(mark)=\(head)\(tail)", "API_TOKEN=\(head)\(mark)\(tail)",
        ] where !(mark == "\u{0301}" && line.hasPrefix("API_TOKEN\(mark)")) {
            #expect(SecretScanner.secretLines(in: "a\n\(line)\nb") == [2])
        }
    }

    @Test(arguments: ["password: Überprüfungsprozessen", "token: répétitionsrépétitions"])
    func accentedProseReadsTheSameDecomposed(prose: String) {
        #expect(SecretScanner.scan(prose.precomposedStringWithCanonicalMapping).isEmpty)
        #expect(SecretScanner.scan(prose.decomposedStringWithCanonicalMapping).isEmpty)
    }

    @Test(arguments: marks)
    func aRecipeHeaderKeepsOnlyTheLeaf(mark: String) {
        for path in ["/Users/alice/\(mark)a.swift", "C:\\Users\\alice\\\(mark)a.swift"] {
            let metadata = WorkspaceRecipe.Metadata(header: SnapshotMetadata(filename: path))

            #expect(Array((metadata.header.filename ?? "").utf8) == Array("\(mark)a.swift".utf8))
        }
    }

    private static let key = "Zq8sLm2V" + "x9Rt4Kp7"
    private static let webhook =
        "https://hooks.slack.com/services/T0123456789/B0123456789/" + key + "Wn3BqQ12"
    private static let credentialURL = "https://bob:" + key + "@github.com/a.git"

    /// Reading past a scalar may glue a secret to the word before it, so the text as typed
    /// still counts.
    @Test(arguments: ["1\u{FE0F}\u{20E3}", "\u{200B}", "\u{FE0F}", "\u{0301}"])
    func aNeighborNeverHidesWhatTheTextAsTypedShows(neighbor: String) {
        let google = "AI" + "za" + String(repeating: "b", count: 35)
        for (secret, kind) in [
            (Self.webhook, "webhook-url"), (Self.credentialURL, "url-credentials"),
            ("API_TOKEN=hunter2correcthorse99", "assigned-secret"),
            ("password: \"\(Self.key)\"", "assigned-secret"),
            ("Authorization: Bear" + "er " + Self.key, "bearer-token"),
        ] {
            for line in [neighbor + secret, secret + neighbor, "Webhook" + neighbor + secret] {
                #expect(SecretScanner.scan(line).contains { $0.kind == kind }, "\(kind)")
            }
        }
        for secret in [
            Self.webhook, Self.credentialURL, google,
            "gh" + "p_" + String(repeating: "x", count: 36),
            "AKI" + "A" + String(repeating: "A", count: 16), "jane.doe@acme-corp.io", "10.1.2.3",
            "-----BEGIN RSA PRIVATE " + "KEY-----",
        ] {
            for text in [neighbor + secret, secret + neighbor] {
                let asTyped = SecretScanner.scan(
                    text, includingPersonalData: true, readingPastJoiners: false)
                let found = SecretScanner.scan(text, includingPersonalData: true)
                #expect(asTyped.allSatisfy(found.contains))
            }
        }
        // A keycap starts with a digit, which reads as more of the key.
        if neighbor.unicodeScalars.first != "1" {
            #expect(
                SecretScanner.scan(google + neighbor + "then").map(\.kind) == ["google-api-key"])
        }
    }

    @Test(arguments: [
        "1\u{FE0F}\u{20E3}.2\u{FE0F}\u{20E3}.3\u{FE0F}\u{20E3}.4\u{FE0F}\u{20E3}",
        "Password: Donau\u{00AD}dampf\u{00AD}schiff\u{00AD}fahrt",
    ])
    func typographyIsNoFinding(text: String) {
        #expect(SecretScanner.scan(text, includingPersonalData: true).isEmpty)
    }

    @Test func aKeycapBeforeAURLDoesNotShowItsSecretInAReplay() throws {
        for url in [Self.webhook, Self.credentialURL] {
            let keycap = "1\u{FE0F}\u{20E3}"
            let timeline = try replay(clone: keycap + url, then: "done")

            for frame in timeline.frames {
                #expect(!has(frame.plainLines.joined(separator: "\n"), Self.key))
            }
        }
    }

    @Test func aPasswordStaysMaskedWhenItComesBackDecomposed() throws {
        let password = "clav\u{00E9}1"
        let timeline = try replay(
            clone: "https://bob:\(password)@github.com/a.git",
            then: "was \(password.decomposedStringWithCanonicalMapping)")

        #expect(timeline.frames.count == 2)
        for frame in timeline.frames {
            #expect(!has(frame.plainLines.joined(separator: "\n"), "clav"))
        }
    }

    /// A banner found only past a joining scalar makes the next lines count as key body.
    @Test func aLineReadAsKeyBodyStillHasItsOwnSecretIndexed() throws {
        let key = String(repeating: "q7Zk", count: 4)
        let banner = "-----BEGIN PRIVATE\u{FE0F} " + "KEY-----"
        let url = "https://bob:\(key)@github.com/organization/repository.git"
        let cast = """
            {"version": 2, "width": 100, "height": 24}
            [0.0, "o", "\(banner)\\r\\ngit clone \(url)\\r\\n"]
            [1.0, "o", "\\u001b[2J\\u001b[Hwas \(key)\\r\\n"]
            """

        let timeline = CastPlayback.replay(try #require(AsciinemaCast.recording(from: cast)))

        #expect(timeline.frames.count == 2)
        for frame in timeline.frames {
            #expect(!has(frame.plainLines.joined(separator: "\n"), key))
        }
    }

    /// Inside a key, a banner found only past a joiner must not restart the key.
    @Test func aBannerSeenPastAJoinerKeepsTheRestOfAKeyMasked() throws {
        let body = String(repeating: "Ab3dEf9h", count: 8)
        let tail = "Q9tailXy=="
        let lines = [
            "-----BEGIN PRIVATE " + "KEY-----",
            body + " -----BEGIN PRIVATE\u{FE0F} " + "KEY-----",
            tail, "-----END PRIVATE " + "KEY-----",
        ].joined(separator: "\\r\\n")
        let cast = """
            {"version": 2, "width": 100, "height": 24}
            [0.0, "o", "\(lines)\\r\\n"]
            [1.0, "o", "\\u001b[2J\\u001b[Hwas \(body.prefix(30))\\r\\n"]
            """

        let timeline = CastPlayback.replay(try #require(AsciinemaCast.recording(from: cast)))

        #expect(timeline.frames.count == 2)
        for frame in timeline.frames {
            let shown = frame.plainLines.joined(separator: "\n")
            #expect(!has(shown, tail))
            #expect(!has(shown, String(body.prefix(30))))
        }
    }
}
