import Foundation
import Security

/// The certificate that this Apple TV shows to paired devices. It is made once and kept in the Keychain, because they know the Apple TV by it.
enum HubIdentity {
    private static let label = "AirTV hub"
    private static let tag = Data("app.airtv.hub".utf8)
    private static let saved = "hub-certificate"

    enum Failure: Error { case key, certificate, notFound }

    static func load() throws -> sec_identity_t {
        let identity = try find() ?? make()
        guard let made = sec_identity_create(identity) else { throw Failure.notFound }
        return made
    }

    /// The Keychain joins a key and its certificate by itself. There is no way to ask for a pair by name, so the certificates are compared.
    private static func find() -> SecIdentity? {
        guard let wanted = Keychain.data(saved) else { return nil }
        var result: CFTypeRef?
        let search: [CFString: Any] = [kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true]
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let all = result as? [SecIdentity] else { return nil }
        return all.first { identity in
            var certificate: SecCertificate?
            SecIdentityCopyCertificate(identity, &certificate)
            return certificate.map { SecCertificateCopyData($0) as Data } == wanted
        }
    }

    private static func make() throws -> SecIdentity {
        SecItemDelete([kSecClass: kSecClassKey, kSecAttrApplicationTag: tag] as CFDictionary)
        SecItemDelete([kSecClass: kSecClassCertificate, kSecAttrLabel: label] as CFDictionary)
        let wanted: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits: 256,
            kSecPrivateKeyAttrs: [
                kSecAttrIsPermanent: true,
                kSecAttrApplicationTag: tag,
                kSecAttrLabel: label,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as [CFString: Any],
        ]
        guard let key = SecKeyCreateRandomKey(wanted as CFDictionary, nil), let open = SecKeyCopyPublicKey(key),
              let point = SecKeyCopyExternalRepresentation(open, nil) as Data? else { throw Failure.key }
        let serial = Data((0..<8).map { _ in UInt8.random(in: .min ... .max) })
        let data = try SelfSigned.certificate(name: "AirTV", publicKey: point, serial: serial) { content in
            guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, content as CFData, nil) as Data? else { throw Failure.key }
            return signature
        }
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData) else { throw Failure.certificate }
        let status = SecItemAdd([
            kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: label,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ] as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw Failure.certificate }
        Keychain.set(data, for: saved)
        guard let identity = find() else { throw Failure.notFound }
        return identity
    }
}
