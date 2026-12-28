import Foundation
import Network

/// The Apple TV's own remote control connection, as the remote in Control Centre uses it. It switches the Apple TV on, opens AirTV on it and
/// sets the volume. Apple does not publish it, so everything here can stop working after a tvOS update. Handing videos over does not need it,
/// as long as AirTV is open on the Apple TV.
@MainActor
final class AppleRemote {
    static let service = "_companion-link._tcp"

    private var connection: NWConnection?
    private var buffer = Data()
    private var cipher: AppleRemoteCipher?
    private var pairing: Waiting?
    private var replies: [Int64: Waiting] = [:]
    private var number = Int64.random(in: 1...10_000)
    private var setup: (work: ApplePairingSetup, asked: Data)?
    private typealias Waiting = CheckedContinuation<Data, Error>

    var isOpen: Bool { connection != nil && cipher != nil }

    /// The name under which the Apple TV at this address offers its remote control. Homes can have several, and other Apple devices offer it too.
    static func name(at host: String) async -> String? {
        let finder = TVFinder(type: service)
        finder.start()
        defer { finder.stop() }
        var looked: Set<String> = []
        for _ in 0..<16 {
            try? await Task.sleep(for: .milliseconds(250))
            for found in finder.found where found.details["rpMd"]?.hasPrefix("AppleTV") != false && looked.insert(found.name).inserted {
                if await TVFinder.address(of: found.endpoint)?.host == host { return found.name }
            }
        }
        return nil
    }

    // MARK: Pairing

    /// Asks the Apple TV to show its code. It is then given to `finishPairing` within about half a minute.
    func startPairing(_ name: String) async throws {
        try await open(name)
        let work = ApplePairingSetup()
        setup = (work, try await exchange(.setupStart, work.start))
    }

    func finishPairing(code: String, as name: String) async throws -> AppleRemoteKey {
        guard var (work, asked) = setup else { throw TVError.closed }
        setup = nil
        defer { close() }
        let proof = try await Task.detached { [work] in
            var work = work
            return (try work.prove(code, answering: asked), work)
        }.value
        work = proof.1
        let answer = try await exchange(.setupNext, proof.0)
        return try work.finish(try await exchange(.setupNext, try work.introduce(as: name, answering: answer)))
    }

    // MARK: Using it

    func connect(_ name: String, key: AppleRemoteKey, as device: String) async throws {
        if isOpen { return }
        try await open(name)
        do {
            let check = ApplePairingCheck(key: key)
            let (proof, cipher) = try check.prove(answering: try await exchange(.verifyStart, check.start))
            try check.finish(try await exchange(.verifyNext, proof))
            self.cipher = cipher
            // The Apple TV wants to know who asks before it does anything.
            let short = String(key.id.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
            _ = try await ask("_systemInfo", [
                ("_bf", .int(0)), ("_cf", .int(512)), ("_clFl", .int(128)), ("_i", .string(short)), ("_idsID", .string(key.id)),
                ("_pubID", .string(key.tv.prefix(6).map { String(format: "%02X", $0) }.joined(separator: ":"))), ("_sf", .int(256)), ("_sv", .string("170.18")),
                ("model", .string("iPad16,3")), ("name", .string(device)),
            ])
            _ = try await ask("_sessionStart", [("_srvT", .string("com.apple.tvremoteservices")), ("_sid", .int(Int64.random(in: 0...0xffff_ffff)))])
            // Newer versions of tvOS leave some questions unanswered without this. Older ones do not know it.
            _ = try? await ask("TVRCSessionStart", [("ProtocolVersionKey", .string("1.2"))], limit: 2)
        } catch {
            close()
            throw error
        }
    }

    func wake() async throws { try await press(13) }

    /// Nil when this version of tvOS does not say.
    func isAwake() async -> Bool? {
        guard let state = try? await ask("FetchAttentionState", [])["_c"]?["state"]?.int else { return nil }
        return state != 1
    }

    func launch(_ app: String) async throws { try await launch(("_bundleID", .string(app))) }

    /// Opens the app that a link belongs to.
    func openLink(_ link: String) async throws { try await launch(("_urlS", .string(link))) }

    private func launch(_ what: (String, Opack)) async throws {
        let reply = try await ask("_launchApp", [what])
        if let problem = reply["_ec"]?.int, problem != 0 { throw TVError.refused("open \(problem)") }
    }

    func stepVolume(up: Bool) async throws { try await press(up ? 8 : 9) }

    /// From 0 to 100. Nil when the Apple TV cannot tell, such as when the TV or a receiver sets its own volume.
    func volume() async throws -> Double? { try await ask("_mcc", [("_mcc", .int(5))])["_c"]?["_vol"]?.number.map { $0 * 100 } }

    func setVolume(_ level: Double) async throws { _ = try await ask("_mcc", [("_mcc", .int(6)), ("_vol", .double(level / 100))]) }

    private func press(_ button: Int64) async throws {
        for state in [Int64(1), 2] { _ = try await ask("_hidC", [("_hBtS", .int(state)), ("_hidC", .int(button))]) }
    }

    func close() { ended(TVError.closed) }

    // MARK: The connection

    private func open(_ name: String) async throws {
        close()
        let connection = NWConnection(to: .service(name: name, type: Self.service, domain: "local.", interface: nil), using: .tcp)
        self.connection = connection
        let opened = AsyncStream<Bool> { stream in
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                switch state {
                case .ready: stream.yield(true)
                case .failed, .cancelled:
                    stream.finish()
                    Task { @MainActor in if let self, let connection, self.connection === connection { self.ended(TVError.closed) } }
                default: break
                }
            }
            // An Apple TV that is asleep can take a moment to answer.
            Task {
                try? await Task.sleep(for: .seconds(8))
                stream.finish()
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        for await _ in opened {
            receive(connection)
            return
        }
        close()
        throw TVError.noAnswer
    }

    private func receive(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak connection] data, _, isLast, error in
            Task { @MainActor in
                guard let self, let connection, self.connection === connection else { return }
                if let data {
                    self.buffer += data
                    while let (frame, header) = RemoteFrame.take(from: &self.buffer) { self.took(frame, header) }
                }
                if isLast || error != nil { self.ended(TVError.closed) } else { self.receive(connection) }
            }
        }
    }

    private func took(_ frame: RemoteFrame, _ header: Data) {
        switch frame.kind {
        case .setupStart, .setupNext, .verifyStart, .verifyNext:
            pairing?.resume(returning: frame.content)
            pairing = nil
        case .encrypted:
            guard let content = try? cipher?.open(frame.content, header: header) else { return ended(TVError.closed) }
            guard let message = try? Opack(content), let id = message["_x"]?.int, message["_t"]?.int == 3 else { return }
            replies.removeValue(forKey: id)?.resume(returning: content)
        default: break
        }
    }

    private func ended(_ error: Error) {
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        (connection, cipher, buffer) = (nil, nil, Data())
        pairing?.resume(throwing: error)
        pairing = nil
        replies.values.forEach { $0.resume(throwing: error) }
        replies = [:]
    }

    private func send(_ kind: RemoteFrame.Kind, _ content: Data) throws {
        guard let connection else { throw TVError.closed }
        var data = RemoteFrame.header(kind, length: content.count) + content
        if cipher != nil {
            let header = RemoteFrame.header(kind, length: content.count + 16)
            data = header + (try cipher!.seal(content, header: header))
        }
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    /// One step of pairing. The Apple TV answers each before the next.
    private func exchange(_ kind: RemoteFrame.Kind, _ content: Data) async throws -> Data {
        let limit = Task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { ended(TVError.noAnswer) }
        }
        defer { limit.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pairing = continuation
            do { try send(kind, content) } catch {
                pairing = nil
                continuation.resume(throwing: error)
            }
        }
    }

    private func ask(_ name: String, _ fields: [(String, Opack)], limit: Double = 5) async throws -> Opack {
        number += 1
        let id = number
        let content = Opack.fields([("_i", .string(name)), ("_t", .int(2)), ("_c", .fields(fields)), ("_x", .int(id))]).packed
        let reply = try await withCheckedThrowingContinuation { (continuation: Waiting) in
            replies[id] = continuation
            do { try send(.encrypted, content) } catch {
                replies.removeValue(forKey: id)?.resume(throwing: error)
                return
            }
            Task {
                try? await Task.sleep(for: .seconds(limit))
                self.replies.removeValue(forKey: id)?.resume(throwing: TVError.noAnswer)
            }
        }
        return try Opack(reply)
    }
}
