#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Lets this device use the Apple TV as a remote. Kept in the Keychain after the code on the TV has been entered once.
struct AppleRemoteKey: Codable, Equatable, Sendable {
    /// This device's own identity, made for this Apple TV.
    var id: String
    var secret: Data
    /// The Apple TV's public key, which proves that it is the same one.
    var tv: Data
}

enum ApplePairingError: Error { case badReply, wrongCode, tooManyTries, refused(Int) }

/// Reads the fields inside a pairing message, and wraps new ones.
private enum PairingMessage {
    static func read(_ content: Data) throws -> [PairingFields.Name: Data] {
        guard let data = try Opack(content)["_pd"]?.data else { throw ApplePairingError.badReply }
        let fields = PairingFields.read(data)
        switch fields[.error]?.first {
        case nil: return fields
        case 2: throw ApplePairingError.wrongCode
        case 3, 5: throw ApplePairingError.tooManyTries
        case let code?: throw ApplePairingError.refused(Int(code))
        }
    }

    static func write(_ fields: [(PairingFields.Name, Data)], _ extra: [(String, Opack)] = []) -> Data {
        Opack.fields([("_pd", .data(PairingFields.write(fields)))] + extra).packed
    }

    static func seal(_ content: Data, _ key: SymmetricKey, _ name: String) throws -> Data {
        let box = try ChaChaPoly.seal(content, using: key, nonce: nonce(name))
        return box.ciphertext + box.tag
    }

    static func open(_ content: Data, _ key: SymmetricKey, _ name: String) throws -> Data {
        guard content.count >= 16 else { throw ApplePairingError.badReply }
        let content = Data(content)
        return try ChaChaPoly.open(.init(nonce: nonce(name), ciphertext: content.dropLast(16), tag: content.suffix(16)), using: key)
    }

    private static func nonce(_ name: String) throws -> ChaChaPoly.Nonce { try .init(data: Data(count: 4) + Data(name.utf8)) }
}

/// Pairs with the four digits that the Apple TV shows. The digits themselves are never sent.
struct ApplePairingSetup {
    private let group = PairingGroup.shared
    private let secret: Data
    private let shown: Data
    private let identity = Curve25519.Signing.PrivateKey()
    private let id = UUID().uuidString
    private var session = Data()
    private var proof = Data()

    init(secret: Data = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) {
        self.secret = secret
        shown = PairingGroup.bytes(group.power(Self.generator, secret))
    }

    private static let generator = PairingGroup.limbs(Data([5]))

    /// Asks the Apple TV to show its code.
    var start: Data { PairingMessage.write([(.step, Data([1])), (.method, Data([0]))], [("_pwTy", .int(1))]) }

    mutating func prove(_ code: String, answering content: Data) throws -> Data {
        let fields = try PairingMessage.read(content)
        guard let salt = fields[.salt], let theirs = fields[.publicKey], theirs.count <= PairingGroup.size * 4 else { throw ApplePairingError.badReply }
        let name = Data("Pair-Setup".utf8)
        let padded = Data(count: PairingGroup.size * 4 - theirs.count) + theirs
        let mix = Self.hash(shown + padded)
        let password = Self.hash(salt + Self.hash(name + Data(":\(code)".utf8)))
        let factor = PairingGroup.limbs(Self.hash(PairingGroup.prime + Data(count: PairingGroup.size * 4 - 1) + Data([5])))
        let verifier = group.power(Self.generator, password)
        let base = group.subtract(PairingGroup.limbs(padded), group.multiply(factor, verifier))
        // The same as base ^ (secret + mix * password), without adding numbers that long.
        let shared = group.multiply(group.power(base, secret), group.power(group.power(base, password), mix))
        session = Self.hash(Self.trimmed(PairingGroup.bytes(shared)))
        let groupHash = Data(zip(Self.hash(PairingGroup.prime), Self.hash(Data([5]))).map { $0 ^ $1 })
        proof = Self.hash(Self.trimmed(groupHash) + Self.hash(name) + salt + Self.trimmed(shown) + Self.trimmed(theirs) + session)
        return PairingMessage.write([(.step, Data([3])), (.publicKey, shown), (.proof, proof)], [("_pwTy", .int(1))])
    }

    /// Checks that the Apple TV knows the code too, then gives it this device's identity.
    func introduce(as name: String, answering content: Data) throws -> Data {
        guard try PairingMessage.read(content)[.proof] == Self.hash(Self.trimmed(shown) + proof + session) else { throw ApplePairingError.wrongCode }
        let publicKey = identity.publicKey.rawRepresentation
        let signed = derive("Pair-Setup-Controller-Sign").withUnsafeBytes { Data($0) } + Data(id.utf8) + publicKey
        let inner = PairingFields.write([
            (.identifier, Data(id.utf8)), (.publicKey, publicKey), (.signature, try identity.signature(for: signed)),
            (.name, Opack.fields([("name", .string(name))]).packed),
        ])
        return PairingMessage.write([(.step, Data([5])), (.encrypted, try PairingMessage.seal(inner, derive("Pair-Setup-Encrypt"), "PS-Msg05"))], [("_pwTy", .int(1))])
    }

    func finish(_ content: Data) throws -> AppleRemoteKey {
        guard let encrypted = try PairingMessage.read(content)[.encrypted] else { throw ApplePairingError.badReply }
        let inner = PairingFields.read(try PairingMessage.open(encrypted, derive("Pair-Setup-Encrypt"), "PS-Msg06"))
        guard let tv = inner[.publicKey] else { throw ApplePairingError.badReply }
        return AppleRemoteKey(id: id, secret: identity.rawRepresentation, tv: tv)
    }

    private func derive(_ name: String) -> SymmetricKey {
        HKDF<SHA512>.deriveKey(inputKeyMaterial: .init(data: session), salt: Data("\(name)-Salt".utf8), info: Data("\(name)-Info".utf8), outputByteCount: 32)
    }

    private static func hash(_ data: Data) -> Data { Data(SHA512.hash(data: data)) }
    private static func trimmed(_ data: Data) -> Data { Data(data.drop { $0 == 0 }) }
}

/// Starts an encrypted session with an Apple TV that this device has been paired with.
struct ApplePairingCheck {
    let key: AppleRemoteKey
    private let own = Curve25519.KeyAgreement.PrivateKey()

    init(key: AppleRemoteKey) { self.key = key }

    var start: Data { PairingMessage.write([(.step, Data([1])), (.publicKey, own.publicKey.rawRepresentation)], [("_auTy", .int(4))]) }

    /// Checks the Apple TV's identity, proves this device's own, and returns the keys for what follows.
    func prove(answering content: Data) throws -> (reply: Data, cipher: AppleRemoteCipher) {
        let fields = try PairingMessage.read(content)
        guard let theirs = fields[.publicKey], let encrypted = fields[.encrypted] else { throw ApplePairingError.badReply }
        let shared = try own.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: theirs))
        func derive(_ salt: String, _ info: String) -> SymmetricKey {
            shared.hkdfDerivedSymmetricKey(using: SHA512.self, salt: Data(salt.utf8), sharedInfo: Data(info.utf8), outputByteCount: 32)
        }
        let session = derive("Pair-Verify-Encrypt-Salt", "Pair-Verify-Encrypt-Info")
        let inner = PairingFields.read(try PairingMessage.open(encrypted, session, "PV-Msg02"))
        let mine = own.publicKey.rawRepresentation
        guard let id = inner[.identifier], let signature = inner[.signature],
              try Curve25519.Signing.PublicKey(rawRepresentation: key.tv).isValidSignature(signature, for: theirs + id + mine) else { throw ApplePairingError.badReply }
        let name = Data(key.id.utf8)
        let signed = try Curve25519.Signing.PrivateKey(rawRepresentation: key.secret).signature(for: mine + name + theirs)
        let proof = try PairingMessage.seal(PairingFields.write([(.identifier, name), (.signature, signed)]), session, "PV-Msg03")
        return (
            PairingMessage.write([(.step, Data([3])), (.encrypted, proof)]),
            AppleRemoteCipher(sending: derive("", "ClientEncrypt-main"), receiving: derive("", "ServerEncrypt-main"))
        )
    }

    func finish(_ content: Data) throws { _ = try PairingMessage.read(content) }
}

/// Encrypts messages, each with its own number.
struct AppleRemoteCipher {
    private let sending: SymmetricKey
    private let receiving: SymmetricKey
    private var sent: UInt64 = 0
    private var received: UInt64 = 0

    init(sending: SymmetricKey, receiving: SymmetricKey) { (self.sending, self.receiving) = (sending, receiving) }

    mutating func seal(_ content: Data, header: Data) throws -> Data {
        defer { sent += 1 }
        let box = try ChaChaPoly.seal(content, using: sending, nonce: Self.nonce(sent), authenticating: header)
        return box.ciphertext + box.tag
    }

    mutating func open(_ content: Data, header: Data) throws -> Data {
        guard content.count >= 16 else { throw ApplePairingError.badReply }
        defer { received += 1 }
        let content = Data(content)
        return try ChaChaPoly.open(.init(nonce: Self.nonce(received), ciphertext: content.dropLast(16), tag: content.suffix(16)), using: receiving, authenticating: header)
    }

    private static func nonce(_ number: UInt64) throws -> ChaChaPoly.Nonce {
        try .init(data: Data((0..<8).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) }) + Data(count: 4))
    }
}
