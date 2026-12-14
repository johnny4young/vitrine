import Foundation

/// The secrets of a whole recording, and whether a line of any of its screens shows a piece of
/// one.
///
/// Terminal rows have no identity that survives clears, scroll regions and the alternate
/// screen, so a secret is followed by its characters instead of by its position.
struct CastSecretIndex {
    /// A shorter piece than this is not enough to recognize, or to misuse, a secret.
    private static let pieceLength = 8
    private static let shortestStart = 4

    /// Every eight-byte piece of every secret.
    private var pieces = Set<UInt64>()
    /// The first four to seven bytes of every secret, for one that is still being typed.
    private var starts = Set<[UInt8]>()
    private var shortSecrets = Set<String>()
    private var hasPrivateKey = false
    private var indexedLines = Set<String>()
    private var kindsByLine: [String: (isBanner: Bool, isSecret: Bool)] = [:]

    init(stream: String) {
        _ = addSecrets(in: stream.components(separatedBy: "\n"))
    }

    /// Records the secrets in consecutive `lines` and returns the indices of those lines.
    mutating func addSecrets(in lines: [String]) -> Set<Int> {
        var found = Set<Int>()
        var isInKey = false
        var sawKeyBody = false
        for (index, line) in lines.enumerated() where !line.isEmpty {
            let kinds = kinds(of: line)
            if isInKey, !kinds.isBanner {
                let closes = line.contains("-----END")
                let body = Self.keyMaterial(in: line, afterBody: sawKeyBody)
                let isHeader = !sawKeyBody && line.contains(": ")
                // An unclosed key ends at the first line that can't belong to one.
                isInKey = !closes && (body != nil || isHeader || Self.isBlank(line))
                if closes || body != nil || isHeader { found.insert(index) }
                if let body {
                    sawKeyBody = true
                    if indexedLines.insert(line).inserted { add(body) }
                }
            }
            if kinds.isBanner {
                found.insert(index)
                hasPrivateKey = true
                isInKey = !line.contains("-----END")
                sawKeyBody = false
            }
            if kinds.isSecret {
                found.insert(index)
                if indexedLines.insert(line).inserted {
                    for secret in Self.secrets(in: line) { add(secret) }
                }
            }
        }
        return found
    }

    /// Records the secrets in a row's hyperlink targets and returns whether it has any.
    mutating func addSecrets(inLinksOf row: [TerminalCell]) -> Bool {
        var links: [String] = []
        for cell in row {
            if let link = cell.style.hyperlink, link != links.last { links.append(link) }
        }
        return !links.isEmpty && !addSecrets(in: links).isEmpty
    }

    func showsSecret(_ line: String) -> Bool {
        if hasPrivateKey, Self.longestKeyRun(in: line).count >= 40 { return true }
        if shortSecrets.contains(where: line.contains) { return true }
        guard !pieces.isEmpty || !starts.isEmpty else { return false }
        let bytes = Array(line.utf8)
        var piece: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            piece = piece << 8 | UInt64(byte)
            if index >= Self.pieceLength - 1, pieces.contains(piece) { return true }
        }
        let end = (bytes.lastIndex { $0 != UInt8(ascii: " ") } ?? -1) + 1
        return (Self.shortestStart..<Self.pieceLength).contains { length in
            guard end >= length, starts.contains(Array(bytes[(end - length)..<end])) else {
                return false
            }
            return end == length || !Self.isWordByte(bytes[end - length - 1])
        }
    }

    // MARK: - Indexing

    private mutating func kinds(of line: String) -> (isBanner: Bool, isSecret: Bool) {
        if let known = kindsByLine[line] { return known }
        let kinds = SecretScanner.scan(line).map(\.kind)
        let result = (kinds.contains("private-key"), kinds.contains { $0 != "private-key" })
        kindsByLine[line] = result
        return result
    }

    private mutating func add(_ secret: String) {
        let bytes = Array(secret.utf8)
        guard bytes.count >= Self.pieceLength else {
            if bytes.count >= 6 { shortSecrets.insert(secret) }
            return
        }
        for length in Self.shortestStart..<Self.pieceLength {
            starts.insert(Array(bytes.prefix(length)))
        }
        var piece: UInt64 = 0
        for (index, byte) in bytes.enumerated() {
            piece = piece << 8 | UInt64(byte)
            if index >= Self.pieceLength - 1 { pieces.insert(piece) }
        }
    }

    /// The words that make `line` a finding: those without which it has none. A name comes
    /// before its value, so the last one is the secret.
    private static func secrets(in line: String) -> [String] {
        let words = line.split { $0.isWhitespace || "\"'`=,;()<>".contains($0) }.map(String.init)
            .filter { $0.count >= shortestStart }
        // Removing each word of a minified line would scan it thousands of times.
        guard words.count <= 64 else { return words.filter { $0.count >= 16 }.map(core(of:)) }
        let decisive = words.last {
            SecretScanner.scan(line.replacingOccurrences(of: $0, with: "")).isEmpty
        }
        if let decisive { return [core(of: decisive)] }
        return words.filter { $0.count >= pieceLength }.map(core(of:))
    }

    /// `word` without the URL scheme, user name or host that other lines may share.
    private static func core(of word: String) -> String {
        var core = word[...]
        if let scheme = core.range(of: "://") { core = core[scheme.upperBound...] }
        if let at = core.lastIndex(of: "@") { core = core[..<at] }
        if let colon = core.lastIndex(of: ":"), core.index(after: colon) < core.endIndex {
            core = core[core.index(after: colon)...]
        }
        return String(core)
    }

    // MARK: - Private keys

    private static func keyMaterial(in line: String, afterBody: Bool) -> String? {
        let run = longestKeyRun(in: line)
        if run.count >= 20 { return String(run) }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return afterBody && !trimmed.isEmpty && run.count == trimmed.count ? trimmed : nil
    }

    private static func longestKeyRun(in line: String) -> Substring {
        line.split { !($0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0))) }
            .max { $0.count < $1.count } ?? ""
    }

    private static func isBlank(_ line: String) -> Bool {
        line.allSatisfy(\.isWhitespace)
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "a")...UInt8(ascii: "z"):
            true
        default: false
        }
    }
}
