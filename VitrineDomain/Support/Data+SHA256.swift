import CryptoKit
import Foundation

extension Data {
    /// Lowercase 64-character hexadecimal SHA-256 digest.
    nonisolated public var sha256Hex: String {
        SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined()
    }
}
