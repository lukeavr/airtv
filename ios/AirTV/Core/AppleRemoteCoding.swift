import Foundation

// How an Apple TV's own remote control service writes its messages. Apple does not publish this. It is written after
// itsytv-core by Nick Ustinov (MIT licence, github.com/nickustinov/itsytv-core) and pyatv by Pierre Ståhl (MIT licence).
// `AppleRemote.swift` has the connection.

/// Apple's OPACK format, which holds every message.
enum Opack: Equatable, Sendable {
    case null, bool(Bool), int(Int64), double(Double), string(String), data(Data), array([Opack]), dictionary([Pair])

    struct Pair: Equatable, Sendable {
        var key: Opack
        var value: Opack
    }

    enum Failure: Error { case tooShort, unknown }

    static func fields(_ fields: [(String, Opack)]) -> Opack { .dictionary(fields.map { Pair(key: .string($0.0), value: $0.1) }) }

    var int: Int64? { if case .int(let value) = self { value } else { nil } }
    var data: Data? { if case .data(let value) = self { value } else { nil } }
    var number: Double? {
        switch self {
        case .int(let value): Double(value)
        case .double(let value): value
        default: nil
        }
    }

    subscript(name: String) -> Opack? {
        guard case .dictionary(let pairs) = self else { return nil }
        return pairs.first { $0.key == .string(name) }?.value
    }

    // MARK: Writing

    var packed: Data {
        switch self {
        case .null: return Data([0x04])
        case .bool(let value): return Data([value ? 0x01 : 0x02])
        case .int(let value):
            switch value {
            case 0..<40: return Data([UInt8(0x08 + value)])
            case 0...0xff: return Data([0x30]) + Self.bytes(value, 1)
            case 0...0xffff: return Data([0x31]) + Self.bytes(value, 2)
            case 0...0xffff_ffff: return Data([0x32]) + Self.bytes(value, 4)
            default: return Data([0x33]) + Self.bytes(value, 8)
            }
        case .double(let value): return Data([0x36]) + Self.bytes(Int64(bitPattern: value.bitPattern), 8)
        case .string(let value):
            let text = Data(value.utf8)
            switch text.count {
            case 0...0x20: return Data([UInt8(0x40 + text.count)]) + text
            case 0...0xff: return Data([0x61]) + Self.bytes(Int64(text.count), 1) + text
            default: return Data([0x62]) + Self.bytes(Int64(text.count), 2) + text
            }
        case .data(let value):
            switch value.count {
            case 0...0x20: return Data([UInt8(0x70 + value.count)]) + value
            case 0...0xff: return Data([0x91]) + Self.bytes(Int64(value.count), 1) + value
            case 0...0xffff: return Data([0x92]) + Self.bytes(Int64(value.count), 2) + value
            default: return Data([0x93]) + Self.bytes(Int64(value.count), 4) + value
            }
        case .array(let items):
            let content = items.reduce(Data()) { $0 + $1.packed }
            return items.count < 15 ? Data([UInt8(0xd0 + items.count)]) + content : Data([0xdf]) + content + Data([0x03])
        case .dictionary(let pairs):
            let content = pairs.reduce(Data()) { $0 + $1.key.packed + $1.value.packed }
            return pairs.count < 15 ? Data([UInt8(0xe0 + pairs.count)]) + content : Data([0xef]) + content + Data([0x03])
        }
    }

    private static func bytes(_ value: Int64, _ count: Int) -> Data { Data((0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }

    // MARK: Reading

    init(_ data: Data) throws {
        var reader = Reader(bytes: [UInt8](data))
        self = try reader.value(depth: 0)
    }

    private struct Reader {
        var bytes: [UInt8]
        var place = 0
        /// Values that came before, which a later one can point back to.
        var seen: [Opack] = []

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= bytes.count - place else { throw Failure.tooShort }
            defer { place += count }
            return bytes[place..<place + count]
        }

        mutating func number(_ count: Int) throws -> UInt64 { try take(count).reversed().reduce(0) { $0 << 8 | UInt64($1) } }

        mutating func length(_ count: Int) throws -> Int {
            guard let length = Int(exactly: try number(count)) else { throw Failure.tooShort }
            return length
        }

        mutating func keep(_ value: Opack, _ isKept: Bool = true) -> Opack {
            if isKept { seen.append(value) }
            return value
        }

        func pointed(_ index: Int) throws -> Opack {
            guard seen.indices.contains(index) else { throw Failure.unknown }
            return seen[index]
        }

        mutating func value(depth: Int) throws -> Opack {
            guard depth < 32 else { throw Failure.unknown }
            let tag = Int(try take(1).first!)
            switch tag {
            case 0x01: return .bool(true)
            case 0x02: return .bool(false)
            case 0x04: return .null
            case 0x05: return keep(.data(Data(try take(16))))
            case 0x06: return keep(.int(Int64(bitPattern: try number(8))))
            case 0x07: return .int(-1)
            case 0x08...0x2f: return .int(Int64(tag - 8))
            case 0x30...0x33: return keep(.int(Int64(bitPattern: try number(1 << (tag & 3)))))
            case 0x35: return keep(.double(Double(Float(bitPattern: UInt32(try number(4))))))
            case 0x36: return keep(.double(Double(bitPattern: try number(8))))
            case 0x40...0x60: return keep(.string(String(decoding: try take(tag - 0x40), as: UTF8.self)), tag > 0x40)
            case 0x61...0x64: return keep(.string(String(decoding: try take(try length(tag & 7)), as: UTF8.self)))
            case 0x70...0x90: return keep(.data(Data(try take(tag - 0x70))), tag > 0x70)
            case 0x91...0x94: return keep(.data(Data(try take(try length(1 << ((tag & 7) - 1))))))
            case 0xa0...0xc0: return try pointed(tag - 0xa0)
            case 0xc1...0xc4: return try pointed(try length(1 << ((tag & 7) - 1)))
            case 0xd0...0xdf:
                var items: [Opack] = []
                while try goesOn(tag, items.count) { items.append(try value(depth: depth + 1)) }
                return .array(items)
            case 0xe0...0xef:
                var pairs: [Pair] = []
                while try goesOn(tag, pairs.count) { pairs.append(Pair(key: try value(depth: depth + 1), value: try value(depth: depth + 1))) }
                return .dictionary(pairs)
            default: throw Failure.unknown
            }
        }

        /// A list of 15 or more ends with a mark instead of starting with its length.
        private mutating func goesOn(_ tag: Int, _ count: Int) throws -> Bool {
            guard tag & 15 == 15 else { return count < tag & 15 }
            guard place < bytes.count else { throw Failure.tooShort }
            guard bytes[place] == 3 else { return true }
            place += 1
            return false
        }
    }
}

/// The numbered fields used while pairing, as in HomeKit.
enum PairingFields {
    enum Name: UInt8 {
        case method = 0, identifier, salt, publicKey, proof, encrypted, step, error, backOff
        case signature = 10
        case name = 17
    }

    static func write(_ fields: [(Name, Data)]) -> Data {
        var all = Data()
        for (name, value) in fields {
            var rest = [UInt8](value)[...]
            // A long value is split into pieces of 255 bytes.
            repeat {
                let piece = rest.prefix(255)
                all.append(contentsOf: [name.rawValue, UInt8(piece.count)])
                all.append(contentsOf: piece)
                rest = rest.dropFirst(255)
            } while !rest.isEmpty
        }
        return all
    }

    static func read(_ data: Data) -> [Name: Data] {
        let bytes = [UInt8](data)
        var (fields, place, last): ([Name: Data], Int, UInt8?) = ([:], 0, nil)
        while place + 1 < bytes.count {
            let (tag, end) = (bytes[place], place + 2 + Int(bytes[place + 1]))
            guard end <= bytes.count else { break }
            if let name = Name(rawValue: tag) {
                let piece = Data(bytes[place + 2..<end])
                fields[name] = last == tag ? fields[name, default: Data()] + piece : piece
            }
            (place, last) = (end, tag)
        }
        return fields
    }
}

/// One message on the wire: its type, its length in three bytes, and its content.
struct RemoteFrame: Equatable, Sendable {
    enum Kind: UInt8 { case nothing = 1, setupStart = 3, setupNext, verifyStart, verifyNext, plain, encrypted }

    /// Nil for a type that AirTV does not use.
    var kind: Kind?
    var content: Data

    static func header(_ kind: Kind, length: Int) -> Data { Data([kind.rawValue, UInt8(length >> 16 & 0xff), UInt8(length >> 8 & 0xff), UInt8(length & 0xff)]) }

    /// Takes the first whole message out of what has arrived.
    static func take(from buffer: inout Data) -> (frame: RemoteFrame, header: Data)? {
        let start = [UInt8](buffer.prefix(4))
        guard start.count == 4 else { return nil }
        let length = Int(start[1]) << 16 | Int(start[2]) << 8 | Int(start[3])
        guard buffer.count >= 4 + length else { return nil }
        let content = Data(buffer.dropFirst(4).prefix(length))
        buffer = Data(buffer.dropFirst(4 + length))
        return (RemoteFrame(kind: Kind(rawValue: start[0]), content: content), Data(start))
    }
}

/// Arithmetic with the 3072-bit prime of RFC 5054, for proving the code on the TV without sending it.
struct PairingGroup: Sendable {
    typealias Number = [UInt32]
    static let shared = PairingGroup()
    static let size = 96

    static let prime: Data = {
        let text = """
            FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74020BBEA63B139B22514A08798E3404DD
            EF9519B3CD3A431B302B0A6DF25F14374FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED
            EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF0598DA48361C55D39A69163FA8FD24CF5F
            83655D23DCA3AD961C62F356208552BB9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B
            E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF6955817183995497CEA956AE515D2261898FA0510
            15728E5A8AAAC42DAD33170D04507A33A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7
            ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864D87602733EC86A64521F2B18177B200C
            BBE117577A615D6C770988C0BAD946E208E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF
            """.filter { !$0.isWhitespace }
        return Data(stride(from: 0, to: text.count, by: 2).map { UInt8(text.dropFirst($0).prefix(2), radix: 16)! })
    }()

    private let modulus: Number
    private let inverse: UInt32
    /// The square of 2^3072, which takes numbers into Montgomery's form.
    private let square: Number

    private init() {
        let modulus = Self.limbs(Self.prime)
        self.modulus = modulus
        var inverse: UInt32 = 1
        for _ in 0..<5 { inverse = inverse &* (2 &- modulus[0] &* inverse) }
        self.inverse = 0 &- inverse
        var number = Number(repeating: 0, count: Self.size)
        number[0] = 1
        for _ in 0..<Self.size * 64 { number = Self.add(number, number, modulus) }
        square = number
    }

    /// The smallest part first.
    static func limbs(_ data: Data) -> Number {
        var number = Number(repeating: 0, count: size)
        for (index, byte) in data.reversed().enumerated() where index < size * 4 { number[index / 4] |= UInt32(byte) << (index % 4 * 8) }
        return number
    }

    /// All 384 bytes, the largest first.
    static func bytes(_ number: Number) -> Data { Data(number.reversed().flatMap { part in [24, 16, 8, 0].map { UInt8(part >> $0 & 0xff) } }) }

    private static func isLess(_ first: Number, _ second: Number) -> Bool {
        for index in first.indices.reversed() where first[index] != second[index] { return first[index] < second[index] }
        return false
    }

    private static func minus(_ first: Number, _ second: Number) -> Number {
        var (result, borrow) = (first, UInt64(0))
        for index in first.indices {
            let part = UInt64(first[index]) &- UInt64(second[index]) &- borrow
            result[index] = UInt32(truncatingIfNeeded: part)
            borrow = part >> 63
        }
        return result
    }

    private static func add(_ first: Number, _ second: Number, _ modulus: Number) -> Number {
        var (result, carry) = (first, UInt64(0))
        for index in first.indices {
            let part = UInt64(first[index]) + UInt64(second[index]) + carry
            result[index] = UInt32(truncatingIfNeeded: part)
            carry = part >> 32
        }
        return carry > 0 || !isLess(result, modulus) ? minus(result, modulus) : result
    }

    func subtract(_ first: Number, _ second: Number) -> Number {
        Self.isLess(first, second) ? Self.minus(first, Self.minus(second, modulus)) : Self.minus(first, second)
    }

    func multiply(_ first: Number, _ second: Number) -> Number { reduce(reduce(first, second), square) }

    /// Montgomery's product: first * second / 2^3072.
    private func reduce(_ first: Number, _ second: Number) -> Number {
        let size = Self.size
        var total = Number(repeating: 0, count: size + 2)
        total.withUnsafeMutableBufferPointer { total in
            for factor in first {
                var carry: UInt64 = 0
                for index in 0..<size {
                    let part = UInt64(total[index]) + UInt64(factor) * UInt64(second[index]) + carry
                    total[index] = UInt32(truncatingIfNeeded: part)
                    carry = part >> 32
                }
                let top = UInt64(total[size]) + carry
                total[size] = UInt32(truncatingIfNeeded: top)
                total[size + 1] = UInt32(top >> 32)
                let times = UInt64(total[0] &* inverse)
                carry = (UInt64(total[0]) + times * UInt64(modulus[0])) >> 32
                for index in 1..<size {
                    let part = UInt64(total[index]) + times * UInt64(modulus[index]) + carry
                    total[index - 1] = UInt32(truncatingIfNeeded: part)
                    carry = part >> 32
                }
                let end = UInt64(total[size]) + carry
                total[size - 1] = UInt32(truncatingIfNeeded: end)
                total[size] = total[size + 1] + UInt32(end >> 32)
            }
        }
        let result = Number(total.prefix(size))
        return total[size] > 0 || !Self.isLess(result, modulus) ? Self.minus(result, modulus) : result
    }

    /// `exponent` has the largest byte first.
    func power(_ base: Number, _ exponent: Data) -> Number {
        let base = reduce(base, square)
        var one = Number(repeating: 0, count: Self.size)
        one[0] = 1
        var result = reduce(one, square)
        for byte in exponent {
            for bit in (0..<8).reversed() {
                result = reduce(result, result)
                if byte >> UInt8(bit) & 1 == 1 { result = reduce(result, base) }
            }
        }
        return reduce(result, one)
    }
}

/// Lets this device use the Apple TV as a remote. Kept in the Keychain after the code on the TV has been entered once.
struct AppleRemoteKey: Codable, Equatable, Sendable {
    /// This device's own identity, made for this Apple TV.
    var id: String
    var secret: Data
    /// The Apple TV's public key, which proves that it is the same one.
    var tv: Data
}
