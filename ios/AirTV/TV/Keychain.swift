import Foundation
import Security

/// Stores secrets on this device only. They are not copied to iCloud or to backups of other devices.
enum Keychain {
    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.airtv.ios", kSecAttrAccount: name]
    }

    static func data(_ name: String) -> Data? {
        var search = query(name)
        search[kSecReturnData] = true
        var result: CFTypeRef?
        return SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }

    static func set(_ data: Data?, for name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        var item = query(name)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}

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
