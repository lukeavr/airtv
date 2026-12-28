import CommonCrypto
import Foundation
import Network
import Security

enum LinkError: Error {
    case noAnswer
    case closed
    /// The certificate is not the one saved at pairing.
    case identityChanged
    case refused(String)

    /// A short text for the report. It never holds an address.
    var summary: String {
        switch self {
        case .noAnswer: return "no answer"
        case .closed: return "connection closed"
        case .identityChanged: return "the TV's identity changed"
        case .refused(let code): return "refused (\(code))"
        }
    }
}

/// A secure WebSocket to the TV, built from what iOS 12 has. The TV makes its own certificate, so it is checked by fingerprint.
/// Everything in here runs on one queue. The answers come on the main one.
final class TVLink {
    var onText: (Data) -> Void = { _ in }
    var onClose: (String) -> Void = { _ in }
    private(set) var fingerprint = ""
    private(set) var pings = 0

    private let queue = DispatchQueue(label: "app.airtv.link")
    private let connection: NWConnection
    private let request: Data
    private let expected: String?
    private var codec = WebSocketCodec()
    private var seen = ""
    private var opening: ((Result<Void, LinkError>) -> Void)?
    private var isClosed = false

    init?(host: String, port: Int, path: String, expected: String?) {
        guard let number = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
        self.expected = expected
        request = WebSocketCodec.request(host: host, port: port, path: path)
        let tls = NWProtocolTLS.Options()
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 5
        let box = Box()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let chain = sec_trust_copy_ref(trust).takeRetainedValue()
            let data = SecTrustGetCertificateAtIndex(chain, 0).map { SecCertificateCopyData($0) as Data } ?? Data()
            box.fingerprint = TVLink.sha256(data)
            complete(expected == nil || expected == box.fingerprint)
        }, queue)
        connection = NWConnection(host: NWEndpoint.Host(host), port: number, using: NWParameters(tls: tls, tcp: tcp))
        connection.stateUpdateHandler = { [weak self] state in
            self?.seen = box.fingerprint
            self?.changed(state)
        }
    }

    /// The certificate check also runs on this link's queue.
    private final class Box { var fingerprint = "" }

    func open(limit: Double = 4, done: @escaping (Result<Void, LinkError>) -> Void) {
        queue.async {
            self.opening = done
            self.connection.start(queue: self.queue)
            self.queue.asyncAfter(deadline: .now() + limit) { [weak self] in
                guard let self = self, self.opening != nil else { return }
                self.shut("no answer")
            }
        }
    }

    func send(_ text: Data) {
        queue.async { self.write(WebSocketCodec.frame(.text, text)) }
    }

    func close() {
        queue.async {
            self.write(WebSocketCodec.frame(.close, Data()))
            self.shut("closed on this device")
        }
    }

    private func write(_ data: Data) {
        guard !isClosed else { return }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func changed(_ state: NWConnection.State) {
        switch state {
        case .ready:
            write(request)
            receive()
        case .failed(let error), .waiting(let error): shut(Self.describe(error))
        case .cancelled: shut("closed")
        default: break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.isClosed else { return }
            if let data = data, !data.isEmpty { self.codec.receive(data).forEach(self.handle) }
            if let error = error { return self.shut(Self.describe(error)) }
            if isComplete { return self.shut("ended by the TV") }
            if !self.isClosed { self.receive() }
        }
    }

    private func handle(_ event: WebSocketCodec.Event) {
        switch event {
        case .open:
            let print = seen
            let done = opening
            opening = nil
            DispatchQueue.main.async {
                self.fingerprint = print
                done?(.success(()))
            }
        case .message(let data):
            DispatchQueue.main.async { self.onText(data) }
        case .ping(let payload):
            // The TV checks every 10 seconds that this device is still there.
            write(WebSocketCodec.frame(.pong, payload))
            DispatchQueue.main.async { self.pings += 1 }
        case .pong: break
        case .close: shut("closed by the TV")
        case .failed: shut("the TV's answer was not understood")
        }
    }

    private func shut(_ reason: String) {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        let done = opening
        opening = nil
        let hasChanged = expected != nil && !seen.isEmpty && seen != expected
        DispatchQueue.main.async {
            if let done = done { done(.failure(hasChanged ? .identityChanged : .noAnswer)) } else { self.onClose(reason) }
        }
    }

    private static func sha256(_ data: Data) -> String {
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash) }
        return hash.map { String(format: "%02x", $0) }.joined()
    }

    private static func describe(_ error: NWError) -> String {
        switch error {
        case .posix(let code): return "network error \(code.rawValue)"
        case .tls(let code): return "TLS error \(code)"
        case .dns(let code): return "DNS error \(code)"
        default: return "network error"
        }
    }
}
