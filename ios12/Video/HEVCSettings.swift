import Foundation

/// Finds how an HEVC video stores its brightness, from the decoder's settings (an hvcC record).
/// 16 is PQ, which HDR10 and most Dolby Vision use, and 18 is HLG.
enum HEVCSettings {
    static func transfer(_ record: Data) -> Int? {
        let bytes = [UInt8](record)
        guard bytes.count > 23 else { return nil }
        var at = 23
        for _ in 0..<bytes[22] {
            guard at + 3 <= bytes.count else { return nil }
            let kind = bytes[at] & 63
            let count = Int(bytes[at + 1]) << 8 | Int(bytes[at + 2])
            at += 3
            for _ in 0..<count {
                guard at + 2 <= bytes.count else { return nil }
                let size = Int(bytes[at]) << 8 | Int(bytes[at + 1])
                at += 2
                guard at + size <= bytes.count else { return nil }
                if kind == 33 { return sequence(Array(bytes[at..<at + size])) }
                at += size
            }
        }
        return nil
    }

    /// Reads a sequence parameter set in the order that the HEVC standard (7.3.2.2) gives.
    private static func sequence(_ unit: [UInt8]) -> Int? {
        var bits = Bits(unit)
        bits.skip(16 + 4)
        let layers = bits.read(3)
        bits.skip(1)
        // Profile, tier and level.
        bits.skip(88 + 8)
        var parts: [(Bool, Bool)] = []
        for _ in 0..<layers { parts.append((bits.read(1) == 1, bits.read(1) == 1)) }
        if layers > 0 { bits.skip((8 - layers) * 2) }
        for part in parts { bits.skip((part.0 ? 88 : 0) + (part.1 ? 8 : 0)) }

        _ = bits.number()
        if bits.number() == 3 { bits.skip(1) }
        _ = (bits.number(), bits.number())
        if bits.read(1) == 1 { for _ in 0..<4 { _ = bits.number() } }
        _ = (bits.number(), bits.number())
        let orderBits = bits.number() + 4
        for _ in (bits.read(1) == 1 ? 0 : layers)...layers { _ = (bits.number(), bits.number(), bits.number()) }
        for _ in 0..<6 { _ = bits.number() }
        if bits.read(1) == 1, bits.read(1) == 1 { skipScaling(&bits) }
        bits.skip(2)
        if bits.read(1) == 1 {
            bits.skip(8)
            _ = (bits.number(), bits.number())
            bits.skip(1)
        }
        guard skipReferences(&bits) else { return nil }
        if bits.read(1) == 1 {
            let count = bits.number()
            guard count <= 32 else { return nil }
            bits.skip(count * (orderBits + 1))
        }
        bits.skip(2)
        // The video usability information.
        guard bits.read(1) == 1 else { return nil }
        if bits.read(1) == 1, bits.read(8) == 255 { bits.skip(32) }
        if bits.read(1) == 1 { bits.skip(1) }
        guard bits.read(1) == 1 else { return nil }
        bits.skip(4)
        guard bits.read(1) == 1 else { return nil }
        bits.skip(8)
        let transfer = bits.read(8)
        return bits.isPast ? nil : transfer
    }

    private static func skipScaling(_ bits: inout Bits) {
        for size in 0..<4 {
            for _ in stride(from: 0, to: 6, by: size == 3 ? 3 : 1) {
                guard bits.read(1) == 1 else {
                    _ = bits.number()
                    continue
                }
                if size > 1 { _ = bits.number() }
                for _ in 0..<min(64, 1 << (4 + size * 2)) { _ = bits.number() }
            }
        }
    }

    private static func skipReferences(_ bits: inout Bits) -> Bool {
        let sets = bits.number()
        guard sets <= 64 else { return false }
        var last = 0
        for index in 0..<sets {
            if index > 0, bits.read(1) == 1 {
                bits.skip(1)
                _ = bits.number()
                var count = 0
                for _ in 0...last {
                    let isUsed = bits.read(1) == 1
                    if isUsed || bits.read(1) == 1 { count += 1 }
                }
                last = count
            } else {
                let count = bits.number() + bits.number()
                guard count <= 32 else { return false }
                for _ in 0..<count {
                    _ = bits.number()
                    bits.skip(1)
                }
                last = count
            }
        }
        return !bits.isPast
    }

    private struct Bits {
        private var bytes: [UInt8] = []
        private var at = 0

        /// Leaves out the 3 that follows two zeros, which only keeps the data apart from markers.
        init(_ unit: [UInt8]) {
            var zeros = 0
            for byte in unit {
                if zeros >= 2, byte == 3 {
                    zeros = 0
                    continue
                }
                zeros = byte == 0 ? zeros + 1 : 0
                bytes.append(byte)
            }
        }

        var isPast: Bool { at > bytes.count * 8 }

        mutating func skip(_ count: Int) { at += count }

        mutating func read(_ count: Int) -> Int {
            var value = 0
            for _ in 0..<count {
                value = value << 1 | (at < bytes.count * 8 ? Int(bytes[at / 8] >> (7 - at % 8)) & 1 : 0)
                at += 1
            }
            return value
        }

        /// A number whose length is told by the zeros in front of it.
        mutating func number() -> Int {
            var zeros = 0
            while zeros < 32, !isPast, read(1) == 0 { zeros += 1 }
            return (1 << zeros) - 1 + read(zeros)
        }
    }
}
