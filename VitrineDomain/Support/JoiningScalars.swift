import Foundation

/// Checks on untrusted text compare ASCII names and delimiters, and a scalar that fuses with its
/// neighbor into one `Character` hides them. Readings without those scalars only ever add to
/// what the text as typed yields, and are never shown.
extension String {
    /// The text without its joining scalars, or nil when it has none to drop. With
    /// `keepingAccents`, a mark that spells an accented letter stays, so decomposed prose
    /// reads like precomposed prose.
    public nonisolated func droppingJoiningScalars(keepingAccents: Bool = true) -> String? {
        var text = self
        // Joining scalars start at U+0300, so most lines are ruled out by their bytes.
        guard text.withUTF8({ $0.contains { $0 >= 0xCC } }),
            text.unicodeScalars.contains(where: \.joinsNeighbors)
        else { return nil }
        var kept = String.UnicodeScalarView()
        var dropped = false
        for scalar in text.unicodeScalars {
            if scalar.joinsNeighbors,
                !(keepingAccents && kept.last.map(scalar.spellsAccent(on:)) == true)
            {
                dropped = true
            } else {
                kept.append(scalar)
            }
        }
        return dropped ? String(kept) : nil
    }

    /// The last component of a path written in either platform's syntax.
    public nonisolated var pathLeaf: String? {
        unicodeScalars.split { $0 == "/" || $0 == "\\" }.last.map { String(Substring($0)) }
    }
}

extension Unicode.Scalar {
    fileprivate nonisolated var joinsNeighbors: Bool {
        switch value {
        // Latin-1, symbols, box drawing, CJK, Hangul and private use hold none.
        case 0..<0x300, 0x2100..<0x2C00, 0x3400..<0xA000, 0xAC00..<0xF900: false
        // An enclosing keycap draws another symbol, so `1⃣.2⃣` is no address.
        case 0x20E3: false
        // The joiner, emoji modifiers, and the signs that fuse with the character after them.
        case 0x200D, 0x1F3FB...0x1F3FF, 0x600...0x605, 0x6DD, 0x70F, 0x890, 0x891, 0x8E2, 0xD4E,
            0x110BD, 0x110CD, 0x111C2, 0x111C3, 0x113D1, 0x1193F, 0x11941, 0x11A3A,
            0x11A84...0x11A89, 0x11D46, 0x11F02:
            true
        default: properties.isGraphemeExtend || properties.generalCategory == .spacingMark
        }
    }

    fileprivate nonisolated func spellsAccent(on base: Unicode.Scalar) -> Bool {
        base.isASCII && base.properties.isAlphabetic
            && "\(base)\(self)".precomposedStringWithCanonicalMapping.unicodeScalars.count == 1
    }
}
