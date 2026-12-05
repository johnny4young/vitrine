import Foundation

/// How a redacted row is covered in the image. Every style draws a neutral mask in place
/// of the text, so none of them keeps the original characters.
public enum RedactionCover: String, Codable, CaseIterable, Sendable {
    /// A solid bar in the theme's text color.
    case bar
    /// The mask softly out of focus, the original look.
    case blur
    /// A solid bar in the background's color.
    case color

    public static let `default`: RedactionCover = .blur
}
