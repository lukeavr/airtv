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

    static func text(_ name: String) -> String? { data(name).flatMap { String(data: $0, encoding: .utf8) } }
    static func set(_ text: String?, for name: String) { set(text.map { Data($0.utf8) }, for: name) }

    static func set(_ data: Data?, for name: String) {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return }
        var item = query(name)
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }
}
