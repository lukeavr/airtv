import AVFoundation
import SwiftUI

/// Finds the video that plays on this person's other iPhone or iPad, and controls it. This is the first test of it.
@MainActor
@Observable
final class DeviceRemote {
    static let shared = DeviceRemote()

    private(set) var isLooking = false
    private(set) var state: DeviceMessage.State?
    /// How long it took to connect, from the moment that the video was open and this device was looking.
    private(set) var connectTime: Double?
    private(set) var connectedAt: Date?
    /// How long ago the other device was heard at most, during this connection.
    private(set) var longestSilence = 0.0
    /// How often the connection was lost without the video being closed here.
    private(set) var losses = 0
    /// How long the other device took to answer the last button.
    private(set) var answerTime: Double?
    /// The last connection, after it has ended.
    private(set) var lastLength: Double?
    private(set) var problem: String?

    @ObservationIgnored private let finder = TVFinder(type: DeviceMessage.service)
    @ObservationIgnored private var link: WebSocketLink?
    @ObservationIgnored private var hello = ""
    @ObservationIgnored private var isProven = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var lookingSince = Date.now
    @ObservationIgnored private var heard = Date.now
    @ObservationIgnored private var positionRead = Date.now
    /// After a failed attempt, the next one waits a moment.
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private var asked: (isPaused: Bool, at: Date)?
    @ObservationIgnored private var silence: AVAudioPlayer?
    @ObservationIgnored private var isInterrupted = false
    @ObservationIgnored private let nowPlaying = NowPlaying()

    /// The other device reports every second. After this long without a word, the connection counts as lost.
    private static let quietLimit = 6.0
    private static let anotherKey = "another key"

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                guard DeviceRemote.shared.silence != nil else { return }
                DeviceRemote.shared.isInterrupted = true
                DeviceRemote.shared.stopControls()
            }
        }
    }

    /// The position at this moment. The other device sends it once a second.
    var livePosition: Double {
        guard let state else { return 0 }
        return state.isPaused ? state.position : min(state.duration, state.position + Date.now.timeIntervalSince(positionRead))
    }

    // MARK: Looking

    func start() {
        guard work == nil else { return }
        isLooking = true
        (losses, lastLength, problem, isInterrupted) = (0, nil, nil, false)
        look()
        work = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        isLooking = false
        finder.stop()
        if state != nil { log("stopped here after \(seconds(length))") }
        end()
    }

    /// Call when the app comes back on screen. iOS ends the search when it freezes an app.
    func returned() {
        isInterrupted = false
        if isLooking, state == nil { look() }
    }

    private func look() {
        lookingSince = .now
        finder.start()
    }

    private func tick() async {
        if state != nil {
            longestSilence = max(longestSilence, Date.now.timeIntervalSince(heard))
            if Date.now.timeIntervalSince(heard) > Self.quietLimit { link?.close(because: "silent") }
            updateControls()
        }
        guard link == nil, Date.now >= retryAt else { return }
        for found in finder.found where found.details["id"] != SharedPlayer.shared.id {
            guard let address = await TVFinder.address(of: found.endpoint), !Task.isCancelled else { continue }
            await connect(address.host, address.port)
            if link != nil || Task.isCancelled { return }
        }
    }

    private func connect(_ host: String, _ port: Int) async {
        guard let new = WebSocketLink(host: host, port: port, path: "/v1", expected: nil) else { return }
        link = new
        isProven = false
        new.onText = { [weak self, weak new] data in
            if let self, let new, self.link === new { self.receive(data) }
        }
        new.onClose = { [weak self, weak new] in
            if let self, let new, self.link === new { self.lost(new.closeReason) }
        }
        guard (try? await new.open(limit: 4)) != nil, link === new else { return }
        hello = DeviceMessage.nonce()
        send("hello", DeviceMessage.Hello(nonce: hello))
        // A device that never answers makes room for the next one.
        Task { [weak self, weak new] in
            try? await Task.sleep(for: .seconds(4))
            if let self, let new, self.link === new, self.state == nil { new.close(because: "no answer") }
        }
    }

    private func receive(_ data: Data) {
        switch DeviceMessage.type(of: data) {
        case "challenge":
            let key = AppModel.shared.key
            guard let link, !isProven, !key.isEmpty, let challenge = DeviceMessage.body(DeviceMessage.Challenge.self, data) else { return }
            let proof = { DeviceMessage.proof($0, key: key, hello: self.hello, challenge: challenge.nonce, fingerprint: link.fingerprint) }
            guard challenge.proof == proof("player") else {
                problem = "Another device was found, but it uses a different TorBox key."
                log("the other device has another key")
                return link.close(because: Self.anotherKey)
            }
            isProven = true
            send("answer", DeviceMessage.Answer(proof: proof("remote")))
        case "state":
            guard isProven, let new = DeviceMessage.body(DeviceMessage.State.self, data) else { return }
            let now = Date.now
            if state == nil {
                (connectedAt, longestSilence, answerTime, problem) = (now, 0, nil, nil)
                let time = min(new.age, now.timeIntervalSince(lookingSince))
                connectTime = time
                log("connected after \(seconds(time)), video on \(new.place)")
            } else {
                longestSilence = max(longestSilence, now.timeIntervalSince(heard))
                if new.place != state?.place { log("the other device is now on \(new.place)") }
            }
            if let asked, asked.isPaused == new.isPaused {
                answerTime = now.timeIntervalSince(asked.at)
                self.asked = nil
            }
            (heard, positionRead) = (now, now)
            state = new
            updateControls()
        default: break
        }
    }

    private var length: Double { connectedAt.map { Date.now.timeIntervalSince($0) } ?? 0 }

    private func lost(_ reason: String) {
        let wasConnected = state != nil
        retryAt = .now.addingTimeInterval(reason == Self.anotherKey ? 5 : 0.5)
        if wasConnected {
            losses += 1
            lastLength = length
            let side = UIApplication.shared.applicationState == .background ? "in the background" : "on screen"
            log("connection ended after \(seconds(length)) (\(reason)), \(side) here, \(state?.place ?? "?") there, longest silence \(seconds(longestSilence))")
        }
        end()
        if wasConnected, isLooking { look() }
    }

    private func end() {
        let old = link
        link = nil
        old?.close()
        (state, connectedAt, asked, isProven) = (nil, nil, nil, false)
        stopControls()
    }

    // MARK: Controls

    func setPaused(_ isPaused: Bool) {
        asked = (isPaused, .now)
        send("control", DeviceMessage.Control(action: isPaused ? "pause" : "play"))
    }

    func seek(to position: Double) {
        guard let duration = state?.duration else { return }
        let place = min(max(0, position), max(0, duration - 1))
        state?.position = place
        positionRead = .now
        send("control", DeviceMessage.Control(action: "seek", value: place))
    }

    func setVolume(_ volume: Double) { send("control", DeviceMessage.Control(action: "volume", value: volume)) }

    private func send(_ type: String, _ body: some Encodable) {
        if let data = DeviceMessage.encode(type, body) { link?.send(data) }
    }

    // MARK: Lock screen

    /// Silence keeps AirTV running and in Control Centre while this device is locked, as with a TV. A video here, or on a TV, goes first.
    private func updateControls() {
        guard let state, !PlayerModel.shared.isInUse, !TVControls.shared.isOn else { return stopControls() }
        if silence == nil { startControls() }
        guard silence != nil else { return }
        nowPlaying.update(title: state.title, place: "On \(state.name)", position: livePosition, duration: state.duration, isPlaying: !state.isPaused)
    }

    private func startControls() {
        let audio = AVAudioSession.sharedInstance()
        guard !isInterrupted, !audio.isOtherAudioPlaying, (try? audio.setActive(true)) != nil,
              let player = try? AVAudioPlayer(data: TVControls.silentSound) else { return }
        player.numberOfLoops = -1
        guard player.play() else { return }
        silence = player
        nowPlaying.start(.init(
            play: { [weak self] in self?.setPaused(false) },
            // The silence plays on while the video is paused, so Control Centre can send another pause then.
            pause: { [weak self] in self?.setPaused(self?.state?.isPaused == false) },
            skip: { [weak self] in self?.seek(to: (self?.livePosition ?? 0) + $0) },
            seek: { [weak self] in self?.seek(to: $0) }
        ))
        log("lock screen controls on")
    }

    private func stopControls() {
        guard let silence else { return }
        silence.stop()
        self.silence = nil
        nowPlaying.stop()
        if !PlayerModel.shared.isInUse, !TVControls.shared.isOn {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func log(_ text: String) { EventLog.shared.add("Device remote: \(text)") }
}
