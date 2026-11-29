import Foundation
import ImageIO
import Testing

@Suite("App icon assets")
struct AppIconAssetTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let iconSet = root.appending(
        path: "Vitrine/Resources/Assets.xcassets/AppIcon.appiconset")

    @Test func everyIconSlotHasAnImageOfItsPixelSize() throws {
        let data = try Data(contentsOf: Self.iconSet.appending(path: "Contents.json"))
        let contents = try JSONDecoder().decode(Contents.self, from: data)
        #expect(contents.images.count == 10)
        for slot in contents.images {
            let points = try #require(Int(slot.size.split(separator: "x").first ?? ""))
            let scale = try #require(Int(slot.scale.dropLast()))
            let url = Self.iconSet.appending(path: slot.filename)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == points * scale, "\(slot.filename)")
            #expect(image.height == points * scale, "\(slot.filename)")
        }
    }

    @Test func theWebsiteShowsTheShippedIcon() throws {
        let site = try Data(contentsOf: Self.root.appending(path: "site/public/vitrine-icon.png"))
        let app = try Data(contentsOf: Self.iconSet.appending(path: "icon_512.png"))
        #expect(site == app)
    }

    private struct Contents: Decodable {
        struct Slot: Decodable {
            let filename: String
            let size: String
            let scale: String
        }
        let images: [Slot]
    }
}
