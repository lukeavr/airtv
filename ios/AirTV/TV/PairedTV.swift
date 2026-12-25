import Foundation

/// What this device remembers about the TV.
struct PairedTV: Codable, Equatable {
    var id: String
    var name: String
    var secret: String
    /// SHA-256 of the TV's certificate. Any other certificate is refused.
    var fingerprint: String
    /// Where the TV last answered.
    var host: String?
    var port: Int?
    /// When positions were last shared, in milliseconds on this device's clock.
    var synced: Double?
    /// Whether the TV is signed in to Trakt. Nil when it cannot be.
    var trakt: Bool?

    private static let name = "tv"

    static func load() -> PairedTV? {
        Keychain.data(name).flatMap { try? JSONDecoder().decode(PairedTV.self, from: $0) }
    }

    static func save(_ tv: PairedTV?) {
        Keychain.set(tv.flatMap { try? JSONEncoder().encode($0) }, for: name)
    }
}
