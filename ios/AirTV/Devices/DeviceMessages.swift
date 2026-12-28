import CryptoKit
import Foundation

/// Messages between an iPad and an iPhone, for the test in which one controls the other. They use the same envelope as those to a TV.
enum DeviceMessage {
    static let service = "_airtv-device._tcp"

    /// The device that wants control sends a random text.
    struct Hello: Codable { var nonce: String }
    /// The device that plays shows that it has the same TorBox key, with a random text of its own.
    struct Challenge: Codable { var nonce: String; var proof: String }
    /// The device that wants control shows the same.
    struct Answer: Codable { var proof: String }

    struct State: Codable {
        var name: String
        var title: String
        var isPaused: Bool
        var position: Double
        var duration: Double
        /// From 0 to 1.
        var volume: Double
        /// How long the video has been open, in seconds.
        var age: Double
        /// `screen`, `window` for the small window, or `away`.
        var place: String
    }

    struct Control: Codable { var action: String; var value: Double? }

    static func nonce() -> String { (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined() }

    /// Shows that a device knows the TorBox key without sending it. The certificate is part of it, so nobody can pass it on from another connection.
    static func proof(_ side: String, key: String, hello: String, challenge: String, fingerprint: String) -> String {
        let text = ["AirTV device", side, hello, challenge, fingerprint].joined(separator: "|")
        return HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(key.utf8)))
            .map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ type: String, _ body: some Encodable) -> Data? {
        try? JSONEncoder().encode(Message.Envelope(type: type, id: UUID().uuidString, body: body))
    }

    static func type(of data: Data) -> String? { try? JSONDecoder().decode(Message.Header.self, from: data).type }

    static func body<Body: Decodable>(_ type: Body.Type, _ data: Data) -> Body? {
        try? JSONDecoder().decode(Message.Content<Body>.self, from: data).body
    }
}
