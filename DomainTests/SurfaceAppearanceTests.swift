import Foundation
import Testing
import VitrineDomain

@Suite("Surface appearance policy")
struct SurfaceAppearanceTests {
    @Test func resolveDefaultsToGlassForMissingOrInvalidValues() {
        #expect(SurfaceAppearance.fallback == .glass)
        #expect(SurfaceAppearance.resolve(nil) == .glass)
        #expect(SurfaceAppearance.resolve("") == .glass)
        #expect(SurfaceAppearance.resolve("Solid") == .glass)
        #expect(SurfaceAppearance.resolve("matte") == .glass)
    }

    @Test func resolveAndCodableRoundTripEveryCase() throws {
        for appearance in SurfaceAppearance.allCases {
            #expect(SurfaceAppearance.resolve(appearance.rawValue) == appearance)
            let data = try JSONEncoder().encode(appearance)
            let decoded = try JSONDecoder().decode(SurfaceAppearance.self, from: data)
            #expect(decoded == appearance)
        }
    }

    @Test func resolvedSurfaceHonorsPreferenceAndSystemAccessibility() {
        for preference in SurfaceAppearance.allCases {
            for reduceTransparency in [false, true] {
                for increasedContrast in [false, true] {
                    let resolved = ResolvedSurfaceAppearance(
                        preference: preference,
                        reduceTransparency: reduceTransparency,
                        increasedContrast: increasedContrast)
                    let expectedSolid =
                        preference == .solid || reduceTransparency || increasedContrast
                    #expect(resolved.usesSolidSurfaces == expectedSolid)
                    #expect(resolved.usesStageLighting == !expectedSolid)
                    #expect(resolved.fadesScrollEdges == !reduceTransparency)
                }
            }
        }
    }

    @Test func schemaV12MigratesToCurrentWithoutInventingSurfaceKey() {
        #expect(SettingsSchema.current >= 13)
        let suite = "SurfaceAppearanceTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(12, forKey: SettingsSchema.versionKey)
        defaults.set("dracula", forKey: "themeID")

        let from = SettingsSchema.migrateToCurrent(defaults)

        #expect(from == 12)
        #expect(defaults.integer(forKey: SettingsSchema.versionKey) == SettingsSchema.current)
        #expect(defaults.object(forKey: "surfaceAppearance") == nil)
        #expect(defaults.string(forKey: "themeID") == "dracula")
    }
}
