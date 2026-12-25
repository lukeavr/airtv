import CryptoKit
import Foundation
import Network
import Security

enum TVError: Error {
    case noAnswer
    case closed
    /// The certificate is not the one saved at pairing.
    case identityChanged
    case refused(String)

    /// A short text for the report. It never holds an address.
    var summary: String {
        switch self {
        case .noAnswer: "no answer"
        case .closed: "connection closed"
        case .identityChanged: "the TV's identity changed"
        case .refused(let code): "refused (\(code))"
        }
    }
}

/// A secure WebSocket to the TV. The TV makes its own certificate, so it is checked by fingerprint.
@MainActor
final class WebSocketLink {
    private(set) var fingerprint = ""
    var onText: (Data) -> Void = { _ in }
    var onClose: () -> Void = {}

    private let connection: NWConnection
    private let expected: String?
    private var opening: CheckedContinuation<Void, Error>?
    private var identityChanged = false
    private var isClosed = false

    init?(host: String, port: Int, path: String, expected: String?) {
        guard let url = URL(string: "wss://\(host):\(port)\(path)") else { return nil }
        self.expected = expected
        let tls = NWProtocolTLS.Options()
        let seen = Seen()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            let data = chain?.first.map { SecCertificateCopyData($0) as Data } ?? Data()
            let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            seen.set(fingerprint)
            complete(expected == nil || expected == fingerprint)
        }, .global(qos: .userInitiated))
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let parameters = NWParameters(tls: tls, tcp: tcp)
        let socket = NWProtocolWebSocket.Options()
        socket.autoReplyPing = true
        parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.changed(state, seen: seen.value) }
        }
    }

    /// The certificate check runs on another queue, so its result is passed through a lock.
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        var value: String { lock.withLock { text } }
        func set(_ new: String) { lock.withLock { text = new } }
    }

    func open(limit: Double = 5) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            opening = continuation
            connection.start(queue: .global(qos: .userInitiated))
            Task {
                try? await Task.sleep(for: .seconds(limit))
                self.finishOpening(.failure(TVError.noAnswer))
            }
        }
        receive()
    }

    func send(_ data: Data) {
        let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        connection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        finishOpening(.failure(TVError.closed))
        onClose()
    }

    private func changed(_ state: NWConnection.State, seen: String) {
        fingerprint = seen
        identityChanged = expected != nil && !seen.isEmpty && seen != expected
        switch state {
        case .ready: finishOpening(.success(()))
        // Waiting means that the TV did not accept the connection. There is no reason to keep trying here.
        case .failed, .waiting, .cancelled: close()
        default: break
        }
    }

    private func finishOpening(_ result: Result<Void, Error>) {
        guard let opening else { return }
        self.opening = nil
        if case .failure = result {
            opening.resume(throwing: identityChanged ? TVError.identityChanged : TVError.noAnswer)
            close()
        } else {
            opening.resume()
        }
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self, !self.isClosed else { return }
                if let data, !data.isEmpty { self.onText(data) }
                if error != nil || data == nil { self.close() } else { self.receive() }
            }
        }
    }
}
