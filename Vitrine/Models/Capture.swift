import Foundation
import VitrineDomain
import VitrineRendering

/// Resolves a theme id, including the user's custom themes.
typealias ThemeLookup = (String) -> Theme

/// A past capture stored in Recents. Themes and languages are stored by
/// id so the model stays `Codable` and decoupled from SwiftUI types.
struct Capture: Codable, Identifiable, Equatable {
    let id: UUID
    var code: String
    var languageID: String
    var themeID: String
    var date: Date
    var isPinned: Bool

    init(
        id: UUID = UUID(),
        code: String,
        languageID: String,
        themeID: String,
        date: Date = Date(),
        isPinned: Bool = false
    ) {
        self.id = id
        self.code = code
        self.languageID = languageID
        self.themeID = themeID
        self.date = date
        self.isPinned = isPinned
    }

    private enum CodingKeys: String, CodingKey {
        case id, code, languageID, themeID, date, isPinned
    }

    /// Older Vitrine builds persisted captures before pinning existed. Default a
    /// missing flag to `false` so upgrading never discards the user's history.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        code = try container.decode(String.self, forKey: .code)
        languageID = try container.decode(String.self, forKey: .languageID)
        themeID = try container.decode(String.self, forKey: .themeID)
        date = try container.decode(Date.self, forKey: .date)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(code, forKey: .code)
        try container.encode(languageID, forKey: .languageID)
        try container.encode(themeID, forKey: .themeID)
        try container.encode(date, forKey: .date)
        try container.encode(isPinned, forKey: .isPinned)
    }

    var language: Language { Language(rawValue: languageID) ?? .plaintext }

    /// The capture's theme. A custom theme id resolves only through the app's theme
    /// store, so callers pass its lookup.
    func theme(resolvedBy lookup: ThemeLookup) -> Theme { lookup(themeID) }

    /// Places the content remembered by this recent capture over a current style.
    /// Content-bound marks belong to the document they were created for, so replacing
    /// the source must discard them rather than drawing stale highlights or annotations
    /// over unrelated code.
    func applying(to base: SnapshotConfig, themes lookup: ThemeLookup) -> SnapshotConfig {
        var config = base.replacingContent(with: code, language: language)
        config.theme = theme(resolvedBy: lookup)
        return config
    }

    /// Whether this capture matches every whitespace-separated search term across
    /// its source, language, and theme. Recents is deliberately tiny and capped, so
    /// keeping the index value-derived avoids another persisted search structure.
    func matchesSearch(_ query: String, themes lookup: ThemeLookup) -> Bool {
        LocalSearch.matchesAllTerms(
            query, in: [code, language.displayName, theme(resolvedBy: lookup).displayName])
    }

    /// The first non-empty line, trimmed: what names the capture in Recents. Terminal
    /// output reads as shown, without its escape sequences.
    var firstLine: String {
        // A prefix is enough for a caption and keeps a long transcript or a minified file cheap.
        let head = String(code.prefix(4_096))
        let text = language == .terminal ? ANSIRenderer.plainText(head) : head
        return text.split(whereSeparator: \.isNewline).lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
    }

    /// A short, single-line label for the Recents submenu.
    var menuTitle: String {
        let line = firstLine
        return line.count <= 40 ? line : String(line.prefix(39)) + "…"
    }

    /// The capture's kind and one detail, as the gallery captions it: Swift and One Dark,
    /// Terminal and its theme, or Diff and its line counts, "+2 −1".
    func kind(themeName: String) -> (name: String, detail: String) {
        guard language == .diff else { return (language.displayName, themeName) }
        let diff = DiffDocument(source: code)
        guard diff.additions + diff.deletions > 0 else { return (language.displayName, themeName) }
        return (language.displayName, "+\(diff.additions) \u{2212}\(diff.deletions)")
    }
}

/// Ephemeral ordering choices for the visual Recents gallery. Sorting never
/// rewrites the persisted store, and pinned favorites always lead every mode.
enum RecentsSortOrder: String, CaseIterable, Identifiable {
    case newestFirst
    case oldestFirst
    case language

    var id: Self { self }

    /// Ties on the sort key fall back to the input's position (the store's MRU
    /// order), not a UUID comparison: two captures added in the same instant carry
    /// equal `date`s (CI's virtualized clock quantizes), and a random-UUID tie-break
    /// would order them differently from run to run — the flake that hit CI. The
    /// position tie-break follows the sort's direction: the store keeps newest
    /// additions first, so newest-first keeps that order and oldest-first reverses
    /// it (the first capture added is the oldest, even on an equal timestamp).
    func sorted(_ captures: [Capture]) -> [Capture] {
        captures.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.isPinned != rhs.element.isPinned { return lhs.element.isPinned }

                switch self {
                case .newestFirst:
                    return orderedByDate(lhs, rhs, newestFirst: true)
                case .oldestFirst:
                    return orderedByDate(lhs, rhs, newestFirst: false)
                case .language:
                    let comparison = lhs.element.language.displayName.localizedStandardCompare(
                        rhs.element.language.displayName)
                    if comparison != .orderedSame { return comparison == .orderedAscending }
                    return orderedByDate(lhs, rhs, newestFirst: true)
                }
            }
            .map(\.element)
    }

    private func orderedByDate(
        _ lhs: (offset: Int, element: Capture), _ rhs: (offset: Int, element: Capture),
        newestFirst: Bool
    ) -> Bool {
        if lhs.element.date != rhs.element.date {
            return newestFirst
                ? lhs.element.date > rhs.element.date : lhs.element.date < rhs.element.date
        }
        return newestFirst ? lhs.offset < rhs.offset : lhs.offset > rhs.offset
    }
}

extension Capture {
    /// "2 minutes ago" and "2 min. ago": named, so a capture made this second reads "now",
    /// not "in 0 s".
    static let fullDateFormatter = relativeFormatter(.full)
    static let shortDateFormatter = relativeFormatter(.abbreviated)

    private static func relativeFormatter(
        _ style: RelativeDateTimeFormatter.UnitsStyle
    ) -> RelativeDateTimeFormatter {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = style
        formatter.dateTimeStyle = .named
        return formatter
    }

    /// "2 min ago"-style text. A capture stamped a moment after `now` (clock skew, or
    /// one taken while the list renders) reads as just made, never as a future time.
    func relativeDateText(
        using formatter: RelativeDateTimeFormatter, now: Date = Date()
    ) -> String {
        formatter.localizedString(for: min(date, now), relativeTo: now)
    }
}
