import Foundation
import Network

/// Checks whether a TV answers on one of its ports.
enum TVProbe {
    /// LG's remote control port, which answers whenever the TV is on.
    static let lg = 3001

    static func answers(at address: String, port: Int = lg) async -> Bool {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "app.airtv.probe")
            let connection = NWConnection(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: UInt16(port))!, using: .tcp)
            var finished = false
            func finish(_ result: Bool) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed: finish(false)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 1) { finish(false) }
            connection.start(queue: queue)
        }
    }
}
