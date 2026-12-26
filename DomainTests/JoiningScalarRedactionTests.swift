import Foundation
import Testing
import VitrineDomain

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
}
