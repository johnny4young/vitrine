import Foundation

/// Parses asciinema recordings (`.cast`) into replayable terminal text.
///
/// An asciinema v2/v3 cast is JSON-lines: a header object (`{"version": 2, …}`)
/// followed by one event per line — `[time, type, data]` — where type `"o"` carries
/// the exact bytes the recorded session wrote to the terminal. Concatenating the
/// `"o"` payloads reproduces the session's final byte stream, which the existing
/// ANSI/terminal pipeline already knows how to render, so importing a recording
/// costs no new rendering code.
///
/// Pure and Foundation-only (no AppKit, no filesystem), so it is fully
/// unit-testable and compiles in the headless CLI target unchanged. Malformed
/// input returns `nil` rather than throwing: a `.cast`-named file that is not a
/// real recording falls back to the ordinary text-load path instead of erroring.
public enum AsciinemaCast {
    /// A parsed asciinema v2/v3 recording with normalized cumulative event timestamps.
    public struct Recording: Equatable, Sendable {
        public let version: Int
        public let width: Int
        public let height: Int
        public let idleTimeLimit: Double?
        public let events: [Event]

        public init(
            version: Int, width: Int, height: Int, idleTimeLimit: Double? = nil, events: [Event]
        ) {
            self.version = version
            self.width = width
            self.height = height
            self.idleTimeLimit = idleTimeLimit
            self.events = events
        }

        /// Concatenated `"o"` output payloads in playback order, avoiding a second parse.
        public var terminalText: String {
            var output = ""
            for event in events {
                if case .output(let payload) = event.kind {
                    output.append(payload)
                }
            }
            return output
        }
    }

    /// A single timed event from a `.cast` recording.
    public struct Event: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case output(String)
            case resize(columns: Int, rows: Int)
        }

        /// Cumulative offset from the start of the recording, in seconds.
        public let time: Double
        public let kind: Kind

        public init(time: Double, kind: Kind) {
            self.time = time
            self.kind = kind
        }
    }

    /// Default terminal dimensions when a v3 header omits `term.cols`/`term.rows`
    /// or a v2 header omits `width`/`height`.
    public static let defaultColumns = 80
    public static let defaultRows = 24

    /// Whether `filename` looks like an asciinema recording (a `.cast` extension,
    /// case-insensitive). Cheap filename gate so the JSONL parse only runs on
    /// files that claim to be recordings.
    public static func isCastFilename(_ filename: String) -> Bool {
        (filename as NSString).pathExtension.lowercased() == "cast"
    }

    /// Parses `text` into a timed v2/v3 recording preserving output (`"o"`) and resize
    /// (`"r"`) events with cumulative timestamps, or returns `nil` when the header is
    /// not a valid v2/v3 cast.
    ///
    /// Asciinema v2 stores absolute timestamps; v3 stores per-event intervals. Both are
    /// normalized to monotonically non-decreasing cumulative seconds so downstream
    /// playback treats v2 and v3 identically. Malformed event lines are skipped.
    public static func recording(from text: String) -> Recording? {
        var lines = text.split(omittingEmptySubsequences: true) {
            $0 == "\n" || $0 == "\r\n" || $0 == "\r"
        }[...]

        guard let headerLine = lines.first,
            let headerData = String(headerLine).data(using: .utf8),
            let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any],
            let version = jsonInt(header["version"]),
            version == 2 || version == 3
        else { return nil }
        lines = lines.dropFirst()

        let term = header["term"] as? [String: Any]
        let rawWidth =
            (version == 3 ? jsonInt(term?["cols"]) : nil)
            ?? jsonInt(header["width"])
            ?? defaultColumns
        let rawHeight =
            (version == 3 ? jsonInt(term?["rows"]) : nil)
            ?? jsonInt(header["height"])
            ?? defaultRows
        let width = max(1, min(rawWidth, 1000))
        let height = max(1, min(rawHeight, 1000))

        let rawIdle = jsonDouble(header["idle_time_limit"])
        let idleTimeLimit: Double? =
            if let rawIdle, rawIdle > 0 { rawIdle } else { nil }

        var events: [Event] = []
        var elapsed = 0.0
        for line in lines {
            guard let data = String(line).data(using: .utf8),
                let event = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
                event.count >= 3,
                let rawTime = jsonDouble(event[0]),
                let type = event[1] as? String,
                let payload = event[2] as? String
            else { continue }

            let timestamp: Double
            if version == 3 {
                elapsed += max(0, rawTime)
                timestamp = elapsed
            } else {
                let clamped = max(0, rawTime)
                elapsed = max(elapsed, clamped)
                timestamp = elapsed
            }

            switch type {
            case "o":
                events.append(Event(time: timestamp, kind: .output(payload)))
            case "r":
                if let size = parseResize(payload) {
                    events.append(
                        Event(
                            time: timestamp, kind: .resize(columns: size.columns, rows: size.rows))
                    )
                }
            default:
                break
            }
        }
        return Recording(
            version: version,
            width: width,
            height: height,
            idleTimeLimit: idleTimeLimit,
            events: events)
    }

    private static func parseResize(_ payload: String) -> (columns: Int, rows: Int)? {
        let parts = payload.lowercased().split(separator: "x", maxSplits: 2)
        guard parts.count == 2,
            let cols = Int(parts[0]),
            let rows = Int(parts[1]),
            cols > 0, rows > 0
        else { return nil }
        return (min(cols, 1000), min(rows, 1000))
    }

    private static func jsonInt(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, doubleValue.rounded(.towardZero) == doubleValue,
            doubleValue >= Double(Int.min), doubleValue <= Double(Int.max)
        else { return nil }
        return number.intValue
    }

    private static func jsonDouble(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
            CFGetTypeID(number) != CFBooleanGetTypeID()
        else { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite else { return nil }
        return doubleValue
    }

    /// Replays the recording in `text` to the terminal bytes it produced, or `nil`
    /// when `text` is not a valid v2/v3 cast (wrong header, not JSON-lines).
    ///
    /// Only `"o"` (output) events contribute bytes; input echoes (`"i"`), resizes
    /// (`"r"`), and markers (`"m"`) are timing/metadata and are skipped. A
    /// malformed *event* line is skipped rather than failing the whole file —
    /// recordings are occasionally truncated mid-write — but a malformed *header*
    /// rejects the file, so ordinary JSON never masquerades as a recording.
    public static func terminalText(from text: String) -> String? {
        // Split on line breaks only: JSON escapes CR and LF inside strings, but an event
        // may carry a raw U+2028, U+2029, or NEL that `isNewline` would cut in half.
        var lines = text.split(omittingEmptySubsequences: true) {
            $0 == "\n" || $0 == "\r\n" || $0 == "\r"
        }[...]

        guard let headerLine = lines.first,
            let headerData = String(headerLine).data(using: .utf8),
            let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any],
            let version = header["version"] as? Int,
            version == 2 || version == 3
        else { return nil }
        lines = lines.dropFirst()

        var output = ""
        for line in lines {
            guard let data = String(line).data(using: .utf8),
                let event = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
                event.count >= 3,
                let type = event[1] as? String,
                let payload = event[2] as? String
            else { continue }
            if type == "o" { output.append(payload) }
        }
        return output
    }
}
