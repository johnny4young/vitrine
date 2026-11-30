import AppKit
import SwiftUI
import VitrineDomain

extension SnapshotConfig {
    /// The background an adaptive shadow takes its color from; `nil` for a neutral shadow.
    public var shadowTintSource: VitrineDomain.BackgroundStyle? {
        shadowMode == .adaptive ? shadowBackdrop ?? background : nil
    }

    /// `cardShadow` with its color resolved.
    public func renderedCardShadow(backgroundImages: BackgroundImageStore) -> Brand.ShadowStyle {
        cardShadow.tinted(by: shadowTintSource, backgroundImages: backgroundImages)
    }
}

extension Brand.ShadowStyle {
    /// A deep shade of `background` in place of this shadow's color, or this shadow unchanged
    /// where there is no color under the card to take.
    public func tinted(
        by background: VitrineDomain.BackgroundStyle?, backgroundImages: BackgroundImageStore
    ) -> Brand.ShadowStyle {
        guard let background, radius > 0,
            let backdrop = AdaptiveShadowSampler.backdrop(of: background, in: backgroundImages)
        else { return self }
        return Brand.ShadowStyle(
            color: AdaptiveShadow.tone(over: backdrop).color, radius: radius, x: x, y: y)
    }
}

/// Averages an image background once per file.
enum AdaptiveShadowSampler {
    /// Side of the bitmap the image is reduced to; enough for a mean color.
    static let sampleSide = 8

    /// Keyed by the content-addressed file name, so an entry never goes stale.
    private static let cache = NSCache<NSString, Sample>()

    private final class Sample {
        let color: RGBAColor?
        init(_ color: RGBAColor?) { self.color = color }
    }

    static func backdrop(
        of background: VitrineDomain.BackgroundStyle, in store: BackgroundImageStore
    ) -> RGBAColor? {
        guard case .image(let image) = background else { return background.meanColor }
        // A missing file renders the Aurora fallback, so the shade follows it.
        guard store.url(for: image.reference) != nil else {
            return VitrineDomain.BackgroundStyle.gradient(.aurora).meanColor
        }
        guard let mean = mean(of: image.reference, in: store) else { return nil }
        let kept = 1 - image.dimming
        return RGBAColor(
            red: mean.red * kept, green: mean.green * kept, blue: mean.blue * kept, opacity: 1)
    }

    static func mean(
        of reference: ImageReference, in store: BackgroundImageStore
    ) -> RGBAColor? {
        let key = reference.fileName as NSString
        if let cached = cache.object(forKey: key) { return cached.color }
        guard let image = store.image(for: reference) else { return nil }
        let color = mean(of: image)
        cache.setObject(Sample(color), forKey: key)
        return color
    }

    /// Weighted by alpha; `nil` for an image that is mostly clear.
    static func mean(of image: NSImage) -> RGBAColor? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
            let pixels = MagicBackground.sampledPixels(of: cgImage, side: sampleSide)
        else { return nil }
        var sums = (red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
        for index in stride(from: 0, to: pixels.count, by: 4) {
            sums.red += Double(pixels[index])
            sums.green += Double(pixels[index + 1])
            sums.blue += Double(pixels[index + 2])
            sums.alpha += Double(pixels[index + 3])
        }
        guard sums.alpha >= 0.5 * 255 * Double(pixels.count / 4) else { return nil }
        // Premultiplied, so dividing by the alpha sum un-premultiplies the mean.
        return RGBAColor(
            red: sums.red / sums.alpha, green: sums.green / sums.alpha,
            blue: sums.blue / sums.alpha, opacity: 1)
    }
}

/// The color of an adaptive shadow, derived from the color it falls on.
enum AdaptiveShadow {
    /// Share of the backdrop's lightness the shade keeps.
    static let lightnessShare = 0.3
    /// How far saturation moves toward full, so the shade reads richer than a grey one.
    static let saturationLift = 0.35
    /// Below this saturation the backdrop is grey and its hue is noise.
    static let greyThreshold = 0.04
    /// Opacity over a white backdrop; a dark backdrop raises it by `darkOpacityLift`,
    /// because a shade of a dark color barely shows.
    static let baseOpacity = 0.5
    static let darkOpacityLift = 0.25

    /// The shadow color over a backdrop whose mean color is `backdrop`.
    static func tone(over backdrop: RGBAColor) -> RGBAColor {
        var hsl = MagicBackground.HSL(backdrop)
        let lightness = hsl.lightness
        if hsl.saturation >= greyThreshold {
            hsl.saturation += (1 - hsl.saturation) * saturationLift
        }
        hsl.lightness *= lightnessShare
        var shade = hsl.color
        shade.opacity = baseOpacity + darkOpacityLift * (1 - lightness)
        return shade
    }
}
