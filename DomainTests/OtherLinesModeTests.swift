import Foundation
import Testing
import VitrineDomain

@Suite("Other lines mode")
struct OtherLinesModeTests {
    @Test func theOldFocusSwitchMapsToDim() {
        #expect(OtherLinesMode(focusesHighlighted: true) == .dim)
        #expect(OtherLinesMode(focusesHighlighted: false) == .normal)
        #expect(OtherLinesMode.allCases.filter(\.focusesHighlighted) == [.dim, .blur, .grey])
    }

    @Test func aStyleWithoutAModeEncodesAsBefore() throws {
        let style = StyleSnapshot(
            themeID: "nord", otherLines: .normal, background: .gradient(.forest))
        #expect(style.otherLines == nil)
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(style))
        #expect(try #require(object as? [String: Any])["otherLines"] == nil)
    }

    @Test func aChosenModeRoundTripsAndAnUnknownOneDegradesOutsideRecipes() throws {
        let style = StyleSnapshot(
            themeID: "nord", otherLines: .blur, background: .gradient(.forest))
        let data = try JSONEncoder().encode(style)
        #expect(try JSONDecoder().decode(StyleSnapshot.self, from: data).otherLines == .blur)

        let future = try #require(
            String(data: data, encoding: .utf8)?.replacingOccurrences(
                of: "\"blur\"", with: "\"sepia\""))
        let decoded = try JSONDecoder().decode(StyleSnapshot.self, from: Data(future.utf8))
        #expect(decoded.otherLines == nil)
        #expect(decoded.themeID == "nord")
    }

    @Test func aStyleThatLeavesOtherLinesAloneMatchesAnyMode() {
        let preset = StyleSnapshot(themeID: "nord", background: .gradient(.forest))
        var current = preset
        current.otherLines = .grey
        #expect(preset.matches(current))
        #expect(!current.matches(preset))
        var blurred = preset
        blurred.otherLines = .blur
        #expect(!blurred.matches(current))
        #expect(current.matches(current))
    }
}
