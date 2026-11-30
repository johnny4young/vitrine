import Foundation

/// The presentation/style of a snapshot, captured so it can be saved, named,
/// exported, imported, and shared as a reusable preset.
///
/// A `StyleSnapshot` is the *style half* of a `SnapshotConfig`: theme, font,
/// padding, chrome, shadow, line numbers, line wrapping, and the canvas background. It is
/// deliberately **presentation-only** — it never carries `code`, `language`, the
/// metadata header text, or the highlighted-line ranges, all of which describe a
/// *particular* capture rather than a reusable brand look. Applying a snapshot
/// therefore reframes how code is rendered and can never alter the user's source,
/// matching the philosophy `ExportPreset` already follows.
///
/// Every field is value-typed and `Codable`, and the decoder re-validates each one
/// (catalog membership for the theme and font, range clamps for the numbers,
/// `BackgroundStyle`'s own tolerant decode for the background). A hand-edited or
/// corrupt preset file can therefore never feed an unknown theme, a missing font,
/// or an out-of-range number into the renderer — it degrades to the documented
/// default instead.
public struct StyleSnapshot: Hashable, Codable, Sendable {
    /// The syntax theme id (e.g. `"dracula"`); resolved when the snapshot is
    /// applied so callers with a wider catalog can restore custom themes too.
    public var themeID: String
    /// The code font family name; only honored if it is a known `CodeFont`.
    public var fontName: String
    /// Code point size, clamped to the Style slider range on decode.
    public var fontSize: Double
    /// Whether programming ligatures are on.
    public var fontLigatures: Bool
    /// Canvas padding in points, clamped to the Style slider range on decode.
    public var padding: Double
    /// `nil` for manual padding, so styles that never turned balance on encode as before.
    public var paddingMode: PaddingMode?
    /// Code-card corner radius in points, clamped to its documented range.
    public var cornerRadius: Double
    /// Whether the window chrome (traffic lights) is drawn.
    public var showChrome: Bool
    /// Whether the drop shadow is drawn.
    public var showShadow: Bool
    /// Drop-shadow blur radius in points (the Depth slider), clamped to its documented
    /// range. Part of the shadow look alongside `showShadow`; presets saved before this
    /// field existed decode to the type default.
    public var shadowRadius: Double
    /// `true` tints the shadow from the background (`ShadowMode.adaptive`); `nil` is the
    /// neutral shadow, so styles that never chose adaptive encode as before.
    public var adaptiveShadow: Bool?
    /// Whether a line-number gutter is drawn.
    public var showLineNumbers: Bool
    /// How lines outside a highlight are drawn. `nil` leaves the document's choice, so
    /// styles that never chose a mode encode as before and keep a focused document focused.
    public var otherLines: OtherLinesMode?
    /// Optional code soft-wrap column count; `nil` keeps the card size-to-content.
    public var wrapColumns: Int?
    /// The terminal palette and cursor, `nil` at their defaults so existing presets and
    /// recipes encode unchanged and stay readable by builds that reject unknown recipe fields.
    public var terminalPalette: TerminalPaletteMode?
    public var terminalCursor: TerminalCursorStyle?
    /// The canvas background. Round-trips through `BackgroundStyle`'s own tolerant
    /// `Codable`, which degrades an unknown gradient name or a corrupt blob to a
    /// safe value rather than failing the whole decode.
    public var background: BackgroundStyle

    /// The full-fidelity initializer used by built-in presets and tests, applying
    /// the same clamps and image-background rule as a captured snapshot.
    public init(
        themeID: String,
        fontName: String = SettingsDefaults.fontName,
        fontSize: Double = SettingsDefaults.fontSize,
        fontLigatures: Bool = false,
        padding: Double = SettingsDefaults.padding,
        paddingMode: PaddingMode? = nil,
        cornerRadius: Double = SettingsDefaults.cornerRadius,
        showChrome: Bool = true,
        showShadow: Bool = true,
        shadowRadius: Double = SettingsDefaults.shadowRadius,
        adaptiveShadow: Bool = false,
        showLineNumbers: Bool = false,
        otherLines: OtherLinesMode? = nil,
        wrapColumns: Int? = nil,
        terminalPalette: TerminalPaletteMode? = nil,
        terminalCursor: TerminalCursorStyle? = nil,
        background: BackgroundStyle
    ) {
        self.themeID = themeID
        self.fontName = fontName
        self.fontSize = SettingsDefaults.clampFontSize(fontSize)
        self.fontLigatures = fontLigatures
        self.padding = SettingsDefaults.clampPadding(padding)
        self.paddingMode = paddingMode == .manual ? nil : paddingMode
        self.cornerRadius = SettingsDefaults.clampCornerRadius(cornerRadius)
        self.showChrome = showChrome
        self.showShadow = showShadow
        self.shadowRadius = SettingsDefaults.clampShadowRadius(shadowRadius)
        self.adaptiveShadow = adaptiveShadow ? true : nil
        self.showLineNumbers = showLineNumbers
        self.otherLines = otherLines?.stored
        self.wrapColumns = wrapColumns.map(SettingsDefaults.clampWrapColumns)
        self.terminalPalette = terminalPalette == .theme ? nil : terminalPalette
        self.terminalCursor = terminalCursor == .hidden ? nil : terminalCursor
        self.background = Self.portableBackground(background)
    }

    /// Replaces a non-portable image background with the signature gradient, while
    /// passing every self-contained background kind through untouched.
    public static func portableBackground(_ background: BackgroundStyle) -> BackgroundStyle {
        if case .image = background { return .gradient(.aurora) }
        return background
    }

    // MARK: Codable — re-validate every field so a corrupt file cannot crash

    private enum CodingKeys: String, CodingKey {
        case themeID, fontName, fontSize, fontLigatures, padding, paddingMode, cornerRadius
        case showChrome, showShadow, shadowRadius, adaptiveShadow, showLineNumbers, otherLines
        case wrapColumns, background
        case terminalPalette, terminalCursor
    }

    /// Set to `true` on a decoder's `userInfo` where a mistyped value must fail rather
    /// than silently default: a workspace recipe is a checked automation contract, while
    /// presets and preferences stay tolerant.
    public static let strictDecodingKey = CodingUserInfoKey(rawValue: "vitrine.style.strict")!

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let strict = decoder.userInfo[Self.strictDecodingKey] as? Bool == true
        func value<T: Decodable>(_ type: T.Type, _ key: CodingKeys) throws -> T? {
            if strict { return try container.decodeIfPresent(type, forKey: key) }
            return try? container.decode(type, forKey: key)
        }
        // The theme/font are stored by id/name and re-validated on apply, so a
        // missing key here decodes to the default rather than failing the file.
        themeID = try value(String.self, .themeID) ?? Theme.oneDark.id
        fontName = try value(String.self, .fontName) ?? SettingsDefaults.fontName
        fontSize = SettingsDefaults.clampFontSize(
            try value(Double.self, .fontSize) ?? SettingsDefaults.fontSize)
        fontLigatures = try value(Bool.self, .fontLigatures) ?? false
        padding = SettingsDefaults.clampPadding(
            try value(Double.self, .padding) ?? SettingsDefaults.padding)
        let mode = try value(PaddingMode.self, .paddingMode)
        paddingMode = mode == .manual ? nil : mode
        cornerRadius = SettingsDefaults.clampCornerRadius(
            try value(Double.self, .cornerRadius) ?? SettingsDefaults.cornerRadius)
        showChrome = try value(Bool.self, .showChrome) ?? true
        showShadow = try value(Bool.self, .showShadow) ?? true
        // Presets saved before this field existed have no key: decode to the type
        // default so an older file applies exactly as it did when it was saved.
        shadowRadius = SettingsDefaults.clampShadowRadius(
            try value(Double.self, .shadowRadius) ?? SettingsDefaults.shadowRadius)
        adaptiveShadow = try value(Bool.self, .adaptiveShadow) == true ? true : nil
        showLineNumbers = try value(Bool.self, .showLineNumbers) ?? false
        otherLines = try value(OtherLinesMode.self, .otherLines)?.stored
        wrapColumns = try value(Int.self, .wrapColumns).map(SettingsDefaults.clampWrapColumns)
        let palette = try value(TerminalPaletteMode.self, .terminalPalette)
        terminalPalette = palette == .theme ? nil : palette
        let cursor = try value(TerminalCursorStyle.self, .terminalCursor)
        terminalCursor = cursor == .hidden ? nil : cursor
        // A missing or corrupt background degrades to the signature gradient rather
        // than failing the whole snapshot.
        let decodedBackground = try value(BackgroundStyle.self, .background) ?? .gradient(.aurora)
        background = Self.portableBackground(decodedBackground)
    }
}

extension StyleSnapshot {
    /// Whether `current` already looks like this style: a style that leaves other lines
    /// alone matches whatever mode the document chose.
    public func matches(_ current: StyleSnapshot) -> Bool {
        var current = current
        if otherLines == nil { current.otherLines = nil }
        return self == current
    }

    /// The shadow as it renders: off when hidden or without depth.
    public var shadowMode: ShadowMode {
        ShadowMode(showShadow: showShadow, radius: shadowRadius, adaptive: adaptiveShadow == true)
    }
}

/// How the canvas padding is laid out around the card.
public enum PaddingMode: String, Codable, CaseIterable, Sendable {
    /// The same padding on every edge of the card.
    case manual
    /// The padding is the visible margin around the card and its shadow, set a little above center.
    case balanced
}
