import Foundation

/// How the lines outside a highlight are drawn, so the highlighted ones read as the subject.
public enum OtherLinesMode: String, Codable, CaseIterable, Sendable {
    case normal
    /// Faded.
    case dim
    /// Softly out of focus.
    case blur
    /// Without their syntax colors.
    case grey

    /// The mode a stored focus switch stands for, from before the other modes existed.
    public init(focusesHighlighted: Bool) {
        self = focusesHighlighted ? .dim : .normal
    }

    /// The focus switch older readers understand: on for every mode but `normal`.
    public var focusesHighlighted: Bool { self != .normal }

    /// Stored as a value only when it isn't the default, so styles that never chose a mode
    /// encode as before.
    public var stored: OtherLinesMode? { self == .normal ? nil : self }

    /// The modes the focus switch can't say, for stores that keep both.
    public var beyondFocus: OtherLinesMode? { focusesHighlighted && self != .dim ? self : nil }
}
