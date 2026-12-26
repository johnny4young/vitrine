import Foundation
import JavaScriptCore
import VitrineDomain

/// The vendored Highlight.js runtime and built-in stylesheets, loaded into one
/// JavaScriptCore context shared by the built-in and custom theme paths.
final class HighlightJSEngine {
    let hljs: JSValue
    private let context: JSContext
    private static let detectionSampleByteCount = 8 * 1024

    init?() {
        guard let context = JSContext(),
            let scriptURL = Self.resourceURL("highlight.min", withExtension: "js"),
            let script = try? String(contentsOf: scriptURL, encoding: .utf8)
        else { return nil }
        context.evaluateScript(script)
        guard let hljs = context.objectForKeyedSubscript("hljs"), !hljs.isUndefined else {
            return nil
        }
        self.context = context
        self.hljs = hljs
    }

    /// Tokenizes `code` into Highlight.js HTML using the named grammar without
    /// ignoring illegal input, then falling back to auto-detection.
    func html(for code: String, languageName: String?) -> String? {
        var result: JSValue?
        if let languageName {
            result = hljs.invokeMethod(
                "highlight",
                withArguments: [code, ["language": languageName, "ignoreIllegals": false]])
        }
        if result == nil || result?.isUndefined == true {
            result = autoDetected(code)
        }
        guard let value = result?.objectForKeyedSubscript("value"), !value.isUndefined else {
            return nil
        }
        return value.toString()
    }

    /// Highlights `code` in the grammar that best matches samples of it. Detection runs every
    /// bundled grammar, so reading a whole large document would block for seconds.
    func autoDetected(_ code: String) -> JSValue? {
        if Self.isDiff(code) {
            return hljs.invokeMethod(
                "highlight", withArguments: [code, ["language": "diff", "ignoreIllegals": true]])
        }
        guard code.utf8.count > Self.detectionSampleByteCount else {
            return hljs.invokeMethod("highlightAuto", withArguments: [code])
        }
        // Each sample is guessed alone: joined, one illegal line would rule its language out.
        var relevance: [String: Double] = [:]
        for sample in Self.detectionSamples(of: code) {
            guard let guess = hljs.invokeMethod("highlightAuto", withArguments: [sample]),
                let language = guess.objectForKeyedSubscript("language"), language.isString
            else { continue }
            relevance[language.toString(), default: 0] +=
                guess.objectForKeyedSubscript("relevance").toDouble()
        }
        let best = relevance.max { ($0.value, $1.key) < ($1.value, $0.key) }
        // Text past the samples may be illegal in the guessed grammar; it must not drop every color.
        return hljs.invokeMethod(
            "highlight",
            withArguments: [code, ["language": best?.key ?? "plaintext", "ignoreIllegals": true]])
    }

    /// Whether hunks cover most of `code`. Highlight.js scores a diff by its few header lines, so
    /// it takes a long one for the language of the changed files.
    static func isDiff(_ code: String) -> Bool {
        guard code.contains("@@ -") else { return false }
        let diff = DiffDocument(source: code)
        let hunkRows = diff.rowKinds.count { $0 != .outside }
        return !diff.hunkStarts.isEmpty && diff.additions + diff.deletions > 0
            && hunkRows * 2 > diff.rowKinds.count
    }

    /// The start, middle and end of `code`, so a long header does not decide its language.
    /// They are cut at line breaks when they have them.
    static func detectionSamples(of code: String) -> [String] {
        let bytes = code.utf8
        let size = detectionSampleByteCount / 3
        return [0, (bytes.count - size) / 2, bytes.count - size].map { offset in
            // Slicing a string rounds both ends down to a whole Unicode scalar.
            let start = bytes.index(bytes.startIndex, offsetBy: offset)
            let end = bytes.index(start, offsetBy: size)
            var sample = code[start..<end]
            if start > code.startIndex, let lineBreak = sample.firstIndex(where: \.isNewline) {
                sample = sample[sample.index(after: lineBreak)...]
            }
            if end < code.endIndex, let lineBreak = sample.lastIndex(where: \.isNewline) {
                sample = sample[..<lineBreak]
            }
            return String(sample)
        }
    }

    func supportedLanguages() -> [String] {
        hljs.invokeMethod("listLanguages", withArguments: [])?.toArray() as? [String] ?? []
    }

    /// The bundled stylesheet names, without the `.min.css` suffix.
    static func stylesheetNames() -> [String]? {
        guard let directory = resourceDirectory,
            let contents = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)
        else { return nil }
        return
            contents
            .filter { $0.pathExtension == "css" }
            .map { $0.lastPathComponent.replacingOccurrences(of: ".min.css", with: "") }
    }

    static func stylesheet(named name: String) -> String? {
        guard let url = resourceURL(name + ".min", withExtension: "css") else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    private static func resourceURL(_ name: String, withExtension ext: String) -> URL? {
        guard let directory = resourceDirectory,
            !name.isEmpty,
            !name.contains("/"),
            !name.contains("\\"),
            !name.contains("..")
        else { return nil }
        let url = directory.appending(path: "\(name).\(ext)").standardizedFileURL
        guard url.deletingLastPathComponent() == directory.standardizedFileURL else { return nil }
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) ? url : nil
    }

    /// Locates the `HighlightJS` resource folder across the GUI app bundle, hostless test
    /// bundles, the development CLI directory, and `Contents/MacOS/vitrine-cli`.
    private static let resourceDirectory: URL? = {
        var candidates: [URL] = []
        if let url = Bundle.main.resourceURL {
            candidates.append(url.appending(path: "HighlightJS", directoryHint: .isDirectory))
        }
        if let url = Bundle(for: HighlightJSEngine.self).resourceURL {
            candidates.append(url.appending(path: "HighlightJS", directoryHint: .isDirectory))
        }
        if let executableURL = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let dir = executableURL.deletingLastPathComponent()
            candidates.append(dir.appending(path: "HighlightJS", directoryHint: .isDirectory))
            candidates.append(
                dir.deletingLastPathComponent()
                    .appending(path: "Resources/HighlightJS", directoryHint: .isDirectory))
        }
        candidates.append(
            Bundle.main.bundleURL.appending(path: "HighlightJS", directoryHint: .isDirectory))

        for directory in candidates {
            let script = directory.appending(path: "highlight.min.js")
            if FileManager.default.fileExists(atPath: script.path(percentEncoded: false)) {
                return directory
            }
        }
        return nil
    }()
}
