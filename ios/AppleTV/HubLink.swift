import Foundation
import Network

/// One iPad or iPhone that is connected to this Apple TV.
@MainActor
final class HubLink {
    /// Nil until the device has introduced itself.
    var deviceId: String?
    /// The profile of the device on this Apple TV. Nil until it has chosen one: nothing is shared with it before that.
    var profile: String?
    /// Its profile has changed, so it has to connect again. Whatever it still sends belongs to the old one.
    var isOver = false
    /// What it was told last about another profile's video.
    var busy: String?
    /// Add this to one of the device's times to get this Apple TV's time. Whole milliseconds, so that a time that goes there and back stays the same.
    var offset = 0.0
    /// The newest change of a position that the device has been sent, on this Apple TV's clock.
    var sent = 0.0
    var onMessage: (Data) -> Void = { _ in }
    var onClose: () -> Void = {}

    private let connection: NWConnection
    private var missed = 0
    private var isClosed = false

    init(_ connection: NWConnection) { self.connection = connection }

    func open() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed, .waiting, .cancelled: self?.close()
                default: break
                }
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        receive()
    }

    func send(_ data: Data) {
        guard !isClosed else { return }
        let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    /// Asks whether the device is still there. One that has not answered twice is let go.
    func check() {
        guard missed < 2 else { return close() }
        missed += 1
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        metadata.setPongHandler(.global(qos: .utility)) { [weak self] error in
            if error == nil { Task { @MainActor in self?.missed = 0 } }
        }
        connection.send(
            content: Data("AirTV".utf8), contentContext: .init(identifier: "ping", metadata: [metadata]), isComplete: true, completion: .contentProcessed { _ in }
        )
    }

    /// `afterSending` lets what was sent last arrive first.
    func close(afterSending: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        let connection = connection
        if afterSending {
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                connection.cancel()
            }
        } else {
            connection.cancel()
        }
        onClose()
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, context, _, error in
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            let opcode = metadata?.opcode
            Task { @MainActor in
                guard let self, !self.isClosed else { return }
                if error != nil || opcode == .close || (opcode == nil && data == nil) { return self.close() }
                self.missed = 0
                if opcode != .ping, opcode != .pong, let data, !data.isEmpty { self.onMessage(data) }
                self.receive()
            }
        }
    }
}
