import Foundation
import VitrineRendering

/// The CLI cannot ask, so it exports what was requested and warns on stderr. The note
/// names rows and rule kinds, never the matched text, and does not change the exit status.
enum CLIPreflightNotice {
    static func message(
        for config: SnapshotConfig, source: String? = nil,
        redactionOption: String = "--redact-secrets"
    ) -> String? {
        let report = ExportPreflight(config, payload: .text)
        guard !report.isClean else { return nil }
        return text(
            report.findings, of: config, source: source,
            label: "header, annotation or alternative text",
            hint: report.redactableLines.isEmpty ? "" : "; \(redactionOption) hides these rows")
    }

    /// One note per flagged step, then one for the header and annotation text they share.
    /// A video has no alternative text, and `steps` takes no redactions to suggest.
    static func messages(
        forSteps steps: [String], at paths: [String], of config: SnapshotConfig
    ) -> [String] {
        let findings = ExportPreflight(steps: steps, of: config, payload: .image).findings
        let notes = zip(steps.indices, paths).map { step, path in
            let name = URL(fileURLWithPath: path).lastPathComponent
            return (
                source: Optional("step \(step + 1) (\(name))"),
                findings: findings.filter {
                    guard case .stepLines(step, _) = $0.location else { return false }
                    return true
                }
            )
        }
        let labels = (source: String?.none, findings: findings.filter { $0.location == .label })
        return (notes + [labels]).filter { !$0.findings.isEmpty }.map {
            text($0.findings, of: config, source: $0.source, label: "header or annotation text")
        }
    }

    private static func text(
        _ findings: [ExportPreflight.Finding], of config: SnapshotConfig, source: String?,
        label: String, hint: String = ""
    ) -> String {
        // Name the rows by the numbers the gutter shows, which `--lines` starts past 1.
        let offset = config.firstLineNumber - 1
        let places = findings.map { finding in
            let place: String
            switch finding.location {
            case .lines(let range), .stepLines(_, let range):
                let first = range.lowerBound + offset
                place =
                    range.count == 1
                    ? "line \(first)" : "lines \(first)-\(range.upperBound + offset)"
            case .terminalTranscript: place = "terminal transcript"
            case .label: place = label
            }
            return "\(place) (\(finding.kind))"
        }
        let subject = source.map { "\($0): " } ?? ""
        let what =
            findings.contains(where: \.isPersonalData)
            ? "possible secrets or personal data" : "possible secrets"
        return "vitrine: warning: \(subject)\(what) at "
            + "\(places.joined(separator: ", ")); output unchanged\(hint)\n"
    }

    static func report(_ config: SnapshotConfig, source: String? = nil) {
        guard let message = message(for: config, source: source) else { return }
        write(message)
    }

    static func write(_ message: String) {
        FileHandle.standardError.write(Data(message.utf8))
    }
}
