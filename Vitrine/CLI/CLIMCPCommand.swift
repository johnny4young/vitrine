import Foundation
import VitrineDomain
import VitrineRendering

/// Zero-dependency local MCP (`stdio` JSON-RPC 2.0) server for AI coding agents.
///
/// Exposes Vitrine's local rendering, catalog, and recipe validation capabilities over
/// newline-delimited JSON-RPC 2.0 on `stdin`/`stdout` while preserving the exact same
/// Free/PRO entitlement boundary and zero-network guarantee as the CLI.
enum CLIMCPCommand {
    static let protocolVersion = "2024-11-05"

    static let usage = """
        vitrine mcp — run a local Model Context Protocol (MCP) server over stdio.

        Reads newline-delimited JSON-RPC 2.0 requests from stdin and writes responses
        to stdout. Exposes local tools without network access:
          list_catalog      Inspect valid themes, languages, fonts, presets, and backgrounds
          validate_recipe   Validate a workspace recipe file
          render_snippet    Render code to a PNG/PDF/HEIC/AVIF file or clipboard (PRO)
          render_terminal   Render ANSI/VT output to clipboard (free) or file (PRO)
        """

    enum Invocation: Equatable {
        case help
        case serve
        case unexpectedArguments([String])
    }

    static func invocation(for arguments: [String]) -> Invocation {
        if arguments.contains("--help") || arguments.contains("-h") { return .help }
        guard arguments.isEmpty else { return .unexpectedArguments(arguments) }
        return .serve
    }

    /// Runs the blocking `stdio` JSON-RPC loop until `nextLine` returns `nil` or writing fails.
    static func serve(
        nextLine: () -> String? = { readLine(strippingNewline: true) },
        writeLine: (String) throws -> Void = { line in
            try FileHandle.standardOutput.write(contentsOf: Data((line + "\n").utf8))
        },
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) {
        while let line = nextLine() {
            guard let response = handle(line: line, authorize: authorize, render: render) else {
                continue
            }
            do {
                try writeLine(response)
            } catch {
                break
            }
        }
    }

    /// Processes a single JSON-RPC 2.0 request line and returns the serialized JSON response,
    /// or `nil` for notifications and blank lines.
    static func handle(
        line: String,
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let data = trimmed.data(using: .utf8),
            let raw = try? JSONSerialization.jsonObject(with: data),
            let request = raw as? [String: Any]
        else {
            return encodeError(id: NSNull(), code: -32700, message: "Parse error")
        }

        let hasID = request.keys.contains("id")
        let rawID = request["id"]
        if hasID, !isValidRequestID(rawID) {
            return encodeError(id: NSNull(), code: -32600, message: "Invalid Request id")
        }
        let responseID: Any = rawID ?? NSNull()

        guard request["jsonrpc"] as? String == "2.0",
            let method = request["method"] as? String, !method.isEmpty
        else {
            return encodeError(id: responseID, code: -32600, message: "Invalid Request")
        }

        if let rawParams = request["params"], !(rawParams is [String: Any]) {
            return hasID
                ? encodeError(id: responseID, code: -32602, message: "params must be an object")
                : nil
        }

        // Notifications have no `id` and must not receive a JSON-RPC response.
        if !hasID {
            return nil
        }
        let params = (request["params"] as? [String: Any]) ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": protocolVersion,
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": [
                    "name": "vitrine",
                    "version": CLIVersion.values().version,
                ],
            ]
            return encodeResult(id: responseID, result: result)

        case "ping":
            return encodeResult(id: responseID, result: [String: Any]())

        case "tools/list":
            return encodeResult(id: responseID, result: ["tools": toolSchemas])

        case "tools/call":
            guard let name = params["name"] as? String, !name.isEmpty else {
                return encodeError(
                    id: responseID, code: -32602, message: "Missing tool name in tools/call")
            }
            if let rawArgs = params["arguments"], !(rawArgs is [String: Any]) {
                return encodeError(
                    id: responseID, code: -32602, message: "arguments must be an object")
            }
            let arguments = (params["arguments"] as? [String: Any]) ?? [:]
            let outcome = callTool(
                name: name, arguments: arguments, authorize: authorize, render: render)
            return encodeResult(
                id: responseID,
                result: [
                    "content": [["type": "text", "text": outcome.text]],
                    "isError": outcome.isError,
                ])

        default:
            return encodeError(
                id: responseID, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Tool dispatch

    private struct ToolOutcome {
        var text: String
        var isError: Bool
    }

    private enum ArgumentError: Error {
        case invalid(String)
    }

    private static func callTool(
        name: String,
        arguments: [String: Any],
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) -> ToolOutcome {
        switch name {
        case "list_catalog":
            do {
                let kind = try optionalString("kind", in: arguments) ?? "all"
                guard let catalog = CLICatalog.Catalog(argument: kind) else {
                    return ToolOutcome(
                        text:
                            "Unknown catalog \"\(kind)\". Use all, themes, languages, presets, style-presets, fonts, backgrounds, background-fits, frames, frame-appearances, watermark-positions, formats, or profiles.",
                        isError: true)
                }
                return ToolOutcome(
                    text: CLICatalog.output(for: catalog, format: .json), isError: false)
            } catch ArgumentError.invalid(let message) {
                return ToolOutcome(text: message, isError: true)
            } catch {
                return ToolOutcome(text: error.localizedDescription, isError: true)
            }

        case "validate_recipe":
            do {
                let path = try requiredNonEmptyString("path", in: arguments)
                let output = try CLIRecipeCommand.output(
                    action: .validate, path: path, format: .json)
                return ToolOutcome(text: output, isError: false)
            } catch ArgumentError.invalid(let message) {
                return ToolOutcome(text: message, isError: true)
            } catch let error as CLIError {
                return ToolOutcome(text: error.message, isError: true)
            } catch {
                return ToolOutcome(text: error.localizedDescription, isError: true)
            }

        case "render_snippet":
            return runRenderSnippet(arguments: arguments, authorize: authorize, render: render)

        case "render_terminal":
            return runRenderTerminal(arguments: arguments, authorize: authorize, render: render)

        default:
            return ToolOutcome(text: "Unknown tool \"\(name)\".", isError: true)
        }
    }

    private static func runRenderSnippet(
        arguments: [String: Any],
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) -> ToolOutcome {
        do {
            let code = try requiredNonEmptyString("code", in: arguments)
            let out = try optionalString("out", in: arguments)
            let copy = try optionalBool("copy", in: arguments)
            let rawFilename = try optionalString("filename", in: arguments)
            let language = try optionalString("language", in: arguments)
            let theme = try optionalString("theme", in: arguments)
            let background = try optionalString("background", in: arguments)
            let font = try optionalString("font", in: arguments)
            let preset = try optionalString("preset", in: arguments)
            let title = try optionalString("title", in: arguments)
            let diffView = try optionalString("diff_view", in: arguments)
            let recipe = try optionalString("recipe", in: arguments)
            let scale = try optionalInt("scale", in: arguments)
            let lineNumbers = try optionalBool("line_numbers", in: arguments)
            let redactSecrets = try optionalBool("redact_secrets", in: arguments)

            if (out == nil || out?.isEmpty == true) && copy == false {
                return ToolOutcome(
                    text: "Provide \"out\" or set \"copy\" to true.", isError: true)
            }

            let stagedName = sanitizedFilename(rawFilename) ?? "snippet.txt"
            return withTemporaryInputFile(contents: code, filename: stagedName) { filePath in
                var argv = ["render", filePath]
                if let out, !out.isEmpty {
                    argv += ["--out", out]
                } else {
                    argv.append("--copy")
                }
                if let rawFilename, !rawFilename.isEmpty { argv += ["--filename", rawFilename] }
                if let language, !language.isEmpty { argv += ["--language", language] }
                if let theme, !theme.isEmpty { argv += ["--theme", theme] }
                if let background, !background.isEmpty { argv += ["--background", background] }
                if let font, !font.isEmpty { argv += ["--font", font] }
                if let preset, !preset.isEmpty { argv += ["--preset", preset] }
                if let title, !title.isEmpty { argv += ["--title", title] }
                if let diffView, !diffView.isEmpty { argv += ["--diff-view", diffView] }
                if let recipe, !recipe.isEmpty { argv += ["--recipe", recipe] }
                if let scale { argv += ["--scale", String(scale)] }
                if let lineNumbers {
                    argv.append(lineNumbers ? "--line-numbers" : "--no-line-numbers")
                }
                if redactSecrets == true { argv.append("--redact-secrets") }
                return executeCLI(
                    argv: argv, stagedContents: code, stagedFilename: stagedName,
                    authorize: authorize, render: render)
            }
        } catch ArgumentError.invalid(let message) {
            return ToolOutcome(text: message, isError: true)
        } catch {
            return ToolOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private static func runRenderTerminal(
        arguments: [String: Any],
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) -> ToolOutcome {
        do {
            let ansi = try requiredNonEmptyString("ansi", in: arguments)
            let out = try optionalString("out", in: arguments)
            let theme = try optionalString("theme", in: arguments)
            let title = try optionalString("title", in: arguments)
            let filename = try optionalString("filename", in: arguments)
            let columns = try optionalInt("columns", in: arguments)
            let redactSecrets = try optionalBool("redact_secrets", in: arguments)

            return withTemporaryInputFile(contents: ansi, filename: "terminal.ansi") { filePath in
                var argv: [String]
                if let out, !out.isEmpty {
                    // File output stays PRO-gated through `render --language terminal`.
                    argv = ["render", filePath, "--language", "terminal", "--out", out]
                    if let theme, !theme.isEmpty { argv += ["--theme", theme] }
                    if let title, !title.isEmpty { argv += ["--title", title] }
                    if let filename, !filename.isEmpty { argv += ["--filename", filename] }
                } else {
                    // Clipboard terminal capture stays free through `terminal-capture`.
                    argv = ["terminal-capture", filePath, "--copy"]
                    if let title, !title.isEmpty { argv += ["--title", title] }
                    if let filename, !filename.isEmpty { argv += ["--filename", filename] }
                }
                if let columns { argv += ["--terminal-width", String(columns)] }
                if redactSecrets == true { argv.append("--redact-secrets") }
                return executeCLI(
                    argv: argv, stagedContents: ansi, stagedFilename: "terminal.ansi",
                    authorize: authorize, render: render)
            }
        } catch ArgumentError.invalid(let message) {
            return ToolOutcome(text: message, isError: true)
        } catch {
            return ToolOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private static func executeCLI(
        argv: [String],
        stagedContents: String,
        stagedFilename: String,
        authorize: (CLIOptions) throws -> Void,
        render: (CLIOptions) throws -> String
    ) -> ToolOutcome {
        do {
            let options = try CLIArguments.parse(argv)
            try authorize(options)
            let warning = preflightWarning(
                for: options, contents: stagedContents, filename: stagedFilename)
            let summary = try render(options)
            let text: String
            if let warning, !warning.isEmpty {
                text = summary.isEmpty ? warning : "\(summary)\n\(warning)"
            } else {
                text = summary
            }
            return ToolOutcome(text: text, isError: false)
        } catch let error as CLIError {
            return ToolOutcome(text: error.message, isError: true)
        } catch {
            return ToolOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private static func preflightWarning(
        for options: CLIOptions, contents: String, filename: String
    ) -> String? {
        guard options.inputKind == .code else { return nil }
        let allowTerminalNULPadding = options.language == .terminal
        guard
            let loaded = try? FileInputLoader.decode(
                data: Data(contents.utf8), filename: filename,
                allowTerminalNULPadding: allowTerminalNULPadding)
        else { return nil }
        let language = options.language ?? loaded.language
        let config = options.makeConfig(code: loaded.text, language: language)
        return CLIPreflightNotice.message(
            for: config, redactionOption: "redact_secrets: true"
        )?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Strict JSON argument extraction

    private static func requiredNonEmptyString(
        _ key: String, in arguments: [String: Any]
    ) throws -> String {
        guard let value = try optionalString(key, in: arguments), !value.isEmpty else {
            throw ArgumentError.invalid("Missing required string argument \"\(key)\".")
        }
        return value
    }

    private static func optionalString(
        _ key: String, in arguments: [String: Any]
    ) throws -> String? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let string = raw as? String else {
            throw ArgumentError.invalid("Argument \"\(key)\" must be a string.")
        }
        return string
    }

    private static func optionalBool(
        _ key: String, in arguments: [String: Any]
    ) throws -> Bool? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw ArgumentError.invalid("Argument \"\(key)\" must be a boolean.")
        }
        return number.boolValue
    }

    private static func optionalInt(
        _ key: String, in arguments: [String: Any]
    ) throws -> Int? {
        guard let raw = arguments[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            throw ArgumentError.invalid("Argument \"\(key)\" must be an integer.")
        }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, doubleValue.rounded() == doubleValue,
            doubleValue >= Double(Int.min), doubleValue <= Double(Int.max)
        else {
            throw ArgumentError.invalid("Argument \"\(key)\" must be an integer.")
        }
        return Int(doubleValue)
    }

    private static func isValidRequestID(_ raw: Any?) -> Bool {
        if raw is String { return true }
        if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return true
        }
        return false
    }

    static func sanitizedFilename(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            !trimmed.unicodeScalars.contains(where: {
                CharacterSet.controlCharacters.contains($0) || $0 == "\0" || $0 == ":"
            })
        else { return nil }
        // Take the final path component lexically without resolving "." / ".." against CWD.
        let base =
            trimmed.unicodeScalars.split(separator: "/").last.map { String(Substring($0)) } ?? ""
        guard !base.isEmpty, base != ".", base != "..",
            !base.hasPrefix("-"), base.utf8.count <= 255
        else { return nil }
        return base
    }

    private static func withTemporaryInputFile(
        contents: String, filename: String, body: (String) -> ToolOutcome
    ) -> ToolOutcome {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vitrine-mcp-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let fileURL = directory.appendingPathComponent(filename, isDirectory: false)
            guard
                FileManager.default.createFile(
                    atPath: fileURL.path,
                    contents: Data(contents.utf8),
                    attributes: [.posixPermissions: 0o600])
            else {
                return ToolOutcome(text: "Failed to stage temporary input file.", isError: true)
            }
            return body(fileURL.path)
        } catch {
            return ToolOutcome(
                text: "Failed to stage temporary input: \(error.localizedDescription)",
                isError: true)
        }
    }

    // MARK: - JSON-RPC serialization & tool schemas

    private static let toolSchemas: [[String: Any]] = [
        [
            "name": "list_catalog",
            "description":
                "List valid local Vitrine IDs (all, themes, languages, presets, style-presets, fonts, backgrounds, background-fits, frames, frame-appearances, watermark-positions, formats, or profiles).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "kind": [
                        "type": "string",
                        "description": "Catalog name (defaults to 'all').",
                    ]
                ],
            ],
        ],
        [
            "name": "validate_recipe",
            "description": "Validate an explicit workspace recipe JSON file.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "path": [
                        "type": "string", "description": "Path to a workspace recipe JSON file.",
                    ]
                ],
                "required": ["path"],
            ],
        ],
        [
            "name": "render_snippet",
            "description":
                "Render a code or diff snippet locally to an image file or the macOS clipboard (PRO).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "code": ["type": "string", "description": "Source code or unified diff text."],
                    "language": ["type": "string", "description": "Optional language ID."],
                    "theme": ["type": "string", "description": "Optional built-in theme ID."],
                    "background": [
                        "type": "string", "description": "Optional gradient preset ID.",
                    ],
                    "font": ["type": "string", "description": "Optional monospaced font family."],
                    "preset": [
                        "type": "string", "description": "Optional export destination preset ID.",
                    ],
                    "title": ["type": "string", "description": "Optional card window title."],
                    "filename": ["type": "string", "description": "Optional filename hint."],
                    "diff_view": [
                        "type": "string", "description": "Optional 'unified' or 'split'.",
                    ],
                    "recipe": ["type": "string", "description": "Optional workspace recipe path."],
                    "scale": [
                        "type": "integer", "description": "Optional raster scale (1, 2, or 3).",
                    ],
                    "line_numbers": [
                        "type": "boolean", "description": "Show or hide line numbers.",
                    ],
                    "redact_secrets": [
                        "type": "boolean",
                        "description": "Redact detected secrets and personal data.",
                    ],
                    "out": [
                        "type": "string", "description": "Output image file path.",
                    ],
                    "copy": [
                        "type": "boolean",
                        "description": "Copy rendered PNG to the clipboard when out is omitted.",
                    ],
                ],
                "required": ["code"],
            ],
        ],
        [
            "name": "render_terminal",
            "description":
                "Render ANSI/VT terminal output locally using libghostty-vt to clipboard (free) or file (PRO).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "ansi": [
                        "type": "string",
                        "description": "Raw terminal output containing ANSI/VT escapes.",
                    ],
                    "columns": [
                        "type": "integer",
                        "description": "Optional virtual terminal width (1-1000).",
                    ],
                    "theme": [
                        "type": "string", "description": "Optional built-in theme ID (with out).",
                    ],
                    "title": ["type": "string", "description": "Optional card title."],
                    "filename": ["type": "string", "description": "Optional context label."],
                    "redact_secrets": [
                        "type": "boolean",
                        "description": "Redact detected secrets and personal data.",
                    ],
                    "out": [
                        "type": "string",
                        "description": "Optional output file path (requires PRO).",
                    ],
                ],
                "required": ["ansi"],
            ],
        ],
    ]

    private static func encodeResult(id: Any, result: [String: Any]) -> String {
        encodeJSON(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func encodeError(id: Any, code: Int, message: String) -> String {
        encodeJSON([
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ])
    }

    private static func encodeJSON(_ object: [String: Any]) -> String {
        guard
            let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
            let string = String(data: data, encoding: .utf8)
        else {
            return
                #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}"#
        }
        return string
    }
}
