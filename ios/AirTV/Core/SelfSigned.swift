import Foundation

/// Builds a certificate that an Apple TV signs for itself, for its connection with the iPad and the iPhone. They remember it by its fingerprint
/// at pairing, so nothing in it has to be true or vouched for. Apple's tools can read certificates, but not make them.
enum SelfSigned {
    /// `publicKey` is a P-256 key as 65 bytes, starting with 4. `sign` signs with ECDSA and SHA-256, and gives the signature as DER.
    static func certificate(name: String, publicKey: Data, serial: Data, sign: (Data) throws -> Data) rethrows -> Data {
        // ecdsa-with-SHA256
        let algorithm = sequence([Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])])
        // commonName
        let subject = sequence([item(0x31, sequence([Data([0x06, 0x03, 0x55, 0x04, 0x03]), item(0x0C, Data(name.utf8))]))])
        // id-ecPublicKey and prime256v1
        let keyKind = sequence([
            Data([0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]), Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07]),
        ])
        let content = sequence([
            // Version 3
            item(0xA0, Data([0x02, 0x01, 0x02])),
            // A serial number is above zero and has no leading zeros.
            item(0x02, Data([0x01]) + serial),
            algorithm, subject,
            sequence([item(0x17, Data("200101000000Z".utf8)), item(0x17, Data("491231235959Z".utf8))]),
            subject,
            sequence([keyKind, item(0x03, Data([0]) + publicKey)]),
        ])
        return sequence([content, algorithm, item(0x03, Data([0]) + (try sign(content)))])
    }

    private static func sequence(_ parts: [Data]) -> Data { item(0x30, parts.reduce(Data(), +)) }

    private static func item(_ tag: UInt8, _ content: Data) -> Data {
        var length = [UInt8]()
        if content.count < 0x80 {
            length = [UInt8(content.count)]
        } else {
            var left = content.count
            while left > 0 { length.insert(UInt8(left & 0xFF), at: 0); left >>= 8 }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return Data([tag]) + Data(length) + content
    }
}
