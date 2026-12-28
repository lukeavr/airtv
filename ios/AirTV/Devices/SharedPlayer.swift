import AVFoundation
import MediaPlayer
import UIKit

/// Lets this person's other iPhone or iPad see and control the video that is open on this one. This is the first test of it.
@MainActor
final class SharedPlayer {
    static let shared = SharedPlayer()

    /// This device's own announcement is recognised by it.
    let id = UUID().uuidString

    private var listener: HubListener?
    private var links: [HubLink] = []
    /// What each connection still has to prove, and the ones that have.
    private var challenges: [ObjectIdentifier: (hello: String, challenge: String)] = [:]
    private var trusted: Set<ObjectIdentifier> = []
    private var work: Task<Void, Never>?
    private var openedAt: Date?
    private var retryAt = Date.distantPast
    private var told = Date.distantPast
    private var checked = Date.now
    private var last: (isPaused: Bool, volume: Double, place: String)?
    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))

    private static let mostLinks = 8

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
    private var session: PlayerSession? { TraktStore.shared.session }

    /// There is a video, and iOS will not freeze AirTV in the next moment.
    private var isAvailable: Bool {
        guard let session, !session.isOnTV, !AppModel.shared.key.isEmpty else { return false }
        return UIApplication.shared.applicationState != .background || player.isPlaying || player.pictureInPicture.isActive
    }

    private var place: String {
        if player.pictureInPicture.isActive { return "window" }
        return UIApplication.shared.applicationState == .background ? "away" : "screen"
    }

    private func tick() {
        guard isAvailable else { return stop() }
        if openedAt == nil { openedAt = .now }
        if listener == nil, Date.now >= retryAt { listen() }
        guard !trusted.isEmpty else { return }
        let now = (player.state.paused, volume, place)
        if last.map({ $0 != now }) ?? true || Date.now.timeIntervalSince(told) >= 1 { tell() }
        if Date.now.timeIntervalSince(checked) >= 10 {
            checked = .now
            for link in links { link.check() }
        }
    }

    private func listen() {
        let listener = HubListener(name: ThisDevice.name, details: ["id": id], service: DeviceMessage.service)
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
        openedAt = nil
        guard listener != nil || !links.isEmpty else { return }
        listener?.stop()
        listener = nil
        for link in links { link.close() }
        volumeView.removeFromSuperview()
        last = nil
        log("no longer offered, \(session == nil ? "video closed" : "not on screen or on the TV")")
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
            if self.trusted.remove(ObjectIdentifier(link)) != nil { self.log("the other device has gone, \(self.place)") }
        }
        link.open()
    }

    private func receive(_ link: HubLink, _ data: Data) {
        let place = ObjectIdentifier(link)
        let key = AppModel.shared.key
        switch DeviceMessage.type(of: data) {
        case "hello":
            guard let hello = DeviceMessage.body(DeviceMessage.Hello.self, data), let fingerprint = HubIdentity.fingerprint, !key.isEmpty else { return link.close() }
            let challenge = DeviceMessage.nonce()
            challenges[place] = (hello.nonce, challenge)
            let proof = DeviceMessage.proof("player", key: key, hello: hello.nonce, challenge: challenge, fingerprint: fingerprint)
            send(link, "challenge", DeviceMessage.Challenge(nonce: challenge, proof: proof))
        case "answer":
            guard let asked = challenges.removeValue(forKey: place), let answer = DeviceMessage.body(DeviceMessage.Answer.self, data),
                  let fingerprint = HubIdentity.fingerprint, !key.isEmpty,
                  answer.proof == DeviceMessage.proof("remote", key: key, hello: asked.hello, challenge: asked.challenge, fingerprint: fingerprint) else {
                log("refused a device")
                return link.close()
            }
            trusted.insert(place)
            // Its slider needs a moment before it works, and only does inside a window.
            if volumeView.window == nil { window?.addSubview(volumeView) }
            log("another device is connected")
            tell()
        case "control":
            guard trusted.contains(place), let control = DeviceMessage.body(DeviceMessage.Control.self, data) else { return link.close() }
            carryOut(control)
        default: link.close()
        }
    }

    private func carryOut(_ control: DeviceMessage.Control) {
        guard let session else { return }
        switch control.action {
        case "play": if player.state.paused { session.togglePause() }
        case "pause": if !player.state.paused { session.togglePause() }
        case "seek": if let value = control.value, value.isFinite { session.seek(to: value) }
        case "volume": if let value = control.value, value.isFinite { setVolume(min(1, max(0, value))) }
        default: break
        }
    }

    private var title: String { session.map { TitleStore.shared.name(of: $0.video) } ?? "" }

    private func tell() {
        guard let session else { return }
        last = (player.state.paused, volume, place)
        told = .now
        let state = DeviceMessage.State(
            name: ThisDevice.name, title: title, isPaused: player.state.paused, position: session.phase == .opening ? session.position : player.livePosition,
            duration: session.duration, volume: volume, age: openedAt.map { Date.now.timeIntervalSince($0) } ?? 0, place: place
        )
        for link in links where trusted.contains(ObjectIdentifier(link)) { send(link, "state", state) }
    }

    private func send(_ link: HubLink, _ type: String, _ body: some Encodable) {
        if let data = DeviceMessage.encode(type, body) { link.send(data) }
    }

    // MARK: Volume

    private var volume: Double { Double(AVAudioSession.sharedInstance().outputVolume) }

    /// Apple has no official way to do this. The slider that it provides for apps is moved instead.
    private func setVolume(_ wanted: Double) {
        if volumeView.window == nil { window?.addSubview(volumeView) }
        guard let slider = volumeView.subviews.lazy.compactMap({ $0 as? UISlider }).first else { return log("volume has no slider, \(place)") }
        slider.setValue(Float(wanted), animated: false)
        slider.sendActions(for: .valueChanged)
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            log("volume \(abs(volume - wanted) < 0.04 ? "changed" : "not changed"), \(place)")
        }
    }

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    }

    private func log(_ text: String) { EventLog.shared.add("Shared player: \(text)") }
}
