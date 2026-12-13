import Foundation

extension SecretScanner {
    /// Email addresses, IP addresses and card numbers. Reserved documentation values
    /// (example.com, 192.0.2.0/24, 2001:db8::/32), loopback and unspecified addresses are
    /// skipped, since sample code is full of them and they identify no one.
    enum PersonalData {
        static func kinds(in line: String, range: NSRange) -> [String] {
            // Most code lines can't hold any candidate, so one byte pass skips the regexes.
            var hasAt = false
            var colons = 0
            var dots = 0
            var digits = 0
            for byte in line.utf8 {
                switch byte {
                case UInt8(ascii: "@"): hasAt = true
                case UInt8(ascii: ":"): colons += 1
                case UInt8(ascii: "."): dots += 1
                case UInt8(ascii: "0")...UInt8(ascii: "9"): digits += 1
                default: break
                }
            }
            let source = line as NSString
            func found(_ regex: NSRegularExpression, _ accepts: (String) -> Bool) -> Bool {
                var accepted = false
                regex.enumerateMatches(in: line, range: range) { match, _, stop in
                    guard let match, accepts(source.substring(with: match.range)) else { return }
                    accepted = true
                    stop.pointee = true
                }
                return accepted
            }
            var kinds: [String] = []
            if hasAt, dots > 0, found(email, isPersonalEmail) { kinds.append("email-address") }
            if (dots >= 3 && digits >= 4 && found(ipv4, isPersonalIPv4))
                || (colons >= 2 && found(ipv6, isPersonalIPv6))
            {
                kinds.append("ip-address")
            }
            if digits >= 13, found(card, isCardNumber) { kinds.append("card-number") }
            return kinds
        }

        // Each candidate starts only where the previous character cannot extend it, so a
        // long run is tried once rather than at every position.
        private static let email = expression(
            #"(?<![A-Za-z0-9._%+-])[A-Za-z0-9._%+-]{1,64}@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.){1,8}[A-Za-z]{2,24}(?![A-Za-z0-9-])"#
        )
        private static let ipv4 = expression(
            #"(?<![A-Za-z0-9.])(?:(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(?![0-9]|\.[0-9])"#
        )
        // Letters around the candidate rule out `std::map`-style paths; parsing decides.
        private static let ipv6 = expression(
            #"(?<![A-Za-z0-9_:.])(?:[0-9A-Fa-f]{0,4}:){2,7}[0-9A-Fa-f]{0,4}(?![A-Za-z0-9_:])"#)
        private static let card = expression(
            #"(?<![A-Za-z0-9_.])(?:[0-9][ -]?){12,18}[0-9](?![A-Za-z0-9_]|\.[0-9])"#)

        private static let reservedDomains: Set<String> = [
            "example.com", "example.net", "example.org", "localhost",
        ]
        private static let reservedSuffixes = [".example", ".test", ".invalid", ".localhost"]
        // `icon@2x.png` names an image asset, and a file extension is no top-level domain.
        private static let fileExtensions: Set<String> = [
            "png", "jpg", "jpeg", "gif", "svg", "pdf", "heic", "webp", "tiff", "json", "swift",
        ]

        private static func isPersonalEmail(_ address: String) -> Bool {
            guard let at = address.lastIndex(of: "@") else { return false }
            let local = address[..<at]
            let domain = address[address.index(after: at)...].lowercased()
            let labels = domain.split(separator: ".")
            guard let topLevel = labels.last, !fileExtensions.contains(String(topLevel)) else {
                return false
            }
            if let first = labels.first, first.count > 1, first.last == "x",
                first.dropLast().allSatisfy(\.isNumber)
            {
                return false
            }
            // `git@github.com:owner/repo` is a remote, not a person.
            if local == "git" { return false }
            return !reservedSuffixes.contains(where: domain.hasSuffix)
                && !reservedDomains.contains { domain == $0 || domain.hasSuffix("." + $0) }
        }

        private static func isPersonalIPv4(_ text: String) -> Bool {
            let octets = text.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { return false }
            switch (octets[0], octets[1], octets[2]) {
            case (0, _, _), (127, _, _): return false
            case (192, 0, 2), (198, 51, 100), (203, 0, 113): return false
            // Multicast, reserved and broadcast; every netmask such as 255.255.255.0 falls here.
            case (224...255, _, _): return false
            default: return true
            }
        }

        private static func isPersonalIPv6(_ text: String) -> Bool {
            guard let bytes = PrivateHostPolicy.ipv6Bytes(from: text) else { return false }
            if bytes.starts(with: [0x20, 0x01, 0x0D, 0xB8]) { return false }
            // Only global, unique-local and link-local space names a host, which also keeps
            // `abc::def` paths and `data[1024::2]` slices out.
            let first = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
            return (0x2000...0x3FFF).contains(first) || (0xFC00...0xFDFF).contains(first)
                || (0xFE80...0xFEBF).contains(first)
        }

        /// A run can trail into an expiry or CVC (`4242 … 4242 12/27`), so each group
        /// boundary is tried as the end of the card.
        private static func isCardNumber(_ text: String) -> Bool {
            var digits: [Int] = []
            var ends: [Int] = []
            for character in text {
                if let digit = character.wholeNumberValue {
                    digits.append(digit)
                } else if !digits.isEmpty {
                    ends.append(digits.count)
                }
            }
            ends.append(digits.count)
            return ends.reversed().contains { isCard(Array(digits.prefix($0))) }
        }

        /// A known issuer prefix and length, and a valid Luhn check digit.
        private static func isCard(_ digits: [Int]) -> Bool {
            guard (13...19).contains(digits.count), hasIssuerPrefix(digits) else { return false }
            var sum = 0
            for (offset, digit) in digits.reversed().enumerated() {
                let value = offset.isMultiple(of: 2) ? digit : digit * 2
                sum += value > 9 ? value - 9 : value
            }
            return sum.isMultiple(of: 10)
        }

        private static func hasIssuerPrefix(_ digits: [Int]) -> Bool {
            func prefix(_ count: Int) -> Int { digits.prefix(count).reduce(0) { $0 * 10 + $1 } }
            let length = digits.count
            switch prefix(1) {
            case 4: return [13, 16, 19].contains(length)
            case 5: return (51...55).contains(prefix(2)) && length == 16
            case 2: return (2221...2720).contains(prefix(4)) && length == 16
            case 3:
                if [34, 37].contains(prefix(2)) { return length == 15 }
                if (3528...3589).contains(prefix(4)) { return length >= 16 }
                return ((300...305).contains(prefix(3)) || [36, 38, 39].contains(prefix(2)))
                    && length >= 14
            case 6:
                return
                    (prefix(4) == 6011 || prefix(2) == 65 || prefix(2) == 62
                    || (644...649).contains(prefix(3))) && length >= 16
            default: return false
            }
        }
    }
}
