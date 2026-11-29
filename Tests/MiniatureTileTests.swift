import AppKit
import SwiftUI
import Testing
import VitrineRendering

@testable import Vitrine

@MainActor
@Suite("Miniature tile states")
struct MiniatureTileTests {
    private static let wall = Color(hex: "#07080C")
    private static let fill = Color(hex: "#FF512F")

    private func render(
        selected: Bool = false, hovered: Bool = false, focused: Bool = false,
        scheme: ColorScheme = .dark
    ) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(
            content: MiniatureTileChrome(
                isSelected: selected, isHovered: hovered, isFocused: focused,
                miniature: { Self.fill }
            )
            .background(Self.wall)
            .environment(\.colorScheme, scheme))
        renderer.scale = 2
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    /// The pixels left of the miniature on its center row, from the image edge inward.
    private func leftEdge(_ image: NSBitmapImageRep) throws -> [NSColor] {
        let inset = Int(MiniatureTileMetrics.margin * 2)
        return try (0..<inset).map { x in
            try #require(image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        }
    }

    private func isWhite(_ color: NSColor) -> Bool {
        color.redComponent > 0.9 && color.greenComponent > 0.9 && color.blueComponent > 0.9
    }

    @Test func everyStateKeepsTheSameFootprint() throws {
        let rest = try render()
        for image in [
            try render(selected: true), try render(hovered: true), try render(focused: true),
        ] {
            #expect(image.pixelsWide == rest.pixelsWide)
            #expect(image.pixelsHigh == rest.pixelsHigh)
        }
    }

    @Test func selectionIsAWhiteOutlineInDark() throws {
        #expect(try leftEdge(try render(selected: true)).contains(where: isWhite))
        #expect(try !leftEdge(try render()).contains(where: isWhite))
    }

    /// Rendered with no outer padding, so a halo drawn outside the frame would be clipped.
    @Test func keyboardFocusAddsAHaloInsideTheFrame() throws {
        let wall = try #require(NSColor(Self.wall).usingColorSpace(.sRGB))
        func tinted(_ image: NSBitmapImageRep) throws -> Int {
            try leftEdge(image).prefix(Int(MiniatureTileMetrics.focusWidth * 2)).filter {
                !isWhite($0)
                    && abs($0.redComponent - wall.redComponent)
                        + abs($0.greenComponent - wall.greenComponent)
                        + abs($0.blueComponent - wall.blueComponent) > 0.1
            }.count
        }
        #expect(try tinted(try render(selected: true, focused: true)) > 0)
        #expect(try tinted(try render(selected: true)) == 0)
    }
}
