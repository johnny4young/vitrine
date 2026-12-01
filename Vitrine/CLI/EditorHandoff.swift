import AppKit
import VitrineDomain
import VitrineRendering

/// The contract for handing captured content from the `vitrine` CLI to the running
/// app's editor (`vitrine render … --edit`, behind `vgrab -e`).
///
/// The CLI is a separate process and the app is sandboxed, so content cannot be passed
/// by temp-file path — the sandbox can't read an arbitrary `/tmp` file the CLI wrote.
/// Instead the CLI stages the raw text on a **named pasteboard** (separate from the
/// general clipboard, so the handoff doesn't clobber what the user has copied) and opens
/// a `vitrine://edit` URL; the app's URL handler reads the text back and seeds the editor.
///
/// Each handoff uses a **fresh, random pasteboard name** (a per-call UUID token, carried
/// in the URL) rather than one well-known name. A named pasteboard is *not* confidential —
/// any process that knows the name can read it — so the random token keeps a fixed,
/// guessable name from being readable by other local processes and stops a later, stale
/// `vitrine://edit` open from consuming an unrelated payload: only the matching URL can
/// reach its pasteboard, and the read clears it. Still, this is local IPC, not a secure
/// channel — it carries terminal output the user is already choosing to share, nothing
/// more sensitive.
///
/// Both targets compile this file, so the scheme, host, query keys, and pasteboard naming
/// can never drift between the writer (CLI) and the reader (app).
enum EditorHandoff {
    /// The custom URL scheme the app registers (Info.plist `CFBundleURLTypes`).
    static let scheme = "vitrine"
    /// The URL host that means "open the staged content in the editor".
    static let editHost = "edit"
    /// The query key carrying the language id hint (e.g. `terminal`).
    static let languageKey = "language"
    /// The query key carrying the per-handoff random token that names the pasteboard.
    static let tokenKey = "token"
    /// The query key carrying a pinned terminal reconstruction width (`vgrab -w`).
    static let columnsKey = "columns"
    /// The terminal widths a handoff accepts, matching `--terminal-width`.
    static let columnsRange = 1...1000
    /// The query keys carrying a diff's source; `DiffSource` validates them on read.
    static let diffSourceKey = "diff-source"
    static let diffRangeKey = "diff-range"
    static let diffRepositoryKey = "diff-repository"
    static let diffPathKey = "diff-path"
    static let diffContextKey = "diff-context"
    /// Optional metadata header labels carried from `vitrine run --edit` / `vgrab -e`.
    static let filenameKey = "filename"
    static let titleKey = "title"
    private static let maximumHeaderBytes = 512

    /// What a handoff carries: the source text plus the hints the editor can apply.
    struct Payload: Equatable {
        var content: String
        var language: Language?
        var columns: Int? = nil
        var diffSource: DiffSource? = nil
        var filename: String? = nil
        var title: String? = nil
    }
    /// The prefix the per-handoff token is appended to, to form a unique pasteboard name.
    private static let pasteboardPrefix = "app.vitrine.edit-handoff"

    /// CLI side: stage `content` on a fresh per-handoff pasteboard and return the
    /// `vitrine://edit` URL to open. The URL carries the random token (so only this open
    /// can consume the payload) and, when known, the language hint (so the app can pick
    /// the renderer without re-detecting; it still falls back to content detection).
    static func stage(content: String, language: Language?, columns: Int? = nil) -> URL? {
        stage(Payload(content: content, language: language, columns: columns))
    }

    static func stage(_ payload: Payload) -> URL? {
        let token = UUID().uuidString
        let pasteboard = NSPasteboard(name: pasteboardName(for: token))
        pasteboard.clearContents()
        pasteboard.setString(payload.content, forType: .string)

        var components = URLComponents()
        components.scheme = scheme
        components.host = editHost
        var queryItems = [URLQueryItem(name: tokenKey, value: token)]
        if let language = payload.language {
            queryItems.append(URLQueryItem(name: languageKey, value: language.rawValue))
        }
        if let columns = payload.columns, columnsRange.contains(columns) {
            queryItems.append(URLQueryItem(name: columnsKey, value: String(columns)))
        }
        if let source = payload.diffSource { queryItems += Self.queryItems(for: source) }
        if let filename = sanitizedHeader(payload.filename, truncate: true) {
            queryItems.append(URLQueryItem(name: filenameKey, value: filename))
        }
        if let title = sanitizedHeader(payload.title, truncate: true) {
            queryItems.append(URLQueryItem(name: titleKey, value: title))
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            // Do not leave the user's content staged when the matching one-shot URL could
            // not be built. The CLI maps this defensive branch to a typed non-zero error.
            pasteboard.clearContents()
            return nil
        }
        return url
    }

    /// App side: read the content staged for `url` (a `vitrine://edit?token=…` URL) and
    /// the language and column hints if present. Returns `nil` when `url` is not an edit
    /// handoff, the token is missing/malformed, or its pasteboard is empty. Clears the
    /// pasteboard after a successful read so the handoff is one-shot and a stale open can
    /// never re-seed. An out-of-range column hint is dropped, not trusted.
    static func consume(url: URL) -> Payload? {
        guard url.scheme == scheme, url.host == editHost,
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let token = queryItems.first(where: { $0.name == tokenKey })?.value,
            isValidToken(token)
        else { return nil }

        let pasteboard = NSPasteboard(name: pasteboardName(for: token))
        guard let content = pasteboard.string(forType: .string), !content.isEmpty else {
            return nil
        }
        pasteboard.clearContents()

        let languageID = queryItems.first { $0.name == languageKey }?.value
        let columns = queryItems.first { $0.name == columnsKey }?.value
            .flatMap { Int($0) }
            .flatMap { columnsRange.contains($0) ? $0 : nil }
        let filename = sanitizedHeader(queryItems.first { $0.name == filenameKey }?.value)
        let title = sanitizedHeader(queryItems.first { $0.name == titleKey }?.value)
        return Payload(
            content: content, language: languageID.flatMap(Language.init(rawValue:)),
            columns: columns, diffSource: diffSource(in: queryItems),
            filename: filename, title: title)
    }

    private static func sanitizedHeader(_ raw: String?, truncate: Bool = false) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            !trimmed.unicodeScalars.contains(where: isDisallowedHeaderScalar)
        else { return nil }
        if trimmed.utf8.count <= maximumHeaderBytes { return trimmed }
        guard truncate else { return nil }
        let ellipsisBytes = "…".utf8.count
        var out = ""
        for character in trimmed {
            let candidate = out + String(character)
            if candidate.utf8.count + ellipsisBytes > maximumHeaderBytes { break }
            out = candidate
        }
        return out.isEmpty ? nil : out + "…"
    }

    private static func isDisallowedHeaderScalar(_ scalar: UnicodeScalar) -> Bool {
        scalar.value < 0x20 || scalar.value == 0x7F
            || (0x80...0x9F).contains(scalar.value)
            || scalar.value == 0x2028 || scalar.value == 0x2029
    }

    private static func queryItems(for source: DiffSource) -> [URLQueryItem] {
        var items = [URLQueryItem(name: diffSourceKey, value: source.kind.rawValue)]
        if let range = source.range { items.append(URLQueryItem(name: diffRangeKey, value: range)) }
        if let repository = source.repository {
            items.append(URLQueryItem(name: diffRepositoryKey, value: repository))
        }
        items += source.paths.map { URLQueryItem(name: diffPathKey, value: $0) }
        if let context = source.contextLines {
            items.append(URLQueryItem(name: diffContextKey, value: String(context)))
        }
        return items
    }

    /// A malformed source is dropped and the content still opens.
    static func diffSource(in queryItems: [URLQueryItem]) -> DiffSource? {
        func value(_ key: String) -> String? { queryItems.first { $0.name == key }?.value }
        guard let kind = value(diffSourceKey).flatMap(DiffSource.Kind.init(rawValue:)) else {
            return nil
        }
        let context = value(diffContextKey)
        let contextLines = context.flatMap { Int($0) }
        guard context == nil || contextLines != nil else { return nil }
        return DiffSource(
            kind: kind, range: value(diffRangeKey), repository: value(diffRepositoryKey),
            paths: queryItems.filter { $0.name == diffPathKey }.compactMap(\.value),
            contextLines: contextLines)
    }

    /// The pasteboard name for a handoff `token`.
    private static func pasteboardName(for token: String) -> NSPasteboard.Name {
        NSPasteboard.Name("\(pasteboardPrefix).\(token)")
    }

    /// Whether `token` is a well-formed handoff token (a UUID string — hex digits and
    /// hyphens only). Rejecting anything else keeps a hostile `vitrine://edit?token=…`
    /// from steering the pasteboard name to an arbitrary string.
    private static func isValidToken(_ token: String) -> Bool {
        !token.isEmpty && token.count <= 36 && token.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}
