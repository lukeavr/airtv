import Foundation
import Network

/// Waits for iPads and iPhones on the home network, and tells them that this device is there. An iPad or iPhone that plays a video uses it too.
@MainActor
final class HubListener {
    var onReady: (Int) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    var onConnection: (NWConnection) -> Void = { _ in }

    private var name: String
    /// What this device says about itself.
    private let details: [String: String]
    private let service: String
    private var listener: NWListener?
    private var isStopped = false

    private static let ports: [NWEndpoint.Port] = [8766, 8767, 8768, 8769, 8770]

    init(name: String, kind: String) { (self.name, details, service) = (name, ["kind": kind], "_airtv._tcp") }

    /// For a device that must not be taken for a TV.
    init(name: String, details: [String: String], service: String) { (self.name, self.details, self.service) = (name, details, service) }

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

    private var advert: NWListener.Service { .init(name: name, type: service, txtRecord: NWTXTRecord(details)) }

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
