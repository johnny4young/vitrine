import Foundation

/// Per-app UI chrome surface preference: translucent glass or solid flat surfaces.
public enum SurfaceAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case glass
    case solid

    public var id: String { rawValue }

    /// The default surface appearance when nothing is persisted or a stored value is unrecognized.
    public static let fallback: SurfaceAppearance = .glass

    /// Decodes a persisted raw value, falling back to `fallback` for `nil` or unknown values.
    public static func resolve(_ rawValue: String?) -> SurfaceAppearance {
        SurfaceAppearance(rawValue: rawValue ?? "") ?? fallback
    }
}

/// Effective chrome behavior combining the per-app preference with macOS accessibility settings.
public struct ResolvedSurfaceAppearance: Equatable, Sendable {
    public let preference: SurfaceAppearance
    public let reduceTransparency: Bool
    public let increasedContrast: Bool

    public init(
        preference: SurfaceAppearance,
        reduceTransparency: Bool = false,
        increasedContrast: Bool = false
    ) {
        self.preference = preference
        self.reduceTransparency = reduceTransparency
        self.increasedContrast = increasedContrast
    }

    /// True when translucent chrome materials, glass surfaces, and edge fades should be solid.
    public var usesSolidSurfaces: Bool {
        preference == .solid || reduceTransparency || increasedContrast
    }

    /// True when scrolling chip rows fade their clipped edges. The fade masks content rather
    /// than showing what lies behind the chrome, so only Reduce Transparency turns it off.
    public var fadesScrollEdges: Bool {
        !reduceTransparency
    }

    /// True when the editor stage, lit cards, and export wall draw ambient stage lighting.
    public var usesStageLighting: Bool {
        !usesSolidSurfaces
    }
}
