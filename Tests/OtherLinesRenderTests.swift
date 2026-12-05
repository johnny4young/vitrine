import AppKit
import CoreGraphics
import SwiftUI
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

/// Each other-lines mode tones down the rows outside the highlight in its own way, and none
/// of them touches a capture with nothing highlighted.
@MainActor
@Suite("Other lines rendering")
struct OtherLinesRenderTests {
    private func config(
        _ mode: OtherLinesMode, highlighted: [ClosedRange<Int>] = [1...1]
    )
        -> SnapshotConfig
    {
        var config = SnapshotConfig(
            code: "let answer = 42\nlet name = \"vitrine\"\nfunc greet() { print(name) }",
            language: .swift)
        config.background = .transparent
        config.showShadow = false
        config.showLineNumbers = true
        config.highlightedLineRanges = highlighted
        config.otherLines = mode
        return config
    }

    private func pixels(_ config: SnapshotConfig) throws -> (data: [UInt8], width: Int) {
        let image = try #require(ExportManager.renderCGImage(config, scale: 1))
        return (try #require(GoldenComparator.rgba8Bytes(image)), image.width)
    }

    /// Summed channel spread: how much syntax color the image holds.
    private func saturation(_ config: SnapshotConfig) throws -> Int {
        let data = try pixels(config).data
        return stride(from: 0, to: data.count, by: 4).reduce(0) { total, index in
            let rgb = data[index..<index + 3]
            return total + Int(rgb.max()!) - Int(rgb.min()!)
        }
    }

    /// Summed luminance steps between horizontal neighbours: high for sharp text.
    private func edgeEnergy(_ config: SnapshotConfig) throws -> Double {
        let (data, width) = try pixels(config)
        func luma(_ index: Int) -> Double {
            0.2126 * Double(data[index]) + 0.7152 * Double(data[index + 1])
                + 0.0722 * Double(data[index + 2])
        }
        var total = 0.0
        for index in stride(from: 4, to: data.count, by: 4) where (index / 4) % width != 0 {
            total += abs(luma(index) - luma(index - 4))
        }
        return total
    }

    @Test func everyModeDrawsTheOtherLinesDifferently() throws {
        let renders = try OtherLinesMode.allCases.map { try pixels(config($0)).data }
        #expect(Set(renders).count == OtherLinesMode.allCases.count)
    }

    @Test func greyTakesTheSyntaxColorsAway() throws {
        #expect(try saturation(config(.grey)) < saturation(config(.normal)))
    }

    @Test func blurSoftensTheGlyphEdges() throws {
        #expect(try edgeEnergy(config(.blur)) < edgeEnergy(config(.normal)))
    }

    @Test func aHighlightCroppedOutOfATerminalLeavesTheOtherLinesAlone() {
        var config = SnapshotConfig(code: "a\nb\nc", language: .terminal)
        config.highlightedLineRanges = [1...1]
        config.otherLines = .blur
        #expect(config.effectiveOtherLines == .blur)
        config.terminalCrop = TerminalCrop(rows: 2...3, columns: nil)
        #expect(config.effectiveOtherLines == .normal)
    }

    @Test(arguments: [OtherLinesMode.dim, .blur, .grey])
    func nothingHighlightedLeavesEveryLineAsItIs(mode: OtherLinesMode) throws {
        let plain = try pixels(config(.normal, highlighted: [])).data
        #expect(try pixels(config(mode, highlighted: [])).data == plain)
    }
}

/// Each cover hides a redacted row its own way, and none draws the row's text.
@MainActor
@Suite("Redaction cover rendering")
struct RedactionCoverRenderTests {
    private func pixels(_ cover: RedactionCover?) throws -> [UInt8] {
        var config = SnapshotConfig(
            code: "let answer = 42\nlet token = \"value\"", language: .swift)
        config.background = .gradient(.sunset)
        config.showShadow = false
        if let cover {
            config.redactedLineRanges = [2...2]
            config.redactionCover = cover
        }
        let image = try #require(ExportManager.renderCGImage(config, scale: 1))
        return try #require(GoldenComparator.rgba8Bytes(image))
    }

    @Test func everyCoverDrawsTheRowDifferently() throws {
        let plain = try pixels(nil)
        let covers = try RedactionCover.allCases.map(pixels)
        #expect(covers[0] != covers[1] && covers[1] != covers[2] && covers[0] != covers[2])
        #expect(covers.allSatisfy { $0 != plain })
    }
}
