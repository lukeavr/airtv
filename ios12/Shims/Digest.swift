import CommonCrypto
import Foundation

extension Old {
    /// The SHA-256 of a text, in lowercase hex.
    static func digest(_ text: String) -> String {
        let bytes = Array(text.utf8)
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256(bytes, CC_LONG(bytes.count), &result)
        return result.map { String(format: "%02x", $0) }.joined()
    }
}
