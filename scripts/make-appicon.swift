#!/usr/bin/env swift
// Reproducibly generates the macOS app icon set: the lit case. A dark tile with one
// cone of light falls on a violet→azure case holding code chevrons, above a thin floor.
// Run from the repo root: `swift scripts/make-appicon.swift` (or `make icon`).
//
import AppKit
import SwiftUI

let outDir = "Vitrine/Resources/Assets.xcassets/AppIcon.appiconset"

// Drawn in a 118-unit design space (the size of the mark on the design board), mapped
// onto Apple's macOS icon grid: an 824/1024 tile centred in the canvas.
let design: CGFloat = 118
let mid = design / 2

/// Optical tuning per size: below 64 px the cone and floor blur into noise, so the case and
/// its chevrons grow and the strokes thicken; at 16 px the chevrons are placed per pixel.
struct Optics {
    var detailed = true, pixelChevrons = false
    var caseGrow: CGFloat = 1, glyphGrow: CGFloat = 1, strokeGrow: CGFloat = 1

    init(_ pixels: Int) {
        if pixels <= 16 {
            (detailed, pixelChevrons, caseGrow) = (false, true, 1.45)
        } else if pixels < 64 {
            (detailed, caseGrow, glyphGrow, strokeGrow) = (false, 1.25, 1.3, 1.4)
        }
    }
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func linearGradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray,
        locations: locations)!
}

func continuous(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
}

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let side = CGFloat(pixels)
    let unit = side * 824 / 1024 / design
    let optics = Optics(pixels)

    toDesign(ctx, side: side)

    let tile = continuous(CGRect(x: 0, y: 0, width: design, height: design), 27)

    // Elevation under the tile (shadow offsets are in device space, y-up).
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.028,
        color: color(0x000000, 0.45))
    ctx.addPath(tile)
    ctx.setFillColor(color(0x07080C))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tile)
    ctx.clip()
    // 160° wall gradient: lighter top-left, darker bottom-right.
    ctx.drawLinearGradient(
        linearGradient([color(0x16171E), color(0x07080C)], [0, 1]),
        start: CGPoint(x: 38.8, y: -3.8), end: CGPoint(x: 79.2, y: 121.8), options: [])

    if optics.detailed {
        // The light: a blurred trapezoid of cool white fading out toward the floor.
        let cone = CGMutablePath()
        cone.addLines(between: [
            CGPoint(x: 41, y: -10), CGPoint(x: 77, y: -10),
            CGPoint(x: 134, y: 110), CGPoint(x: -16, y: 110),
        ])
        cone.closeSubpath()
        let coneImage = drawn(pixels) { lc in
            toDesign(lc, side: side)
            lc.addPath(cone)
            lc.clip()
            lc.drawLinearGradient(
                linearGradient([color(0xC8D2FF, 0.4), color(0xC8D2FF, 0)], [0, 0.8]),
                start: CGPoint(x: mid, y: -10), end: CGPoint(x: mid, y: 110), options: [])
        }
        ctx.saveGState()
        ctx.concatenate(ctx.ctm.inverted())
        ctx.draw(
            blur(coneImage, radius: 5 * unit),
            in: CGRect(x: 0, y: 0, width: side, height: side))
        ctx.restoreGState()

        // The floor the case stands on.
        ctx.setFillColor(color(0xFFFFFF, 0.35))
        ctx.fill(CGRect(x: 22, y: 95, width: 74, height: 0.75))
    }

    // Glass edge: a 1-unit highlight along the tile's top.
    ctx.addPath(tile)
    var down = CGAffineTransform(translationX: 0, y: 1)
    ctx.addPath(tile.copy(using: &down)!)
    ctx.setFillColor(color(0xFFFFFF, 0.18))
    ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()

    // The case: the signature gradient, the only colour in the icon.
    let grow = optics.caseGrow
    let caseRect = CGRect(x: mid, y: mid, width: 0, height: 0)
        .insetBy(dx: -37 * grow, dy: -25 * grow)
    let casePath = continuous(caseRect, 8 * grow)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -8 * unit), blur: 18 * unit,
        color: color(0x000000, 0.5))
    ctx.addPath(casePath)
    ctx.setFillColor(color(0x4F46E5))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(casePath)
    ctx.clip()
    ctx.drawLinearGradient(
        linearGradient([color(0x4F46E5), color(0x06B6D4)], [0, 1]),
        start: CGPoint(x: caseRect.minX, y: caseRect.minY),
        end: CGPoint(x: caseRect.maxX, y: caseRect.maxY), options: [])
    ctx.restoreGState()

    if optics.pixelChevrons {
        ctx.saveGState()
        ctx.concatenate(ctx.ctm.inverted())
        ctx.setFillColor(color(0xFFFFFF))
        for (x, y) in [(6, 6), (5, 7), (5, 8), (6, 9), (9, 6), (10, 7), (10, 8), (9, 9)] {
            ctx.fill(CGRect(x: x, y: pixels - 1 - y, width: 1, height: 1))
        }
        ctx.restoreGState()
    } else {
        // Chevrons: a 30-unit glyph on a 24 grid with 2.4 strokes, as drawn on the board.
        let g = 30 * grow * optics.glyphGrow / 24
        let origin = mid - 12 * g
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin + x * g, y: origin + y * g)
        }
        ctx.addLines(between: [point(9, 7), point(4, 12), point(9, 17)])
        ctx.addLines(between: [point(15, 7), point(20, 12), point(15, 17)])
        ctx.setStrokeColor(color(0xFFFFFF))
        ctx.setLineWidth(2.4 * g * optics.strokeGrow)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

/// Maps a pixel context onto design units: y-down, origin at the tile's top-left corner.
func toDesign(_ ctx: CGContext, side: CGFloat) {
    let tileSide = side * 824 / 1024
    ctx.translateBy(x: 0, y: side)
    ctx.scaleBy(x: 1, y: -1)
    ctx.translateBy(x: (side - tileSide) / 2, y: (side - tileSide) / 2)
    ctx.scaleBy(x: tileSide / design, y: tileSide / design)
}

func drawn(_ pixels: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx)
    return ctx.makeImage()!
}

func blur(_ image: CGImage, radius: CGFloat) -> CGImage {
    let input = CIImage(cgImage: image)
    let output = input.clampedToExtent()
        .applyingGaussianBlur(sigma: Double(radius) / 2)
        .cropped(to: input.extent)
    return CIContext().createCGImage(output, from: input.extent)!
}

let files: [(pixels: Int, name: String)] = [
    (16, "icon_16.png"), (32, "icon_32.png"), (64, "icon_64.png"),
    (128, "icon_128.png"), (256, "icon_256.png"), (512, "icon_512.png"), (1024, "icon_1024.png"),
]

try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for file in files {
    let png = render(file.pixels)
    try! png.write(to: URL(fileURLWithPath: "\(outDir)/\(file.name)"))
    print("• \(file.name) (\(file.pixels)px)")
    if file.pixels == 512 {
        try! png.write(to: URL(fileURLWithPath: "site/public/vitrine-icon.png"))
        print("• site/public/vitrine-icon.png")
    }
}

let images: [[String: String]] = [
    ["idiom": "mac", "size": "16x16", "scale": "1x", "filename": "icon_16.png"],
    ["idiom": "mac", "size": "16x16", "scale": "2x", "filename": "icon_32.png"],
    ["idiom": "mac", "size": "32x32", "scale": "1x", "filename": "icon_32.png"],
    ["idiom": "mac", "size": "32x32", "scale": "2x", "filename": "icon_64.png"],
    ["idiom": "mac", "size": "128x128", "scale": "1x", "filename": "icon_128.png"],
    ["idiom": "mac", "size": "128x128", "scale": "2x", "filename": "icon_256.png"],
    ["idiom": "mac", "size": "256x256", "scale": "1x", "filename": "icon_256.png"],
    ["idiom": "mac", "size": "256x256", "scale": "2x", "filename": "icon_512.png"],
    ["idiom": "mac", "size": "512x512", "scale": "1x", "filename": "icon_512.png"],
    ["idiom": "mac", "size": "512x512", "scale": "2x", "filename": "icon_1024.png"],
]
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(
    withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: URL(fileURLWithPath: "\(outDir)/Contents.json"))
print("• Contents.json")
