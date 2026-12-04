import AppKit
import CoreGraphics
import SwiftUI
import Testing
import VitrineDomain

@testable import Vitrine
@testable import VitrineRendering

/// The magnifier: it enlarges only what the export already shows, blur boxes hide whatever
/// ends up under them, and no source can draw more than the capped number of lenses.
@MainActor
@Suite("Annotation magnifier")
struct AnnotationMagnifierTests {
    private let size = CGSize(width: 480, height: 300)

    private func image(_ config: SnapshotConfig) throws -> CGImage {
        let renderer = ImageRenderer(content: SnapshotCanvas(config: config, fixedSize: size))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(size)
        return ExportManager.normalized(try #require(renderer.cgImage), to: .sRGB)
    }

    private func png(_ config: SnapshotConfig) throws -> Data {
        try #require(ExportManager.pngData(from: image(config)))
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(
            CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return pixels
    }

    /// Mean luminance over `region`, in top-left canvas coordinates.
    private func luminance(_ image: CGImage, in region: CGRect) throws -> Double {
        let data = try pixels(image)
        var total = 0.0
        var count = 0.0
        for y in Int(region.minY)..<Int(region.maxY) {
            for x in Int(region.minX)..<Int(region.maxX) {
                let index = (y * image.width + x) * 4
                total += 0.2126 * Double(data[index]) + 0.7152 * Double(data[index + 1])
                total += 0.0722 * Double(data[index + 2])
                count += 1
            }
        }
        return total / count
    }

    /// Summed luminance steps between neighbours: high for sharp text, low once blurred.
    private func edgeEnergy(_ image: CGImage, in region: CGRect) throws -> Double {
        let data = try pixels(image)
        func luma(_ x: Int, _ y: Int) -> Double {
            let index = (y * image.width + x) * 4
            return 0.2126 * Double(data[index]) + 0.7152 * Double(data[index + 1]) + 0.0722
                * Double(data[index + 2])
        }
        var total = 0.0
        for y in Int(region.minY)..<Int(region.maxY) {
            for x in Int(region.minX)..<Int(region.maxX) {
                total += abs(luma(x + 1, y) - luma(x, y)) + abs(luma(x, y + 1) - luma(x, y))
            }
        }
        return total
    }

    private var code: String {
        (1...10).map { "let secret\($0) = \"AKIA\($0)Q7XW2MZK9PLR4TV8\"" }.joined(separator: "\n")
    }

    private func lens(
        _ start: CGPoint = CGPoint(x: 0.3, y: 0.3), _ end: CGPoint = CGPoint(x: 0.7, y: 0.7)
    ) -> Annotation {
        var lens = Annotation(kind: .rectangle, start: start, end: end)
        lens.variant = .magnifier
        return lens
    }

    private func config(_ annotations: [Annotation]) -> SnapshotConfig {
        var config = SnapshotConfig()
        config.code = code
        config.language = .plaintext
        config.annotations = annotations
        return config
    }

    /// The largest channel difference between two renders inside `region`.
    private func maxDifference(_ a: CGImage, _ b: CGImage, in region: CGRect) throws -> Int {
        let first = try pixels(a)
        let second = try pixels(b)
        var largest = 0
        for y in Int(region.minY)..<Int(region.maxY) {
            for x in Int(region.minX)..<Int(region.maxX) {
                let index = (y * a.width + x) * 4
                for channel in 0..<3 {
                    largest = max(
                        largest, abs(Int(first[index + channel]) - Int(second[index + channel])))
                }
            }
        }
        return largest
    }

    private func region(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> CGRect {
        CGRect(
            x: x0 * size.width, y: y0 * size.height, width: (x1 - x0) * size.width,
            height: (y1 - y0) * size.height)
    }

    /// The same capture with a different secret on the lines around the canvas centre.
    private func withOtherSecrets(_ config: SnapshotConfig) -> SnapshotConfig {
        var other = config
        other.code = code.split(separator: "\n").enumerated().map { index, line in
            (2...7).contains(index)
                ? line.replacingOccurrences(of: "Q7XW2MZK9PLR4TV8", with: "ZB3HN8YC0RJSU5EG")
                : String(line)
        }.joined(separator: "\n")
        return other
    }

    // MARK: - Redaction

    @Test func aMagnifierNeverSharpensABlurBox() throws {
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.02, y: 0.02), end: CGPoint(x: 0.98, y: 0.98))
        let centre = CGRect(x: size.width / 2 - 30, y: size.height / 2 - 20, width: 60, height: 40)
        let sharp = try edgeEnergy(image(config([lens()])), in: centre)
        let blurOnly = try edgeEnergy(image(config([blur])), in: centre)
        let both = try edgeEnergy(image(config([blur, lens()])), in: centre)
        #expect(sharp > both * 3, "the lens must show the text when unblurred")
        #expect(both <= blurOnly * 1.05, "the lens must not sharpen the blur")
    }

    /// A blur box over the edge of a lens hides the enlarged text there, even though that
    /// text comes from a spot of the content the box does not cover.
    @Test func aBlurBoxOverPartOfALensBlursTheEnlargedContent() throws {
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.56, y: 0.35), end: CGPoint(x: 0.7, y: 0.65))
        let region = CGRect(x: 0.58 * size.width, y: 0.4 * size.height, width: 40, height: 60)
        let sharp = try edgeEnergy(image(config([lens()])), in: region)
        let covered = try edgeEnergy(image(config([lens(), blur])), in: region)
        #expect(sharp > covered * 3, "the enlarged text under the box must be blurred")
    }

    /// A small blur box at the lens centre: the lens shows its enlarged copy around the box,
    /// where the box itself does not reach. Two different secrets must look the same there.
    @Test func theEnlargedCopyOfABlurBoxHidesItsContent() throws {
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.45, y: 0.45), end: CGPoint(x: 0.55, y: 0.55))
        // Inside the lens and outside the box: the enlarged copy of the box's own content.
        let copy = region(0.56, 0.47, 0.6, 0.53)
        let sharp = try maxDifference(
            image(config([lens()])), image(withOtherSecrets(config([lens()]))), in: copy)
        let covered = try maxDifference(
            image(config([lens(), blur])), image(withOtherSecrets(config([lens(), blur]))),
            in: copy)
        #expect(sharp > 100, "the region must show the secret without the box")
        // The blur filter rounds to within one level; no glyph detail survives.
        #expect(covered <= 2, "the enlarged blur must not differ with the secret")
    }

    /// Two overlapping lenses with a blur box over their overlap: whichever lens wins the
    /// overlap, the box blurs what ends up there.
    @Test func aBlurBoxOverOverlappingLensesBlursTheOverlap() throws {
        let left = lens(CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.55, y: 0.7))
        let right = lens(CGPoint(x: 0.45, y: 0.3), CGPoint(x: 0.8, y: 0.7))
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.45, y: 0.3), end: CGPoint(x: 0.55, y: 0.7))
        let overlap = region(0.47, 0.42, 0.53, 0.58)
        let sharp = try edgeEnergy(image(config([left, right])), in: overlap)
        let covered = try edgeEnergy(image(config([left, right, blur])), in: overlap)
        #expect(sharp > covered * 5, "the overlap must be blurred")
        #expect(
            try png(config([left, right])) != png(config([right])), "both lenses must draw")
    }

    @Test func aMagnifierShowsRedactedLinesAsRedacted() throws {
        var base = config([lens()])
        var other = base
        other.code = code.replacingOccurrences(
            of: "AKIA5Q7XW2MZK9PLR4TV8", with: "AKIA5ZZZZZZZZZZZZZZZZ")
        #expect(try png(base) == png(base), "renders of one input match")
        #expect(try png(base) != png(other), "the lens must cover the changed line")

        base.redactedLineRanges = [5...5]
        other.redactedLineRanges = [5...5]
        let inside = region(0.37, 0.37, 0.63, 0.63)
        // Warm up both renders before comparing full-frame PNG bytes so Metal/CoreText
        // initialization does not introduce a 1-LSB first-frame difference outside the lens.
        _ = try image(base)
        _ = try image(other)
        #expect(try maxDifference(image(base), image(other), in: inside) == 0)
        #expect(try png(base) == png(other), "a magnified redacted line must not reveal its text")
    }

    /// A mark inside a lens is enlarged with the content, so a mark covering a secret keeps
    /// covering its enlarged copy.
    @Test func marksInsideALensAreEnlargedToo() throws {
        let badge = Annotation(
            kind: .counter, start: CGPoint(x: 0.42, y: 0.5), end: CGPoint(x: 0.42, y: 0.5),
            number: 1)
        // The badge sits 0.08 left of the lens centre, so its enlarged copy is at 0.34.
        let copy = CGRect(x: 0.34 * size.width - 4, y: 0.5 * size.height - 4, width: 8, height: 8)
        let without = try luminance(image(config([lens()])), in: copy)
        let with = try luminance(image(config([lens(), badge])), in: copy)
        #expect(abs(with - without) > 20)
    }

    @Test func aLensInTheDimmedPartOfASpotlightIsDimmedToo() throws {
        let spotlight = Annotation(
            kind: .spotlight, start: CGPoint(x: 0.75, y: 0.05), end: CGPoint(x: 0.95, y: 0.25))
        let centre = CGRect(x: size.width / 2 - 20, y: size.height / 2 - 10, width: 40, height: 20)
        let lit = try luminance(image(config([lens()])), in: centre)
        let dimmed = try luminance(image(config([lens(), spotlight])), in: centre)
        #expect(dimmed < lit * 0.7)
    }

    // MARK: - Lens apart

    private let white = RGBAColor(red: 1, green: 1, blue: 1, opacity: 1)

    /// A box over the canvas centre with its lens to the right: lens spans x 0.55–0.95.
    private func apart(_ center: CGPoint = CGPoint(x: 0.75, y: 0.5)) -> Annotation {
        var mark = lens(CGPoint(x: 0.3, y: 0.4), CGPoint(x: 0.5, y: 0.6))
        mark.lens = center
        mark.color = white
        return mark
    }

    @Test func aMagnifierSavedByAnEarlierBuildStillEnlargesInPlace() throws {
        let json = #"""
            {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"rectangle",
             "start":[0.3,0.3],"end":[0.7,0.7],"variant":"magnifier"}
            """#
        let mark = try JSONDecoder().decode(Annotation.self, from: Data(json.utf8))
        #expect(mark.isMagnifier && mark.lens == nil)
        #expect(mark.lensRect(in: size) == mark.rect(in: size))
        let object = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(mark)) as? [String: Any])
        #expect(object["lens"] == nil, "an in-place lens keeps its exact encoding")
        #expect(AnnotationMarkBounds.magnifierGuides(mark, in: size) == nil)
        #expect(
            AnnotationInteractionGeometry(annotation: mark, canvasSize: size).lensRect == nil,
            "an in-place lens moves with its box, so it has no handle of its own")
        #expect(
            AnnotationInteractionGeometry(annotation: apart(), canvasSize: size).lensRect
                == apart().lensRect(in: size))
    }

    @Test func aLensPlacedApartRoundTripsAndChangesTheFingerprint() throws {
        let mark = apart()
        let decoded = try JSONDecoder().decode(Annotation.self, from: JSONEncoder().encode(mark))
        #expect(decoded == mark)
        var inPlace = mark
        inPlace.lens = nil
        #expect(mark.fingerprint != inPlace.fingerprint)

        // Only a magnifier carries a lens, and one from a crafted file stays on the canvas.
        let json = #"""
            {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"rectangle",
             "start":[0.3,0.3],"end":[0.4,0.4],"lens":[0.5,0.5]}
            """#
        #expect(try JSONDecoder().decode(Annotation.self, from: Data(json.utf8)).lens == nil)
        let outside = json.replacingOccurrences(
            of: #""lens":[0.5,0.5]"#, with: #""variant":"magnifier","lens":[4,-2]"#)
        #expect(
            try JSONDecoder().decode(Annotation.self, from: Data(outside.utf8)).lens
                == CGPoint(x: 1, y: 0))
    }

    @Test func turningABoxIntoAMagnifierPlacesTheLensBesideIt() {
        var box = Annotation(
            kind: .rectangle, start: CGPoint(x: 0.2, y: 0.4), end: CGPoint(x: 0.3, y: 0.5))
        box.isMagnifier = true
        #expect(box.lens.map { abs($0.x - 0.43) < 1e-9 && abs($0.y - 0.45) < 1e-9 } == true)

        var atTheRightEdge = Annotation(
            kind: .rectangle, start: CGPoint(x: 0.8, y: 0.4), end: CGPoint(x: 0.9, y: 0.5))
        atTheRightEdge.isMagnifier = true
        #expect(atTheRightEdge.lens.map { $0.x < 0.8 } == true, "no room on the right")

        var huge = Annotation(
            kind: .rectangle, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.8, y: 0.8))
        huge.isMagnifier = true
        #expect(huge.isMagnifier && huge.lens == nil, "no room anywhere: enlarge in place")

        box.isMagnifier = false
        #expect(box.variant == .standard && box.lens == nil)
        var arrow = Annotation(kind: .arrow, start: .zero, end: CGPoint(x: 1, y: 1))
        arrow.isMagnifier = true
        #expect(!arrow.isMagnifier && arrow.lens == nil)
    }

    @Test func theLensIsTheBoxEnlargedAndStaysOnTheCanvas() throws {
        let rect = try #require(apart().lensRect(in: size))
        #expect(abs(rect.width - 0.4 * size.width) < 1e-9)
        #expect(abs(rect.height - 0.4 * size.height) < 1e-9)
        #expect(abs(rect.midX - 0.75 * size.width) < 1e-9)

        let pushed = try #require(apart(CGPoint(x: 1, y: 0)).lensRect(in: size))
        #expect(abs(pushed.maxX - size.width) < 1e-9 && abs(pushed.minY) < 1e-9)
    }

    @Test func aDuplicateCarriesItsLensAlong() throws {
        let mark = apart()
        let copy = mark.duplicated(in: size, counterNumber: 0)
        let lens = try #require(copy.lens)
        #expect(abs(lens.x - (0.75 + 16 / size.width)) < 1e-9)
        #expect(abs(lens.y - (0.5 + 16 / size.height)) < 1e-9)
    }

    @Test func magnifiersPastTheCapLoseTheirLens() {
        let capped = (0..<(Annotation.maxMagnifiers + 1)).map { _ in apart() }.cappingMagnifiers()
        #expect(capped.last?.lens == nil && capped.last?.isMagnifier == false)
        #expect(capped.first?.lens != nil)
    }

    /// The lens shows the box's content: a blur box over the box blurs the lens too, while
    /// the code the lens covers is sharp without it.
    @Test func aLensApartShowsTheBoxAndKeepsItsBlur() throws {
        let blur = Annotation(
            kind: .blur, start: CGPoint(x: 0.29, y: 0.39), end: CGPoint(x: 0.51, y: 0.61))
        let inside = region(0.66, 0.42, 0.84, 0.58)
        let sharp = try edgeEnergy(image(config([apart()])), in: inside)
        let covered = try edgeEnergy(image(config([apart(), blur])), in: inside)
        #expect(sharp > covered * 3, "the enlarged box must be blurred in the lens")

        let secret = try maxDifference(
            image(config([apart(), blur])), image(withOtherSecrets(config([apart(), blur]))),
            in: inside)
        #expect(secret <= 2, "the lens must not reveal the blurred secret")
    }

    @Test func aLeaderJoinsTheBoxToItsLens() throws {
        // Between the box's right edge (0.5) and the lens ring (0.55), on the centre line.
        let gap = CGRect(x: 0.525 * size.width - 1, y: 0.5 * size.height - 1, width: 2, height: 2)
        var inPlace = apart()
        inPlace.lens = nil
        let without = try luminance(image(config([inPlace])), in: gap)
        let with = try luminance(image(config([apart()])), in: gap)
        #expect(with > without + 60)

        let guides = try #require(AnnotationMarkBounds.magnifierGuides(apart(), in: size))
        #expect(guides.boundingRect.contains(apart().rect(in: size)))
        var sketched = apart()
        sketched.stroke = .handDrawn
        let wobbly = try #require(AnnotationMarkBounds.magnifierGuides(sketched, in: size))
        #expect(wobbly.description != guides.description, "hand-drawn guides match the ring")
        let drawn = AnnotationMarkBounds.drawn(apart(), in: size)
        #expect(drawn.contains(try #require(apart().lensRect(in: size))))
    }

    /// Over a transparent canvas the lens stays clear: its shadow falls only outside it.
    @Test func aLensOverTransparentPaddingStaysTransparent() throws {
        var mark = lens(CGPoint(x: 0, y: 0), CGPoint(x: 0.05, y: 0.05))
        mark.lens = CGPoint(x: 0.95, y: 0.95)
        var transparent = config([mark])
        transparent.background = .transparent
        let rendered = try image(transparent)
        let data = try pixels(rendered)
        let centre = (Int(0.95 * size.height) * rendered.width + Int(0.95 * size.width)) * 4
        #expect(data[centre + 3] < 8, "the lens must not paint an opaque disc")
    }

    @Test func aLensOverlappingItsBoxDrawsNoLeader() {
        let box = CGRect(x: 100, y: 100, width: 40, height: 40)
        #expect(MagnifierMetrics.leader(from: box, to: box.insetBy(dx: -20, dy: -20)) == nil)
        let leader = MagnifierMetrics.leader(
            from: box, to: CGRect(x: 200, y: 80, width: 80, height: 80))
        #expect(leader?.start == CGPoint(x: 140, y: 120))
        #expect(leader?.end == CGPoint(x: 200, y: 120))
    }

    // MARK: - Cap

    private func lenses(_ count: Int) -> [Annotation] { (0..<count).map { _ in lens() } }

    @Test func magnifiersPastTheCapBecomePlainBoxes() {
        let marks = [Annotation(kind: .arrow, start: .zero, end: .zero)] + lenses(6)
        let capped = marks.cappingMagnifiers()
        #expect(capped.count(where: \.isMagnifier) == Annotation.maxMagnifiers)
        #expect(capped.map(\.id) == marks.map(\.id))
        #expect(capped.suffix(2).allSatisfy { $0.kind == .rectangle && $0.variant == .standard })
    }

    @Test func aShareLinkCarriesAtMostTheCappedMagnifiers() throws {
        var snapshot = SharedSnapshot(capturing: SnapshotConfig())
        snapshot.annotations = lenses(9)
        let decoded = try SnapshotShareLink.snapshot(from: SnapshotShareLink.url(for: snapshot))
        #expect(decoded.annotations.count == 9)
        #expect(decoded.annotations.count(where: \.isMagnifier) == Annotation.maxMagnifiers)
        let captured = SharedSnapshot(capturing: config(lenses(9)))
        #expect(captured.annotations.count(where: \.isMagnifier) == Annotation.maxMagnifiers)
    }

    @Test func aRestoredWindowAndStyleAreCapped() throws {
        let archived = try JSONEncoder().encode(EditorWindowState(config: config(lenses(7))))
        let window = try #require(EditorWindowState.decoded(from: archived))
        #expect(window.annotations.count(where: \.isMagnifier) == Annotation.maxMagnifiers)

        let defaults = testDefaults()
        SettingsCodec.persistStyle(config(lenses(7)), to: defaults)
        let style = SettingsCodec.readConfig(from: defaults).annotations
        #expect(style.count == 7)
        #expect(style.count(where: \.isMagnifier) == Annotation.maxMagnifiers)
    }

    /// Lenses past the cap draw exactly like plain boxes: no lens and no ring.
    @Test func theCanvasDrawsLensesPastTheCapAsBoxes() throws {
        // One extra lens sits inside the first, so it is also drawn enlarged as a box.
        var inner = lens(CGPoint(x: 0.4, y: 0.4), CGPoint(x: 0.5, y: 0.5))
        inner.color = RGBAColor(red: 0, green: 0.8, blue: 0.2, opacity: 1)
        let extra = lenses(3).map {
            var lens = $0
            lens.start = CGPoint(x: 0.6, y: 0.6)
            lens.end = CGPoint(x: 0.95, y: 0.95)
            return lens
        }
        let uncapped = config(lenses(Annotation.maxMagnifiers) + extra + [inner])
        var boxes = uncapped
        for index in Annotation.maxMagnifiers..<boxes.annotations.count {
            boxes.annotations[index].variant = .standard
        }
        #expect(try png(uncapped) == png(boxes))
    }

    private func pinnedComment(at point: CGPoint) -> Annotation {
        Annotation(
            kind: .text, start: point, end: point, text: "Pinned",
            lineAnchor: DiffLineAnchor(row: 1, side: .new))
    }

    @Test func lensesPastTheCapStayBoxesBesideAPinnedComment() throws {
        let comment = pinnedComment(at: CGPoint(x: 0.1, y: 0.1))
        let uncapped = config([comment] + lenses(Annotation.maxMagnifiers + 2))
        var boxes = uncapped
        for index in (Annotation.maxMagnifiers + 1)..<boxes.annotations.count {
            boxes.annotations[index].variant = .standard
        }
        #expect(try png(uncapped) == png(boxes))
    }

    /// A pinned comment's own point is stale, so a lens must not enlarge it there.
    @Test func aLensLeavesPinnedCommentsToTheirLine() throws {
        let comment = pinnedComment(at: CGPoint(x: 0.42, y: 0.5))
        #expect(try png(config([lens(), comment])) == png(config([lens()])))
    }
}
