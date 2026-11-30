import Foundation

extension StyleSnapshot {
    /// One setting a person reads as a single control, grouping the stored keys that move
    /// together (font name and size, the shadow toggle, mode and depth, padding and its mode).
    public enum Field: String, CaseIterable, Hashable, Sendable {
        case theme, font, ligatures, padding, corners, windowChrome, shadow, lineNumbers
        case otherLines, wrap, terminalPalette, terminalCursor, background

        /// The field as it renders, so an inert difference (the depth of a hidden shadow)
        /// is not a change.
        public func value(in style: StyleSnapshot) -> Value {
            switch self {
            case .theme: .theme(id: style.themeID)
            case .font: .font(name: style.fontName, size: style.fontSize)
            case .ligatures: .toggle(style.fontLigatures)
            case .padding: .padding(style.padding, balanced: style.paddingMode == .balanced)
            case .corners: .points(style.cornerRadius)
            case .windowChrome: .toggle(style.showChrome)
            case .shadow:
                .shadow(style.shadowMode, depth: style.shadowMode == .off ? 0 : style.shadowRadius)
            case .lineNumbers: .toggle(style.showLineNumbers)
            case .otherLines: .otherLines(style.otherLines ?? .normal)
            case .wrap: .wrap(columns: style.wrapColumns)
            case .terminalPalette: .terminalPalette(style.terminalPalette ?? .theme)
            case .terminalCursor: .terminalCursor(style.terminalCursor ?? .hidden)
            case .background: .background(style.background)
            }
        }
    }

    /// A field's value, typed so a surface can word it in its own language.
    public enum Value: Hashable, Sendable {
        case theme(id: String)
        case font(name: String, size: Double)
        case toggle(Bool)
        case padding(Double, balanced: Bool)
        case points(Double)
        /// Off always carries zero depth.
        case shadow(ShadowMode, depth: Double)
        case otherLines(OtherLinesMode)
        /// `nil` is no wrapping.
        case wrap(columns: Int?)
        case terminalPalette(TerminalPaletteMode)
        case terminalCursor(TerminalCursorStyle)
        case background(BackgroundStyle)
    }

    /// One field that differs from a baseline, with both values.
    public struct Change: Hashable, Sendable {
        public var field: Field
        public var old: Value
        public var new: Value

        public init(field: Field, old: Value, new: Value) {
            self.field = field
            self.old = old
            self.new = new
        }
    }

    /// The fields that render differently from `baseline`, in `Field` order.
    public func changes(from baseline: StyleSnapshot) -> [Change] {
        Self.changes(old: { $0.value(in: baseline) }, new: { $0.value(in: self) })
    }

    /// The fields whose values differ, in `Field` order, for a caller that reads some
    /// values from elsewhere (an image background a snapshot cannot carry).
    public static func changes(
        old: (Field) -> Value, new: (Field) -> Value
    ) -> [Change] {
        Field.allCases.compactMap { field in
            let was = old(field)
            let now = new(field)
            return was == now ? nil : Change(field: field, old: was, new: now)
        }
    }
}
