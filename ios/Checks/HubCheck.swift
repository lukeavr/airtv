import Foundation
import Network

/// Connects the iPad's own connection code with the Apple TV's, on a Mac: the certificate, the secure WebSocket, large messages and pings.
@main
struct HubCheck {
    @MainActor static func main() async {
        do {
            let port = try await listen()
            try await connect(port)
            print("The Apple TV's connection works.")
        } catch {
            print("Failed: \(error)")
            exit(1)
        }
    }

    enum Problem: Error { case text(String) }

    @MainActor private static var links: [HubLink] = []
    @MainActor private static var listener: HubListener?

    /// The Apple TV's side sends every message back.
    @MainActor private static func listen() async throws -> Int {
        let listener = HubListener(name: "Check", kind: "appletv")
        self.listener = listener
        listener.onConnection = { connection in
            let link = HubLink(connection)
            links.append(link)
            link.onMessage = { [weak link] in link?.send($0) }
            link.onClose = { [weak link] in links.removeAll { $0 === link } }
            link.open()
        }
        return try await withCheckedThrowingContinuation { continuation in
            listener.onReady = { continuation.resume(returning: $0) }
            listener.onFailure = { continuation.resume(throwing: $0) }
            listener.start()
        }
    }

    @MainActor private static func connect(_ port: Int) async throws {
        var prints: [String] = []
        for expected in [nil, "saved"] {
            guard let link = WebSocketLink(host: "127.0.0.1", port: port, path: "/v1", expected: expected == nil ? nil : prints[0]) else { throw Problem.text("no link") }
            var received: Data?
            link.onText = { received = $0 }
            try await link.open(limit: 10)
            prints.append(link.fingerprint)
            for size in [10, 900_000] {
                received = nil
                let sent = Data(repeating: 65, count: size)
                link.send(sent)
                for _ in 0..<100 where received == nil { try await Task.sleep(for: .milliseconds(50)) }
                guard received == sent else { throw Problem.text("a message of \(size) bytes came back as \(received?.count ?? -1)") }
            }
            // Three checks without an answer would end the connection.
            for _ in 0..<4 {
                links.last?.check()
                try await Task.sleep(for: .milliseconds(300))
            }
            guard links.count == 1 else { throw Problem.text("the pings were not answered") }
            link.close()
            for _ in 0..<40 where !links.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
            guard links.isEmpty else { throw Problem.text("the Apple TV did not notice that the connection closed") }
        }
        guard prints[0].count == 64, prints[0] == prints[1] else { throw Problem.text("the certificate changed") }
        // Another Apple TV in its place is refused.
        guard let wrong = WebSocketLink(host: "127.0.0.1", port: port, path: "/v1", expected: String(repeating: "0", count: 64)) else { throw Problem.text("no link") }
        do { try await wrong.open(limit: 10) } catch TVError.identityChanged { return }
        throw Problem.text("another certificate was accepted")
    }
}
