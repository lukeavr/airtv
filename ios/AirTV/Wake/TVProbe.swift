import Foundation
import Network

/// Checks whether the TV answers on LG's remote control port.
enum TVProbe {
    static func answers(at address: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "app.airtv.probe")
            let connection = NWConnection(host: NWEndpoint.Host(address), port: 3001, using: .tcp)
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
