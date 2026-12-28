import Foundation
import Network

/// Waits for iPads and iPhones on the home network, and tells them that this Apple TV is there.
@MainActor
final class HubListener {
    var onReady: (Int) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    var onConnection: (NWConnection) -> Void = { _ in }

    private var name: String
    private let kind: String
    private var listener: NWListener?
    private var isStopped = false

    private static let service = "_airtv._tcp"
    private static let ports: [NWEndpoint.Port] = [8766, 8767, 8768, 8769, 8770]

    init(name: String, kind: String) { (self.name, self.kind) = (name, kind) }

    func start() {
        do { try listen(on: 0, HubIdentity.load()) } catch { fail(error) }
    }

    func stop() {
        isStopped = true
        listener?.cancel()
        listener = nil
    }

    func rename(_ name: String) {
        self.name = name
        listener?.service = advert
    }

    private var advert: NWListener.Service { .init(name: name, type: Self.service, txtRecord: NWTXTRecord(["kind": kind])) }

    private func listen(on index: Int, _ identity: sec_identity_t) throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        socket.maximumMessageSize = 1024 * 1024
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        let listener = try NWListener(using: parameters, on: Self.ports[index])
        listener.service = advert
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready: self.onReady(Int(Self.ports[index].rawValue))
                case .failed(let error):
                    listener.cancel()
                    // Another app has this port. Paired devices try all five.
                    guard case .posix(.EADDRINUSE) = error, index + 1 < Self.ports.count else { return self.fail(error) }
                    do { try self.listen(on: index + 1, identity) } catch { self.fail(error) }
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, !self.isStopped else { return connection.cancel() }
                self.onConnection(connection)
            }
        }
        self.listener = listener
        listener.start(queue: .global(qos: .userInitiated))
    }

    private func fail(_ error: Error) {
        stop()
        onFailure(error)
    }
}
