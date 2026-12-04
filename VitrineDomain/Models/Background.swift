import Foundation

/// The canvas background style.
///
/// ray.so / Carbon parity: the background is the single biggest lever on
/// perceived quality, so Vitrine supports a built-in **gradient preset**, a
/// **custom gradient** (stops + angle), a **mesh gradient** (a 3 × 3 color grid), a
/// **solid color**, a user-chosen **image** (fit/blur/dimming), and real **transparency**.
///
/// Every case is value-typed and `Codable` so a background round-trips through
/// presets and persisted preferences. The preset gradient and
/// custom gradient are deliberately *separate* cases rather than one parameter:
/// it keeps `.gradient(.aurora)` — the value used everywhere as the signature
/// default — unchanged, and lets a preset gradient persist by name (stable across
/// palette tweaks) while a custom gradient persists by value.
///
/// The transparent case is load-bearing for color management: it must
/// export with a real alpha channel and never composite the canvas over an
/// opaque matte (see `BackgroundView`).
public enum BackgroundStyle: Sendable {
    case solid(RGBAColor)
    case gradient(GradientPreset)
    case customGradient(CustomGradient)
    case mesh(MeshBackground)
    case image(ImageBackground)
    case transparent

    /// A short, non-PII label for the background kind, used by diagnostics.
    /// A solid color reports only `"solid"`, not its RGBA, and an image
    /// reports only `"image"`, never the file name or path — so nothing
    /// user-specific leaks. A gradient reports its preset name; a custom gradient
    /// reports only `"custom-gradient"`.
    public var diagnosticsKind: String {
        switch self {
        case .solid: "solid"
        case .gradient(let preset): "gradient(\(preset.rawValue))"
        case .customGradient: "custom-gradient"
        case .mesh: "mesh"
        case .image: "image"
        case .transparent: "transparent"
        }
    }
}

// MARK: - Value equality

/// Equality and hashing are **value-based on fixed-sRGB color components**.
///
/// Solid colors are stored as `RGBAColor` (quantized fixed-sRGB), so a background
/// compares equal to its own persistence round-trip — the behavior presets
/// and the "diverged from preset" check rely on. (A raw `SwiftUI.Color` would
/// not: a named `.red`, a `Color(hex:)`, and a restored color can differ underneath.)
extension BackgroundStyle: Equatable, Hashable {
    public static func == (lhs: BackgroundStyle, rhs: BackgroundStyle) -> Bool {
        switch (lhs, rhs) {
        case (.solid(let a), .solid(let b)): a == b
        case (.gradient(let a), .gradient(let b)): a == b
        case (.customGradient(let a), .customGradient(let b)): a == b
        case (.mesh(let a), .mesh(let b)): a == b
        case (.image(let a), .image(let b)): a == b
        case (.transparent, .transparent): true
        default: false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .solid(let color):
            hasher.combine(0)
            hasher.combine(color)
        case .gradient(let preset):
            hasher.combine(1)
            hasher.combine(preset)
        case .customGradient(let gradient):
            hasher.combine(2)
            hasher.combine(gradient)
        case .image(let image):
            hasher.combine(3)
            hasher.combine(image)
        case .transparent:
            hasher.combine(4)
        case .mesh(let mesh):
            hasher.combine(5)
            hasher.combine(mesh)
        }
    }
}

// MARK: - Codable

extension BackgroundStyle: Codable {
    /// On-disk discriminator for the background kind. Stored as a stable string so
    /// the persisted shape is human-readable and resilient to case reordering.
    private enum Kind: String, Codable {
        case solid, gradient, customGradient, mesh, image, transparent
    }

    private enum CodingKeys: String, CodingKey {
        case kind, color, preset, customGradient, mesh, image
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .solid(let color):
            try container.encode(Kind.solid, forKey: .kind)
            try container.encode(color, forKey: .color)
        case .gradient(let preset):
            try container.encode(Kind.gradient, forKey: .kind)
            try container.encode(preset.rawValue, forKey: .preset)
        case .customGradient(let gradient):
            try container.encode(Kind.customGradient, forKey: .kind)
            try container.encode(gradient, forKey: .customGradient)
        case .mesh(let mesh):
            try container.encode(Kind.mesh, forKey: .kind)
            try container.encode(mesh, forKey: .mesh)
        case .image(let image):
            try container.encode(Kind.image, forKey: .kind)
            try container.encode(image, forKey: .image)
        case .transparent:
            try container.encode(Kind.transparent, forKey: .kind)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(Kind.self, forKey: .kind)
        switch kind {
        case .solid:
            self = .solid(try container.decode(RGBAColor.self, forKey: .color))
        case .gradient:
            // An unknown preset name degrades to the signature default rather than
            // failing the whole decode (documented fallback).
            let raw = try container.decode(String.self, forKey: .preset)
            if decoder.userInfo[StyleSnapshot.strictDecodingKey] as? Bool == true,
                GradientPreset(rawValue: raw) == nil
            {
                throw DecodingError.dataCorruptedError(
                    forKey: .preset, in: container, debugDescription: "Unknown gradient preset.")
            }
            self = .gradient(GradientPreset(rawValue: raw) ?? .aurora)
        case .customGradient:
            self = .customGradient(
                try container.decode(CustomGradient.self, forKey: .customGradient))
        case .mesh:
            self = .mesh(try container.decode(MeshBackground.self, forKey: .mesh))
        case .image:
            self = .image(try container.decode(ImageBackground.self, forKey: .image))
        case .transparent:
            self = .transparent
        }
    }
}

// MARK: - Gradient presets

/// Built-in gradient presets used as canvas backgrounds.
///
/// `aurora` is Vitrine's signature preset: it uses the same violet→azure brand
/// vocabulary as the app accent and chrome (`Brand.Palette`), so a rendered
/// screenshot is recognizably "Vitrine".
public enum GradientPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case aurora = "Aurora"
    case ocean = "Ocean"
    case sunset = "Sunset"
    case forest = "Forest"
    case night = "Night"
    case carbon = "Carbon"

    public var id: String { rawValue }

    /// Stop colors (top-leading → bottom-trailing) as fixed-sRGB `RGBAColor`, so the
    /// preset vocabulary is UI-free; the UI layer's `colors`/`gradient` bridge these to
    /// `SwiftUI.Color`/`LinearGradient`. `aurora` uses the brand accent/secondary hex so
    /// it stays in lockstep with `Brand.Palette` without a UI dependency here.
    public var stopColors: [RGBAColor] {
        func rgba(_ hex: String) -> RGBAColor { RGBAColor(hex: hex) ?? .fallbackBlack }
        switch self {
        case .aurora: return [rgba("#4F46E5"), rgba("#06B6D4")]  // brand accent → secondary
        case .ocean: return [rgba("#2E3192"), rgba("#1BFFFF")]
        case .sunset: return [rgba("#FF512F"), rgba("#F09819")]
        case .forest: return [rgba("#11998E"), rgba("#38EF7D")]
        case .night: return [rgba("#0F2027"), rgba("#2C5364")]
        case .carbon: return [rgba("#1F1C2C"), rgba("#928DAB")]
        }
    }

    /// The equivalent editable custom gradient, used to seed the custom-gradient
    /// editor from a preset so "tweak this preset" is a one-tap starting point.
    /// Stops are spread evenly; the angle matches the preset's
    /// top-leading → bottom-trailing diagonal.
    public var asCustomGradient: CustomGradient {
        CustomGradient(evenlySpaced: stopColors, angle: 135)
    }
}

// MARK: - Custom gradient

/// One color stop in a custom gradient: a color at a normalized location
/// (`0...1`) along the gradient axis.
///
/// `id` is identity for SwiftUI's `ForEach` only; it is regenerated on decode and
/// is deliberately **excluded** from equality/hashing, which compare by the
/// stop's *value* — color (via fixed-sRGB `RGBAColor`) and location — so a stop
/// equals its own persistence round-trip.
public struct GradientStop: Codable, Identifiable, Sendable {
    public let id: UUID
    /// The stop color, stored as a fixed-sRGB `RGBAColor` so it is UI-free and survives
    /// a persistence round-trip; the UI reads `color.color` to render.
    public var color: RGBAColor
    /// Normalized position along the gradient, `0` (start) … `1` (end).
    public var location: Double

    public init(id: UUID = UUID(), color: RGBAColor, location: Double) {
        self.id = id
        self.color = color
        self.location = min(max(location, 0), 1)
    }

    // MARK: Codable — `id` is regenerated on decode

    private enum CodingKeys: String, CodingKey { case color, location }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = UUID()
        self.color = try container.decode(RGBAColor.self, forKey: .color)
        self.location = min(max(try container.decode(Double.self, forKey: .location), 0), 1)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(color, forKey: .color)
        try container.encode(location, forKey: .location)
    }
}

extension GradientStop: Equatable, Hashable {
    /// Value equality on color + location only (not the `ForEach` identity).
    public static func == (lhs: GradientStop, rhs: GradientStop) -> Bool {
        lhs.color == rhs.color && lhs.location == rhs.location
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(color)
        hasher.combine(location)
    }
}

/// A user-defined linear gradient: ordered color stops plus an angle in degrees
/// (`0` = left→right, `90` = top→bottom), rendered locally.
public struct CustomGradient: Equatable, Hashable, Codable, Sendable {
    /// Color stops. Always kept with at least two entries so the gradient is
    /// well-defined; the initializer pads a short list from the default.
    public var stops: [GradientStop]
    /// Gradient direction in degrees, `0...360`.
    public var angle: Double

    public init(stops: [GradientStop], angle: Double) {
        self.stops = stops.count >= 2 ? stops : Self.default.stops
        self.angle = Self.normalizeAngle(angle)
    }

    /// `colors` spread evenly from start to end; fewer than two give the default stops.
    public init(evenlySpaced colors: [RGBAColor], angle: Double) {
        let last = Double(colors.count - 1)
        self.init(
            stops: colors.count < 2
                ? []
                : colors.enumerated().map {
                    GradientStop(color: $0.element, location: Double($0.offset) / last)
                },
            angle: angle)
    }

    /// The mesh's diagonal from the top-leading corner, so its corners carry over.
    public init(mesh: MeshBackground) {
        self.init(
            evenlySpaced: (0..<MeshBackground.rows).map { mesh.color(row: $0, column: $0) },
            angle: 45)
    }

    /// The color at `location` along the axis, clamped to the end stops.
    public func color(at location: Double) -> RGBAColor {
        let stops = stopsSortedByLocation
        guard let first = stops.first, let last = stops.last else { return .fallbackBlack }
        if location <= first.location { return first.color }
        for (lower, upper) in zip(stops, stops.dropFirst()) where location <= upper.location {
            let span = upper.location - lower.location
            return lower.color.mixed(
                with: upper.color, by: span > 0 ? (location - lower.location) / span : 0)
        }
        return last.color
    }

    /// A neutral two-stop starting point (violet → azure brand vocabulary — the brand
    /// accent/secondary hex, kept in lockstep with `Brand.Palette`), used as the editor's
    /// seed and as the safe fallback for a degenerate decode.
    public static let `default` = CustomGradient(
        stops: [
            GradientStop(color: RGBAColor(hex: "#4F46E5") ?? .fallbackBlack, location: 0),
            GradientStop(color: RGBAColor(hex: "#06B6D4") ?? .fallbackBlack, location: 1),
        ],
        angle: 135
    )

    /// The stops sorted by location — the order a gradient renderer expects. UI-free
    /// (the SwiftUI `Gradient.Stop`/`LinearGradient` bridging lives in `Background+UI`).
    public var stopsSortedByLocation: [GradientStop] {
        stops.sorted { $0.location < $1.location }
    }

    private static func normalizeAngle(_ value: Double) -> Double {
        guard value.isFinite else { return 135 }
        let wrapped = value.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }

    private enum CodingKeys: String, CodingKey { case stops, angle }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedStops = try container.decode([GradientStop].self, forKey: .stops)
        self.stops = decodedStops.count >= 2 ? decodedStops : Self.default.stops
        self.angle = Self.normalizeAngle(try container.decode(Double.self, forKey: .angle))
    }
}

// MARK: - Mesh gradient

/// A mesh gradient: nine colors on an even 3 × 3 grid, blended smoothly between them.
///
/// Builds that predate this kind read it as an unknown background and fall back to the
/// signature gradient where they tolerate that (presets, preferences, share links).
public struct MeshBackground: Equatable, Hashable, Codable, Sendable {
    public static let columns = 3
    public static let rows = 3
    public static let colorCount = columns * rows

    /// Row-major from the top-leading corner; always exactly `colorCount` entries.
    public private(set) var colors: [RGBAColor]

    /// `nil` unless `colors` has exactly `colorCount` entries.
    public init?(colors: [RGBAColor]) {
        guard colors.count == Self.colorCount else { return nil }
        self.colors = colors
    }

    /// The linear gradient sampled at each grid point, so switching kinds keeps the look.
    public init(gradient: CustomGradient) {
        let radians = gradient.angle * .pi / 180
        let (dx, dy) = (cos(radians), sin(radians))
        colors = (0..<Self.rows).flatMap { row in
            (0..<Self.columns).map { column in
                let x = Double(column) / Double(Self.columns - 1) - 0.5
                let y = Double(row) / Double(Self.rows - 1) - 0.5
                return gradient.color(at: x * dx + y * dy + 0.5)
            }
        }
    }

    /// One color on every grid point.
    public init(repeating color: RGBAColor) {
        colors = Array(repeating: color, count: Self.colorCount)
    }

    /// The color of one grid point.
    public func color(row: Int, column: Int) -> RGBAColor { colors[row * Self.columns + column] }

    /// Replaces one grid point's color.
    public mutating func setColor(_ color: RGBAColor, row: Int, column: Int) {
        colors[row * Self.columns + column] = color
    }

    /// The default custom gradient as a mesh.
    public static let `default` = MeshBackground(gradient: .default)

    private enum CodingKeys: String, CodingKey { case colors }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let mesh = Self(colors: try container.decode([RGBAColor].self, forKey: .colors))
        else {
            throw DecodingError.dataCorruptedError(
                forKey: .colors, in: container,
                debugDescription: "A mesh needs exactly \(Self.colorCount) colors.")
        }
        self = mesh
    }
}

// MARK: - Image background

/// How an image background fills the canvas.
public enum BackgroundFit: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Scale to fill the frame, cropping overflow (the common, edge-to-edge look).
    case fill
    /// Scale to fit entirely inside the frame, letterboxing as needed.
    case fit

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fill: "Fill"
        case .fit: "Fit"
        }
    }
}

/// A user-chosen image background with fit, optional blur, and dimming.
///
/// The image is referenced by `ImageReference`, which resolves to a file the app
/// is allowed to read — copied into the app's container, never auto-uploaded and
/// never requiring a broad file entitlement. `blur` and `dimming` are normalized
/// post-processing applied locally at render time.
public struct ImageBackground: Equatable, Hashable, Codable, Sendable {
    /// Where the image lives (a file in the app container).
    public var reference: ImageReference
    /// How the image fills the canvas.
    public var fit: BackgroundFit
    /// Gaussian blur radius in points, `0` (none) … `40`.
    public var blur: Double
    /// Dark overlay strength, `0` (none) … `1` (black). Improves code legibility
    /// over a busy photo without editing the photo itself.
    public var dimming: Double

    public static let blurRange = 0.0...40.0
    public static let dimmingRange = 0.0...1.0

    public init(
        reference: ImageReference, fit: BackgroundFit = .fill, blur: Double = 0, dimming: Double = 0
    ) {
        self.reference = reference
        self.fit = fit
        self.blur = Self.clamp(blur, to: Self.blurRange)
        self.dimming = Self.clamp(dimming, to: Self.dimmingRange)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private enum CodingKeys: String, CodingKey { case reference, fit, blur, dimming }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.reference = try container.decode(ImageReference.self, forKey: .reference)
        // A missing or unknown fit decodes to the common `.fill`; numeric values
        // are re-clamped so a hand-edited store can never feed a wild radius to
        // the renderer.
        self.fit =
            (try? container.decode(BackgroundFit.self, forKey: .fit)) ?? .fill
        self.blur = Self.clamp(
            (try? container.decode(Double.self, forKey: .blur)) ?? 0, to: Self.blurRange)
        self.dimming = Self.clamp(
            (try? container.decode(Double.self, forKey: .dimming)) ?? 0, to: Self.dimmingRange)
    }
}

/// A stable reference to an image background file.
///
/// The app copies the user-selected image into its own container and stores only
/// the relative file name here — not an absolute path and not the bytes — so the
/// reference is small, sandbox-safe, and survives relaunch without a broad file
/// entitlement. `BackgroundImageStore` resolves a reference to a concrete URL and
/// handles the missing-file case by reporting `nil`, which callers degrade to a
/// safe default background (graceful degradation).
public struct ImageReference: Equatable, Hashable, Codable, Sendable {
    /// The file name within the app's background-images directory (no path).
    public let fileName: String

    public init(fileName: String) {
        self.fileName = fileName
    }
}
