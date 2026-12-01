import Foundation
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

/// A `vitrine://open` URL that round-trips content and style, decodes untrusted input
/// defensively, and never carries a local file reference.
@Suite("Snapshot share link")
struct SnapshotShareLinkTests {
    private func sampleConfig() -> SnapshotConfig {
        var config = SnapshotConfig()
        config.code = "func greet(_ name: String) -> String { \"Hi, \\(name)\" }"
        config.language = .swift
        config.theme = .dracula
        config.fontName = "Fira Code"
        config.fontSize = 18
        config.padding = 56
        config.background = .gradient(.sunset)
        config.showLineNumbers = true
        config.windowTitle = "Greeter.swift"
        config.metadata = SnapshotMetadata(
            filename: "Greeter.swift", title: "Greeting", caption: "Example",
            showLanguageBadge: true)
        config.shadowRadius = 34
        config.adaptiveShadow = true
        config.highlightedLineRanges = [1...1]
        config.otherLines = .blur
        config.diffDecorations = true
        config.showDiffStats = true
        config.diffContextLines = 2
        config.diffWordMarks = true
        config.diffHunks = [2]
        config.diffLineNumbers = .new
        config.terminalColumns = 96
        config.annotations = [
            Annotation(kind: .arrow, start: CGPoint(x: 0.1, y: 0.2), end: CGPoint(x: 0.6, y: 0.5))
        ]
        return config
    }

    // MARK: - Round trip

    @Test func aSnapshotSurvivesTheFullURLRoundTrip() throws {
        let original = SharedSnapshot(capturing: sampleConfig())
        let url = try SnapshotShareLink.url(for: original)
        #expect(url.scheme == "vitrine")
        #expect(url.host == "open")

        let decoded = try SnapshotShareLink.snapshot(from: url)
        #expect(decoded == original)
    }

    @Test func applyingADecodedSnapshotReproducesTheStyledContent() throws {
        let source = sampleConfig()
        let url = try SnapshotShareLink.url(for: SharedSnapshot(capturing: source))
        let decoded = try SnapshotShareLink.snapshot(from: url)

        var target = SnapshotConfig()  // a different starting point
        decoded.apply(to: &target)
        #expect(target.code == source.code)
        #expect(target.language == source.language)
        #expect(target.theme.id == source.theme.id)
        #expect(target.fontName == source.fontName)
        #expect(target.padding == source.padding)
        #expect(target.background == source.background)
        #expect(target.windowTitle == source.windowTitle)
        #expect(target.metadata == source.metadata)
        #expect(target.shadowRadius == source.shadowRadius)
        #expect(target.shadowMode == .adaptive)
        #expect(target.highlightedLineRanges == source.highlightedLineRanges)
        #expect(target.otherLines == source.otherLines)
        #expect(target.diffDecorations == source.diffDecorations)
        #expect(target.showDiffStats == source.showDiffStats)
        #expect(target.diffContextLines == source.diffContextLines)
        #expect(target.diffWordMarks == source.diffWordMarks)
        #expect(target.diffHunks == source.diffHunks)
        #expect(target.diffLineNumbers == source.diffLineNumbers)
        #expect(target.terminalColumns == source.terminalColumns)
        #expect(target.annotations == source.annotations)
    }

    @Test func otherLinesTravelAndOlderLinksStillFocus() throws {
        var source = sampleConfig()
        source.highlightedLineRanges = [1...1]
        source.otherLines = .grey
        let data = try JSONEncoder().encode(SharedSnapshot(capturing: source))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Builds without the mode read the focus switch, so they dim the link instead.
        #expect(object["focusHighlightedLines"] as? Bool == true)

        var target = SnapshotConfig()
        try JSONDecoder().decode(SharedSnapshot.self, from: data).apply(to: &target)
        #expect(target.otherLines == .grey)

        // A link from before the mode carries only the switch, which reads as dim.
        var style = try #require(object["style"] as? [String: Any])
        style["otherLines"] = nil
        object["style"] = style
        let legacy = try JSONSerialization.data(withJSONObject: object)
        try JSONDecoder().decode(SharedSnapshot.self, from: legacy).apply(to: &target)
        #expect(target.otherLines == .dim)
    }

    @Test func otherLinesWithoutVisibleHighlightDoesNotDowngradeToDim() throws {
        var config = sampleConfig()
        config.highlightedLineRanges = []
        config.otherLines = .blur

        let snapshot = SharedSnapshot(capturing: config)
        #expect(snapshot.style.otherLines == nil)
        #expect(!snapshot.focusHighlightedLines)

        let url = try SnapshotShareLink.url(for: snapshot)
        var target = SnapshotConfig()
        try SnapshotShareLink.snapshot(from: url).apply(to: &target)
        #expect(target.otherLines == .normal)
    }

    @Test func redactedSourceNeverTravelsInTheLink() throws {
        var config = sampleConfig()
        config.code = "let visible = true\nlet apiKey = \"secret-value\"\nprint(visible)"
        config.redactedLineRanges = [2...2]

        let snapshot = SharedSnapshot(capturing: config)
        #expect(!snapshot.code.contains("secret-value"))
        #expect(snapshot.code.contains(SnapshotConfig.redactedLinePlaceholder))

        let decoded = try SnapshotShareLink.snapshot(from: SnapshotShareLink.url(for: snapshot))
        #expect(!decoded.code.contains("secret-value"))
        #expect(decoded.code.split(separator: "\n").count == 3)
    }

    // MARK: - Portability (no local file references)

    @Test func anImageBackgroundFallsBackToTheGradientNotAFileReference() throws {
        var config = sampleConfig()
        config.background = .image(
            ImageBackground(reference: ImageReference(fileName: "local.png")))
        let url = try SnapshotShareLink.url(for: SharedSnapshot(capturing: config))
        let decoded = try SnapshotShareLink.snapshot(from: url)
        // The link never carries a container file path; the image degrades to a gradient.
        if case .image = decoded.style.background {
            Issue.record("a shared snapshot must not carry an image-file background")
        }
    }

    @Test func aForegroundBeautifyImageIsNotPartOfTheSharedSnapshot() throws {
        var config = sampleConfig()
        config.foregroundImage = ImageReference(fileName: "shot.png")
        // SharedSnapshot has no field for it, so a round trip simply drops it — the
        // receiver opens the code snapshot, never a dangling file reference.
        let url = try SnapshotShareLink.url(for: SharedSnapshot(capturing: config))
        var target = SnapshotConfig()
        try SnapshotShareLink.snapshot(from: url).apply(to: &target)
        #expect(target.foregroundImage == nil)
    }

    // MARK: - Size bound

    @Test func anOversizedSnapshotIsRefusedRatherThanEmittingAnUnusableLink() {
        var config = SnapshotConfig()
        // High-entropy text (a well-mixed LCG mapped to 62 printable chars) so zlib
        // can't shrink it under the cap — the worst case for the size bound.
        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        var scalars = [UnicodeScalar]()
        scalars.reserveCapacity(300_000)
        for _ in 0..<300_000 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let value = Int((state >> 33) % 62)
            let code = value < 26 ? 65 + value : (value < 52 ? 97 + value - 26 : 48 + value - 52)
            scalars.append(UnicodeScalar(code)!)
        }
        config.code = String(String.UnicodeScalarView(scalars))
        #expect(throws: SnapshotShareLink.ShareLinkError.tooLarge) {
            try SnapshotShareLink.url(for: SharedSnapshot(capturing: config))
        }
    }

    // MARK: - Hostile / malformed input

    @Test func aNonVitrineURLIsRejected() {
        let url = URL(string: "https://example.com/open?d=abc")!
        #expect(throws: SnapshotShareLink.ShareLinkError.malformed) {
            try SnapshotShareLink.snapshot(from: url)
        }
    }

    @Test func aMissingOrEmptyPayloadIsRejected() {
        for raw in ["vitrine://open", "vitrine://open?d=", "vitrine://open?x=abc"] {
            let url = URL(string: raw)!
            #expect(throws: SnapshotShareLink.ShareLinkError.malformed) {
                try SnapshotShareLink.snapshot(from: url)
            }
        }
    }

    @Test func garbageThatIsNotBase64ZlibJSONIsRejected() {
        // Valid base64url, but not zlib; and valid-looking but not a snapshot.
        for payload in ["not-base64!!", "aGVsbG8", Base64URL.encode(Data("hello".utf8))] {
            let url = URL(string: "vitrine://open?d=\(payload)")!
            #expect(throws: SnapshotShareLink.ShareLinkError.self) {
                try SnapshotShareLink.snapshot(from: url)
            }
        }
    }

    @Test func aPayloadOverTheLengthCapIsRejectedBeforeDecoding() {
        let huge = String(repeating: "A", count: SnapshotShareLink.maxEncodedLength + 1)
        let url = URL(string: "vitrine://open?d=\(huge)")!
        #expect(throws: SnapshotShareLink.ShareLinkError.malformed) {
            try SnapshotShareLink.snapshot(from: url)
        }
    }

    @Test func aHighlyCompressibleDecodedPayloadCannotCrossTheOutputLimit() throws {
        let oversized = Data(
            String(repeating: "compressible payload\n", count: 80_000).utf8)
        let compressed = try Zlib.compress(oversized)
        #expect(compressed.count < SnapshotShareLink.maxEncodedLength)
        #expect(throws: Zlib.ZlibError.outputTooLarge) {
            try Zlib.decompress(
                compressed, maxOutputBytes: SnapshotShareLink.maxDecodedLength)
        }
    }

    @Test func aCompressibleSnapshotLargerThanTheDecodedLimitIsRefusedAtEncodeTime() {
        var config = SnapshotConfig()
        config.code = String(repeating: "let value = 0\n", count: 90_000)
        #expect(throws: SnapshotShareLink.ShareLinkError.tooLarge) {
            try SnapshotShareLink.url(for: SharedSnapshot(capturing: config))
        }
    }

    @Test func schemeAndHostAreCaseInsensitive() throws {
        let original = try SnapshotShareLink.url(for: SharedSnapshot(capturing: sampleConfig()))
        let mixedCase = URL(
            string: original.absoluteString.replacingOccurrences(
                of: "vitrine://open", with: "VITRINE://OPEN"))!
        #expect(try SnapshotShareLink.snapshot(from: mixedCase).code == sampleConfig().code)
    }

    @Test func ambiguousURLShapesAreRejected() throws {
        let valid = try SnapshotShareLink.url(for: SharedSnapshot(capturing: sampleConfig()))
        let payload = try #require(
            URLComponents(url: valid, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        let malformed = [
            "vitrine://open/path?d=\(payload)",
            "vitrine://user@open?d=\(payload)",
            "vitrine://open:123?d=\(payload)",
            "vitrine://open?d=\(payload)&d=\(payload)",
            "vitrine://open?d=\(payload)#fragment",
        ]
        for raw in malformed {
            #expect(throws: SnapshotShareLink.ShareLinkError.malformed) {
                try SnapshotShareLink.snapshot(from: URL(string: raw)!)
            }
        }
    }

    @Test func decodedAnnotationsAndLineRangesAreBounded() throws {
        var snapshot = SharedSnapshot(capturing: sampleConfig())
        snapshot.code = "one\ntwo\nthree"
        snapshot.annotations = [
            Annotation(
                kind: .counter, start: CGPoint(x: -20, y: 30),
                end: CGPoint(x: 40, y: -50), text: String(repeating: "x", count: 5_000),
                thickness: 1_000, number: -4)
        ]
        snapshot.highlightedLineRanges = [-20...Int.max]

        let decoded = try SnapshotShareLink.snapshot(
            from: SnapshotShareLink.url(for: snapshot))
        let annotation = try #require(decoded.annotations.first)
        #expect(annotation.start == CGPoint(x: 0, y: 1))
        #expect(annotation.end == CGPoint(x: 1, y: 0))
        #expect(annotation.text.count == 4_096)
        #expect(annotation.thickness == Annotation.thicknessRange.upperBound)
        #expect(annotation.number == 0)
        #expect(decoded.highlightedLineRanges == [1...3])
    }

    /// A link from a newer build may carry a kind this build does not know; only that mark
    /// is dropped, never every annotation in the link.
    @Test func anUnknownAnnotationKindDropsOnlyThatAnnotation() throws {
        let json = try JSONEncoder().encode(SharedSnapshot(capturing: sampleConfig()))
        var root = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        var annotations = try #require(root["annotations"] as? [[String: Any]])
        var future = try #require(annotations.first)
        future["kind"] = "lasso"
        future["id"] = UUID().uuidString
        annotations.append(future)
        root["annotations"] = annotations

        let decoded = try JSONDecoder().decode(
            SharedSnapshot.self, from: JSONSerialization.data(withJSONObject: root))
        #expect(decoded.annotations.map(\.kind) == [.arrow])
    }

    @Test func aFutureSchemaVersionIsRefusedAsUnsupported() throws {
        // Hand-build a payload whose version is one ahead of this build.
        var snapshot = SharedSnapshot(capturing: sampleConfig())
        snapshot.version = SharedSnapshot.schemaVersion + 1
        let json = try JSONEncoder().encode(snapshot)
        let encoded = Base64URL.encode(try Zlib.compress(json))
        let url = URL(string: "vitrine://open?d=\(encoded)")!
        #expect(throws: SnapshotShareLink.ShareLinkError.unsupported) {
            try SnapshotShareLink.snapshot(from: url)
        }
    }

    // MARK: - Coding helpers

    @Test func base64URLRoundTripsAndIsURLSafe() {
        let data = Data((0...255).map { UInt8($0) })
        let encoded = Base64URL.encode(data)
        #expect(!encoded.contains("+"))
        #expect(!encoded.contains("/"))
        #expect(!encoded.contains("="))
        #expect(Base64URL.decode(encoded) == data)
    }

    @Test func base64URLRejectsEveryNonCanonicalSpelling() {
        #expect(Base64URL.decode("") == Data())
        #expect(Base64URL.decode("Zg") == Data("f".utf8))
        for invalid in [
            "Zg==",  // padding
            " Zg", "Zg\n", "Z g",  // whitespace
            "Zg+", "Zg/",  // standard base64 alphabet
            "A",  // impossible encoded length
            "Zh", "Zm9",  // non-zero unused tail bits
            "💣", "é",  // non-ASCII input
        ] {
            #expect(Base64URL.decode(invalid) == nil, "accepted non-canonical token: \(invalid)")
        }
    }

    @Test func seededBase64URLCorpusRoundTripsAndMutationsFailClosed() {
        // Fixed seed and constants make failures exactly reproducible in hosted CI.
        var state: UInt64 = 0xD1B5_4A32_D192_ED03
        func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }

        for sample in 0..<512 {
            let byteCount = Int(next() % 513)
            var bytes = [UInt8]()
            bytes.reserveCapacity(byteCount)
            for _ in 0..<byteCount { bytes.append(UInt8(truncatingIfNeeded: next() >> 24)) }
            let data = Data(bytes)
            let encoded = Base64URL.encode(data)
            #expect(Base64URL.decode(encoded) == data, "round-trip failed for sample \(sample)")

            let replacedHead = encoded.isEmpty ? "+" : "+" + String(encoded.dropFirst())
            let mutations = [
                encoded + "=",
                "\t" + encoded,
                encoded + "!",
                replacedHead,
            ]
            for mutation in mutations {
                #expect(
                    Base64URL.decode(mutation) == nil,
                    "accepted mutation for seed sample \(sample): \(mutation)")
            }
        }
    }

    @Test func zlibRoundTripsAndShrinksRepetitiveText() throws {
        let text = Data(String(repeating: "let x = 0\n", count: 500).utf8)
        let compressed = try Zlib.compress(text)
        #expect(compressed.count < text.count, "repetitive code must compress")
        #expect(try Zlib.decompress(compressed, maxOutputBytes: text.count) == text)
    }
}
