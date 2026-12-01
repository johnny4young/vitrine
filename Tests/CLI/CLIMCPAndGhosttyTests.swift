import Foundation
import Testing
import VitrineDomain

@testable import VitrineCLICore

@MainActor
@Suite("CLI · MCP server & Ghostty shell-init")
struct CLIMCPAndGhosttyTests {
    @Test func ghosttyShellInitProducesNativeVTBindings() {
        #expect(ShellInit.invocation(for: ["ghostty"]) == .ghostty)
        #expect(
            ShellInit.invocation(for: ["ghostty", "--with-vlast"])
                == .extraArguments(["--with-vlast"]))
        let snippet = ShellInit.ghosttySnippet
        #expect(snippet.contains("write_screen_file:copy,vt"))
        #expect(snippet.contains("write_selection_file:copy,vt"))
        #expect(snippet.contains("vitrine terminal-capture"))
    }

    @Test func optInVlastAddsHelperWithoutChangingDefaultSnippet() {
        for shell in [ShellInit.Shell.zsh, .bash, .fish] {
            let plain = ShellInit.snippet(for: shell)
            let withVlast = ShellInit.snippet(for: shell, includeVlast: true)
            #expect(!plain.contains("vlast()"))
            #expect(!plain.contains("function vlast"))
            #expect(withVlast.contains("vlast"))
            #expect(withVlast.contains("vgrab"))
            #expect(
                ShellInit.invocation(for: [shell.rawValue, "--with-vlast"])
                    == .snippetWithVlast(shell))
        }
    }

    @Test func mcpInvocationClassifiesHelpServeAndExtraArgs() {
        #expect(CLIMCPCommand.invocation(for: []) == .serve)
        #expect(CLIMCPCommand.invocation(for: ["--help"]) == .help)
        #expect(CLIMCPCommand.invocation(for: ["-h"]) == .help)
        #expect(CLIMCPCommand.invocation(for: ["--stdio"]) == .unexpectedArguments(["--stdio"]))
    }

    @Test func mcpServeLoopProcessesMultipleLinesAndStopsCleanlyOnWriteError() throws {
        let lines = [
            "",
            #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"ping"}"#,
        ]
        var index = 0
        var written: [String] = []
        CLIMCPCommand.serve(
            nextLine: {
                guard index < lines.count else { return nil }
                defer { index += 1 }
                return lines[index]
            },
            writeLine: { line in written.append(line) },
            authorize: { _ in },
            render: { _ in "ok" })
        #expect(written.count == 2)

        // Broken pipe during write exits loop without throwing/crashing.
        struct BrokenPipe: Error {}
        var secondIndex = 0
        var attempts = 0
        CLIMCPCommand.serve(
            nextLine: {
                guard secondIndex < lines.count else { return nil }
                defer { secondIndex += 1 }
                return lines[secondIndex]
            },
            writeLine: { _ in
                attempts += 1
                throw BrokenPipe()
            },
            authorize: { _ in },
            render: { _ in "ok" })
        #expect(attempts == 1)
    }

    @Test func mcpInitializePingAndToolsListReturnValidJSONRPC() throws {
        let initRaw = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":"req-1","method":"initialize","params":{}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        let initObj = try decode(initRaw)
        #expect(initObj["id"] as? String == "req-1")
        let initResult = try #require(initObj["result"] as? [String: Any])
        #expect(initResult["protocolVersion"] as? String == CLIMCPCommand.protocolVersion)
        let info = try #require(initResult["serverInfo"] as? [String: Any])
        #expect(info["name"] as? String == "vitrine")

        #expect(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
                authorize: { _ in },
                render: { _ in "ok" }) == nil)

        let listRaw = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":3,"method":"tools/list"}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        let tools = try #require(
            ((try decode(listRaw))["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        #expect(names == ["list_catalog", "validate_recipe", "render_snippet", "render_terminal"])
    }

    @Test func mcpValidatesJSONRPCFramingAndStrictArgumentTypes() throws {
        let parseErr = try #require(
            CLIMCPCommand.handle(line: "{not json", authorize: { _ in }, render: { _ in "ok" }))
        #expect(((try decode(parseErr))["error"] as? [String: Any])?["code"] as? Int == -32700)

        let badVersion = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"1.0","id":1,"method":"ping"}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(badVersion))["error"] as? [String: Any])?["code"] as? Int == -32600)

        let badID = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":true,"method":"ping"}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(badID))["error"] as? [String: Any])?["code"] as? Int == -32600)

        let badParams = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":[]}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(badParams))["error"] as? [String: Any])?["code"] as? Int == -32602)

        let badArgs = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"list_catalog","arguments":"bad"}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(badArgs))["error"] as? [String: Any])?["code"] as? Int == -32602)

        // String "true" for boolean redact_secrets must fail explicitly rather than rendering unredacted.
        let badBool = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"secret","redact_secrets":"true"}}}"#,
                authorize: { _ in },
                render: { _ in "should not run" }))
        let badBoolResult = try #require((try decode(badBool))["result"] as? [String: Any])
        #expect(badBoolResult["isError"] as? Bool == true)

        let unknownMethod = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":5,"method":"resources/list"}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(unknownMethod))["error"] as? [String: Any])?["code"] as? Int == -32601)

        let unknownTool = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"nope"}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(
            ((try decode(unknownTool))["result"] as? [String: Any])?["isError"] as? Bool == true)
    }

    @Test func mcpSanitizedFilenameRejectsEmptyTraversalControlAndDashNames() {
        #expect(CLIMCPCommand.sanitizedFilename(nil) == nil)
        #expect(CLIMCPCommand.sanitizedFilename("") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("   ") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("-flag.swift") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("bad\0name.swift") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("a:b.swift") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("..") == nil)
        #expect(CLIMCPCommand.sanitizedFilename("dir/App.swift") == "App.swift")
    }

    @Test func mcpListCatalogValidateRecipeAndRenderToolsWorkEndToEnd() throws {
        let catalogRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_catalog","arguments":{"kind":"themes"}}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        let catalogResult = try #require((try decode(catalogRaw))["result"] as? [String: Any])
        #expect(catalogResult["isError"] as? Bool == false)

        let badCatalog = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":41,"method":"tools/call","params":{"name":"list_catalog","arguments":{"kind":"nope"}}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        #expect(((try decode(badCatalog))["result"] as? [String: Any])?["isError"] as? Bool == true)

        // validate_recipe succeeds on a real temp recipe file.
        let recipeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-mcp-recipe-\(UUID().uuidString).json")
        let recipeData = try WorkspaceRecipeDocument(
            recipe: WorkspaceRecipe(
                name: "MCP Test",
                style: StyleSnapshot(
                    themeID: "one-dark", fontName: "JetBrains Mono", fontSize: 14,
                    fontLigatures: false, padding: 32, cornerRadius: 12, showChrome: true,
                    showShadow: true, showLineNumbers: false, background: .gradient(.aurora)))
        ).jsonData()
        try recipeData.write(to: recipeURL)
        defer { try? FileManager.default.removeItem(at: recipeURL) }

        let escapedPath = recipeURL.path.replacingOccurrences(of: "\"", with: "\\\"")
        let recipeRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":42,"method":"tools/call","params":{"name":"validate_recipe","arguments":{"path":""#
                    + escapedPath + #""}}}"#,
                authorize: { _ in },
                render: { _ in "ok" }))
        let recipeResult = try #require((try decode(recipeRaw))["result"] as? [String: Any])
        #expect(recipeResult["isError"] as? Bool == false)

        // render_terminal clipboard (free) vs file output (PRO).
        var captured: [CLIOptions] = []
        let terminalCopy = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"\u001b[32mOK\u001b[0m","columns":80,"redact_secrets":true}}}"#,
                authorize: { _ in },
                render: { options in
                    captured.append(options)
                    return "Copied PNG"
                }))
        #expect(
            ((try decode(terminalCopy))["result"] as? [String: Any])?["isError"] as? Bool == false)
        #expect(captured.last?.command == .terminalCapture)
        #expect(captured.last?.terminalColumns == 80)

        let terminalOut = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":61,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"\u001b[32mOK\u001b[0m","theme":"dracula","out":"/tmp/term.png"}}}"#,
                authorize: { _ in },
                render: { options in
                    captured.append(options)
                    return "Wrote /tmp/term.png"
                }))
        #expect(
            ((try decode(terminalOut))["result"] as? [String: Any])?["isError"] as? Bool == false)
        #expect(captured.last?.command == .render)
        #expect(captured.last?.language == .terminal)
        #expect(captured.last?.themeID == "dracula")

        // render_snippet with full options + copy:false validation + entitlement denial.
        let snippetOK = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":70,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"let x = 1","language":"swift","theme":"one-dark","filename":"App.swift","scale":2,"line_numbers":true,"copy":true}}}"#,
                authorize: { _ in },
                render: { options in
                    captured.append(options)
                    return "Copied snippet"
                }))
        #expect(((try decode(snippetOK))["result"] as? [String: Any])?["isError"] as? Bool == false)
        #expect(captured.last?.copyToClipboard == true)
        #expect(captured.last?.metadataFilename == "App.swift")
        #expect(captured.last?.scale == 2)
        #expect(captured.last?.showLineNumbers == true)

        let snippetNoTarget = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":71,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"let x = 1","copy":false}}}"#,
                authorize: { _ in },
                render: { _ in "should not run" }))
        #expect(
            ((try decode(snippetNoTarget))["result"] as? [String: Any])?["isError"] as? Bool == true
        )

        let snippetDenied = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":72,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"let x = 1","out":"/tmp/out.png"}}}"#,
                authorize: { _ in throw CLIError.proRequired },
                render: { _ in "should not run" }))
        #expect(
            ((try decode(snippetDenied))["result"] as? [String: Any])?["isError"] as? Bool == true)
    }

    private func decode(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
