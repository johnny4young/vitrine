import Foundation
import VitrineDomain

/// A portable, reproducible snapshot: the content, annotations, header, and style,
/// encoded into a `vitrine://open` URL so a snapshot can be shared as a link and
/// reopened as the sender styled it.
///
/// This is the *content-and-style* whole, distinct from `StyleSnapshot` (style only, for
/// reusable presets). It deliberately carries **no file references**: a beautified
/// foreground image or an image background points at this machine's container and would
/// not exist on the receiver's, so image backgrounds fall back to the gradient (via
/// `StyleSnapshot`) and a foreground image is simply not part of a shared snapshot.
///
/// Decoding treats the payload as **untrusted input**: rendering values are bounded,
/// annotations and line ranges are normalized, nothing references the filesystem, and
/// nothing executes.
public struct SharedSnapshot: Codable, Equatable {
    /// The payload schema. Bumped only on a breaking change; an unknown version is
    /// refused rather than misread.
    public static let schemaVersion = 1

    var version: Int
    var code: String
    var languageID: String
    var style: StyleSnapshot
    var annotations: [Annotation]
    var windowTitle: String
    var metadata: SnapshotMetadata
    var altText: SnapshotAltText?
    var shadowRadius: Double
    var highlightedLineRanges: [ClosedRange<Int>]
    /// What builds without `style.otherLines` read, so they still dim a blurred or greyed link.
    var focusHighlightedLines: Bool
    var diffDecorations: Bool
    var showDiffStats: Bool
    var diffContextLines: Int?
    /// Absent for unified, so links without a split layout encode as they did before.
    var diffView: DiffViewMode?
    var diffWordMarks: Bool?
    var diffHunks: [Int]?
    var diffLineNumbers: DiffLineNumbers?
    /// Present only when the sender turned on sharing for it.
    var diffSource: DiffSource?
    var terminalColumns: Int?
    var terminalCrop: TerminalCrop?
    /// Absent when nothing is pinned, so such links encode as they did before.
    var carouselBreaks: [Int]?

    private static let maxAnnotations = 256
    private static let maxAnnotationTextLength = 4_096
    private static let maxHighlightedRanges = 256
    private static let maxCounterNumber = 9_999

    /// Captures the shareable whole of `config`. The style half goes through
    /// `StyleSnapshot` (which drops a non-portable image background); the content half
    /// value. Redacted source lines are replaced before encoding, so a visual redaction
    /// cannot leak through the link. A foreground image is intentionally omitted — it
    /// is a local file, not shareable text.
    public init(capturing config: SnapshotConfig) {
        self.version = Self.schemaVersion
        // A cropped link holds only the kept cells. Blank rows above keep their numbers when a
        // gutter or highlight shows them.
        let crop = config.activeTerminalCrop
        let kept = config.richClipboardText
        let numbered = config.showLineNumbers || !config.highlightedLineRanges.isEmpty
        let rows = numbered && !kept.isEmpty ? crop.rows : nil
        self.code = String(repeating: "\n", count: rows.map { $0.lowerBound - 1 } ?? 0) + kept
        self.terminalCrop = rows.map { TerminalCrop(rows: $0) }
        self.languageID = config.language.rawValue
        var style = StyleSnapshot(capturing: config)
        // A redacted link holds only the final screen, which no longer says where the cursor was.
        if !config.redactedLineRanges.isEmpty || !crop.isEmpty { style.terminalCursor = nil }
        self.style = style
        self.annotations = Self.sanitizedAnnotations(config.annotationsWithSafeLegendLabels)
        self.windowTitle = config.windowTitle
        self.metadata = config.metadata
        self.altText = config.altText
        self.shadowRadius = SettingsDefaults.clampShadowRadius(config.shadowRadius)
        self.highlightedLineRanges = Self.sanitizedLineRanges(
            config.highlightedLineRanges, lineCount: Self.lineCount(in: code))
        self.focusHighlightedLines = config.effectiveOtherLines.focusesHighlighted
        self.diffDecorations = config.diffDecorations
        self.showDiffStats = config.showDiffStats
        self.diffContextLines = config.diffContextLines.map(SettingsDefaults.clampDiffContextLines)
        self.diffView = config.diffView == .unified ? nil : config.diffView
        self.diffWordMarks = config.diffWordMarks ? true : nil
        self.diffHunks = config.diffHunks.flatMap(SettingsDefaults.normalizeDiffHunks)
        self.diffLineNumbers = config.diffLineNumbers == .rows ? nil : config.diffLineNumbers
        self.diffSource = config.diffSource?.sharesInLinks == true ? config.diffSource : nil
        self.terminalColumns = config.terminalColumns.map { min(max($0, 1), 1_000) }
        // A cropped capture keeps other rows than the ones its pins count.
        let breaks = crop.isEmpty ? PinnedBreaks.normalized(config.carouselBreaks, in: code) : []
        self.carouselBreaks = breaks.isEmpty ? nil : breaks
    }

    /// Applies this shared snapshot onto `config`, replacing its content and style.
    /// Content-bound marks that this snapshot does not carry (redactions) are cleared
    /// so a stale blur can't linger over unrelated code.
    public func apply(to config: inout SnapshotConfig) {
        config.clearContentMarks()
        config.code = code
        config.language = Language(rawValue: languageID) ?? .plaintext
        style.apply(to: &config)
        config.annotations = annotations
        config.windowTitle = windowTitle
        config.metadata = metadata
        config.altText = altText
        config.shadowRadius = SettingsDefaults.clampShadowRadius(shadowRadius)
        config.highlightedLineRanges = highlightedLineRanges
        config.otherLines =
            style.otherLines ?? OtherLinesMode(focusesHighlighted: focusHighlightedLines)
        config.diffDecorations = diffDecorations
        config.showDiffStats = showDiffStats
        config.diffContextLines = diffContextLines
        config.diffView = diffView ?? .unified
        config.diffWordMarks = diffWordMarks ?? false
        config.diffHunks = diffHunks
        config.diffLineNumbers = diffLineNumbers ?? .rows
        // Only a diff has a source. The receiver decides again before passing it on.
        config.diffSource = diffSource.flatMap {
            guard config.language == .diff else { return nil }
            var received = $0
            received.sharesInLinks = false
            received.isReceived = true
            received.loadID = UUID()
            return received
        }
        config.terminalColumns = terminalColumns
        config.terminalCrop = terminalCrop ?? TerminalCrop()
        config.carouselBreaks = carouselBreaks ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case version, code, languageID, style, annotations, windowTitle, metadata
        case shadowRadius, highlightedLineRanges, focusHighlightedLines, diffDecorations
        case terminalColumns, altText, terminalCrop, showDiffStats, diffContextLines
        case diffView, diffWordMarks, diffHunks, diffLineNumbers, diffSource, carouselBreaks
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        code = try container.decode(String.self, forKey: .code)
        languageID = try container.decode(String.self, forKey: .languageID)
        style = try container.decode(StyleSnapshot.self, forKey: .style)
        annotations = Self.sanitizedAnnotations(
            (try? container.decode([FailableDecodable<Annotation>].self, forKey: .annotations))?
                .compactMap(\.value) ?? [])
        windowTitle = (try? container.decode(String.self, forKey: .windowTitle)) ?? ""
        metadata =
            (try? container.decode(SnapshotMetadata.self, forKey: .metadata))
            ?? SnapshotMetadata()
        altText = try? SnapshotAltText.normalized(
            container.decodeIfPresent(String.self, forKey: .altText))
        shadowRadius = SettingsDefaults.clampShadowRadius(
            (try? container.decode(Double.self, forKey: .shadowRadius))
                ?? SnapshotConfig().shadowRadius)
        highlightedLineRanges = Self.sanitizedLineRanges(
            (try? container.decode([ClosedRange<Int>].self, forKey: .highlightedLineRanges)) ?? [],
            lineCount: Self.lineCount(in: code))
        focusHighlightedLines =
            (try? container.decode(Bool.self, forKey: .focusHighlightedLines)) ?? false
        diffDecorations =
            (try? container.decode(Bool.self, forKey: .diffDecorations)) ?? false
        showDiffStats = (try? container.decode(Bool.self, forKey: .showDiffStats)) ?? false
        diffContextLines =
            (try? container.decode(Int.self, forKey: .diffContextLines))
            .map(SettingsDefaults.clampDiffContextLines)
        diffView = try? container.decode(DiffViewMode.self, forKey: .diffView)
        diffWordMarks = try? container.decode(Bool.self, forKey: .diffWordMarks)
        diffHunks = (try? container.decode([Int].self, forKey: .diffHunks))
            .flatMap(SettingsDefaults.normalizeDiffHunks)
        diffLineNumbers = try? container.decode(DiffLineNumbers.self, forKey: .diffLineNumbers)
        diffSource = try? container.decodeIfPresent(DiffSource.self, forKey: .diffSource)
        terminalColumns =
            (try? container.decode(Int.self, forKey: .terminalColumns)).map {
                min(max($0, 1), 1_000)
            }
        terminalCrop = try? container.decodeIfPresent(TerminalCrop.self, forKey: .terminalCrop)
        carouselBreaks = (try? container.decodeIfPresent([Int].self, forKey: .carouselBreaks))
            .flatMap {
                let breaks = PinnedBreaks.normalized($0, in: code)
                return breaks.isEmpty ? nil : breaks
            }
    }

    private static func sanitizedAnnotations(_ annotations: [Annotation]) -> [Annotation] {
        Array(annotations.prefix(maxAnnotations)).cappingMagnifiers().map { annotation in
            var sanitized = annotation
            sanitized.start = finiteNormalized(annotation.start)
            sanitized.end = finiteNormalized(annotation.end)
            sanitized.lens = annotation.lens.map(finiteNormalized)
            sanitized.text = String(annotation.text.prefix(maxAnnotationTextLength))
            sanitized.thickness = min(
                max(
                    annotation.thickness.isFinite
                        ? annotation.thickness : Annotation.defaultThickness,
                    Annotation.thicknessRange.lowerBound),
                Annotation.thicknessRange.upperBound)
            sanitized.number = min(max(annotation.number, 0), maxCounterNumber)
            return sanitized
        }
    }

    private static func finiteNormalized(_ point: CGPoint) -> CGPoint {
        func component(_ value: Double) -> Double {
            guard value.isFinite else { return 0.5 }
            return min(max(value, 0), 1)
        }
        return CGPoint(x: component(point.x), y: component(point.y))
    }

    private static func sanitizedLineRanges(
        _ ranges: [ClosedRange<Int>], lineCount: Int
    ) -> [ClosedRange<Int>] {
        guard lineCount > 0 else { return [] }
        let bounded = ranges.prefix(maxHighlightedRanges).compactMap { range in
            let lower = min(max(range.lowerBound, 1), lineCount)
            let upper = min(max(range.upperBound, 1), lineCount)
            return min(lower, upper)...max(lower, upper)
        }
        return LineHighlight.normalize(bounded)
    }

    private static func lineCount(in code: String) -> Int {
        code.isEmpty ? 0 : code.components(separatedBy: "\n").count
    }
}

/// Encodes and decodes a `SharedSnapshot` as a `vitrine://open` URL.
///
/// The payload is JSON, zlib-compressed (a code snippet compresses well), then
/// base64url-encoded into the `d` query item — so the link is a single self-contained
/// string with no server, exactly like the rest of Vitrine. Decoding reverses each
/// step defensively and bounds both compressed input and decompressed JSON.
public enum SnapshotShareLink {
    /// The URL scheme + host that mean "open this shared snapshot".
    public static let scheme = "vitrine"
    public static let host = "open"
    /// The query item carrying the base64url payload.
    public static let payloadKey = "d"

    /// The largest encoded payload accepted, in characters. Comfortably fits a large
    /// snippet after compression while bounding a decode of hostile input; a snapshot
    /// past it is refused at encode time so the app never emits an unusable link.
    public static let maxEncodedLength = 64 * 1024
    /// The largest decoded JSON document accepted. This prevents a small compressed
    /// payload from expanding into an unexpectedly large allocation.
    public static let maxDecodedLength = 1 * 1024 * 1024

    /// Why a share link could not be built or read.
    public enum ShareLinkError: Error, Equatable {
        /// The snapshot encodes to a payload larger than `maxEncodedLength`.
        case tooLarge
        /// The URL is not a well-formed `vitrine://open?d=…` link.
        case malformed
        /// The payload decoded but is not a snapshot this build understands.
        case unsupported
    }

    /// Builds the `vitrine://open` URL for `snapshot`, or throws when the compressed
    /// payload would exceed `maxEncodedLength` (a snippet too large to share as a link).
    public static func url(for snapshot: SharedSnapshot) throws -> URL {
        let json = try JSONEncoder().encode(snapshot)
        guard json.count <= maxDecodedLength else { throw ShareLinkError.tooLarge }
        let compressed = try Zlib.compress(json)
        let encoded = Base64URL.encode(compressed)
        guard encoded.count <= maxEncodedLength else { throw ShareLinkError.tooLarge }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.queryItems = [URLQueryItem(name: payloadKey, value: encoded)]
        guard let url = components.url else { throw ShareLinkError.malformed }
        return url
    }

    /// Decodes the `SharedSnapshot` from a `vitrine://open?d=…` URL, treating the
    /// payload as untrusted: the scheme/host/query must match, the payload must be a
    /// bounded, valid base64url → zlib → JSON chain, and the schema version must be one
    /// this build understands. Any deviation throws rather than producing a partial or
    /// surprising snapshot.
    public static func snapshot(from url: URL) throws -> SharedSnapshot {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == scheme,
            components.host?.lowercased() == host,
            components.user == nil, components.password == nil, components.port == nil,
            components.path.isEmpty, components.fragment == nil,
            let queryItems = components.queryItems, queryItems.count == 1,
            queryItems[0].name == payloadKey,
            let encoded = queryItems[0].value,
            !encoded.isEmpty, encoded.count <= maxEncodedLength
        else { throw ShareLinkError.malformed }

        guard let compressed = Base64URL.decode(encoded) else { throw ShareLinkError.malformed }
        let json: Data
        do {
            json = try Zlib.decompress(compressed, maxOutputBytes: maxDecodedLength)
        } catch {
            throw ShareLinkError.malformed
        }
        guard let snapshot = try? JSONDecoder().decode(SharedSnapshot.self, from: json) else {
            throw ShareLinkError.malformed
        }

        guard snapshot.version == SharedSnapshot.schemaVersion else {
            throw ShareLinkError.unsupported
        }
        return snapshot
    }
}
