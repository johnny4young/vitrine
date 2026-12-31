import Foundation

/// A color named by an ANSI SGR sequence, resolved to a concrete color later by
/// `ANSIPalette`. Keeping the name (not the color) here lets the parser stay a
/// pure, AppKit-free value transform that is fully unit-testable.
public enum ANSIColor: Equatable, Hashable, Sendable {
    /// The terminal's default foreground or background.
    case `default`
    /// A palette index: 0–7 standard, 8–15 bright, 16–231 the 6×6×6 cube,
    /// 232–255 the grayscale ramp.
    case indexed(Int)
    /// A 24-bit truecolor (`38;2;r;g;b` / `48;2;r;g;b`).
    case rgb(UInt8, UInt8, UInt8)
}

/// The visual style carried by a run of terminal text, accumulated from SGR codes.
public struct ANSIStyle: Equatable, Hashable, Sendable {
    public var foreground: ANSIColor = .default
    public var background: ANSIColor = .default
    public var bold = false
    public var dim = false
    public var italic = false
    public var underline = false
    public var strikethrough = false
    /// Swap foreground and background (SGR 7); applied by `ANSIPalette` at render time.
    public var inverse = false
    /// The target of an OSC 8 hyperlink covering this run, or `nil` when the run is
    /// not linked. OSC 8 is independent of SGR — it opens with `ESC]8;;URI` and closes
    /// with an empty-URI `ESC]8;;`, and survives SGR resets in between — so it lives on
    /// the style only to ride along the run split, not as an SGR attribute.
    public var hyperlink: String?
    /// Marks the zero-advance glyph of a bar cursor. Never set by a parsed sequence.
    public var isCursorBar = false

    public init(
        foreground: ANSIColor = .default,
        background: ANSIColor = .default,
        bold: Bool = false,
        dim: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        strikethrough: Bool = false,
        inverse: Bool = false,
        hyperlink: String? = nil
    ) {
        self.foreground = foreground
        self.background = background
        self.bold = bold
        self.dim = dim
        self.italic = italic
        self.underline = underline
        self.strikethrough = strikethrough
        self.inverse = inverse
        self.hyperlink = hyperlink
    }
}

/// A maximal run of text that shares one style.
public struct ANSIRun: Equatable, Sendable {
    public var text: String
    public var style: ANSIStyle

    public init(text: String, style: ANSIStyle) {
        self.text = text
        self.style = style
    }
}

/// Parses terminal output containing ANSI escape sequences into styled text runs.
///
/// Pure and AppKit-free: it resolves *which* style applies to each run from the SGR
/// (Select Graphic Rendition) codes, but not the concrete colors — `ANSIPalette`
/// maps `ANSIColor` to real colors at render time. Non-SGR control sequences (cursor
/// moves, screen clears, OSC window titles) are stripped so pasted output renders as
/// plain styled text, and malformed or truncated escapes are dropped without
/// corrupting the surrounding characters.
public enum ANSIParser {
    /// Whether `text` carries an ESC control byte — the cheap signal that it is
    /// terminal output (ANSI) rather than plain source code.
    public static func containsANSI(_ text: String) -> Bool {
        text.unicodeScalars.contains("\u{1B}")
    }

    /// Splits `text` into styled runs, applying SGR codes and stripping every other
    /// escape sequence. The runs concatenated back together equal the input with all
    /// escape sequences removed.
    public static func parse(_ text: String) -> [ANSIRun] {
        let scalars = Array(text.unicodeScalars)
        var runs: [ANSIRun] = []
        var style = ANSIStyle()
        var current = String.UnicodeScalarView()
        var index = 0

        func flush() {
            guard !current.isEmpty else { return }
            runs.append(ANSIRun(text: String(current), style: style))
            current = String.UnicodeScalarView()
        }

        while index < scalars.count {
            let scalar = scalars[index]
            guard scalar == "\u{1B}" else {
                current.append(scalar)
                index += 1
                continue
            }
            // An escape: classify the sequence and consume it.
            guard index + 1 < scalars.count else { break }  // lone trailing ESC → drop
            let next = scalars[index + 1]
            switch next {
            case "[":  // CSI — control sequence (SGR is the only one with a text effect)
                let (params, finalByte, end) = Self.scanCSI(scalars, from: index + 2)
                if finalByte == "m", !Self.hasPrivateParameterPrefix(params) {
                    flush()
                    style = Self.applySGR(params, to: style)
                }
                index = end
            case "]":  // OSC — extract an OSC 8 hyperlink; strip every other OSC body.
                let (body, end) = Self.scanOSC(scalars, from: index + 2)
                if let uri = Self.hyperlinkURI(fromOSC: body) {
                    flush()
                    style.hyperlink = uri.isEmpty ? nil : uri
                }
                index = end
            default:
                // DCS/SOS/PM/APC carry a *string body* to a terminator: command data
                // (sixel, kitty graphics, tmux passthrough), never text. Dropped as a
                // two-byte escape, the introducer vanishes and the body prints.
                if Self.isStringSequenceIntroducer(next) {
                    index = Self.skipStringSequence(scalars, from: index + 2)
                    continue
                }
                // A charset designation or other escape with intermediate bytes
                // (0x20–0x2F, e.g. `ESC (B` emitted by `tput sgr0`) consumes the
                // intermediates plus the final byte — mirroring the grid emulator in
                // `TerminalScreen.feed` — so no stray final byte leaks into the text.
                // Any other two-byte escape (`ESC <byte>`) drops both bytes.
                if (0x20...0x2F).contains(next.value) {
                    var cursor = index + 1
                    while cursor < scalars.count, (0x20...0x2F).contains(scalars[cursor].value) {
                        cursor += 1
                    }
                    index = cursor < scalars.count ? cursor + 1 : cursor
                } else {
                    index += 2
                }
            }
        }
        flush()
        return runs
    }

    // MARK: - Sequence scanning

    /// Whether a CSI parameter string opens with a private-use marker (`<`, `=`, `>`,
    /// or `?`).
    ///
    /// These mark vendor and DEC-private sequences — xterm's `ESC[>4;1m`
    /// (modifyOtherKeys, which tmux emits), `ESC[=c` device queries, `ESC[?1049h` — that
    /// share final bytes with standard controls but mean something else entirely.
    /// Executed as standard, `>4;1m` and `?4;1m` alike ghost-apply bold (the marked
    /// first field is ignored, the trailing `1` is not) and a private cursor final moves
    /// the cursor. A static capture has no terminal to answer any of them.
    ///
    /// `?` belongs here even though it is *also* meaningful: the grid emulator and the
    /// router both branch on `params.hasPrefix("?")` **before** consulting this
    /// predicate, so DECSET modes still drive the alternate screen. Only the SGR path —
    /// which has no private branch of its own — is affected, which is exactly where the
    /// ghost-styling happened.
    public static func hasPrivateParameterPrefix(_ params: String) -> Bool {
        guard let first = params.unicodeScalars.first else { return false }
        return first == "<" || first == "=" || first == ">" || first == "?"
    }

    /// Whether the byte after ESC opens a *string* sequence — DCS (`P`), SOS (`X`),
    /// PM (`^`), or APC (`_`) — whose body is data addressed to the terminal (sixel,
    /// kitty graphics, tmux passthrough), never text. Treated as a two-byte escape,
    /// the introducer is dropped and the whole body leaks into the rendered image.
    public static func isStringSequenceIntroducer(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "P" || scalar == "X" || scalar == "^" || scalar == "_"
    }

    /// Skips a DCS/SOS/PM/APC body starting just past its introducer, returning the
    /// index just past its ST terminator (`ESC \`).
    ///
    /// **ST only** — unlike OSC, which also accepts BEL as an xterm extension. These
    /// bodies carry binary-ish command payloads (sixel data, a kitty graphics blob) and
    /// tmux passthrough wraps whole inner sequences, so a raw `BEL` byte inside one is
    /// ordinary content: ending the scan there would spill the remaining payload into
    /// the image as text, and would truncate a passthrough carrying a BEL-terminated
    /// inner OSC.
    ///
    /// An unterminated body at end of input is consumed rather than spilled — a
    /// truncated capture drops half a payload instead of printing it.
    public static func skipStringSequence(_ scalars: [Unicode.Scalar], from start: Int) -> Int {
        var cursor = start
        while cursor < scalars.count {
            if scalars[cursor] == "\u{1B}", cursor + 1 < scalars.count,
                scalars[cursor + 1] == "\\"
            {
                return cursor + 2
            }
            cursor += 1
        }
        return cursor
    }

    /// Scans a CSI body starting at `start` (just past `ESC[`): parameter/intermediate
    /// bytes (0x20–0x3F) up to the final byte (0x40–0x7E). Returns the parameter
    /// string, the final byte (or `nil` if the input ran out), and the index just
    /// past the sequence.
    ///
    /// Internal (not private) so the grid emulator (`TerminalScreen`) can reuse the same
    /// scanner to dispatch cursor-positioning sequences, keeping one parser of the wire
    /// format.
    public static func scanCSI(
        _ scalars: [Unicode.Scalar], from start: Int
    )
        -> (params: String, finalByte: Unicode.Scalar?, end: Int)
    {
        var params = String.UnicodeScalarView()
        var cursor = start
        while cursor < scalars.count {
            let value = scalars[cursor].value
            if value >= 0x40 && value <= 0x7E {  // final byte
                return (String(params), scalars[cursor], cursor + 1)
            }
            if value < 0x20 {
                // A C0 control (`\n`, `\r`, BEL) inside a CSI body means the sequence
                // was truncated or interleaved; a real terminal executes the control
                // rather than swallowing it into the parameters. Abort the sequence
                // and leave the control byte for the caller to process as text.
                return (String(params), nil, cursor)
            }
            params.append(scalars[cursor])
            cursor += 1
        }
        return (String(params), nil, cursor)  // truncated — consume to end
    }

    /// Scans an OSC sequence's body, terminated by BEL (`\u{7}`) or ST (`ESC \`).
    /// Returns the body (the bytes between `ESC]` and the terminator) and the index
    /// just past the terminator (or end of input). The caller decides what to do with
    /// the body — OSC 8 carries a hyperlink, every other OSC is dropped.
    public static func scanOSC(
        _ scalars: [Unicode.Scalar], from start: Int
    ) -> (body: String, end: Int) {
        var body = String.UnicodeScalarView()
        var cursor = start
        while cursor < scalars.count {
            if scalars[cursor] == "\u{07}" { return (String(body), cursor + 1) }
            if scalars[cursor] == "\u{1B}", cursor + 1 < scalars.count, scalars[cursor + 1] == "\\"
            {
                return (String(body), cursor + 2)
            }
            body.append(scalars[cursor])
            cursor += 1
        }
        return (String(body), cursor)
    }

    /// Reads the URI from an OSC 8 hyperlink body, or `nil` when `body` is some other
    /// OSC sequence (window title, color query, …) that carries no link.
    ///
    /// OSC 8 is `8 ; params ; URI`: the params field holds optional `key=value` pairs
    /// (usually empty, e.g. `id=…`) and the URI is everything after the second `;` — so
    /// a URI containing its own `;` (a query string) survives. A closing hyperlink is
    /// `8 ; ; ` with an empty URI, which the caller reads as "clear the link".
    ///
    /// Only a well-formed body with both `;` separators is treated as OSC 8; a truncated
    /// `8` or `8;` (or any non-`8` OSC) returns `nil` so a malformed sequence never
    /// clears an open link or splits a run.
    public static func hyperlinkURI(fromOSC body: String) -> String? {
        guard body.hasPrefix("8;") else { return nil }
        let fields = body.split(separator: ";", maxSplits: 2, omittingEmptySubsequences: false)
        guard fields.count >= 3 else { return nil }
        return String(fields[2])
    }

    // MARK: - SGR application

    /// Applies one SGR sequence's parameters to `style`. An empty parameter string is
    /// `ESC[m`, equivalent to `ESC[0m` (full reset). Supports both semicolon (`38;2;r;g;b`)
    /// and ITU T.416 colon subparameter forms (`38:2::r:g:b`, `38:5:n`, `4:3`).
    public static func applySGR(_ params: String, to style: ANSIStyle) -> ANSIStyle {
        var style = style
        let tokens: [Substring] =
            params.isEmpty ? ["0"] : params.split(separator: ";", omittingEmptySubsequences: false)
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token.contains(":") {
                applyColonSGR(token, to: &style)
                index += 1
                continue
            }
            let code = token.isEmpty ? 0 : (Int(token) ?? -1)
            switch code {
            case 0:
                // An SGR reset clears the graphic rendition but not an open OSC 8
                // hyperlink — only its closing sequence does — so carry the link across.
                let hyperlink = style.hyperlink
                style = ANSIStyle()
                style.hyperlink = hyperlink
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 7: style.inverse = true
            case 9: style.strikethrough = true
            case 22:
                style.bold = false
                style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 29: style.strikethrough = false
            case 30...37: style.foreground = .indexed(code - 30)
            case 39: style.foreground = .default
            case 40...47: style.background = .indexed(code - 40)
            case 49: style.background = .default
            case 90...97: style.foreground = .indexed(code - 90 + 8)
            case 100...107: style.background = .indexed(code - 100 + 8)
            case 38, 48:
                // Extended color: `38;5;n` (indexed) or `38;2;r;g;b` (truecolor); 48 = bg.
                let setForeground = code == 38
                guard index + 1 < tokens.count else {
                    index += 1
                    continue
                }
                let mode = tokens[index + 1].isEmpty ? 0 : (Int(tokens[index + 1]) ?? -1)
                if mode == 5, index + 2 < tokens.count {
                    if let value = parseOptionalSGRNumber(tokens[index + 2]) {
                        let resolved = ANSIColor.indexed(max(0, min(255, value)))
                        if setForeground {
                            style.foreground = resolved
                        } else {
                            style.background = resolved
                        }
                    }
                    index += 2
                } else if mode == 2, index + 4 < tokens.count {
                    if let r = parseOptionalSGRNumber(tokens[index + 2]),
                        let g = parseOptionalSGRNumber(tokens[index + 3]),
                        let b = parseOptionalSGRNumber(tokens[index + 4])
                    {
                        let resolved = ANSIColor.rgb(
                            UInt8(clamping: r), UInt8(clamping: g), UInt8(clamping: b))
                        if setForeground {
                            style.foreground = resolved
                        } else {
                            style.background = resolved
                        }
                    }
                    index += 4
                }
            default:
                break  // unsupported SGR (blink, conceal, framed, …) — ignored for now
            }
            index += 1
        }
        return style
    }

    private static func parseOptionalSGRNumber(_ token: Substring) -> Int? {
        token.isEmpty ? 0 : Int(token)
    }

    private static func applyColonSGR(_ token: Substring, to style: inout ANSIStyle) {
        let parts = token.split(separator: ":", omittingEmptySubsequences: false)
        guard let head = parts.first.flatMap({ Int($0) }) else { return }
        switch head {
        case 4:
            // Underline substyle: `4:0` off; `4:1`..`4:5` (straight, double, curly, dotted, dashed).
            let sub = parts.count > 1 ? (parts[1].isEmpty ? 0 : (Int(parts[1]) ?? -1)) : 1
            if sub == 0 {
                style.underline = false
            } else if (1...5).contains(sub) {
                style.underline = true
            }
        case 38, 48:
            guard parts.count >= 3, let mode = Int(parts[1]) else { return }
            let setForeground = head == 38
            let resolved: ANSIColor?
            if mode == 5, let idx = parseOptionalSGRNumber(parts[2]) {
                resolved = .indexed(max(0, min(255, idx)))
            } else if mode == 2, parts.count >= 6,
                let r = parseOptionalSGRNumber(parts[3]),
                let g = parseOptionalSGRNumber(parts[4]),
                let b = parseOptionalSGRNumber(parts[5])
            {
                // Standard ITU T.416 form includes a colorspace slot: `38:2:<cs>:r:g:b`.
                resolved = .rgb(UInt8(clamping: r), UInt8(clamping: g), UInt8(clamping: b))
            } else if mode == 2, parts.count == 5, parts[2].isEmpty,
                let r = parseOptionalSGRNumber(parts[3]),
                let g = parseOptionalSGRNumber(parts[4])
            {
                // ITU T.416 with empty colorspace and omitted trailing blue channel (`38:2::r:g`).
                resolved = .rgb(UInt8(clamping: r), UInt8(clamping: g), 0)
            } else if mode == 2, parts.count == 5, !parts[2].isEmpty,
                let r = Int(parts[2]),
                let g = parseOptionalSGRNumber(parts[3]),
                let b = parseOptionalSGRNumber(parts[4])
            {
                // Shorthand without colorspace slot: `38:2:r:g:b`.
                resolved = .rgb(UInt8(clamping: r), UInt8(clamping: g), UInt8(clamping: b))
            } else {
                resolved = nil
            }
            if let resolved {
                if setForeground {
                    style.foreground = resolved
                } else {
                    style.background = resolved
                }
            }
        default:
            break
        }
    }
}
