import AppKit
import Foundation
import Testing
import VitrineDomain

@testable import VitrineCLICore

@MainActor
@Suite("CLI · MCP server & Ghostty shell-init")
struct CLIMCPAndGhosttyTests {
    @Test func ghosttyShellInitProducesNativeOneShortcutAndCLIBindings() {
        #expect(ShellInit.invocation(for: ["ghostty"]) == .ghostty)
        #expect(
            ShellInit.invocation(for: ["ghostty", "--with-vlast"])
                == .extraArguments(["--with-vlast"]))
        let snippet = ShellInit.ghosttySnippet
        #expect(snippet.contains("write_screen_file:copy,vt"))
        #expect(snippet.contains("write_selection_file:copy,vt"))
        #expect(snippet.contains("vghostty"))
        #expect(snippet.contains("vitrine terminal-capture --clipboard-path --copy"))
        #expect(snippet.contains("open -a Vitrine"))
        for shell in [ShellInit.Shell.zsh, .bash, .fish] {
            let shellSnippet = ShellInit.snippet(for: shell)
            #expect(shellSnippet.contains("vghostty"))
            #expect(shellSnippet.contains("terminal-capture --clipboard-path"))
        }
    }

    @Test func clipboardPathArgumentParsingAndCommandConstraints() throws {
        let copyOpts = try CLIArguments.parse(["terminal-capture", "--clipboard-path", "--copy"])
        #expect(copyOpts.command == .terminalCapture)
        #expect(copyOpts.clipboardPath == true)
        #expect(copyOpts.inputPath.isEmpty)
        #expect(copyOpts.sourceFileURLs.isEmpty)
        #expect(copyOpts.copyToClipboard == true)

        let editOpts = try CLIArguments.parse([
            "terminal-capture", "--clipboard-path", "--edit", "--terminal-width", "100",
        ])
        #expect(editOpts.clipboardPath == true)
        #expect(editOpts.openInEditor == true)
        #expect(editOpts.terminalColumns == 100)

        #expect(
            throws: CLIError.incompatibleOptions(
                "Cannot combine --clipboard-path with input file \"capture.vt\".")
        ) {
            _ = try CLIArguments.parse([
                "terminal-capture", "capture.vt", "--clipboard-path", "--copy",
            ])
        }

        #expect(
            throws: CLIError.incompatibleOptions(
                "Cannot combine render with --clipboard-path.")
        ) {
            _ = try CLIArguments.parse([
                "render", "--clipboard-path", "--copy",
            ])
        }

        #expect(
            throws: CLIError.incompatibleOptions(
                "Cannot combine multi-size with --clipboard-path.")
        ) {
            _ = try CLIArguments.parse([
                "multi-size", "--clipboard-path", "--out", "/tmp/out",
            ])
        }

        #expect(
            throws: CLIError.incompatibleOptions(
                "Cannot combine batch with --clipboard-path.")
        ) {
            _ = try CLIArguments.parse([
                "batch", "--clipboard-path", "--out", "/tmp/out",
            ])
        }
    }

    @Test func clipboardPathEnforcesTemporaryDirectoryAndRegularFileBoundary() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-clippath-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let captureFile = tempRoot.appendingPathComponent("screen.vt")
        try "\u{1B}[32mOK\u{1B}[0m\n".write(to: captureFile, atomically: true, encoding: .utf8)

        // Accepts regular file inside temp root, trimming surrounding whitespace/newlines.
        let resolved = try CLIClipboardPath.resolve(
            rawString: "  \(captureFile.path)\n", allowedRoots: [tempRoot])
        #expect(
            resolved.resolvingSymlinksInPath().standardizedFileURL
                == captureFile.resolvingSymlinksInPath().standardizedFileURL)

        // Rejects empty / whitespace clipboard.
        #expect(throws: CLIError.clipboardPathEmpty) {
            _ = try CLIClipboardPath.resolve(rawString: nil, allowedRoots: [tempRoot])
        }
        #expect(throws: CLIError.clipboardPathEmpty) {
            _ = try CLIClipboardPath.resolve(rawString: "  \n ", allowedRoots: [tempRoot])
        }

        // Rejects relative, multiline, and NUL-containing paths.
        for bad in ["relative/screen.vt", "\(captureFile.path)\n/tmp/b", "\(captureFile.path)\0x"] {
            #expect(throws: CLIError.clipboardPathInvalid) {
                _ = try CLIClipboardPath.resolve(rawString: bad, allowedRoots: [tempRoot])
            }
        }

        // Rejects paths outside allowed temp root, traversal, and symlinks escaping temp root.
        #expect(throws: CLIError.clipboardPathOutsideTemporaryDirectory) {
            _ = try CLIClipboardPath.resolve(rawString: "/etc/hosts", allowedRoots: [tempRoot])
        }
        #expect(throws: CLIError.clipboardPathOutsideTemporaryDirectory) {
            _ = try CLIClipboardPath.resolve(
                rawString: "\(tempRoot.path)/../../../../etc/hosts", allowedRoots: [tempRoot])
        }
        let escapingLink = tempRoot.appendingPathComponent("escape.vt")
        try FileManager.default.createSymbolicLink(
            at: escapingLink, withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        #expect(throws: CLIError.clipboardPathOutsideTemporaryDirectory) {
            _ = try CLIClipboardPath.resolve(
                rawString: escapingLink.path, allowedRoots: [tempRoot])
        }

        // Rejects directories and missing files inside temp root.
        do {
            _ = try CLIClipboardPath.resolve(
                rawString: tempRoot.appendingPathComponent("missing.vt").path,
                allowedRoots: [tempRoot])
            Issue.record("Expected inputUnreadable for missing file inside temp root")
        } catch CLIError.inputUnreadable {
            // Expected.
        }
        let subDir = tempRoot.appendingPathComponent("subdir", isDirectory: true)
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        do {
            _ = try CLIClipboardPath.resolve(rawString: subDir.path, allowedRoots: [tempRoot])
            Issue.record("Expected inputUnreadable for directory inside temp root")
        } catch CLIError.inputUnreadable {
            // Expected.
        }

        // Rejects hard-linked files (st_nlink > 1) and enforces bounded FD reads.
        let hardLinked = tempRoot.appendingPathComponent("hardlink.vt")
        try FileManager.default.linkItem(at: captureFile, to: hardLinked)
        #expect(throws: CLIError.clipboardPathOutsideTemporaryDirectory) {
            _ = try CLIClipboardPath.load(rawString: hardLinked.path, allowedRoots: [tempRoot])
        }
        try FileManager.default.removeItem(at: hardLinked)

        let loaded = try CLIClipboardPath.load(
            rawString: captureFile.path, allowedRoots: [tempRoot], limit: 1024)
        #expect(String(decoding: loaded.data, as: UTF8.self).contains("OK"))
        #expect(throws: CLIError.inputTooLarge(path: loaded.path)) {
            _ = try CLIClipboardPath.load(
                rawString: captureFile.path, allowedRoots: [tempRoot], limit: 2)
        }
    }

    @Test func clipboardPathRendersAndHandsOffToEditorEndToEnd() throws {
        let captureFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-ghostty-\(UUID().uuidString).vt")
        try "\u{1B}[1;36mhtop\u{1B}[0m ready\n".write(
            to: captureFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: captureFile) }

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(captureFile.path, forType: .string)

        // --edit path reads the temp file from pasteboard and hands it to the editor.
        var stagedPayload: EditorHandoff.Payload?
        let editOpts = try CLIArguments.parse(["terminal-capture", "--clipboard-path", "--edit"])
        let editResult = try CLIRenderer.openInEditor(
            editOpts,
            pasteboard: pasteboard,
            stage: { payload in
                stagedPayload = payload
                return URL(string: "vitrine://edit")
            },
            open: { _ in true })
        #expect(editResult.contains("Opened"))
        #expect(stagedPayload?.language == .terminal)
        #expect(stagedPayload?.content.contains("htop") == true)

        // --copy path reads the temp path from pasteboard and replaces clipboard with a PNG.
        let copyOpts = try CLIArguments.parse(["terminal-capture", "--clipboard-path", "--copy"])
        let copyResult = try CLIRenderer.run(copyOpts, pasteboard: pasteboard)
        #expect(copyResult.contains("Copied"))
        #expect(pasteboard.data(forType: .png) != nil)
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

    @Test func mcpRenderToolsSurfacePreflightWarningsAndClearThemWhenRedacted() throws {
        let awsKey = "AKIA" + "IOSFODNN7EXAMPLE"

        let unredactedRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":80,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"let key = \""#
                    + awsKey + #"\"","language":"swift","copy":true}}}"#,
                authorize: { _ in },
                render: { _ in "Copied the image to the clipboard" }))
        let unredactedResult = try #require(
            (try decode(unredactedRaw))["result"] as? [String: Any])
        #expect(unredactedResult["isError"] as? Bool == false)
        let unredactedText = try #require(
            (unredactedResult["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(unredactedText.contains("Copied the image to the clipboard"))
        #expect(unredactedText.contains("vitrine: warning:"))
        #expect(unredactedText.contains("line 1"))
        #expect(unredactedText.contains("redact_secrets: true"))
        #expect(!unredactedText.contains(awsKey))

        let redactedRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":81,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"let key = \""#
                    + awsKey + #"\"","language":"swift","copy":true,"redact_secrets":true}}}"#,
                authorize: { _ in },
                render: { _ in "Copied the image to the clipboard" }))
        let redactedResult = try #require((try decode(redactedRaw))["result"] as? [String: Any])
        #expect(redactedResult["isError"] as? Bool == false)
        let redactedText = try #require(
            (redactedResult["content"] as? [[String: Any]])?.first?["text"] as? String)
        #expect(redactedText == "Copied the image to the clipboard")

        let terminalWarningRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":82,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"\u001b[32m"#
                    + awsKey + #"\u001b[0m"}}}"#,
                authorize: { _ in },
                render: { _ in "Copied PNG" }))
        let terminalWarningText = try #require(
            (((try decode(terminalWarningRaw))["result"] as? [String: Any])?["content"]
                as? [[String: Any]])?.first?["text"] as? String)
        #expect(terminalWarningText.contains("vitrine: warning:"))
        #expect(!terminalWarningText.contains(awsKey))

        let terminalRedactedRaw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":83,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"\u001b[32m"#
                    + awsKey + #"\u001b[0m","redact_secrets":true}}}"#,
                authorize: { _ in },
                render: { _ in "Copied PNG" }))
        let terminalRedactedText = try #require(
            (((try decode(terminalRedactedRaw))["result"] as? [String: Any])?["content"]
                as? [[String: Any]])?.first?["text"] as? String)
        #expect(terminalRedactedText == "Copied PNG")
    }

    @Test func mcpRejectsNonIntegerNumericArgumentsAndEnforcesTerminalProGate() throws {
        // `optionalInt` must reject booleans, floats, strings, and out-of-range numbers.
        for badArgs in [
            #"{"code":"let x = 1","copy":true,"scale":true}"#,
            #"{"code":"let x = 1","copy":true,"scale":1.5}"#,
            #"{"code":"let x = 1","copy":true,"scale":"2"}"#,
            #"{"ansi":"hi","columns":1e30}"#,
        ] {
            let tool = badArgs.contains("ansi") ? "render_terminal" : "render_snippet"
            let raw = try #require(
                CLIMCPCommand.handle(
                    line:
                        #"{"jsonrpc":"2.0","id":90,"method":"tools/call","params":{"name":""#
                        + tool + #"","arguments":"# + badArgs + "}}",
                    authorize: { _ in },
                    render: { _ in "should not run" }))
            let result = try #require((try decode(raw))["result"] as? [String: Any])
            #expect(result["isError"] as? Bool == true)
        }

        // `render_terminal` writing to a file requires PRO authorization.
        let deniedTerminal = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":91,"method":"tools/call","params":{"name":"render_terminal","arguments":{"ansi":"ok","out":"/tmp/term.png"}}}"#,
                authorize: { _ in throw CLIError.proRequired },
                render: { _ in "should not run" }))
        #expect(
            ((try decode(deniedTerminal))["result"] as? [String: Any])?["isError"] as? Bool == true)
    }

    @Test func mcpForwardsSnippetOptionsAndHandlesRecipeAndJSONRPCEdgeCases() throws {
        var captured: CLIOptions?
        let raw = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":92,"method":"tools/call","params":{"name":"render_snippet","arguments":{"code":"+let a = 1","language":"diff","background":"sunset","font":"Fira Code","preset":"twitter","title":"Patch","diff_view":"split","line_numbers":false,"copy":true}}}"#,
                authorize: { _ in },
                render: { options in
                    captured = options
                    return "ok"
                }))
        #expect(((try decode(raw))["result"] as? [String: Any])?["isError"] as? Bool == false)
        #expect(captured?.background == .gradient(.sunset))
        #expect(captured?.fontName == "Fira Code")
        #expect(captured?.presetID == "twitter")
        #expect(captured?.metadataTitle == "Patch")
        #expect(captured?.diffView == .split)
        #expect(captured?.showLineNumbers == false)

        // `validate_recipe` rejects missing path and unreadable files as tool errors.
        let missingPath = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":93,"method":"tools/call","params":{"name":"validate_recipe","arguments":{}}}"#,
                authorize: { _ in },
                render: { _ in "should not run" }))
        #expect(
            ((try decode(missingPath))["result"] as? [String: Any])?["isError"] as? Bool == true)

        let nonexistentPath = try #require(
            CLIMCPCommand.handle(
                line:
                    #"{"jsonrpc":"2.0","id":94,"method":"tools/call","params":{"name":"validate_recipe","arguments":{"path":"/nonexistent/vitrine-recipe.json"}}}"#,
                authorize: { _ in },
                render: { _ in "should not run" }))
        #expect(
            ((try decode(nonexistentPath))["result"] as? [String: Any])?["isError"] as? Bool == true
        )

        // JSON-RPC `id: null` is rejected with -32600; notifications with non-object params
        // produce no response.
        let nullID = try #require(
            CLIMCPCommand.handle(
                line: #"{"jsonrpc":"2.0","id":null,"method":"tools/list"}"#,
                authorize: { _ in },
                render: { _ in "should not run" }))
        #expect(((try decode(nullID))["error"] as? [String: Any])?["code"] as? Int == -32600)

        let badNotification = CLIMCPCommand.handle(
            line: #"{"jsonrpc":"2.0","method":"notifications/initialized","params":[]}"#,
            authorize: { _ in },
            render: { _ in "should not run" })
        #expect(badNotification == nil)
    }

    private func decode(_ json: String) throws -> [String: Any] {
        let data = Data(json.utf8)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
