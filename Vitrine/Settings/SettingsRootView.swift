import SwiftUI
import VitrineRendering

/// The current designed Settings window shell: a 190 pt sidebar of
/// navigation rows on the left and the active pane's scrolling content on the
/// right, replacing the classic toolbar tabs.
///
/// The window is a fixed 720×600 card on `VitrineTokens.Surface.window`; the
/// sidebar carries its own wash and hairline. Pane order is stable (General,
/// Style, Brand Kit, Library, Input, Export, About) — the UI tests address rows
/// by their `settings-nav-*` identifiers and panes by their `settings-*-pane`
/// ones.
struct SettingsRootView: View {
    let environment: AppEnvironment

    /// The selected pane, remembered across openings like the classic window.
    /// Persisted through `AppDefaults` so the UI tests' isolated suite applies.
    @AppStorage(SettingsTab.storageKey, store: AppDefaults.current)
    private var selectedTab: SettingsTab = .general
    @FocusState private var focusedSidebarTab: SettingsTab?

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
                .overlay(VitrineTokens.Line.border)
            detail
        }
        .frame(width: 720)
        .frame(maxHeight: .infinity)
        .background(VitrineTokens.Surface.window)
        .tint(VitrineTokens.Accent.systemText)
        .environment(\.surfaceAppearance, environment.appSettings.surfaceAppearance)
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: VitrineTokens.Spacing.xs) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("Settings")
                    .font(.system(size: VitrineTokens.FontSize.body, weight: .bold))
                    .foregroundStyle(VitrineTokens.Text.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 14)

            ForEach(SettingsTab.allCases) { tab in
                SettingsSidebarRow(tab: tab, isActive: tab == selectedTab) {
                    selectedTab = tab
                }
                .focused($focusedSidebarTab, equals: tab)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings sections")
        .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
            let blocked: EventModifiers = [.command, .option, .control, .shift]
            guard press.modifiers.isDisjoint(with: blocked) else { return .ignored }
            return moveSidebarFocus(by: press.key == .upArrow ? -1 : 1)
        }
        .padding(.horizontal, VitrineTokens.Spacing.sm)
        // Clears the traffic lights overlaying the top of the sidebar; the
        // prototype card has no window controls, the real window does.
        .padding(.top, 44)
        .padding(.bottom, 18)
        .frame(width: 190)
        .background(VitrineTokens.Chrome.sidebar)
    }

    // MARK: - Detail

    @ViewBuilder private var detail: some View {
        switch selectedTab {
        case .general:
            GeneralSettingsView(
                settings: environment.appSettings,
                presets: environment.presets,
                themes: environment.customThemes,
                brandKit: environment.brandKit,
                workspaceRecipes: environment.workspaceRecipes,
                recents: environment.recents
            )
        case .style:
            StyleSettingsView(
                settings: environment.appSettings,
                themes: environment.customThemes,
                brandKit: environment.brandKit,
                entitlements: environment.entitlements
            )
        case .brandKit:
            BrandKitSettingsView(
                brandKit: environment.brandKit,
                entitlements: environment.entitlements
            )
        case .library:
            LibrarySettingsView(
                settings: environment.appSettings,
                presets: environment.presets,
                themes: environment.customThemes,
                workspaceRecipes: environment.workspaceRecipes
            )
        case .output:
            OutputSettingsView(settings: environment.appSettings)
        case .input:
            InputSettingsView(settings: environment.appSettings)
        case .about:
            AboutSettingsView(
                settings: environment.appSettings,
                entitlements: environment.entitlements)
        }
    }

    private func moveSidebarFocus(by offset: Int) -> KeyPress.Result {
        let tabs = SettingsTab.allCases
        let anchor = focusedSidebarTab ?? selectedTab
        guard let index = tabs.firstIndex(of: anchor) else { return .ignored }
        let next = index + offset
        guard tabs.indices.contains(next) else { return .handled }
        let target = tabs[next]
        focusedSidebarTab = target
        selectedTab = target
        return .handled
    }
}

/// The settings panes, in their stable order.
enum SettingsTab: String, CaseIterable, Identifiable {
    /// Undotted: `@AppStorage` observes through KVO, which reads dots as a key path, so a
    /// write from outside the window would not move a pane that is already open.
    static let storageKey = "settingsSelectedTab"

    // Order = sidebar order: app → look → branding → library → input → export → about.
    // `input` precedes `output` so the pipeline reads top-to-bottom (you set how content
    // comes in, then how the image leaves). `output`'s raw value stays "output" so its
    // `settings-nav-output` identifier and UI tests are unaffected by the "Export" title.
    case general, style, brandKit, library, input, output, about

    var id: String { rawValue }

    /// The sidebar row title.
    var title: Text { Text(titleResource) }

    var titleResource: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .style: "Style"
        case .brandKit: "Brand Kit"
        case .library: "Library"
        case .input: "Input"
        // Titled "Export" (clearer than "Output" for "how the image leaves"); the raw
        // value remains "output" to keep the navigation identifier stable.
        case .output: "Export"
        case .about: "About"
        }
    }

    /// Selects this pane in `defaults`; an open window follows through `@AppStorage`.
    func select(in defaults: UserDefaults = AppDefaults.current) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }

    /// The sidebar row SF Symbol used by the shared settings design.
    var symbolName: String {
        switch self {
        case .general: "gearshape"
        case .style: "paintbrush"
        case .brandKit: "crown"
        case .library: "books.vertical"
        case .input: "doc.on.clipboard"
        case .output: "square.and.arrow.up"
        case .about: "info.circle"
        }
    }

    /// The stable identifier of the sidebar row, addressed by the UI tests.
    var navigationIdentifier: String { "settings-nav-\(rawValue)" }
}

/// One sidebar navigation row: icon + title, filled with the selection ink when active,
/// subtly washed on hover.
private struct SettingsSidebarRow: View {
    let tab: SettingsTab
    let isActive: Bool
    let action: () -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                tab.title
                    .font(
                        .system(
                            size: VitrineTokens.FontSize.body,
                            weight: isActive ? .semibold : .regular)
                    )
            }
            .foregroundStyle(
                isActive ? VitrineTokens.Chrome.selectedLabel : VitrineTokens.Text.secondary
            )
            .padding(.vertical, VitrineTokens.Spacing.xs)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                    .fill(rowFill)
            )
            .overlay {
                if contrast == .increased && isHovered && !isActive {
                    RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
                        .strokeBorder(VitrineTokens.Line.border, lineWidth: Brand.Stroke.hairline)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(
                RoundedRectangle(cornerRadius: VitrineTokens.Radius.md, style: .continuous)
            )
            .motionSensitiveAnimation(.easeInOut(duration: 0.13), value: isActive)
        }
        .buttonStyle(.plain)
        .plainFocusRing(cornerRadius: VitrineTokens.Radius.md, padding: 1.5)
        .onHover { isHovered = $0 }
        .accessibilityIdentifier(tab.navigationIdentifier)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }

    private var rowFill: Color {
        if isActive { return VitrineTokens.Chrome.selectionInk }
        if isHovered { return VitrineTokens.Chrome.tile }
        return .clear
    }
}

/// The scrolling content column shared by the simple panes: 16 pt group
/// rhythm inside the shared 22/26/28 content padding.
struct SettingsPaneScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VitrineTokens.Spacing.md) {
                content
            }
            .padding(.top, 22)
            .padding(.horizontal, 26)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
