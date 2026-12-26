import Foundation

/// Checks on untrusted text compare ASCII names and delimiters, and a scalar that fuses with its
/// neighbor into one `Character` hides them.
extension String {
    /// The text without those scalars. With `keepingAccents`, a mark that spells an accented
    /// letter stays, so decomposed prose scans like precomposed prose.
    public nonisolated func droppingJoiningScalars(keepingAccents: Bool = true) -> String {
        var text = self
        text.makeContiguousUTF8()
        guard text.utf8.contains(where: { $0 >= 0x80 }) else { return text }
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.joinsNeighbors {
                guard keepingAccents, let base = kept.last, scalar.spellsAccent(on: base) else {
                    continue
                }
            }
            kept.append(scalar)
        }
        return String(kept)
    }

    /// The last component of a path written in either platform's syntax.
    public nonisolated var pathLeaf: String? {
        unicodeScalars.split { $0 == "/" || $0 == "\\" }.last.map { String(Substring($0)) }
    }
}

extension Unicode.Scalar {
    fileprivate nonisolated var joinsNeighbors: Bool {
        guard !isASCII else { return false }
        if properties.isGraphemeExtend || properties.isEmojiModifier { return true }
        switch properties.generalCategory {
        case .format, .spacingMark: return true
        // The few prepending letters, which fuse with the character after them.
        default:
            return (value == 0x0D4E || (0x111C2...0x11F02).contains(value))
                && "\(self)a".count == 1
        }
    }

    fileprivate nonisolated func spellsAccent(on base: Unicode.Scalar) -> Bool {
        base.isASCII && base.properties.isAlphabetic
            && "\(base)\(self)".precomposedStringWithCanonicalMapping.unicodeScalars.count == 1
    }
}
