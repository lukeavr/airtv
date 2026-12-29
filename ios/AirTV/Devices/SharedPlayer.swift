import AVFoundation
import MediaPlayer
import UIKit

/// Lets this person's other iPhones and iPads see and control what plays on this one, and hand videos to it.
@MainActor
final class SharedPlayer {
    static let shared = SharedPlayer()

    /// This device's own announcement is recognised by it.
    let id = TVModel.deviceId
    /// Opens and closes the player on the screen.
    weak var navigation: Navigation?

    private var listener: HubListener?
    private var links: [HubLink] = []
    /// What each connection still has to prove, and the ones that have.
    private var challenges: [ObjectIdentifier: (hello: String, challenge: String, secret: String, common: [String])] = [:]
    /// With the keys that both devices have.
    private var trusted: [ObjectIdentifier: [String]] = [:]
    private var work: Task<Void, Never>?
    private var retryAt = Date.distantPast
    private var told = Date.distantPast
    private var toldAbout = Date.distantPast
    private var checked = Date.now
    private var state = Message.State.idle
    private var about: DeviceMessage.About?
    private var record: PositionRecord?
    /// The keys that the connections were made with.
    private var keys = DeviceKeys.none
    /// A video that another device hands over, until it plays here.
    private var opening: Task<Void, Never>?
    private var isStarting = false
    /// It is the video on YouTube's page that goes to the TV.
    private var movesYouTube = false
    /// The TV that a video goes to because another device asked for it.
    private var movingTo: String?
    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))

    private static let mostLinks = 8
    private static let tellEvery = 1.0
    private static let tellAboutEvery = 2.0
    private static let openLimit = 45.0

    func start() {
        guard work == nil else { return }
        volumeView.isAccessibilityElement = false
        volumeView.accessibilityElementsHidden = true
        work = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private var player: PlayerModel { PlayerModel.shared }

    private var session: PlayerSession? {
        guard case .player(let session) = navigation?.watching, !session.isClosed, !session.isOnTV else { return nil }
        return session
    }

    private var live: LiveSession? {
        guard case .live(let session) = navigation?.watching, !session.isClosed, !session.isOnTV else { return nil }
        return session
    }

    private var youTube: YouTubeHere { YouTubeHere.shared }

    private var isAway: Bool { UIApplication.shared.applicationState == .background }

    /// iOS will not freeze AirTV in the next moment.
    private var isAvailable: Bool {
        let app = AppModel.shared
        guard !app.key.isEmpty, app.settings.sharesPlayback else { return false }
        return !isAway || player.isPlaying || player.pictureInPicture.isActive || youTube.isPlaying
    }

    // MARK: Telling the other devices

    private func tick() {
        youTube.look()
        guard isAvailable else { return stop() }
        // A TV gives a profile another key when a device leaves it, and that device is let go here too.
        if keys != .own {
            stop()
            keys = .own
        }
        if listener == nil, Date.now >= retryAt { listen() }
        followMove()
        guard !trusted.isEmpty else { return }
        let now = live?.shared ?? session?.shared(isStarting: isStarting) ?? youTube.shared ?? .idle
        var same = now
        same.position = state.position
        let isIdle = now.status == "idle"
        if same != state || abs(now.position - state.position) > 2 || !isIdle && Date.now.timeIntervalSince(told) >= Self.tellEvery {
            (state, told) = (now, .now)
            broadcast("state", now)
        }
        let newAbout = readAbout()
        if newAbout != about || Date.now.timeIntervalSince(toldAbout) >= Self.tellAboutEvery {
            (about, toldAbout) = (newAbout, .now)
            for link in links {
                guard let common = trusted[ObjectIdentifier(link)] else { continue }
                var own = newAbout
                own.tvs.removeAll { !isShared($0.id, common) }
                send(link, "about", own)
            }
        }
        tellPosition()
        if Date.now.timeIntervalSince(checked) >= 10 {
            checked = .now
            for link in links { link.check() }
        }
    }

    private func readAbout() -> DeviceMessage.About {
        let tv = TVModel.shared
        return DeviceMessage.About(
            name: ThisDevice.name, symbol: ThisDevice.symbol, volume: Double(AVAudioSession.sharedInstance().outputVolume),
            isOnScreen: UIApplication.shared.applicationState == .active, trakt: TraktStore.shared.isSignedIn,
            tvs: tv.allPaired.map { .init(id: $0.id, name: $0.name, symbol: $0.symbol) },
            step: movingTo == nil ? nil : tv.step.map { tv.text(for: $0) } ?? (movesYouTube ? "Starting on \(tv.name)" : "Moving"), notice: notice
        )
    }

    /// Why the video could not be moved to a TV, for the device that asked.
    private var notice: String?

    /// The other devices then show the right place in Continue Watching too.
    private func tellPosition() {
        guard let session, let new = AppModel.shared.positions.records[session.video.id.description], new != record else { return }
        record = new
        for link in links where trusted[ObjectIdentifier(link)].map(keys.sharesHistory) == true { send(link, "position", new) }
    }

    /// Whether the other device is linked to the same profile on this TV. Without profiles, the TorBox key is enough.
    private func isShared(_ tv: String, _ common: [String]) -> Bool {
        keys.groups.isEmpty || TVModel.shared.allPaired.first { $0.id == tv }?.group.map(common.contains) == true
    }

    private func broadcast(_ type: String, _ body: some Encodable) {
        for link in links where trusted[ObjectIdentifier(link)] != nil { send(link, type, body) }
    }

    private func send(_ link: HubLink, _ type: String, _ body: some Encodable, id: String = UUID().uuidString) {
        if let data = DeviceMessage.encode(type, body, id: id) { link.send(data) }
    }

    // MARK: Connections

    private func listen() {
        let listener = HubListener(name: ThisDevice.name, details: ["id": id, "v": DeviceMessage.version], service: DeviceMessage.service)
        listener.onReady = { [weak self] _ in self?.log("can be controlled") }
        listener.onFailure = { [weak self] error in
            self?.listener = nil
            self?.retryAt = .now.addingTimeInterval(2)
            self?.log("cannot be controlled, \((error as NSError).domain) \((error as NSError).code)")
        }
        listener.onConnection = { [weak self] in self?.accept($0) }
        self.listener = listener
        listener.start()
    }

    private func stop() {
        guard listener != nil || !links.isEmpty else { return }
        opening?.cancel()
        isStarting = false
        listener?.stop()
        listener = nil
        // They do not wait for a device that iOS freezes in a moment.
        broadcast("state", Message.State.idle)
        for link in links { link.close(afterSending: true) }
        volumeView.removeFromSuperview()
        (state, about, record) = (.idle, nil, nil)
    }

    private func accept(_ connection: NWConnection) {
        guard links.count < Self.mostLinks else { return connection.cancel() }
        let link = HubLink(connection)
        links.append(link)
        link.onMessage = { [weak self, weak link] data in
            if let self, let link { self.receive(link, data) }
        }
        link.onClose = { [weak self, weak link] in
            guard let self, let link else { return }
            self.links.removeAll { $0 === link }
            self.challenges[ObjectIdentifier(link)] = nil
            self.trusted[ObjectIdentifier(link)] = nil
        }
        link.open()
    }

    private func receive(_ link: HubLink, _ data: Data) {
        let place = ObjectIdentifier(link)
        guard let header = DeviceMessage.header(of: data) else { return link.close() }
        switch header.type {
        case "hello":
            guard let hello = DeviceMessage.body(DeviceMessage.Hello.self, data), let fingerprint = HubIdentity.fingerprint else { return link.close() }
            let challenge = DeviceMessage.nonce()
            let common = keys.common(with: hello.groups, hello.nonce)
            let secret = keys.secret(common, with: hello.groups)
            // Someone else's device gets an answer without a proof, so that it does not try again at once.
            challenges[place] = secret.map { (hello: hello.nonce, challenge: challenge, secret: $0, common: common) }
            let proof = secret.map { DeviceMessage.proof("player", key: $0, hello: hello.nonce, challenge: challenge, fingerprint: fingerprint) } ?? ""
            let tags = keys.tags(hello.nonce).filter(hello.groups.contains)
            return send(link, "challenge", DeviceMessage.Challenge(nonce: challenge, proof: proof, time: DeviceMessage.now, groups: tags))
        case "answer":
            guard let asked = challenges.removeValue(forKey: place), let answer = DeviceMessage.body(DeviceMessage.Answer.self, data),
                  let fingerprint = HubIdentity.fingerprint,
                  answer.proof == DeviceMessage.proof("remote", key: asked.secret, hello: asked.hello, challenge: asked.challenge, fingerprint: fingerprint) else {
                log("refused a device")
                return link.close()
            }
            trusted[place] = asked.common
            // Everybody gets everything at the next look.
            (told, about, record) = (.distantPast, nil, nil)
            return send(link, "state", state)
        default: break
        }
        guard let common = trusted[place] else { return link.close() }
        switch header.type {
        case "control": if let command = DeviceMessage.body(DeviceMessage.Command.self, data) { carryOut(command) }
        case "handoff": if let handoff = DeviceMessage.body(Message.Handoff.self, data) { open(handoff, for: link, id: header.id) }
        case "move": if let move = DeviceMessage.body(DeviceMessage.Move.self, data), isShared(move.tv, common) { moveToTV(move.tv) }
        default: break
        }
    }

    // MARK: What the other devices ask

    private func carryOut(_ command: DeviceMessage.Command) {
        switch command.action {
        case "volume": if let level = command.number, level.isFinite { setVolume(min(1, max(0, level))) }
        case "cancelMove":
            guard movingTo != nil else { return }
            movingTo = nil
            if movesYouTube { YouTubeOnTV.shared.cancel() } else { TVModel.shared.cancelHandoff() }
        case "stop":
            if command.text == "moved" { TraktStore.shared.handedOver() }
            opening?.cancel()
            isStarting = false
            guard session != nil || live != nil else { return youTube.stop() }
            log("stopped from another device, \(live == nil ? "video" : "live"), \(isAway ? "away" : "on screen"), small window \(player.pictureInPicture.isActive)")
            navigation?.show(nil)
        default:
            guard !isStarting else { return }
            if let live {
                live.carryOut(command.action, text: command.text)
            } else if let session {
                session.carryOut(command.action, number: command.number, text: command.text)
            } else {
                youTube.carryOut(command.action, number: command.number, text: command.text)
            }
        }
    }

    /// Carries on with a video from another device, from the moment it gets there.
    private func open(_ handoff: Message.Handoff, for link: HubLink, id: String) {
        let refuse = { [weak self, weak link] (reason: String) in
            if let self, let link { self.send(link, "failed", Message.Failed(file: handoff.file, reason: reason), id: id) }
        }
        guard UIApplication.shared.applicationState == .active, let navigation else { return refuse("away") }
        guard navigation.canShow else { return refuse("busy") }
        opening?.cancel()
        let asked = Date.now
        let started = { [weak self, weak link] in
            guard let self, let link else { return }
            let position = self.session == nil ? 0 : self.player.livePosition
            self.send(link, "started", Message.Started(file: handoff.file, position: position, loadTime: Date.now.timeIntervalSince(asked)), id: id)
        }
        if let channel = TwitchChannel(file: handoff.file) {
            let session = LiveSession(channel)
            isStarting = false
            navigation.show(.live(session))
            opening = Task {
                while session.phase == .opening, !session.isClosed, !Task.isCancelled, Date.now.timeIntervalSince(asked) < Self.openLimit {
                    try? await Task.sleep(for: .milliseconds(50))
                }
                guard !Task.isCancelled else { return }
                if session.phase == .playing, !session.isClosed { started() } else { refuse(session.failureReason) }
            }
            return
        }
        if let file = YouTubeFile(file: handoff.file) {
            guard AppModel.shared.settings.youTube else { return refuse("youtube") }
            isStarting = false
            navigation.showYouTube()
            // Where the other device is by now, on this device's clock.
            let position = { handoff.position + (handoff.playAt.map { Date.now.timeIntervalSince1970 - $0 / 1000 } ?? 0) }
            opening = Task {
                let plays = await youTube.open(file, at: position)
                guard !Task.isCancelled else { return }
                // Opening a page says nothing about how long the player needs, so the time is left out.
                if plays { send(link, "started", Message.Started(file: handoff.file, position: position()), id: id) } else { refuse("link") }
            }
            return
        }
        guard let video = Video(handoff) else { return refuse("gone") }
        let session = PlayerSession(video, from: handoff.position, paused: true, tracks: .init(handoff, of: video.id))
        isStarting = true
        navigation.show(.player(session))
        opening = Task {
            while session.phase == .opening, !session.isClosed, !Task.isCancelled, Date.now.timeIntervalSince(asked) < Self.openLimit {
                try? await Task.sleep(for: .milliseconds(50))
            }
            // A newer one has taken its place, and says itself when it has started.
            guard !Task.isCancelled else { return }
            defer { if !Task.isCancelled { isStarting = false } }
            guard session.phase == .playing, !session.isClosed else { return refuse("link") }
            let loadTime = Date.now.timeIntervalSince(asked)
            if let playAt = handoff.playAt, !(await session.meet(at: handoff.position, playAt)) { return }
            guard !session.isClosed, !Task.isCancelled else { return }
            player.play()
            // The position is read a few times a second, so it is right a moment later.
            try? await Task.sleep(for: .milliseconds(300))
            guard !session.isClosed, !Task.isCancelled else { return }
            isStarting = false
            log("took over a video, loaded in \(seconds(loadTime))")
            send(link, "started", Message.Started(file: handoff.file, position: player.livePosition, loadTime: loadTime), id: id)
        }
    }

    /// Another device wants what plays here on one of this device's TVs.
    private func moveToTV(_ id: String) {
        let tv = TVModel.shared
        let page = session == nil && live == nil ? youTube.page : nil
        let video = youTube.video
        guard session != nil || live != nil || page != nil && video != nil && !YouTubeOnTV.shared.isStarting, tv.step == nil || tv.step == .stayedOff, tv.allPaired.contains(where: { $0.id == id }) else {
            return say("The video cannot go to the TV at the moment.")
        }
        (movingTo, notice, tv.notice) = (id, nil, nil)
        tv.choose(id)
        movesYouTube = page != nil
        if let session {
            tv.handOff(session)
        } else if let live {
            tv.handOff(live)
        } else if let page, let video {
            YouTubeOnTV.shared.play(video, from: page)
        }
    }

    /// Tells the device that asked how the move to the TV ended.
    private func followMove() {
        guard let id = movingTo else { return }
        let tv = TVModel.shared
        if movesYouTube {
            let onTV = YouTubeOnTV.shared
            guard !onTV.isStarting else { return }
            movingTo = nil
            // Without a link to YouTube's app on the TV, the video plays there too.
            guard onTV.isPlaying || onTV.offersPairing else { return say(onTV.notice ?? "The video could not be moved.") }
            youTube.stop()
            return broadcast("moved", DeviceMessage.Move(tv: id))
        }
        let isDone = switch navigation?.watching {
        case .player(let session): session.isOnTV
        case .live(let session): session.isOnTV
        case .remote: true
        case .device, nil: false
        }
        if isDone {
            movingTo = nil
            broadcast("moved", DeviceMessage.Move(tv: id))
            // The remote takes the player's place only when AirTV is on screen, so the player has to be closed here.
            if isAway { navigation?.show(.remote) }
        } else if case .asking = tv.step {
            // Nobody may be at this device to answer.
            movingTo = nil
            say("\(tv.busy ?? "Someone else") is watching on \(tv.name).")
            tv.cancelHandoff()
        } else if tv.step == nil || tv.step == .stayedOff {
            movingTo = nil
            say(tv.step == .stayedOff ? tv.text(for: .stayedOff) : tv.notice ?? "The video could not be moved.")
            if tv.step == .stayedOff { tv.cancelHandoff() }
        }
    }

    private func say(_ text: String) {
        notice = text
        Task {
            try? await Task.sleep(for: .seconds(10))
            if notice == text { notice = nil }
        }
    }

    // MARK: Volume

    /// Apple has no official way to do this. The slider that it provides for apps is moved instead.
    private func setVolume(_ wanted: Double) {
        // It works only inside a window.
        if volumeView.window == nil { window?.addSubview(volumeView) }
        guard let slider = volumeView.subviews.lazy.compactMap({ $0 as? UISlider }).first else { return log("volume has no slider") }
        slider.setValue(Float(wanted), animated: false)
        slider.sendActions(for: .valueChanged)
    }

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private func log(_ text: String) { EventLog.shared.add("Shared player: \(text)") }
}

extension ThisDevice {
    static var kind: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    static var symbol: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }
}
