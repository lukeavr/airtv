import Foundation

/// The keys with which this device recognises the iPhones and iPads that may control it, and that it may control.
///
/// Every TV gives each of its profiles a key of its own, and gives it only to the devices that are linked to that profile. So devices of the
/// same profile recognise each other also while the TV is off, and devices of another profile never do. A device without a TV recognises others
/// without one by their TorBox key, as before there were profiles.
struct DeviceKeys: Equatable {
    /// One for each linked TV that has profiles.
    let groups: [String]
    let key: String
    /// The key of the main TV's profile, with which watch history is shared.
    let main: String?

    static let none = DeviceKeys(groups: [], key: "", main: nil)

    private static func tag(_ group: String, _ nonce: String) -> String { DeviceMessage.sign("AirTV group|" + nonce, with: group) }

    /// What tells another device which keys this one has. Without the same key, it says nothing.
    func tags(_ nonce: String) -> [String] { groups.map { Self.tag($0, nonce) } }

    /// The keys that the other device has too, by its tags.
    func common(with tags: [String], _ nonce: String) -> [String] { Groups.common(groups, with: tags) { Self.tag($0, nonce) } }

    /// What both devices have to prove. Nil when they are not to control each other.
    func secret(_ common: [String], with tags: [String]) -> String? {
        if groups.isEmpty { return tags.isEmpty && !key.isEmpty ? key : nil }
        return common.isEmpty ? nil : Groups.secret(common)
    }

    /// Whether a device with these keys in common shares watch history with this one, as it does with this device's main TV.
    func sharesHistory(_ common: [String]) -> Bool { groups.isEmpty || main.map(common.contains) ?? false }
}
