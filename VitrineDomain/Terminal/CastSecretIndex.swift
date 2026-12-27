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
    /// The most words or parts a line is rescanned without, one at a time.
    private static let maxAblations = 64
    /// The scanner reads no shorter word as an assigned value.
    private static let shortestValue = 16

    /// Every eight-byte piece of every secret.
    private var pieces = Set<UInt64>()
    /// The first four to seven bytes of every secret, for one that is still being typed.
    private var starts = Set<[UInt8]>()
    private var shortSecrets = Set<String>()
    private var hasPrivateKey = false
    private var indexedLines = Set<String>()
    /// Apart from `indexedLines`: a line read as key body may hold a secret of its own.
    private var indexedKeyLines = Set<String>()
    private var kindsByLine: [String: Kinds] = [:]
    private typealias Kinds = (isBanner: Bool, isTypedBanner: Bool, isSecret: Bool)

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
            // Key state follows the banners as typed. One found only past a joining scalar
            // may open a key, but not restart one.
            if isInKey, !kinds.isTypedBanner {
                let closes = line.contains("-----END")
                let body = Self.keyMaterial(in: line, afterBody: sawKeyBody)
                let isHeader = !sawKeyBody && line.contains(": ")
                // An unclosed key ends at the first line that can't belong to one.
                isInKey = !closes && (body != nil || isHeader || Self.isBlank(line))
                if closes || body != nil || isHeader { found.insert(index) }
                if let body {
                    sawKeyBody = true
                    if indexedKeyLines.insert(line).inserted { add(body) }
                }
            }
            if kinds.isBanner {
                found.insert(index)
                hasPrivateKey = true
                if kinds.isTypedBanner || !isInKey {
                    isInKey = !line.contains("-----END")
                    sawKeyBody = false
                }
            }
            if kinds.isSecret {
                found.insert(index)
                if indexedLines.insert(line).inserted {
                    // A joining scalar can hide where a URL's password starts, so a line
                    // that has one is indexed a second time without them.
                    for reading in [line, line.droppingJoiningScalars()].compactMap(\.self)
                    where Self.scan(reading).contains(where: { $0.kind != "private-key" }) {
                        for secret in Self.secrets(in: reading) { add(secret) }
                    }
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
        guard hasPrivateKey || !pieces.isEmpty || !starts.isEmpty || !shortSecrets.isEmpty else {
            return false
        }
        return matches(line) || line.droppingJoiningScalars().map(matches) == true
    }

    private func matches(_ line: String) -> Bool {
        if hasPrivateKey, Self.longestKeyRun(in: line).count >= 40 { return true }
        // Also by bytes: an accent on the last letter must not hide a short secret.
        if shortSecrets.contains(where: {
            line.contains($0) || line.utf8.firstRange(of: $0.utf8) != nil
        }) {
            return true
        }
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

    /// Each reading is judged as typed; the second reading is a text of its own.
    private static func scan(_ text: String) -> [SecretScanner.Match] {
        SecretScanner.scan(text, readingPastJoiners: false)
    }

    private mutating func kinds(of line: String) -> Kinds {
        if let known = kindsByLine[line] { return known }
        let kinds = SecretScanner.scan(line).map(\.kind)
        let isBanner = kinds.contains("private-key")
        let result = (
            isBanner, isBanner && Self.scan(line).contains { $0.kind == "private-key" },
            kinds.contains { $0 != "private-key" }
        )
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
        let words: [Substring] = line.split(whereSeparator: {
            $0.isWhitespace || "\"'`=,;()<>".contains($0)
        }).filter { $0.count >= shortestStart }
        // Removing each word of a minified line would scan it thousands of times, so each long
        // word is judged on its own.
        guard words.count <= maxAblations else {
            return words.filter { $0.count >= 16 }.flatMap { core(of: $0, in: $0) }
        }
        if let decisive = decisive(words, in: line[...]) {
            return core(of: decisive, in: line[...])
        }
        return words.filter { $0.count >= pieceLength }.flatMap { core(of: $0, in: line[...]) }
    }

    /// `word` without the URL scheme, user name or host that other lines may share, keeping the
    /// part of a `user:token` pair, URL user info or path that holds the finding.
    private static func core(of word: Substring, in context: Substring) -> [String] {
        if let scheme = word.range(of: "://") {
            let afterScheme = word[scheme.upperBound...]
            let firstSlash = afterScheme.firstIndex(of: "/")
            let authority = firstSlash.map { afterScheme[..<$0] } ?? afterScheme
            if let at = authority.lastIndex(of: "@") {
                let userInfo = authority[..<at]
                let parts: [Substring] = userInfo.split(
                    separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                let candidates = parts.filter { $0.count >= shortestStart }
                if let decisive = decisive(candidates, in: context) { return [String(decisive)] }
                // Either side may be the token (`token:x-oauth-basic`), so keep both.
                return [String(userInfo)] + parts.dropFirst().map(String.init)
            }
            if let firstSlash {
                let pathAndQuery = afterScheme[firstSlash...]
                let segments: [Substring] = pathAndQuery.split(whereSeparator: {
                    "/?&=@".contains($0)
                })
                .filter { $0.count >= shortestStart }
                if let decisive = decisive(segments, in: context) { return [String(decisive)] }
                return [String(pathAndQuery)]
            }
            return [String(afterScheme)]
        }
        // `token@host:path`, as git remotes spell it: the host is shared with other lines. A
        // password may hold an `@` too, so only a provider's token is cut there.
        let user = word.lastIndex(of: "@").map { word[..<$0] }
        let isToken = user.map { Self.scan(String($0)) }?
            .contains { $0.kind != "assigned-secret" }
        let local = isToken == true ? user ?? word : word
        let parts: [Substring] = local.split(separator: ":").filter { $0.count >= shortestStart }
        if parts.count > 1, let decisive = decisive(parts, in: context) {
            return [String(decisive)]
        }
        return [String(local)]
    }

    /// The last of `candidates` without which `context` has no finding. Removing only that
    /// occurrence keeps a repeated keyword from passing for its value; removing every copy of
    /// its text then finds a secret shown twice. Too many candidates would rescan too often, and
    /// a context with no finding of its own cannot tell them apart.
    private static func decisive(_ candidates: [Substring], in context: Substring) -> Substring? {
        guard candidates.count <= maxAblations, !Self.scan(String(context)).isEmpty
        else { return nil }
        return candidates.last { Self.scan(removing($0, from: context)).isEmpty }
            ?? candidates.last {
                // Two values can share one name; without it neither is a finding either.
                $0.count >= shortestValue && !isName($0, in: context)
                    && Self.scan(context.replacingOccurrences(of: $0, with: "")).isEmpty
            }
    }

    private static func isName(_ slice: Substring, in context: Substring) -> Bool {
        let next = context[slice.endIndex...].first { !$0.isWhitespace && !"\"'".contains($0) }
        return next == ":" || next == "="
    }

    private static func removing(_ slice: Substring, from context: Substring) -> String {
        String(context[..<slice.startIndex]) + String(context[slice.endIndex...])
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
