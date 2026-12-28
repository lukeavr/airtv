import Foundation
import Security

/// What the test app remembers. Everything private is in the Keychain, on this device only.
enum Store {
    static func secret(_ name: String) -> String? {
        var found: CFTypeRef?
        let query = item(name).merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for name: String) {
        SecItemDelete(item(name) as CFDictionary)
        guard let value = value, !value.isEmpty else { return }
        let new = item(name).merging([
            kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(new as CFDictionary, nil)
    }

    private static func item(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.airtv.test12", kSecAttrAccount: name]
    }

    static var deviceId: String {
        if let id = secret("device") { return id }
        let id = UUID().uuidString
        set(id, for: "device")
        return id
    }
}
