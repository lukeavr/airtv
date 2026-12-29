import Foundation

/// AirTV's messages to the TV: pairing, handing over a video and control. They match `shared/protocol.ts`.
final class TVSession {
    static let ports = Array(8766...8770)

    var onMessage: (String, [String: Any]) -> Void = { _, _ in }
    var onClose: (String) -> Void = { _ in }
    private(set) var link: TVLink?
    private var waiting: [String: (Result<[String: Any], LinkError>) -> Void] = [:]

    /// Tries the usual port first, then the ones AirTV uses when that is taken.
    func open(host: String, ports: [Int] = TVSession.ports, fingerprint: String?, done: @escaping (Result<Void, LinkError>) -> Void) {
        close()
        guard let port = ports.first, let link = TVLink(host: host, port: port, path: "/v1", expected: fingerprint) else {
            return done(.failure(.noAnswer))
        }
        link.open { result in
            switch result {
            case .success:
                self.link = link
                link.onText = { [weak self] in self?.receive($0) }
                link.onClose = { [weak self, weak link] reason in
                    guard let self = self, self.link === link else { return }
                    self.link = nil
                    self.fail()
                    self.onClose(reason)
                }
                done(.success(()))
            case .failure(.identityChanged): done(.failure(.identityChanged))
            case .failure(let error):
                if ports.count == 1 { done(.failure(error)) } else {
                    self.open(host: host, ports: Array(ports.dropFirst()), fingerprint: fingerprint, done: done)
                }
            }
        }
    }

    /// Closed by hand, so `onClose` is not called.
    func close() {
        let old = link
        link = nil
        fail()
        old?.close()
    }

    private func fail() {
        let all = waiting.values
        waiting = [:]
        all.forEach { $0(.failure(.closed)) }
    }

    func send(_ type: String, _ body: [String: Any] = [:], id: String = UUID().uuidString) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["v": 1, "type": type, "id": id, "body": body]) else { return }
        link?.send(data)
    }

    /// Sends a message and waits for the reply with the same ID.
    func request(_ type: String, _ body: [String: Any], limit: Double = 10, done: @escaping (Result<[String: Any], LinkError>) -> Void) {
        guard link != nil else { return done(.failure(.closed)) }
        let id = UUID().uuidString
        waiting[id] = done
        send(type, body, id: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { self.waiting.removeValue(forKey: id)?(.failure(.noAnswer)) }
    }

    private func receive(_ data: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = message["type"] as? String else { return }
        let body = message["body"] as? [String: Any] ?? [:]
        if let id = message["id"] as? String, let done = waiting.removeValue(forKey: id) {
            done(type == "error" ? .failure(.refused(body["code"] as? String ?? "unknown")) : .success(body))
        } else {
            onMessage(type, body)
        }
    }
}
