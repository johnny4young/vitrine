import CoreText
import SwiftUI

/// The faces only the app chrome draws with, bundled in `ChromeFonts`.
///
/// They are built straight from their files and never registered, so no font name
/// resolves to them: not a code font, the CLI, or an export (see DESIGN-SYSTEM.md).
enum ChromeFont {
    /// Bodoni Moda Italic 500, a static display instance.
    static let display = descriptor(file: "BodoniModa-Italic")
    static let measureMedium = descriptor(file: "GeistMono-Medium")
    /// The regular measure face is the bundled Geist Mono code font.
    static let measureRegular = "GeistMono-Regular"

    static func font(_ descriptor: CTFontDescriptor?, size: CGFloat, fallback: Font) -> Font {
        guard let descriptor else { return fallback }
        return Font(CTFontCreateWithFontDescriptor(descriptor, size, nil))
    }

    static func descriptor(file: String, in bundle: Bundle = .main) -> CTFontDescriptor? {
        guard
            let url = bundle.url(
                forResource: file, withExtension: "ttf", subdirectory: "ChromeFonts"),
            let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL)
                as? [CTFontDescriptor]
        else { return nil }
        return descriptors.first
    }
}
