import Accessibility
import SwiftUI
import VitrineDomain
import VitrineRendering

/// Query-invariant metadata for one command-search field.
///
/// Commands are rebuilt only when editor state changes, while the palette ranks the
/// same catalog on every keystroke. Keeping both the folded text and its word slices
/// here avoids repeating normalization and tokenization in that hot path.
private struct CommandSearchTarget {
    let text: String
    let wordStarts: [Substring]

    init(_ value: String) {
        let text = LocalSearch.fold(value)
        self.text = text
        self.wordStarts = text.split { $0 == " " || $0 == "-" }
    }
}

/// One action the command palette can run: a titled, keyword-tagged command that
/// fuzzy-search surfaces and Return executes.
///
/// The palette is the fast path over the editor's controls — apply a theme, toggle a
/// style, jump to an export — without hunting through the inspector's panes. Each
/// command is a value with a closure, so the list is built declaratively at the call
/// site and the matcher below stays pure.
struct EditorCommand: Identifiable {
    let id: String
    /// The label shown in the list and the primary match target.
    let title: String
    /// A short group label shown trailing (e.g. "Theme", "Export"), so two commands
    /// with similar titles read distinctly.
    let group: String
    /// Extra terms that should surface the command even when they aren't in the title
    /// (e.g. "dark" for a dark theme, "png" for copy-image). Never shown.
    let keywords: [String]
    /// An SF Symbol shown leading.
    let symbol: String
    /// Search targets folded once when the catalog is built, not again for every
    /// keystroke. The catalog is rebuilt when editor state changes, so labels remain
    /// current without making query-time work depend on locale-aware normalization.
    fileprivate let searchTargets: [CommandSearchTarget]
    /// Run the command. The palette closes first, then invokes this on the main actor.
    let run: () -> Void

    init(
        id: String, title: String, group: String, keywords: [String] = [],
        symbol: String, run: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.keywords = keywords
        self.symbol = symbol
        self.searchTargets = ([title, group] + keywords).map(CommandSearchTarget.init)
        self.run = run
    }
}

/// The palette's search — pure so its ranking is unit-testable without a view.
///
/// Every whitespace-separated term must match, in any order. Each term uses a
/// case-/diacritic-/width-insensitive **subsequence** test (the classic fuzzy-finder
/// rule: "clr" matches "Clear"), scored so the most direct matches lead: a prefix
/// beats a word-start, which beats a substring, which beats a subsequence. Title and
/// group hits beat keyword-only hits. Ties keep the input order, so a given catalog +
/// query always ranks identically.
enum CommandPaletteFilter {
    /// Ranks `commands` for `query`. An empty/whitespace query returns the catalog
    /// unchanged (the palette opens showing everything in author order); otherwise
    /// only matching commands are returned, best first.
    static func rank(_ commands: [EditorCommand], query: String) -> [EditorCommand] {
        let needles = LocalSearch.terms(in: query)
        guard !needles.isEmpty else { return commands }

        return
            commands
            .enumerated()
            .compactMap { index, command -> (score: Int, order: Int, command: EditorCommand)? in
                guard let score = bestScore(for: command, needles: needles) else { return nil }
                return (score, index, command)
            }
            // Higher score first; ties fall back to author order (stable).
            .sorted { lhs, rhs in
                lhs.score != rhs.score ? lhs.score > rhs.score : lhs.order < rhs.order
            }
            .map(\.command)
    }

    /// The sum of each term's best target score, or `nil` when any term is absent.
    /// A term may land in a different field from its neighbors, so "dark theme" can
    /// match a theme's appearance keyword plus its group even when that exact phrase
    /// does not appear in one string.
    private static func bestScore(for command: EditorCommand, needles: [String]) -> Int? {
        var total = 0
        for needle in needles {
            var best: Int?
            for (targetIndex, target) in command.searchTargets.enumerated() {
                guard let base = matchScore(needle: needle, in: target) else { continue }
                // Title/group hits get the full weight; keyword hits are demoted so they
                // only surface a command the visible copy could not.
                let weight = targetIndex <= 1 ? base : base / 10
                best = max(best ?? 0, weight)
            }
            guard let best else { return nil }
            total += best
        }
        return total
    }

    /// Scores `needle` against a single `haystack`, or `nil` if it isn't even a
    /// subsequence. The tiers are spaced by 100 so the per-target keyword demotion
    /// (÷10) can never lift a keyword match above a title match of the same tier.
    private static func matchScore(needle: String, in target: CommandSearchTarget) -> Int? {
        if target.text.hasPrefix(needle) { return 400 }
        if target.wordStarts.contains(where: { $0.hasPrefix(needle) }) { return 300 }
        if target.text.contains(needle) { return 200 }
        if isSubsequence(needle, of: target.text) { return 100 }
        return nil
    }

    /// Whether every character of `needle` appears in `haystack` in order (the fuzzy
    /// rule). Both are already folded by the caller. A single forward scan avoids
    /// constructing and searching a new suffix for every character in the query.
    private static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var needleIterator = needle.makeIterator()
        guard var expected = needleIterator.next() else { return true }

        for character in haystack where character == expected {
            guard let next = needleIterator.next() else { return true }
            expected = next
        }
        return false
    }
}

/// The ⌘K command palette overlay: a focused search field over a live filtered list of
/// `EditorCommand`s. Type to filter, ↑/↓ to move, Return to run,
/// Escape (or a click outside) to dismiss. The ranking is `CommandPaletteFilter`;
/// this view is only the presentation and keyboard handling.
struct CommandPaletteView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Binding var isPresented: Bool
    let commands: [EditorCommand]

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var fieldFocused: Bool

    private var results: [EditorCommand] {
        CommandPaletteFilter.rank(commands, query: query)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // A dimmed scrim; a click anywhere outside the panel dismisses.
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture { dismiss() }

            panel
                .padding(.top, 96)
        }
        // `.contain` keeps the field/rows identifiers reachable under the root id — an
        // id on the bare ZStack propagates down and clobbers them (the same
        // SwiftUI gotcha as the export sheets; here it hid `command-palette-field`
        // from the UI smoke on CI while the palette itself rendered fine).
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("command-palette")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { dismiss() }
        .onAppear { selection = 0 }
        // A focus request made as the field appears is dropped, so yield to let it install.
        .task {
            await Task.yield()
            fieldFocused = true
        }
        // Clamp the selection whenever the result set shrinks under the cursor.
        .onChange(of: query) { _, _ in
            selection = 0
            announceResults()
        }
    }

    private var panel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "command")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .accessibilityHidden(true)
                TextField("Type a command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: VitrineTokens.FontSize.body))
                    .focused($fieldFocused)
                    .onSubmit(runSelection)
                    .accessibilityIdentifier("command-palette-field")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            if results.isEmpty {
                Text("No matching commands")
                    .font(.system(size: VitrineTokens.FontSize.subhead))
                    .foregroundStyle(VitrineTokens.Text.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) {
                                index, command in
                                Button {
                                    run(command)
                                } label: {
                                    row(command, isSelected: index == selection)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(index == selection ? [.isSelected] : [])
                                .accessibilityIdentifier("command-palette-command-\(command.id)")
                                // Filtered positions are not identity: reusing index zero
                                // kept the old theme row when a query matched only export.
                                .id(command.id)
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 320)
                    .onChange(of: selection) { _, new in
                        guard results.indices.contains(new) else { return }
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                            proxy.scrollTo(results[new].id, anchor: .center)
                        }
                    }
                    .onChange(of: query) { _, _ in
                        if let first = results.first {
                            proxy.scrollTo(first.id, anchor: .top)
                        }
                    }
                }
            }
        }
        .frame(width: 520)
        .background(VitrineTokens.Surface.window)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(VitrineTokens.Line.border)
        )
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
        // Arrow keys move the selection; Escape dismisses. Return is handled by the
        // field's onSubmit so a selection runs even while the field holds focus.
        .onKeyPress(.downArrow) {
            move(1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            move(-1)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }

    private func row(_ command: EditorCommand, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: command.symbol)
                .font(.system(size: 13))
                .frame(width: 20)
                .foregroundStyle(
                    isSelected ? VitrineTokens.Text.primary : VitrineTokens.Text.secondary)
            Text(command.title)
                .font(.system(size: VitrineTokens.FontSize.body))
                .foregroundStyle(VitrineTokens.Text.primary)
            Spacer(minLength: 8)
            Text(command.group)
                .font(.system(size: VitrineTokens.FontSize.caption))
                .foregroundStyle(VitrineTokens.Text.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? VitrineTokens.Chrome.toolHoverFill : .clear)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        VitrineTokens.Chrome.selectionInk, lineWidth: Brand.Stroke.hairline)
            }
        }
        .contentShape(Rectangle())
    }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + delta + results.count) % results.count
        AccessibilityNotification.Announcement(results[selection].title).post()
    }

    private func announceResults() {
        let message: String
        if let first = results.first {
            message = String(localized: "Results: \(results.count). \(first.title)")
        } else {
            message = String(localized: "No matching commands")
        }
        var announcement = AttributedString(message)
        announcement.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(announcement).post()
    }

    private func runSelection() {
        guard results.indices.contains(selection) else { return }
        run(results[selection])
    }

    private func run(_ command: EditorCommand) {
        dismiss()
        command.run()
    }

    private func dismiss() {
        isPresented = false
    }
}
