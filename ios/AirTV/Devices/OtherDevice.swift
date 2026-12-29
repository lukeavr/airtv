import Foundation

/// Another iPhone or iPad of the same profile that has AirTV open (see `DeviceKeys`): what plays there, its remote control, and moving videos to it.
@MainActor
@Observable
final class OtherDevice: PlaybackSource {
    let sourceID: String
    private(set) var about: DeviceMessage.About?
    private(set) var state: Message.State?
    private(set) var isReconnecting = false
    /// A video is on its way to this device, or from it to a TV.
    private(set) var isMoving = false
    private var ownNotice: String?
    private var wantedVolume: Double?

    @ObservationIgnored private var link: WebSocketLink?
    @ObservationIgnored private var hello = (nonce: "", time: 0.0)
    @ObservationIgnored private var isProven = false
    /// What this device recognised the other one with, and whether they share watch history.
    @ObservationIgnored private var keys = DeviceKeys.none
    @ObservationIgnored private var sharesHistory = false
    /// Add this to this device's time to get the other one's, in milliseconds.
    @ObservationIgnored private var clockDifference = 0.0
    @ObservationIgnored private var heard = Date.now
    @ObservationIgnored private var positionRead = Date.now
    @ObservationIgnored private var lostAt: Date?
    @ObservationIgnored private var retryAt = Date.distantPast
    @ObservationIgnored private var volumeWork: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The handoff under way, and what the other device said about it.
    @ObservationIgnored private var sent = ""
    /// The video on its way from there to a TV is a YouTube video.
    @ObservationIgnored private var movesYouTube = false
    @ObservationIgnored private var answer: Result<Message.Started, TVError>?

    /// The other device reports every two seconds at least. After this long without a word, the connection counts as lost.
    private static let quietLimit = 7.0
    /// How long the remote waits for the connection to come back.
    private static let patience = 10.0
    private static let startLimit = 40.0
    /// One press of a volume button, from 0 to 100, as on the device itself.
    private static let volumeStep = 100.0 / 16
    private static let loadTimesFile = SavedFile<LoadTimes>("load-times-devices")

    init(_ id: String) { sourceID = id }

    var name: String { about?.name ?? "Other device" }
    var symbol: String { about?.symbol ?? "ipad" }
    var notice: String? { ownNotice ?? about?.notice }
    var isConnected: Bool { about != nil && link != nil }
    /// A video can be opened there.
    var isReady: Bool { isConnected && about?.isOnScreen == true }
    /// How far a video from there has got on its way to a TV.
    var step: String? { about?.step }

    var livePosition: Double {
        guard let state else { return 0 }
        return state.status == "playing" ? min(state.duration, state.position + Date.now.timeIntervalSince(positionRead)) : state.position
    }

    // MARK: Connection

    /// Nothing holds it any more.
    var isGone: Bool { link == nil && lostAt.map { Date.now.timeIntervalSince($0) > Self.patience } ?? false }
    var needsConnection: Bool { link == nil && Date.now >= retryAt }

    func check() {
        guard link != nil else {
            // After a while without it, nothing is shown of it.
            if isGone, state != nil || about != nil { forget() }
            return
        }
        if Date.now.timeIntervalSince(heard) > Self.quietLimit { link?.close(because: "silent") }
    }

    func connect(_ host: String, _ port: Int) async {
        guard link == nil, let new = WebSocketLink(host: host, port: port, path: "/v1", expected: nil) else { return }
        (link, isProven, heard) = (new, false, .now)
        new.onText = { [weak self, weak new] data in
            if let self, let new, self.link === new { self.receive(data) }
        }
        new.onClose = { [weak self, weak new] in
            if let self, let new, self.link === new { self.lost(new.closeReason) }
        }
        guard (try? await new.open(limit: 4)) != nil, link === new else { return }
        hello = (DeviceMessage.nonce(), DeviceMessage.now)
        keys = .own
        send("hello", DeviceMessage.Hello(nonce: hello.nonce, time: hello.time, groups: keys.tags(hello.nonce)))
    }

    func close() {
        let old = link
        link = nil
        old?.close()
        lostAt = lostAt ?? .now
        forget()
    }

    private func forget() {
        let wasPlaying = isPlaying
        (state, about, isReconnecting, ownNotice, wantedVolume) = (nil, nil, false, nil, nil)
        OtherDevices.shared.ended(self)
        if wasPlaying { TVControls.shared.update() }
    }

    private func lost(_ reason: String) {
        if state != nil { log("connection ended (\(reason))") }
        link = nil
        (lostAt, isProven) = (lostAt ?? .now, false)
        retryAt = .now.addingTimeInterval(reason == Self.anotherKey ? 60 : 0.5)
        // The video there goes on, so the remote waits for the connection to come back.
        if isPlaying { isReconnecting = true } else { forget() }
    }

    private static let anotherKey = "another key"

    private func send(_ type: String, _ body: some Encodable, id: String = UUID().uuidString) {
        if let data = DeviceMessage.encode(type, body, id: id) { link?.send(data) }
    }

    private func receive(_ data: Data) {
        guard let header = DeviceMessage.header(of: data), let link else { return }
        if header.type == "challenge" {
            guard !isProven, let challenge = DeviceMessage.body(DeviceMessage.Challenge.self, data) else { return }
            let common = keys.common(with: challenge.groups, hello.nonce)
            // Somebody else's device, or one with an older key.
            guard let key = keys.secret(common, with: challenge.groups) else { return link.close(because: Self.anotherKey) }
            let proof = { (side: String) in
                DeviceMessage.proof(side, key: key, hello: self.hello.nonce, challenge: challenge.nonce, fingerprint: link.fingerprint)
            }
            guard challenge.proof == proof("player") else { return link.close(because: Self.anotherKey) }
            isProven = true
            sharesHistory = keys.sharesHistory(common)
            clockDifference = challenge.time - (hello.time + DeviceMessage.now) / 2
            return send("answer", DeviceMessage.Answer(proof: proof("remote")))
        }
        guard isProven else { return }
        heard = .now
        switch header.type {
        case "state": if let new = DeviceMessage.body(Message.State.self, data) { read(new) }
        case "about":
            guard let new = DeviceMessage.body(DeviceMessage.About.self, data) else { return }
            if about == nil { log("connected, \(new.symbol)") }
            if about != new { about = new }
            if isReconnecting { isReconnecting = false }
            lostAt = nil
            if isMoving, sent.isEmpty, new.step == nil, new.notice != nil { isMoving = false }
        case "position":
            if sharesHistory, let record = DeviceMessage.body(PositionRecord.self, data) { AppModel.shared.merge([record]) }
        case "started":
            if header.id == sent, let started = DeviceMessage.body(Message.Started.self, data) { answer = .success(started) }
        case "failed":
            if header.id == sent { answer = .failure(.refused(DeviceMessage.body(Message.Failed.self, data)?.reason ?? "unknown")) }
        case "moved":
            if let move = DeviceMessage.body(DeviceMessage.Move.self, data) { moved(to: move.tv) }
        default: break
        }
    }

    private func read(_ new: Message.State) {
        let wasPlaying = isPlaying
        StremioStore.shared.learn(from: new)
        positionRead = .now
        state = new
        if wasPlaying, !isPlaying, !isMoving { OtherDevices.shared.ended(self) }
        TVControls.shared.update()
    }

    // MARK: The remote

    func control(_ action: String, _ value: Message.Control.Value?) {
        send("control", DeviceMessage.Command(action, value))
        // Shown at once, and corrected by the next message from there.
        switch (action, value) {
        case ("play", _): change { $0.status = "playing" }
        case ("pause", _): change { $0.status = "paused" }
        case ("seek", .number(let position)?): change { $0.position = position }
        case ("audio", .number(let track)?): change { $0.audio = Int(track) }
        case ("subtitle", .text(let track)?): change { $0.subtitle = track }
        default: break
        }
    }

    private func change(_ edit: (inout Message.State) -> Void) {
        guard var state else { return }
        state.position = livePosition
        edit(&state)
        positionRead = .now
        self.state = state
        TVControls.shared.update()
    }

    func seek(to position: Double) {
        guard !isLive else { return }
        control("seek", .number(min(max(0, position), max(0, (state?.duration ?? 0) - 1))))
    }

    func stop(moved: Bool) {
        send("control", DeviceMessage.Command("stop", moved ? .text("moved") : nil))
        state = .idle
        OtherDevices.shared.ended(self)
        TVControls.shared.update()
    }

    /// It is in every report from there.
    func loadVolume() async {}

    var volume: Double? { wantedVolume ?? about.map { $0.volume * 100 } }

    func setVolume(_ level: Double) {
        wantedVolume = min(100, max(0, level))
        send("control", DeviceMessage.Command("volume", .number((wantedVolume ?? 0) / 100)))
        volumeWork?.cancel()
        volumeWork = Task {
            // Then it shows the volume that the other device really has.
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { wantedVolume = nil }
        }
    }

    func changeVolume(presses: Int) {
        if let volume { setVolume(volume + Double(presses) * Self.volumeStep) }
    }

    // MARK: Moving its video to a TV

    func move(toTV id: String) {
        guard !isMoving else { return }
        (isMoving, sent, ownNotice, movesYouTube) = (true, "", nil, youTube != nil)
        send("move", DeviceMessage.Move(tv: id))
        work?.cancel()
        work = Task {
            // The TV can have to wake first. Without any news after that, the remote works again.
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled { isMoving = false }
        }
    }

    private func moved(to id: String) {
        work?.cancel()
        let tv = TVModel.shared
        guard OtherDevices.shared.remote === self, tv.allPaired.contains(where: { $0.id == id }) else {
            isMoving = false
            if !isPlaying { OtherDevices.shared.ended(self) }
            return
        }
        tv.choose(id)
        work = Task {
            if movesYouTube {
                isMoving = false
                OtherDevices.shared.ended(self)
                return await YouTubeHere.shared.followTV()
            }
            await tv.check()
            for _ in 0..<50 where !tv.isPlaying && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            isMoving = false
            // The remote may have been closed meanwhile.
            guard OtherDevices.shared.remote === self else { return }
            OtherDevices.shared.ended(self)
            if tv.isPlaying { tv.showsRemote = true }
        }
    }

    // MARK: Moving a video to it

    func handOff(_ session: PlayerSession) {
        let player = PlayerModel.shared
        give {
            // The other device plays with the same player, so nothing has to change for it, as with an Apple TV.
            _ = try await self.offer(isMoving: { player.isPlaying }, jumps: { session.jumps }) { lead in
                try await session.handoff(try session.plan(forAppleTV: true), lead: lead, forAppleTV: true)
            }
            guard !session.isClosed else { throw CancellationError() }
            session.movedToTV()
            if self.about?.trakt == true { TraktStore.shared.handedOver() }
        }
    }

    func handOff(_ session: LiveSession) {
        give {
            let handoff = Message.Handoff(
                file: session.channel.file, link: "", title: session.channel.name, folder: "Twitch", position: 0, duration: 0, deviceName: ThisDevice.name
            )
            _ = try await self.offer(isMoving: { false }, jumps: { 0 }) { _ in handoff }
            guard !session.isClosed else { throw CancellationError() }
            session.movedToTV()
        }
    }

    /// Hands over the video on YouTube's page here.
    func handOff(_ page: YouTubePage) {
        give {
            guard let first = await page.place() else { throw CancellationError() }
            _ = try await self.offer(isMoving: { first.isPlaying }, jumps: { 0 }) { lead in
                guard let place = await page.place(), place.video == first.video else { return nil }
                return Message.Handoff(
                    file: YouTubeFile(id: place.video, isLive: place.isLive).file, link: "", title: place.title, folder: "YouTube",
                    position: place.isLive || place.isAdvert ? 0 : place.position + lead, duration: place.duration, deviceName: ThisDevice.name
                )
            }
            YouTubeHere.shared.stop()
        }
    }

    /// Takes what plays on the TV in use.
    func takeFromTV() {
        let tv = TVModel.shared
        guard let state = tv.state, let file = state.file, tv.channel != nil || tv.video != nil else { return }
        give {
            _ = try await self.offer(isMoving: { tv.state?.status == "playing" }, jumps: { 0 }) { try await Self.handoff(from: tv, lead: $0) }
            // Something else can have started there meanwhile.
            if tv.state?.file == file { tv.stop(moved: self.about?.trakt == true) }
        }
    }

    private static func handoff(from tv: TVModel, lead: Double) async throws -> Message.Handoff? {
        if let channel = tv.channel {
            return Message.Handoff(file: channel.file, link: "", title: channel.name, folder: "Twitch", position: 0, duration: 0, deviceName: ThisDevice.name)
        }
        guard let video = tv.video else { return nil }
        let app = AppModel.shared
        let link = try await app.link(to: video.id)
        guard let state = tv.state, state.file == video.id.description else { return nil }
        let place = tv.livePosition + lead
        guard place < state.duration - 1 else { return nil }
        return Message.Handoff(
            file: video.id.description, link: link, title: TitleStore.shared.name(of: video), folder: video.folderName, position: place,
            duration: state.duration, audio: state.audio, subtitle: state.subtitle,
            srt: app.library.subtitles(for: video).map { Message.FileRef(file: $0.id.description, title: $0.name) },
            tracks: state.tracks, deviceName: ThisDevice.name, source: StremioStore.shared.handoffSource(of: video.id)
        )
    }

    func cancelMove() {
        if sent.isEmpty {
            send("control", DeviceMessage.Command("cancelMove"))
            isMoving = false
        }
        work?.cancel()
    }

    private func give(_ moving: @escaping () async throws -> Void) {
        guard !isMoving else { return }
        (isMoving, ownNotice) = (true, nil)
        let begun = Date.now
        work?.cancel()
        work = Task {
            do {
                try await moving()
                log("took a video after \(seconds(Date.now.timeIntervalSince(begun)))")
                OtherDevices.shared.open(self)
            } catch {
                if !sent.isEmpty { send("control", DeviceMessage.Command("stop")) }
                if !(error is CancellationError) {
                    ownNotice = explain(error)
                    log("did not take a video, \((error as? TVError)?.summary ?? "unknown")")
                }
            }
            (isMoving, sent, answer) = (false, "", nil)
            guard ownNotice != nil else { return }
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { ownNotice = nil }
        }
    }

    func clearNotice() { ownNotice = nil }

    /// Sends the video to a place ahead of this one, and again after a skip or a pause. Returns when it plays there.
    private func offer(
        isMoving: () -> Bool, jumps: () -> Int, _ make: (Double) async throws -> Message.Handoff?
    ) async throws -> Message.Started {
        var loadTimes = Self.loadTimesFile.load() ?? LoadTimes()
        while true {
            try Task.checkCancellation()
            let (moves, before) = (isMoving(), jumps())
            let lead = moves ? loadTimes.lead(woken: false) : 0
            guard var handoff = try await make(lead) else { throw CancellationError() }
            if moves { handoff.playAt = DeviceMessage.now + lead * 1000 + clockDifference }
            guard link != nil else { throw TVError.closed }
            (sent, answer) = (UUID().uuidString, nil)
            send("handoff", handoff, id: sent)
            let end = Date.now.addingTimeInterval(max(Self.startLimit, lead + 25))
            while answer == nil, link != nil, Date.now < end, isMoving() == moves, jumps() == before {
                try await Task.sleep(for: .milliseconds(100))
            }
            if let answer {
                let started = try answer.get()
                if let time = started.loadTime, moves {
                    loadTimes.add(time, woken: false)
                    Self.loadTimesFile.save(loadTimes)
                }
                return started
            }
            guard link != nil else { throw TVError.closed }
            guard Date.now < end else { throw TVError.noAnswer }
        }
    }

    private func explain(_ error: Error) -> String {
        switch error as? TVError {
        case .refused("away"): "Open AirTV on \(name), then try again."
        case .refused("busy"): "Close the list or page that is open over AirTV on \(name), then try again."
        case .refused("youtube"): "Switch YouTube on in Settings on \(name), then try again."
        case .refused("gone"): "This video is no longer in TorBox."
        case .refused("ended"): TorBoxError.ended.localizedDescription
        case .refused("waiting"): TorBoxError.waiting.localizedDescription
        case .refused("offline"): TwitchFailure.offline.text
        case .refused("link"): "\(name) could not open this video. Try again in a moment."
        default: "\(name) did not take the video. It goes on where it was."
        }
    }

    private func log(_ text: String) { EventLog.shared.add("Other device: \(text)") }
}
