import Foundation

/// AirTV's own connection to the TV: pairing, handoff, control and the TV's state.
@MainActor
final class TVConnection {
    static let ports = 8766...8770

    private(set) var fingerprint = ""
    /// Add this to this device's time to get the TV's time, in milliseconds.
    private(set) var clockDifference = 0.0
    var onMessage: (String, Data) -> Void = { _, _ in }
    var onClose: (String) -> Void = { _ in }

    private var link: WebSocketLink?
    private typealias Waiting = CheckedContinuation<(type: String, data: Data), Error>
    private var waiting: [String: Waiting] = [:]

    static var now: Double { Date.now.timeIntervalSince1970 * 1000 }

    var isOpen: Bool { link != nil }

    /// Tries the usual port first, then the ones AirTV uses when that is taken.
    func open(host: String, port: Int? = nil, fingerprint expected: String?) async throws {
        close()
        var failure: Error = TVError.noAnswer
        for port in port.map({ [$0] }) ?? Array(Self.ports) {
            guard let link = WebSocketLink(host: host, port: port, path: "/v1", expected: expected) else { throw TVError.noAnswer }
            do {
                try await link.open(limit: 4)
            } catch {
                failure = error
                if case TVError.identityChanged = error { throw error }
                continue
            }
            link.onText = { [weak self] in self?.receive($0) }
            link.onClose = { [weak self, weak link] in
                guard let self, let link, self.link === link else { return }
                self.link = nil
                self.waiting.values.forEach { $0.resume(throwing: TVError.closed) }
                self.waiting = [:]
                self.onClose(link.closeReason)
            }
            self.link = link
            fingerprint = link.fingerprint
            return
        }
        throw failure
    }

    func close() { link?.close() }

    func send(_ type: String, _ body: some Encodable, id: String = UUID().uuidString) {
        guard let data = try? JSONEncoder().encode(Message.Envelope(type: type, id: id, body: body)) else { return }
        link?.send(data)
    }

    /// Sends a message and waits for the reply with the same ID.
    func request<Reply: Decodable>(_ type: String, _ body: some Encodable, limit: Double = 10) async throws -> Reply {
        guard link != nil else { throw TVError.closed }
        let id = UUID().uuidString
        let reply = try await withCheckedThrowingContinuation { (continuation: Waiting) in
            waiting[id] = continuation
            send(type, body, id: id)
            Task {
                try? await Task.sleep(for: .seconds(limit))
                self.waiting.removeValue(forKey: id)?.resume(throwing: TVError.noAnswer)
            }
        }
        if reply.type == "error" { throw TVError.refused(Self.body(Message.Problem.self, reply.data)?.code ?? "unknown") }
        guard let body = Self.body(Reply.self, reply.data) else { throw TVError.refused("badReply") }
        return body
    }

    /// Introduces this device, and matches the two clocks.
    func hello(deviceId: String, secret: String) async throws -> Message.Welcome {
        let sent = Self.now
        let welcome: Message.Welcome = try await request(
            "hello", Message.Hello(deviceId: deviceId, secret: secret, time: sent, lastSync: 0)
        )
        clockDifference = welcome.time - (sent + Self.now) / 2
        return welcome
    }

    static func body<Body: Decodable>(_ type: Body.Type, _ data: Data) -> Body? {
        try? JSONDecoder().decode(Message.Content<Body>.self, from: data).body
    }

    private func receive(_ data: Data) {
        guard let header = try? JSONDecoder().decode(Message.Header.self, from: data) else { return }
        if let continuation = waiting.removeValue(forKey: header.id) {
            continuation.resume(returning: (header.type, data))
        } else {
            onMessage(header.type, data)
        }
    }
}
