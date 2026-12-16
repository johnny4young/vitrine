import Foundation
import VitrineDomain

/// What an export would carry that looks like a secret or personal data, checked on this Mac
/// before the export runs. Pure: it reports and never changes the document or stores its text.
public struct ExportPreflight: Equatable, Sendable {
    public enum Action: String, Sendable {
        case copy, save, copyAndSave, share, export
    }

    /// What a destination delivers, which decides what is scanned and what an "anyway" covers.
    public enum Payload: String, Sendable {
        /// Pixels only.
        case image
        /// Pixels and text, such as Markdown, rich text, a sidecar or a file description.
        case text
        /// A share link, which keeps an unredacted terminal transcript verbatim.
        case transcript
    }

    public enum Location: Hashable, Sendable {
        /// Rendered rows, which a line redaction can cover.
        case lines(ClosedRange<Int>)
        /// Rows of one 0-based code step. Steps refuse redactions, so nothing can cover them.
        case stepLines(step: Int, lines: ClosedRange<Int>)
        /// The raw terminal transcript, which only a share link delivers. It can hold output
        /// that is no longer on screen, and any row redaction drops it from the link.
        case terminalTranscript
        /// Header, annotation or alternative text, which has no row to redact.
        case label
    }

    public struct Finding: Hashable, Sendable {
        public let location: Location
        public let kind: String

        public init(location: Location, kind: String) {
            self.location = location
            self.kind = kind
        }

        /// An email address or card number is private but no secret.
        public var isPersonalData: Bool { SecretScanner.personalDataKinds.contains(kind) }
    }

    public let findings: [Finding]
    public let redactableLines: [Int]
    private let contentHash: Int

    public var isClean: Bool { findings.isEmpty }

    /// Summaries say "private" rather than "secret" when this holds.
    public var includesPersonalData: Bool { findings.contains(where: \.isPersonalData) }

    public init(_ config: SnapshotConfig, payload: Payload) {
        // Scan past existing redactions, then report only rows that are still visible.
        // Rows are numbered on the whole screen, like redactions; a cropped-out row ships nowhere.
        let rows = config.uncroppedSidecarText
        let redactions = LineHighlight.normalize(config.redactedLineRanges)
        let kept = config.activeTerminalCrop.rows ?? 1...Int.max
        let visible = SecretScanner.scan(rows, includingPersonalData: true).filter {
            !LineHighlight.contains(redactions, line: $0.line) && kept.contains($0.line)
        }
        // Alternative text is never drawn, so pixels alone do not deliver it.
        let labels =
            [
                config.windowTitle, config.metadata.filename, config.metadata.title,
                config.metadata.caption,
            ]
            .compactMap { $0 } + config.annotations.map(\.text)
            + (payload == .image ? [] : [config.altText?.text].compactMap { $0 })
        // A link ships the raw stream until a row is redacted or cropped, whatever the screen shows.
        let transcript =
            payload == .transcript && config.language == .terminal && redactions.isEmpty
                && config.activeTerminalCrop.isEmpty
            ? config.richClipboardText : ""
        let transcriptKinds =
            transcript == rows
            ? [] : SecretScanner.scan(transcript, includingPersonalData: true).map(\.kind)

        findings =
            Self.groupedRows(visible)
            + Self.unique(transcriptKinds).map { Finding(location: .terminalTranscript, kind: $0) }
            + Self.unique(
                labels.flatMap { SecretScanner.scan($0, includingPersonalData: true).map(\.kind) }
            )
            .map { Finding(location: .label, kind: $0) }
        redactableLines = Array(Set(visible.map(\.line))).sorted()

        var hasher = Hasher()
        hasher.combine(payload.rawValue)
        hasher.combine(rows)
        hasher.combine(labels)
        hasher.combine(transcript)
        hasher.combine(findings)
        contentHash = hasher.finalize()
    }

    /// Checks an export of `steps` in the style of `config`: every step's rows, and the header
    /// and annotation text they share once.
    public init(steps: [String], of config: SnapshotConfig, payload: Payload) {
        let reports = steps.map { step in
            var config = config
            config.code = step
            return ExportPreflight(config, payload: payload)
        }
        let rows = reports.enumerated().flatMap { step, report in
            report.findings.compactMap { finding -> Finding? in
                guard case .lines(let lines) = finding.location else { return nil }
                return Finding(location: .stepLines(step: step, lines: lines), kind: finding.kind)
            }
        }
        findings = rows + (reports.first?.findings.filter { $0.location == .label } ?? [])
        redactableLines = []
        contentHash = reports.map(\.contentHash).hashValue
    }

    /// Checks a `.cast` video export: header findings from `castConfig` plus any unredacted
    /// sensitive kinds left visible across the replayed frames.
    public init(castConfig: SnapshotConfig, visibleKinds: [String]) {
        var headerOnly = castConfig
        headerOnly.code = ""
        let headerFindings = ExportPreflight(headerOnly, payload: .image).findings.filter {
            $0.location == .label
        }
        let transcriptFindings = Self.unique(visibleKinds).map {
            Finding(location: .terminalTranscript, kind: $0)
        }
        findings = transcriptFindings + headerFindings
        redactableLines = []
        var hasher = Hasher()
        hasher.combine("cast-video")
        hasher.combine(findings)
        contentHash = hasher.finalize()
    }

    /// The existing redactions plus every flagged row, or only `lines` of them.
    public func redactions(
        adding existing: [ClosedRange<Int>], lines: [Int]? = nil
    ) -> [ClosedRange<Int>] {
        let added = lines.map { Set($0).intersection(redactableLines).sorted() } ?? redactableLines
        return LineHighlight.normalize(existing + added.map { $0...$0 })
    }

    /// The rows `findings` cover; a row another finding shares is covered as well.
    public func lines(of findings: some Sequence<Finding>) -> [Int] {
        var lines = Set<Int>()
        for finding in findings {
            if case .lines(let range) = finding.location { lines.formUnion(range) }
        }
        return lines.sorted()
    }

    /// Redacts the chosen flagged rows of `config` with `cover`.
    public func redact(_ config: inout SnapshotConfig, lines: [Int], cover: RedactionCover) {
        config.redactedLineRanges = redactions(adding: config.redactedLineRanges, lines: lines)
        config.redactionCover = cover
    }

    /// Identifies the delivered content and destination, so only an unchanged "anyway" is
    /// not asked again.
    /// Valid for this process only, and irreversible, so it never retains the text.
    public func acknowledgement(for action: Action) -> Int {
        var hasher = Hasher()
        hasher.combine(contentHash)
        hasher.combine(action.rawValue)
        return hasher.finalize()
    }

    /// A private key spans many rows, so consecutive rows of one kind read as one finding.
    private static func groupedRows(_ matches: [SecretScanner.Match]) -> [Finding] {
        var groups: [(kind: String, first: Int, last: Int)] = []
        for match in matches {
            if let index = groups.lastIndex(where: { $0.kind == match.kind }),
                groups[index].last == match.line - 1
            {
                groups[index].last = match.line
            } else {
                groups.append((match.kind, match.line, match.line))
            }
        }
        return groups.map { Finding(location: .lines($0.first...$0.last), kind: $0.kind) }
    }

    private static func unique(_ kinds: [String]) -> [String] {
        var seen = Set<String>()
        return kinds.filter { seen.insert($0).inserted }
    }
}

extension ExportPreflight.Payload {
    /// A written file: a PDF keeps its text selectable, a sidecar adds text, and a bitmap
    /// carries the alternative text as its description; otherwise it holds pixels only.
    public static func file(
        format: ExportFormat, altText: SnapshotAltText?, sidecar: Bool = false
    ) -> Self {
        format == .pdf || sidecar || altText != nil ? .text : .image
    }
}
