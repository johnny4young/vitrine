import Foundation

/// Imports third-party terminal and editor themes (Ghostty, iTerm2 `.itermcolors`,
/// and VS Code JSON color themes) into Vitrine's validated `Theme` palette model.
public enum ExternalThemeImporter {
    /// Bounds external theme inputs before parsing to prevent oversized allocations.
    public static let maximumByteCount = 1_048_576

    /// Attempts to decode a Ghostty, iTerm2, or VS Code theme from `data`,
    /// returning `nil` when `data` does not match any supported external format.
    public static func parse(_ data: Data, suggestedName: String) -> Theme? {
        guard !data.isEmpty, data.count <= maximumByteCount else { return nil }
        if let iterm = parseITermColors(data, name: suggestedName) {
            return iterm
        }
        if let vscode = parseVSCode(data, suggestedName: suggestedName) {
            return vscode
        }
        if let text = String(data: data, encoding: .utf8),
            let ghostty = parseGhostty(text, name: suggestedName)
        {
            return ghostty
        }
        return nil
    }

    // MARK: - Ghostty (`key = value` theme files)

    /// Parses a Ghostty theme (`background = #...`, `foreground = #...`, `palette = N=#...`).
    public static func parseGhostty(_ text: String, name: String) -> Theme? {
        let cleaned = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        var background: HexColor?
        var foreground: HexColor?
        var palette: [Int: HexColor] = [:]

        for rawLine in cleaned.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let equals = line.firstIndex(of: "=") else { return nil }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = unquoted(
                line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces))

            switch key {
            case "background":
                guard let color = parseHex(value) else { return nil }
                background = color
            case "foreground":
                guard let color = parseHex(value) else { return nil }
                foreground = color
            case "palette":
                guard let innerEq = value.firstIndex(of: "="),
                    let index = Int(value[..<innerEq].trimmingCharacters(in: .whitespaces)),
                    (0...255).contains(index),
                    let color = parseHex(
                        unquoted(
                            value[value.index(after: innerEq)...]
                                .trimmingCharacters(in: .whitespaces)))
                else { return nil }
                palette[index] = color
            default:
                continue
            }
        }

        guard let background, let foreground else { return nil }
        return makeTheme(
            name: name,
            palette: paletteFromANSI(
                background: background, foreground: foreground, ansi: palette))
    }

    // MARK: - iTerm2 (`.itermcolors` XML property list)

    /// Parses an iTerm2 `.itermcolors` property list.
    public static func parseITermColors(_ data: Data, name: String) -> Theme? {
        guard !data.isEmpty, data.count <= maximumByteCount,
            let raw = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
            let dict = raw as? [String: Any],
            let background = itermColor(dict["Background Color"]),
            let foreground = itermColor(dict["Foreground Color"])
        else { return nil }

        var ansi: [Int: HexColor] = [:]
        for index in 0..<16 {
            if let color = itermColor(dict["Ansi \(index) Color"]) {
                ansi[index] = color
            }
        }

        return makeTheme(
            name: name,
            palette: paletteFromANSI(background: background, foreground: foreground, ansi: ansi))
    }

    private static func itermColor(_ entry: Any?) -> HexColor? {
        guard let dict = entry as? [String: Any],
            let r = floatComponent(dict["Red Component"]),
            let g = floatComponent(dict["Green Component"]),
            let b = floatComponent(dict["Blue Component"])
        else { return nil }
        let rb = byte(from: r)
        let gb = byte(from: g)
        let bb = byte(from: b)
        return HexColor(String(format: "#%02X%02X%02X", rb, gb, bb))
    }

    private static func floatComponent(_ raw: Any?) -> Double? {
        guard let number = raw as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        let value = number.doubleValue
        return value.isFinite ? value : nil
    }

    private static func byte(from component: Double) -> Int {
        Int((min(max(component, 0), 1) * 255).rounded())
    }

    // MARK: - VS Code JSON / JSONC color theme

    /// Parses a VS Code JSON/JSONC color theme (`colors` + `tokenColors`).
    public static func parseVSCode(_ data: Data, suggestedName: String) -> Theme? {
        guard !data.isEmpty, data.count <= maximumByteCount,
            let rawText = String(data: data, encoding: .utf8)
        else { return nil }
        let stripped = stripJSONC(rawText)
        guard let cleanData = stripped.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: cleanData) as? [String: Any]
        else { return nil }

        // Native Vitrine documents belong to CustomThemeDocument, never here.
        if json["format"] as? String == CustomThemeDocument.formatMarker { return nil }

        guard let colors = json["colors"] as? [String: Any],
            let bgRaw = colors["editor.background"] as? String,
            let fgRaw = (colors["editor.foreground"] as? String)
                ?? (colors["foreground"] as? String),
            let background = parseHex(bgRaw),
            let foreground = parseHex(fgRaw)
        else { return nil }

        let themeName =
            (json["name"] as? String).flatMap {
                let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            } ?? suggestedName

        // Preserve declaration order so prefix lookups remain deterministic across runs.
        var exactColors: [String: HexColor] = [:]
        var orderedScopes: [(scope: String, color: HexColor)] = []
        if let tokenColors = json["tokenColors"] as? [[String: Any]] {
            for rule in tokenColors {
                guard let settings = rule["settings"] as? [String: Any],
                    let fg = settings["foreground"] as? String,
                    let color = parseHex(fg)
                else { continue }
                for scope in scopes(from: rule["scope"]) {
                    if exactColors[scope] == nil {
                        exactColors[scope] = color
                        orderedScopes.append((scope, color))
                    }
                }
            }
        }

        func token(_ candidates: [String]) -> HexColor? {
            for candidate in candidates {
                if let exact = exactColors[candidate] { return exact }
                let prefix = candidate + "."
                if let match = orderedScopes.first(where: { $0.scope.hasPrefix(prefix) })?.color {
                    return match
                }
            }
            return nil
        }

        let palette = ThemePalette(
            background: background,
            foreground: foreground,
            keyword: token(["keyword", "keyword.control", "storage.type"]),
            string: token(["string", "string.quoted"]),
            comment: token(["comment", "punctuation.definition.comment"]),
            number: token(["constant.numeric", "constant.language"]),
            type: token(["entity.name.type", "support.type", "entity.name.class"]),
            function: token(["entity.name.function", "support.function"]),
            variable: token(["variable", "variable.parameter", "variable.other"]),
            attribute: token(["entity.other.attribute-name", "meta.attribute", "entity.name.tag"]))

        return makeTheme(name: themeName, palette: palette)
    }

    private static func scopes(from raw: Any?) -> [String] {
        if let string = raw as? String {
            return string.split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
        }
        if let array = raw as? [String] {
            return array.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    /// Removes UTF-8 BOM, `//` and `/* ... */` comments, and trailing commas outside quoted
    /// strings using Unicode scalars so CRLF (`\r\n`) endings split cleanly.
    static func stripJSONC(_ source: String) -> String {
        let input = source.hasPrefix("\u{FEFF}") ? String(source.dropFirst()) : source
        let scalars = Array(input.unicodeScalars)
        var withoutComments: [Unicode.Scalar] = []
        withoutComments.reserveCapacity(scalars.count)
        var i = 0
        var inString = false
        var escaped = false

        while i < scalars.count {
            let s = scalars[i]
            if inString {
                withoutComments.append(s)
                if escaped {
                    escaped = false
                } else if s == "\\" {
                    escaped = true
                } else if s == "\"" {
                    inString = false
                }
                i += 1
                continue
            }
            if s == "\"" {
                inString = true
                withoutComments.append(s)
                i += 1
            } else if s == "/", i + 1 < scalars.count, scalars[i + 1] == "/" {
                i += 2
                while i < scalars.count, scalars[i] != "\n", scalars[i] != "\r" { i += 1 }
            } else if s == "/", i + 1 < scalars.count, scalars[i + 1] == "*" {
                i += 2
                while i + 1 < scalars.count, !(scalars[i] == "*" && scalars[i + 1] == "/") {
                    i += 1
                }
                i = min(i + 2, scalars.count)
                withoutComments.append(" ")
            } else {
                withoutComments.append(s)
                i += 1
            }
        }

        var output: [Unicode.Scalar] = []
        output.reserveCapacity(withoutComments.count)
        inString = false
        escaped = false
        var j = 0
        while j < withoutComments.count {
            let s = withoutComments[j]
            if inString {
                output.append(s)
                if escaped {
                    escaped = false
                } else if s == "\\" {
                    escaped = true
                } else if s == "\"" {
                    inString = false
                }
                j += 1
                continue
            }
            if s == "\"" {
                inString = true
                output.append(s)
                j += 1
            } else if s == "," {
                var lookahead = j + 1
                while lookahead < withoutComments.count,
                    withoutComments[lookahead] == " " || withoutComments[lookahead] == "\t"
                        || withoutComments[lookahead] == "\n" || withoutComments[lookahead] == "\r"
                {
                    lookahead += 1
                }
                if lookahead < withoutComments.count,
                    withoutComments[lookahead] == "}" || withoutComments[lookahead] == "]"
                {
                    j += 1
                    continue
                }
                output.append(s)
                j += 1
            } else {
                output.append(s)
                j += 1
            }
        }
        return String(String.UnicodeScalarView(output))
    }

    // MARK: - Shared mapping

    private static func paletteFromANSI(
        background: HexColor, foreground: HexColor, ansi: [Int: HexColor]
    ) -> ThemePalette {
        ThemePalette(
            background: background,
            foreground: foreground,
            keyword: ansi[5] ?? ansi[13],
            string: ansi[2] ?? ansi[10],
            comment: ansi[8],
            number: ansi[3] ?? ansi[11],
            type: ansi[6] ?? ansi[14],
            function: ansi[4] ?? ansi[12],
            variable: ansi[1] ?? ansi[9],
            attribute: ansi[11] ?? ansi[3])
    }

    private static func unquoted(_ raw: String) -> String {
        guard raw.count >= 2,
            (raw.hasPrefix("\"") && raw.hasSuffix("\""))
                || (raw.hasPrefix("'") && raw.hasSuffix("'"))
        else { return raw }
        return String(raw.dropFirst().dropLast())
    }

    private static func parseHex(_ raw: String) -> HexColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.hasPrefix("#") ? trimmed : "#\(trimmed)"
        return HexColor(candidate)
    }

    private static func makeTheme(name: String, palette: ThemePalette) -> Theme {
        Theme(
            id: StoredCustomTheme.freshID(),
            displayName: StoredCustomTheme.sanitizedName(name),
            palette: palette)
    }
}
