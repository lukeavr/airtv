import Foundation

/// What this device remembers about a TV.
struct PairedTV: Codable, Equatable, Identifiable {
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
    /// `appletv` for an Apple TV. Nil for an LG TV.
    var kind: String?
    /// The ID of AirTV on an Apple TV, for opening it from here.
    var app: String?
    /// The name of the Apple TV's own remote control connection on the network, which can differ from the name in AirTV.
    var remoteName: String?
    /// Lets this device switch the Apple TV on and open AirTV there. Nil until that is set up.
    var remoteKey: AppleRemoteKey?

    /// The TV still has to get the TorBox key that came from a file.
    var needsKey: Bool?

    /// What this device played there, while it was not the main TV.
    var sent: SentVideos?

    /// Everyone who uses the TV. Nil when AirTV on the TV is too old to have profiles.
    var profiles: [Profile]?
    /// The one that this device is linked to.
    var profile: Profile?
    /// The key of that profile on that TV. Devices that have it may control each other.
    var group: String?
    /// Nothing is shared with the TV before a profile has been chosen.
    var needsProfile: Bool { profiles != nil && profile == nil }

    static let appleTV = "appletv"
    var isAppleTV: Bool { kind == Self.appleTV }
    var title: String { isAppleTV ? "Apple TV" : "LG TV" }
    var symbol: String { isAppleTV ? "appletv" : "tv" }

    /// The main TV, in the place where the only TV was kept before.
    private static let mainName = "tv"
    private static let othersName = "other-tvs"

    /// Every paired TV. The main one comes first.
    static func loadAll() -> [PairedTV] {
        let main = Keychain.data(mainName).flatMap { try? JSONDecoder().decode(PairedTV.self, from: $0) }
        let others = Keychain.data(othersName).flatMap { try? JSONDecoder().decode([PairedTV].self, from: $0) }
        return (main.map { [$0] } ?? []) + (others ?? [])
    }

    static func save(_ all: [PairedTV]) {
        Keychain.set(all.first.flatMap { try? JSONEncoder().encode($0) }, for: mainName)
        Keychain.set(all.count < 2 ? nil : try? JSONEncoder().encode(Array(all.dropFirst())), for: othersName)
    }
}
