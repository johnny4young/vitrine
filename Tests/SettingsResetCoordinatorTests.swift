import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@Suite("Settings reset coordination")
struct SettingsResetCoordinatorTests {
    @Test func resetClearsPersistedAndLiveStoreState() throws {
        let defaults = testDefaults()
        let settings = AppSettings(defaults: defaults)
        let presets = PresetStore(defaults: defaults)
        let themes = CustomThemeStore(defaults: defaults)
        let brandKit = BrandKitStore(defaults: defaults)
        let association = WorkspaceRecipeAssociation(
            id: UUID(), workspaceBookmark: Data([1]), recipeBookmark: Data([2]),
            workspaceName: "Example", recipeFilename: "docs.json")
        defaults.set(
            try JSONEncoder().encode([association]),
            forKey: WorkspaceRecipeStore.storageKey)
        let workspaceRecipes = WorkspaceRecipeStore(defaults: defaults)
        #expect(workspaceRecipes.associations == [association])

        settings.treatURLsAsScreenshot = true
        settings.surfaceAppearance = .solid
        presets.savePreset(named: "Temporary", from: settings.config)
        themes.addTheme(
            named: "Temporary",
            palette: ThemePalette(
                background: try #require(HexColor("#121212")),
                foreground: try #require(HexColor("#F5F5F5"))
            )
        )
        brandKit.brandKit = BrandKit(handle: "@vitrine", project: "Example")
        brandKit.isEnabled = true

        var closedSignIn = false
        SettingsResetCoordinator(
            settings: settings,
            presets: presets,
            themes: themes,
            brandKit: brandKit,
            workspaceRecipes: workspaceRecipes,
            closeWebSignIn: { closedSignIn = true }
        ).reset()

        #expect(closedSignIn)

        #expect(!settings.treatURLsAsScreenshot)
        #expect(settings.surfaceAppearance == .glass)
        #expect(settings.config == SnapshotConfig())
        #expect(presets.userPresets.isEmpty)
        #expect(themes.customThemes.isEmpty)
        #expect(brandKit.brandKit == BrandKit())
        #expect(!brandKit.isEnabled)
        #expect(workspaceRecipes.associations.isEmpty)
        #expect(defaults.data(forKey: PresetStore.storageKey) == nil)
        #expect(defaults.data(forKey: CustomThemeStore.storageKey) == nil)
        #expect(defaults.data(forKey: BrandKitStore.storageKey) == nil)
        #expect(defaults.object(forKey: BrandKitStore.enabledStorageKey) == nil)
        #expect(defaults.data(forKey: WorkspaceRecipeStore.storageKey) == nil)
    }
}
