import SwiftUI

/// Runs early tests T4 to T7, T9 and T10 against the real TV, and keeps notes for the report.
@MainActor
final class TVTester: ObservableObject {
    static let shared = TVTester()

    @Published private(set) var status = "Not connected"
    @Published private(set) var notes: [String] = []
    @Published private(set) var isBusy = false
    @Published private(set) var isConnected = false
    @Published private(set) var needsCode = false
    @Published private(set) var state: Message.State?

    private let connection = TVConnection()
    private let remote = LGRemote()
    private var paired = PairedTV.load()
    private var host = ""
    private var port: Int?
    /// Loading times on the TV, newest last, for working out how far ahead to start.
    private var loadTimes: [Double] = []
    private typealias Starting = CheckedContinuation<Result<Message.Started, TVError>, Never>
    private var starting: Starting?
    private var pairingTries = 0
    private var isReconnecting = false
    private static let file = "test:0:0"

    private init() {
        connection.onMessage = { [weak self] type, data in self?.receive(type, data) }
        connection.onClose = { [weak self] reason in self?.dropped(reason) }
    }

    // MARK: Connecting

    func connect(to found: TVFinder.Found) {
        run {
            guard let address = await TVFinder.address(of: found.endpoint) else { return self.note("Address of the found TV: not available") }
            self.note("Found by name after \(seconds(found.after)), address found")
            await self.connect(host: address.host, port: address.port)
        }
    }

    func connect(address: String) {
        run {
            self.note("Connecting by typed address")
            await self.connect(host: address, port: nil)
        }
    }

    private func connect(host: String, port: Int?) async {
        isConnected = false
        self.host = host
        self.port = port
        await openOnTV()
        // The app needs a moment to open and start its service.
        for attempt in 1...8 {
            do {
                try await openConnection()
                return
            } catch TVError.identityChanged {
                return note("Connection: the TV has a different identity than when it was paired")
            } catch {
                status = "Connecting, try \(attempt)"
                try? await Task.sleep(for: .seconds(1))
            }
        }
        note("Connection: AirTV on the TV did not answer")
    }

    private func openOnTV() async {
        do {
            status = "Look at the TV. Choose Allow if it asks."
            try await remote.connect(host: host)
            try await remote.launchAirTV()
            note("LG remote: connected and opened AirTV")
        } catch {
            note("LG remote: \(summary(error))")
        }
    }

    private func openConnection() async throws {
        try await connection.open(host: host, port: port, fingerprint: paired?.fingerprint)
        guard let paired else {
            pairingTries = 0
            startPairing()
            return
        }
        do {
            let welcome = try await connection.hello(deviceId: deviceId, secret: paired.secret)
            isConnected = true
            status = "Connected to \(welcome.tvName)"
            note("Recognised by the same TV. App \(welcome.appVersion), storage: \(welcome.storage ?? "unknown"), key saved: \(yes(welcome.hasKey))")
        } catch TVError.refused(let code) {
            note("The TV did not recognise this device (\(code)), so it is paired again")
            self.paired = nil
            try await connection.open(host: host, port: port, fingerprint: nil)
            pairingTries = 0
            startPairing()
        }
    }

    /// The TV keeps playing when the connection drops, so this device connects again by itself.
    private func dropped(_ reason: String) {
        // While connecting or pairing, a closed connection is reported there.
        guard isConnected, !isReconnecting else { return }
        note("Connection dropped (\(reason))")
        isReconnecting = true
        Task {
            await reconnect()
            isReconnecting = false
        }
    }

    private func reconnect() async {
        for delay in [1, 2, 4] + Array(repeating: 8, count: 15) {
            status = "Reconnecting"
            try? await Task.sleep(for: .seconds(delay))
            guard isConnected, let paired else { return }
            do {
                try await connection.open(host: host, port: port, fingerprint: paired.fingerprint)
                let welcome = try await connection.hello(deviceId: deviceId, secret: paired.secret)
                state = welcome.state
                note("Reconnected")
                checkStart(welcome.state)
                return
            } catch TVError.noAnswer, TVError.closed {
                continue
            } catch {
                note("Reconnecting: \(summary(error))")
                break
            }
        }
        isConnected = false
        connection.close()
        status = "Connection lost"
    }

    /// The TV can start the video while the connection is down, so its state counts as well as its message.
    private func checkStart(_ state: Message.State) {
        guard starting != nil, state.status == "playing", state.file == Self.file else { return }
        guard abs(state.position - PlayerModel.shared.livePosition) < 10 else { return }
        finishStart(.success(Message.Started(file: Self.file, position: state.position, loadTime: nil)))
    }

    // MARK: Pairing

    private func startPairing() {
        connection.send("pair.start", Message.PairStart(deviceId: deviceId, deviceName: UIDevice.current.name))
        needsCode = true
        status = "Type the code shown on the TV"
    }

    func pair(code: String, torboxKey: String) {
        run {
            do {
                let done: Message.PairDone = try await self.connection.request("pair.code", Message.PairCode(code: code))
                let tv = PairedTV(id: done.tvId, name: done.tvName, secret: done.secret, fingerprint: self.connection.fingerprint)
                PairedTV.save(tv)
                self.paired = tv
                self.needsCode = false
                if !torboxKey.isEmpty { self.connection.send("key.set", Message.KeySet(torboxKey: torboxKey)) }
                _ = try await self.connection.hello(deviceId: self.deviceId, secret: done.secret)
                self.isConnected = true
                self.status = "Paired with \(done.tvName)"
                self.note("Paired")
            } catch TVError.refused("wrongCode") {
                self.status = "That code is not right. Try again."
            } catch {
                self.needsCode = false
                self.note("Pairing: \(self.summary(error))")
            }
        }
    }

    func forget() {
        connection.send("device.forget", Message.Empty())
        isConnected = false
        PairedTV.save(nil)
        paired = nil
        note("Forgot the TV")
    }

    // MARK: Power

    func checkPower() {
        run {
            do {
                let state = try await self.remote.powerState()
                self.note("Power state: \(state)")
            } catch {
                let answers = await TVProbe.answers(at: self.host)
                self.note("Power state: \(self.summary(error)). Answers on port 3001: \(yes(answers))")
            }
        }
    }

    // MARK: Handoff

    func handOff() {
        run {
            guard let start = await self.startOnTV(lead: self.lead) else { return }
            self.note("Handoff: \(start)")
        }
    }

    /// Gives the TV plenty of time to load, so that only its timing is tested.
    func testHolding() {
        run {
            for number in 1...3 {
                if !PlayerModel.shared.isPlaying { PlayerModel.shared.togglePause() }
                try? await Task.sleep(for: .seconds(1))
                guard let start = await self.startOnTV(lead: 15) else { return }
                self.note("Holding \(number) of 3: \(start)")
                self.control("stop")
                try? await Task.sleep(for: .seconds(3))
            }
            self.status = "Finished"
        }
    }

    private var lead: Double {
        let recent = loadTimes.suffix(5)
        return recent.isEmpty ? 7 : recent.reduce(0, +) / Double(recent.count) + 2
    }

    /// Returns a line for the report, or nil if there is nothing to hand off.
    private func startOnTV(lead: Double) async -> String? {
        let player = PlayerModel.shared
        guard let link = player.link, player.isPlaying else {
            status = "Play a TorBox link on this device first."
            return nil
        }
        let here = player.state
        let audio = here.tracks.filter { $0.kind == .audio }
        let text = here.tracks.filter { $0.kind == .sub && !$0.isImage }
        let track = { (track: PlayerTrack) in Message.Track(language: track.language, name: "", format: track.codec) }
        let sent = TVConnection.now
        connection.send("handoff", Message.Handoff(
            file: Self.file,
            link: link,
            title: "Test video",
            position: player.livePosition + lead,
            duration: here.duration,
            audio: audio.firstIndex(where: \.selected) ?? 0,
            subtitle: text.firstIndex(where: \.selected).map { "text:\($0)" } ?? "off",
            tracks: Message.Tracks(audio: audio.map(track), text: text.map(track)),
            deviceName: UIDevice.current.name,
            playAt: sent + lead * 1000 + connection.clockDifference
        ))
        status = "Loading on the TV"
        let result = await withCheckedContinuation { (continuation: Starting) in
            starting = continuation
            Task {
                try? await Task.sleep(for: .seconds(max(30, lead + 25)))
                self.finishStart(.failure(.noAnswer))
            }
        }
        switch result {
        case .success(let started):
            let gap = started.position - player.livePosition
            player.pause()
            let took = (TVConnection.now - sent) / 1000
            if let loadTime = started.loadTime { loadTimes.append(loadTime) }
            status = "Playing on the TV"
            let late = took - lead
            return "TV ready in \(started.loadTime.map(seconds) ?? "an unknown time"), started \(seconds(took)) after the tap, \(seconds(abs(late))) \(late >= 0 ? "after" : "before") the planned moment, TV \(seconds(abs(gap))) \(gap >= 0 ? "ahead of" : "behind") the iPad"
        case .failure(let error):
            connection.send("control", Message.Control(action: "stop"))
            status = "The TV could not play this video"
            return "failed, \(error.summary). iPad still playing: \(yes(player.isPlaying))"
        }
    }

    func control(_ action: String, _ value: Message.Control.Value? = nil) {
        connection.send("control", Message.Control(action: action, value: value))
        if let value {
            switch value {
            case .number(let number) where action == "audio": note("Asked for audio track \(Int(number) + 1)")
            case .text(let text): note("Asked for subtitles: \(text)")
            default: break
            }
        }
    }

    /// Records what you saw, for tests that the app cannot judge by itself.
    func record(_ question: String, _ answer: Bool) { note("\(question): \(yes(answer))") }

    // MARK: Helpers

    private var deviceId: String {
        if let saved = Keychain.data("device").flatMap({ String(data: $0, encoding: .utf8) }) { return saved }
        let new = UUID().uuidString
        Keychain.set(Data(new.utf8), for: "device")
        return new
    }

    private func receive(_ type: String, _ data: Data) {
        switch type {
        case "state":
            state = TVConnection.body(Message.State.self, data)
        case "started":
            if let body = TVConnection.body(Message.Started.self, data) { finishStart(.success(body)) }
        case "failed":
            let reason = TVConnection.body(Message.Failed.self, data)?.reason ?? "unknown"
            finishStart(.failure(.refused(reason)))
        case "error":
            let code = TVConnection.body(Message.Problem.self, data)?.code ?? "unknown"
            if code == "appClosed", needsCode, pairingTries < 8 {
                // The TV app can still be opening.
                pairingTries += 1
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    startPairing()
                }
                return
            }
            needsCode = false
            note("The TV reported: \(code)")
        default:
            break
        }
    }

    private func finishStart(_ result: Result<Message.Started, TVError>) {
        starting?.resume(returning: result)
        starting = nil
    }

    private func run(_ work: @escaping () async -> Void) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            await work()
            isBusy = false
        }
    }

    private func summary(_ error: Error) -> String { (error as? TVError)?.summary ?? "failed" }

    private func note(_ text: String) {
        status = text
        notes.append("\(Date.now.formatted(date: .omitted, time: .shortened)) \(text)")
    }
}

func yes(_ value: Bool) -> String { value ? "yes" : "no" }
