import Foundation

/// What this device remembers about the TV.
struct PairedTV: Codable {
    var id: String
    var name: String
    var secret: String
    /// SHA-256 of the TV's certificate. Any other certificate is refused.
    var fingerprint: String

    private static let name = "tv"

    static func load() -> PairedTV? {
        Keychain.data(name).flatMap { try? JSONDecoder().decode(PairedTV.self, from: $0) }
    }

    static func save(_ tv: PairedTV?) {
        Keychain.set(tv.flatMap { try? JSONEncoder().encode($0) }, for: name)
    }
}
