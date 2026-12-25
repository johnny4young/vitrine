import Foundation
import JavaScriptCore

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

    /// Highlights `code` in the grammar that best matches its opening. Detection runs every
    /// bundled grammar, so reading a whole large document would block for seconds.
    func autoDetected(_ code: String) -> JSValue? {
        guard code.utf8.count > Self.detectionSampleByteCount else {
            return hljs.invokeMethod("highlightAuto", withArguments: [code])
        }
        let sample = String(
            decoding: code.utf8.prefix(Self.detectionSampleByteCount), as: UTF8.self)
        let detected = hljs.invokeMethod("highlightAuto", withArguments: [sample])?
            .objectForKeyedSubscript("language")
        let name = detected?.isString == true ? detected?.toString() : nil
        // Text past the sample may be illegal in the guessed grammar; it must not drop every color.
        return hljs.invokeMethod(
            "highlight",
            withArguments: [code, ["language": name ?? "plaintext", "ignoreIllegals": true]])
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
