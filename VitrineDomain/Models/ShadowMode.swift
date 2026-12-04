import Foundation

/// How the card casts its drop shadow.
public enum ShadowMode: String, Codable, CaseIterable, Sendable {
    case off
    /// A neutral black shadow.
    case soft
    /// A deep shade of what the card sits on, so the shadow keeps the background's color.
    case adaptive

    /// The mode a shadow renders in: off when hidden or without depth.
    public init(showShadow: Bool, radius: Double, adaptive: Bool) {
        self = showShadow && radius > 0 ? .shown(adaptive: adaptive) : .off
    }

    /// The mode a visible shadow takes.
    public static func shown(adaptive: Bool) -> ShadowMode { adaptive ? .adaptive : .soft }
}

extension BackgroundStyle {
    /// The background's average color, or `nil` when it has none to give without reading
    /// pixels (an image) or nothing to give at all (transparent, or nearly so).
    public var meanColor: RGBAColor? {
        switch self {
        case .solid(let color): Self.mean([color])
        case .gradient(let preset): Self.mean(preset.stopColors)
        case .customGradient(let gradient): Self.mean(gradient.stops.map(\.color))
        case .mesh(let mesh): Self.mean(mesh.colors)
        case .image, .transparent: nil
        }
    }

    /// Weighted by opacity, so a nearly clear stop barely tints the mean.
    static func mean(_ colors: [RGBAColor]) -> RGBAColor? {
        let weight = colors.reduce(0) { $0 + $1.opacity }
        guard weight >= 0.5 * Double(colors.count), weight > 0 else { return nil }
        func channel(_ value: KeyPath<RGBAColor, Double>) -> Double {
            colors.reduce(0) { $0 + $1[keyPath: value] * $1.opacity } / weight
        }
        return RGBAColor(
            red: channel(\.red), green: channel(\.green), blue: channel(\.blue), opacity: 1)
    }
}
