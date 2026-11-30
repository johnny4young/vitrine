import Foundation

extension StyleSnapshot {
    /// One setting a person reads as a single control, grouping the stored keys that move
    /// together (font name and size, the shadow toggle and depth, padding and its mode).
    public enum Field: String, CaseIterable, Hashable, Sendable {
        case theme, font, ligatures, padding, corners, windowChrome, shadow, lineNumbers, wrap
        case terminalPalette, terminalCursor, background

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
            case .shadow: .shadow(depth: style.showShadow ? style.shadowRadius : 0)
            case .lineNumbers: .toggle(style.showLineNumbers)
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
        /// Zero is no shadow.
        case shadow(depth: Double)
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
        Field.allCases.compactMap { field in
            let old = field.value(in: baseline)
            let new = field.value(in: self)
            return old == new ? nil : Change(field: field, old: old, new: new)
        }
    }
}
