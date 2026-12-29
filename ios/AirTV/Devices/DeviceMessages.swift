import CryptoKit
import Foundation

/// Messages between this person's own iPhones and iPads. They use the same envelope as those to a TV, and the same state and handoff.
enum DeviceMessage {
    static let service = "_airtv-device._tcp"
    /// Devices with another version leave each other alone.
    static let version = "3"

    /// The device that wants control sends a random text, and tags of the keys that its TVs gave it (see `DeviceKeys`).
    struct Hello: Codable { var nonce: String; var time: Double; var groups: [String] }
    /// The device that is asked names the keys that it has too, and shows that it has all of those, with a random text of its own and its clock.
    /// Without any, the proof is empty.
    struct Challenge: Codable { var nonce: String; var proof: String; var time: Double; var groups: [String] }
    /// The device that wants control shows the same.
    struct Answer: Codable { var proof: String }

    struct TV: Codable, Equatable, Identifiable { var id: String; var name: String; var symbol: String }

    struct About: Codable, Equatable {
        var name: String
        var symbol: String
        /// From 0 to 1.
        var volume: Double
        /// AirTV is on screen, so a video can be opened there.
        var isOnScreen: Bool
        /// It tells Trakt about what plays there.
        var trakt: Bool
        /// The TVs it can move its video to, of those that the other device is linked to as well. The main one comes first.
        var tvs: [TV]
        /// How far its video has got on its way to a TV.
        var step: String?
        var notice: String?
    }

    /// Asks the device to move its video to one of its TVs, and says that it has.
    struct Move: Codable { var tv: String }

    struct Command: Codable {
        var action: String
        var number: Double?
        var text: String?

        init(_ action: String, _ value: Message.Control.Value? = nil) {
            self.action = action
            switch value {
            case .number(let value): number = value
            case .text(let value): text = value
            case nil: break
            }
        }
    }

    static func nonce() -> String { (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined() }
    static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }

    /// Shows that a device knows the key without sending it. The certificate is part of it, so nobody can pass it on from another connection.
    static func proof(_ side: String, key: String, hello: String, challenge: String, fingerprint: String) -> String {
        let text = ["AirTV device", side, hello, challenge, fingerprint].joined(separator: "|")
        return sign(text, with: key)
    }

    static func sign(_ text: String, with key: String) -> String {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: Data(key.utf8))).map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ type: String, _ body: some Encodable, id: String = UUID().uuidString) -> Data? {
        try? JSONEncoder().encode(Message.Envelope(type: type, id: id, body: body))
    }

    static func header(of data: Data) -> Message.Header? { try? JSONDecoder().decode(Message.Header.self, from: data) }

    static func body<Body: Decodable>(_ type: Body.Type, _ data: Data) -> Body? {
        try? JSONDecoder().decode(Message.Content<Body>.self, from: data).body
    }
}
