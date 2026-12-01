import Foundation
import Testing
import VitrineDomain

@Suite("External theme importer (Ghostty, iTerm2, VS Code)")
struct ExternalThemeImporterTests {
    @Test func parsesGhosttyThemeWithBarePrefixedAndQuotedHexColors() throws {
        let text = """
            \u{FEFF}# Catppuccin Mocha sample
            background = "1e1e2e"
            foreground = '#cdd6f4'
            palette = 0=#45475a
            palette = 1=#f38ba8
            palette = 2=#a6e3a1
            palette = 3=#f9e2af
            palette = 4=#89b4fa
            palette = 5=#cba6f7
            palette = 6=#94e2d5
            palette = 8=#585b70
            selection-background = #585b70
            """
        let theme = try #require(
            ExternalThemeImporter.parse(Data(text.utf8), suggestedName: "Catppuccin Mocha"))
        #expect(theme.displayName == "Catppuccin Mocha")
        #expect(theme.appearance == .dark)
        let palette = try #require(theme.palette)
        #expect(palette.background.hexString == "#1E1E2E")
        #expect(palette.foreground.hexString == "#CDD6F4")
        #expect(palette.keyword.hexString == "#CBA6F7")
        #expect(palette.string.hexString == "#A6E3A1")
        #expect(palette.comment.hexString == "#585B70")
        #expect(palette.function.hexString == "#89B4FA")
    }

    @Test func rejectsMalformedGhosttyLinesAndBadPaletteIndices() {
        #expect(
            ExternalThemeImporter.parseGhostty("background = nothex\nforeground = #fff", name: "x")
                == nil)
        #expect(
            ExternalThemeImporter.parseGhostty(
                "background = #000\nforeground = #fff\npalette = 999=#fff", name: "x") == nil)
        #expect(
            ExternalThemeImporter.parseGhostty("background = #000\nno equals here", name: "x")
                == nil)
        #expect(ExternalThemeImporter.parseGhostty("background = #000", name: "x") == nil)
    }

    @Test func parsesITermColorsPropertyListAndRejectsBooleans() throws {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Background Color</key>
                <dict>
                    <key>Red Component</key><real>1.0</real>
                    <key>Green Component</key><real>1.0</real>
                    <key>Blue Component</key><real>1.0</real>
                </dict>
                <key>Foreground Color</key>
                <dict>
                    <key>Red Component</key><real>0.1</real>
                    <key>Green Component</key><real>0.1</real>
                    <key>Blue Component</key><real>0.1</real>
                </dict>
                <key>Ansi 2 Color</key>
                <dict>
                    <key>Red Component</key><real>0.0</real>
                    <key>Green Component</key><real>0.5</real>
                    <key>Blue Component</key><real>0.0</real>
                </dict>
            </dict>
            </plist>
            """
        let theme = try #require(
            ExternalThemeImporter.parse(Data(plist.utf8), suggestedName: "Daylight"))
        #expect(theme.displayName == "Daylight")
        #expect(theme.appearance == .light)
        let palette = try #require(theme.palette)
        #expect(palette.background.hexString == "#FFFFFF")
        #expect(palette.string.hexString == "#008000")

        // CFBoolean values inside an iTerm plist must be rejected rather than coerced to 1.0/0.0.
        let boolPlist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict>
                <key>Background Color</key><dict>
                    <key>Red Component</key><true/>
                    <key>Green Component</key><false/>
                    <key>Blue Component</key><real>0.0</real>
                </dict>
                <key>Foreground Color</key><dict>
                    <key>Red Component</key><real>1.0</real>
                    <key>Green Component</key><real>1.0</real>
                    <key>Blue Component</key><real>1.0</real>
                </dict>
            </dict></plist>
            """
        #expect(ExternalThemeImporter.parseITermColors(Data(boolPlist.utf8), name: "Bad") == nil)
    }

    @Test func parsesVSCodeJSONCWithCRLFBlockCommentsBOMAndDeterministicPrefixOrder() throws {
        let jsonc =
            "\u{FEFF}{\r\n"
            + "  // VS Code color theme\r\n"
            + "  /* block comment */\r\n"
            + "  \"name\": \"Midnight \\\"Synth\\\"\",\r\n"
            + "  \"colors\": {\r\n"
            + "    \"editor.background\": \"#101420\",\r\n"
            + "    \"foreground\": \"#E5ECFF\",\r\n"
            + "  },\r\n"
            + "  \"tokenColors\": [\r\n"
            + "    {\r\n"
            + "      \"scope\": [\"keyword.control\", \"storage.type\"],\r\n"
            + "      \"settings\": { \"foreground\": \"#FF79C6\" },\r\n"
            + "    },\r\n"
            + "    {\r\n"
            + "      \"scope\": \"keyword.operator\",\r\n"
            + "      \"settings\": { \"foreground\": \"#111111\" },\r\n"
            + "    },\r\n"
            + "    {\r\n"
            + "      \"scope\": \"string.quoted.double, string\",\r\n"
            + "      \"settings\": { \"foreground\": \"#50FA7B\" },\r\n"
            + "    },\r\n"
            + "    {\r\n"
            + "      \"scope\": \"comment\",\r\n"
            + "      \"settings\": { \"foreground\": \"#6272A4\" },\r\n"
            + "    },\r\n"
            + "  ],\r\n"
            + "}\r\n"
        let theme = try #require(
            ExternalThemeImporter.parse(Data(jsonc.utf8), suggestedName: "fallback"))
        #expect(theme.displayName == "Midnight \"Synth\"")
        let palette = try #require(theme.palette)
        #expect(palette.background.hexString == "#101420")
        #expect(palette.foreground.hexString == "#E5ECFF")
        // First declared `keyword.*` rule wins deterministically over `keyword.operator`.
        #expect(palette.keyword.hexString == "#FF79C6")
        #expect(palette.string.hexString == "#50FA7B")
        #expect(palette.comment.hexString == "#6272A4")
    }

    @Test func rejectsUnrelatedOversizedAndNativeVitrineInputs() {
        #expect(ExternalThemeImporter.parse(Data(), suggestedName: "empty") == nil)
        #expect(ExternalThemeImporter.parse(Data("hello world".utf8), suggestedName: "x") == nil)
        let native = #"{"format":"vitrine.custom-themes","schemaVersion":99,"themes":[]}"#
        #expect(ExternalThemeImporter.parse(Data(native.utf8), suggestedName: "x") == nil)
        let oversized = Data(repeating: 0x20, count: ExternalThemeImporter.maximumByteCount + 1)
        #expect(ExternalThemeImporter.parse(oversized, suggestedName: "huge") == nil)
    }
}
