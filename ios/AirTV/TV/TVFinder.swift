import Foundation
import Network

/// Finds TVs that are running AirTV on the home network.
@MainActor
final class TVFinder: ObservableObject {
    static let airTV = "_airtv._tcp"

    struct Found: Identifiable, Equatable {
        var name: String
        var endpoint: NWEndpoint
        var after: Double
        /// What it says about itself.
        var details: [String: String]
        var kind: String? { details["kind"] }
        var id: String { name }
    }

    @Published private(set) var found: [Found] = []
    private var browser: NWBrowser?
    private var began = Date.now
    private let type: String

    init(type: String = TVFinder.airTV) { self.type = type }

    func start() {
        stop()
        found = []
        began = .now
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            Task { @MainActor in self?.update(results) }
        }
        browser.start(queue: .global(qos: .userInitiated))
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        found = results.compactMap { result in
            guard case .service(let name, _, _, _) = result.endpoint else { return nil }
            let after = found.first { $0.name == name }?.after ?? Date.now.timeIntervalSince(began)
            var details: [String: String] = [:]
            if case .bonjour(let record) = result.metadata { details = record.dictionary }
            return Found(name: name, endpoint: result.endpoint, after: after, details: details)
        }
        .sorted { $0.name < $1.name }
    }

    /// Turns a found TV into an address and port, by connecting to it briefly.
    static func address(of endpoint: NWEndpoint) async -> (host: String, port: Int)? {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        defer { connection.cancel() }
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue(label: "app.airtv.resolve")
            var finished = false
            func finish(_ result: (host: String, port: Int)?) {
                guard !finished else { return }
                finished = true
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint else { return finish(nil) }
                    // An address can end with the name of the network it was found on, such as %en0.
                    let text = "\(host)".split(separator: "%").first.map(String.init) ?? ""
                    finish((text, Int(port.rawValue)))
                case .failed: finish(nil)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 5) { finish(nil) }
            connection.start(queue: queue)
        }
    }
}
