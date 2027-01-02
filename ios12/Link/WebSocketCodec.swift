import Foundation

/// WebSocket messages by hand, because iOS 12 has none of its own. This part knows nothing about the network, so it is tested on Linux.
struct WebSocketCodec {
    enum Event: Equatable {
        case open
        case message(Data)
        case ping(Data)
        case pong
        case close
        case failed
    }

    enum Opcode: UInt8 { case more = 0, text = 1, binary = 2, close = 8, ping = 9, pong = 10 }

    private static let limit = 16 * 1024 * 1024
    private var buffer: [UInt8] = []
    private var parts: [UInt8] = []
    private var isOpen = false

    static func request(host: String, port: Int, path: String) -> Data {
        let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        return Data((
            "GET \(path) HTTP/1.1\r\nHost: \(host):\(port)\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
        ).utf8)
    }

    /// Everything a device sends has to be masked.
    static func frame(_ opcode: Opcode, _ payload: Data) -> Data {
        var bytes: [UInt8] = [0x80 | opcode.rawValue]
        let count = payload.count
        if count < 126 {
            bytes.append(0x80 | UInt8(count))
        } else if count <= 0xFFFF {
            bytes += [0xFE, UInt8(count >> 8), UInt8(count & 0xFF)]
        } else {
            bytes.append(0xFF)
            for shift in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((UInt64(count) >> UInt64(shift)) & 0xFF)) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        bytes += mask
        bytes.reserveCapacity(bytes.count + count)
        for (index, byte) in payload.enumerated() { bytes.append(byte ^ mask[index & 3]) }
        return Data(bytes)
    }

    mutating func receive(_ data: Data) -> [Event] {
        buffer += [UInt8](data)
        var events: [Event] = []
        if !isOpen {
            guard let end = headerEnd() else { return buffer.count > 65536 ? [.failed] : [] }
            let header = String(decoding: buffer[..<end], as: UTF8.self)
            buffer.removeFirst(end)
            guard header.hasPrefix("HTTP/1.1 101") else { return [.failed] }
            isOpen = true
            events.append(.open)
        }
        while let event = nextFrame() {
            if let event = event { events.append(event) }
        }
        return events
    }

    private func headerEnd() -> Int? {
        guard buffer.count >= 4 else { return nil }
        for index in 0...(buffer.count - 4) where buffer[index] == 13 && buffer[index + 1] == 10 && buffer[index + 2] == 13 && buffer[index + 3] == 10 {
            return index + 4
        }
        return nil
    }

    /// Nil when a whole frame has not arrived yet. The inner nil is a frame that only adds to a longer message.
    private mutating func nextFrame() -> Event?? {
        guard buffer.count >= 2 else { return nil }
        let isLast = buffer[0] & 0x80 != 0
        let opcode = Opcode(rawValue: buffer[0] & 0x0F)
        let isMasked = buffer[1] & 0x80 != 0
        var length = Int(buffer[1] & 0x7F)
        var start = 2
        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = Int(buffer[2]) << 8 | Int(buffer[3])
            start = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            // The first four bytes are only used by messages above 4 GB.
            guard buffer[2...5].allSatisfy({ $0 == 0 }) else { return fail() }
            length = buffer[6...9].reduce(0) { $0 << 8 | Int($1) }
            start = 10
        }
        // A server never masks.
        guard !isMasked, length <= Self.limit, let kind = opcode else { return fail() }
        guard buffer.count >= start + length else { return nil }
        let payload = Array(buffer[start..<(start + length)])
        buffer.removeFirst(start + length)
        switch kind {
        case .ping: return .some(.ping(Data(payload)))
        case .pong: return .some(.pong)
        case .close: return .some(.close)
        case .text, .binary, .more:
            if kind != .more { parts = [] }
            parts += payload
            guard parts.count <= Self.limit else { return fail() }
            guard isLast else { return .some(nil) }
            defer { parts = [] }
            return .some(.message(Data(parts)))
        }
    }

    private mutating func fail() -> Event?? {
        buffer = []
        return .some(.failed)
    }
}
