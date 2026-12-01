import Foundation
import Testing
import VitrineDomain

@Suite("Style snapshot changes")
struct StyleSnapshotChangesTests {
    private let base = StyleSnapshot(
        themeID: "nord", padding: 40, wrapColumns: 72, background: .gradient(.forest))

    @Test func everyStoredKeyBelongsToOneField() throws {
        let full = StyleSnapshot(
            themeID: "nord", paddingMode: .balanced, adaptiveShadow: true, otherLines: .blur,
            wrapColumns: 80,
            terminalPalette: .raw,
            terminalCursor: .bar, background: .gradient(.forest))
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(full))
        let keys = Set(try #require(object as? [String: Any]).keys)
        // A key added to the snapshot fails here until a field reads it.
        let fieldKeys: [StyleSnapshot.Field: Set<String>] = [
            .theme: ["themeID"], .font: ["fontName", "fontSize"], .ligatures: ["fontLigatures"],
            .padding: ["padding", "paddingMode"], .corners: ["cornerRadius"],
            .windowChrome: ["showChrome"],
            .shadow: ["showShadow", "shadowRadius", "adaptiveShadow"],
            .lineNumbers: ["showLineNumbers"], .otherLines: ["otherLines"],
            .wrap: ["wrapColumns"],
            .terminalPalette: ["terminalPalette"], .terminalCursor: ["terminalCursor"],
            .background: ["background"],
        ]
        #expect(Set(fieldKeys.keys) == Set(StyleSnapshot.Field.allCases))
        #expect(keys == fieldKeys.values.reduce(into: Set()) { $0.formUnion($1) })
    }

    @Test func listsOnlyWhatDiffersWithBothValuesInFieldOrder() {
        #expect(base.changes(from: base).isEmpty)

        var edited = base
        edited.background = .gradient(.aurora)
        edited.padding = 32
        edited.paddingMode = .balanced
        edited.themeID = "dracula"
        #expect(
            edited.changes(from: base) == [
                .init(field: .theme, old: .theme(id: "nord"), new: .theme(id: "dracula")),
                .init(
                    field: .padding, old: .padding(40, balanced: false),
                    new: .padding(32, balanced: true)),
                .init(
                    field: .background, old: .background(.gradient(.forest)),
                    new: .background(.gradient(.aurora))),
            ])
        #expect(base.changes(from: edited).map(\.field) == [.theme, .padding, .background])
    }

    @Test func groupedKeysCountAsOneField() {
        var edited = base
        edited.fontName = "Fira Code"
        edited.fontSize += 2
        edited.showShadow = false
        #expect(edited.changes(from: base).map(\.field) == [.font, .shadow])
        #expect(edited.changes(from: base).last?.new == .shadow(.off, depth: 0))
    }

    @Test func adaptiveShadowIsAShadowChange() {
        var edited = base
        edited.adaptiveShadow = true
        #expect(
            edited.changes(from: base)
                == [
                    .init(
                        field: .shadow, old: .shadow(.soft, depth: base.shadowRadius),
                        new: .shadow(.adaptive, depth: base.shadowRadius))
                ])
        // A hidden shadow's tint is as inert as its depth.
        edited.showShadow = false
        var hidden = base
        hidden.showShadow = false
        #expect(edited.changes(from: hidden).isEmpty)
    }

    @Test func otherLinesReadNormalWhenTheStyleLeavesThemAlone() {
        var edited = base
        edited.otherLines = .grey
        #expect(
            edited.changes(from: base)
                == [.init(field: .otherLines, old: .otherLines(.normal), new: .otherLines(.grey))])
    }

    @Test func aHiddenShadowDepthIsNotAChange() {
        var hidden = base
        hidden.showShadow = false
        var deeper = hidden
        deeper.shadowRadius += 10
        #expect(deeper.changes(from: hidden).isEmpty)
    }

    @Test func terminalDefaultsReadAsValues() {
        var edited = base
        edited.terminalCursor = .block
        #expect(
            edited.changes(from: base) == [
                .init(
                    field: .terminalCursor, old: .terminalCursor(.hidden),
                    new: .terminalCursor(.block))
            ])
    }
}
