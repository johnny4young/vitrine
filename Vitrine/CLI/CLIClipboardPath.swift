import AppKit
import Darwin
import Foundation
import VitrineRendering

/// Resolves and reads a temporary terminal-capture file path from the clipboard for
/// `vitrine terminal-capture --clipboard-path` (used with Ghostty's
/// `write_screen_file:copy,vt`).
///
/// Security boundary: clipboard text is untrusted input. The file is opened once with
/// `O_RDONLY | O_NOFOLLOW | O_NONBLOCK`, verified via `fstat` (regular file, owned by
/// the current user, single link) and `F_GETPATH` (canonical path inside the per-user
/// temporary directory), and read directly from that file descriptor — eliminating
/// TOCTOU symlink-swap, hard-link, and FIFO-hang hazards.
enum CLIClipboardPath {
    static var defaultAllowedRoots: [URL] {
        var roots: [URL] = [
            URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        ]
        if let darwinTemp = darwinUserTempDirectory() {
            roots.append(URL(fileURLWithPath: darwinTemp, isDirectory: true))
        }
        return roots
    }

    /// Resolves and validates a clipboard capture path without reading its contents.
    static func resolve(
        pasteboard: NSPasteboard = .general,
        allowedRoots: [URL] = defaultAllowedRoots
    ) throws -> URL {
        try resolve(
            rawString: pasteboard.string(forType: .string),
            allowedRoots: allowedRoots)
    }

    static func resolve(
        rawString: String?,
        allowedRoots: [URL] = defaultAllowedRoots
    ) throws -> URL {
        let fdAndPath = try openVerifiedDescriptor(
            rawString: rawString, allowedRoots: allowedRoots)
        Darwin.close(fdAndPath.fd)
        return URL(fileURLWithPath: fdAndPath.path)
    }

    /// Opens, verifies, and reads a bounded clipboard capture file from a single file
    /// descriptor so no path-based TOCTOU swap can happen between check and read.
    static func load(
        pasteboard: NSPasteboard = .general,
        allowedRoots: [URL] = defaultAllowedRoots,
        limit: Int = FileInputLoader.maximumByteCount
    ) throws -> (path: String, data: Data) {
        try load(
            rawString: pasteboard.string(forType: .string),
            allowedRoots: allowedRoots,
            limit: limit)
    }

    static func load(
        rawString: String?,
        allowedRoots: [URL] = defaultAllowedRoots,
        limit: Int = FileInputLoader.maximumByteCount
    ) throws -> (path: String, data: Data) {
        let (fd, path) = try openVerifiedDescriptor(
            rawString: rawString, allowedRoots: allowedRoots)
        defer { Darwin.close(fd) }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= limit {
            let toRead = min(buffer.count, limit + 1 - data.count)
            let count = buffer.withUnsafeMutableBytes { raw in
                Darwin.read(fd, raw.baseAddress, toRead)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw CLIError.inputUnreadable(path: path)
            }
            if count == 0 { break }
            data.append(buffer, count: count)
        }
        guard data.count <= limit else {
            throw CLIError.inputTooLarge(path: path)
        }
        return (path, data)
    }

    private static func openVerifiedDescriptor(
        rawString: String?,
        allowedRoots: [URL]
    ) throws -> (fd: Int32, path: String) {
        guard let rawString else { throw CLIError.clipboardPathEmpty }
        let trimmed = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CLIError.clipboardPathEmpty }
        guard trimmed.hasPrefix("/"),
            !trimmed.contains("\0"),
            !trimmed.contains("\n"),
            !trimmed.contains("\r")
        else {
            throw CLIError.clipboardPathInvalid
        }

        let canonicalRoots = canonicalRootPrefixes(allowedRoots)
        let candidate = URL(fileURLWithPath: trimmed).standardizedFileURL
        let resolvedPath = canonicalPath(for: candidate)

        guard canonicalRoots.contains(where: { resolvedPath.hasPrefix($0) }) else {
            throw CLIError.clipboardPathOutsideTemporaryDirectory
        }

        let fd = Darwin.open(resolvedPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ELOOP {
                throw CLIError.clipboardPathOutsideTemporaryDirectory
            }
            throw CLIError.inputUnreadable(path: resolvedPath)
        }

        var st = stat()
        guard Darwin.fstat(fd, &st) == 0 else {
            Darwin.close(fd)
            throw CLIError.inputUnreadable(path: resolvedPath)
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            throw CLIError.inputUnreadable(path: resolvedPath)
        }
        // Reject files owned by another user or hard-linked from outside temp storage.
        guard st.st_uid == Darwin.getuid(), st.st_nlink == 1 else {
            Darwin.close(fd)
            throw CLIError.clipboardPathOutsideTemporaryDirectory
        }

        // Re-verify canonical containment on the open descriptor via F_GETPATH.
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let fcntlResult = pathBuffer.withUnsafeMutableBufferPointer { ptr -> Int32 in
            guard let base = ptr.baseAddress else { return -1 }
            return Darwin.fcntl(fd, F_GETPATH, base)
        }
        guard fcntlResult == 0 else {
            Darwin.close(fd)
            throw CLIError.inputUnreadable(path: resolvedPath)
        }
        let actualPath = pathBuffer.withUnsafeBufferPointer { ptr -> String in
            let bytes = ptr.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            return String(decoding: bytes, as: UTF8.self)
        }
        guard canonicalRoots.contains(where: { actualPath.hasPrefix($0) }) else {
            Darwin.close(fd)
            throw CLIError.clipboardPathOutsideTemporaryDirectory
        }
        return (fd, actualPath)
    }

    /// Resolves each allowed root through POSIX `realpath` so prefixes match the
    /// `/private/var/...` paths returned by `F_GETPATH` (Foundation strips `/private`).
    private static func canonicalRootPrefixes(_ roots: [URL]) -> [String] {
        var prefixes: [String] = []
        for root in roots {
            let raw = root.standardizedFileURL.path
            let canonical = realPath(raw) ?? root.resolvingSymlinksInPath().standardizedFileURL.path
            let prefix = canonical.hasSuffix("/") ? canonical : canonical + "/"
            if !prefixes.contains(prefix) { prefixes.append(prefix) }
        }
        return prefixes
    }

    private static func canonicalPath(for url: URL) -> String {
        if let direct = realPath(url.path) { return direct }
        let parent = url.deletingLastPathComponent()
        if let parentReal = realPath(parent.path) {
            return URL(fileURLWithPath: parentReal)
                .appendingPathComponent(url.lastPathComponent).path
        }
        return url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { Darwin.free(resolved) }
        return String(cString: resolved)
    }

    private static func darwinUserTempDirectory() -> String? {
        let required = Darwin.confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard required > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: required)
        let written = Darwin.confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, required)
        guard written > 0 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let path = String(decoding: bytes, as: UTF8.self)
        return path.isEmpty ? nil : path
    }
}
