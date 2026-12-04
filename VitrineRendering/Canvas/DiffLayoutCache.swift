import Foundation
import VitrineDomain

/// Parsed diffs, their hunks and gutter labels keyed by code, so the inspector, the canvas and
/// style-only changes share one parse per edit.
public final class DiffLayoutCache {
    struct GutterKey: Hashable {
        var code: String
        var numbering: DiffLineNumbers
        var firstLineNumber: Int
        var redactions: [ClosedRange<Int>]
    }

    public static let shared = DiffLayoutCache()

    private struct Entry {
        var document: DiffDocument
        var hunks: [DiffHunk]
        /// Each hunk's header line, as the hunk lists label it.
        var headerLines: [String]
    }

    private var documents = CostLimitedLRUCache<String, Entry>(
        totalCostLimit: 32 * 1_024 * 1_024, countLimit: 4)
    private var gutters = CostLimitedLRUCache<GutterKey, (labels: [String], columns: Int)>(
        totalCostLimit: 32 * 1_024 * 1_024, countLimit: 4)
    private(set) var misses = 0

    public func document(for code: String) -> DiffDocument { entry(for: code).document }

    public func hunks(in code: String) -> [DiffHunk] { entry(for: code).hunks }

    /// Each hunk's header line, in the order of `hunks(in:)`.
    public func hunkHeaderLines(in code: String) -> [String] { entry(for: code).headerLines }

    func gutterLabels(
        _ numbering: DiffLineNumbers, code: String, firstLineNumber: Int,
        redacting redactions: [ClosedRange<Int>]
    ) -> (labels: [String], columns: Int) {
        let normalized = LineHighlight.normalize(redactions)
        let key = GutterKey(
            code: code, numbering: numbering, firstLineNumber: firstLineNumber,
            redactions: normalized)
        if let cached = gutters.value(forKey: key) { return cached }
        let labels = document(for: code).gutterLabels(
            numbering, firstLineNumber: firstLineNumber, redacting: normalized)
        gutters.insert(labels, forKey: key, cost: code.utf8.count + labels.labels.count * 16)
        return labels
    }

    private func entry(for code: String) -> Entry {
        if let cached = documents.value(forKey: code) { return cached }
        misses += 1
        let document = DiffDocument(source: code)
        let hunks = document.hunks
        let lines = code.split(
            omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
        let entry = Entry(
            document: document, hunks: hunks,
            headerLines: hunks.map { hunk in
                lines.indices.contains(hunk.rows.lowerBound - 1)
                    ? String(lines[hunk.rows.lowerBound - 1]) : ""
            })
        documents.insert(entry, forKey: code, cost: code.utf8.count * 2)
        return entry
    }
}
