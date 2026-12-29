import CryptoKit
import Network
import SwiftUI

/// Connects this Apple TV with iPads and iPhones. On an LG TV, AirTV's service does this (`tv/service/src/hub.ts`), with the same messages.
///
/// The iPad app has a class of the same name, for the other end of the connection. Each profile has its own devices, and `HomeOnTV` has what goes
/// to and fro between them. What plays belongs to the profile on the screen: other profiles' devices only hear that the TV is in use, and by whom.
@MainActor
@Observable
final class TVModel {
    static let shared = TVModel()

    /// What has to outlast everything else on this Apple TV, so it is in the Keychain.
    private struct Config: Codable {
        struct Device: Codable {
            var id: String
            var name: String
            /// SHA-256 of the secret that the device got at pairing.
            var secretHash: String
            /// Its profile. Nil for the first one, as before there were profiles. Empty until one is chosen.
            var profile: String?
        }

        struct StoredProfile: Codable {
            var profile: Profile
            /// A key that this Apple TV gives to the devices of the profile, so that they recognise each other.
            var group: String
        }

        var tvId = UUID().uuidString
        var name = UIDevice.current.name
        var devices: [Device] = []
        var profiles: [StoredProfile]?
        /// The profile that was on the screen last.
        var active: String?
    }

    private struct Pairing {
        var link: HubLink
        var deviceId: String
        var deviceName: String
        var code: String
        var tries = 0
        var timer: Task<Void, Never>
    }

    private var config = Keychain.data("hub").flatMap { try? JSONDecoder().decode(Config.self, from: $0) } ?? Config() {
        didSet { save() }
    }
    /// The code to enter on the device that is being paired.
    private(set) var code: String?
    /// How many devices of the profile on the screen are connected.
    private(set) var connected = 0
    /// Why no device can connect.
    private(set) var problem: String?

    @ObservationIgnored private var listener: HubListener?
    @ObservationIgnored private var links: [HubLink] = []
    @ObservationIgnored private var pairing: Pairing?
    @ObservationIgnored private var checking: Task<Void, Never>?

    static let kind = "appletv"
    private static let codeLife = 2 * 60.0
    private static let codeTries = 5
    private static let mostDevices = 20
    private static let mostLinks = 20
    private static let checkEvery = 10.0

    // This must not use a home, because which one is on the screen is asked here while it is being made.
    private init() {
        if config.profiles?.isEmpty ?? true {
            config.profiles = [.init(profile: Profile(id: Profile.first, name: "", among: []), group: Self.random())]
        }
        save()
    }

    private func save() { Keychain.set(try? JSONEncoder().encode(config), for: "hub") }

    var name: String { config.name }
    /// Whether the profile on the screen has a device.
    var hasDevices: Bool { !devices(of: activeProfile).isEmpty }

    // MARK: Profiles

    private var stored: [Config.StoredProfile] { config.profiles ?? [] }
    var profiles: [Profile] { stored.map(\.profile) }
    /// The ID of the profile on the screen.
    var activeProfile: String { stored.contains { $0.profile.id == config.active } ? config.active ?? Profile.first : stored.first?.profile.id ?? Profile.first }
    var active: Profile? { profiles.first { $0.id == activeProfile } }

    private func devices(of profile: String) -> [Config.Device] { config.devices.filter { self.profile(of: $0) == profile } }
    struct LinkedDevice: Identifiable, Hashable {
        var id: String
        var name: String
    }

    /// The devices that are linked to a profile.
    func linkedDevices(of profile: String) -> [LinkedDevice] { devices(of: profile).map { .init(id: $0.id, name: $0.name) } }

    /// Nil until the device has chosen one, and after its profile was removed.
    private func profile(of device: Config.Device) -> String? {
        let id = device.profile ?? Profile.first
        return stored.contains { $0.profile.id == id } ? id : nil
    }

    private func about(_ profile: String?) -> Message.Profiles {
        let own = stored.first { $0.profile.id == profile }
        return .init(profiles: profiles, profile: own?.profile, group: own?.group)
    }

    /// After a change to the names, the number of profiles or a key.
    private func profilesChanged() { for link in known { send(link, "profiles", about(link.profile)) } }

    /// Makes a profile. Nil when there are too many.
    @discardableResult
    func addProfile(_ name: String) -> Profile? {
        guard let new = add(name) else { return nil }
        profilesChanged()
        return new
    }

    private func add(_ name: String) -> Profile? {
        guard stored.count < Profile.most else { return nil }
        // An ID is never used again, so nothing of a removed profile can come back in a new one.
        let new = Profile(id: String(Self.random().prefix(12)), name: name, among: profiles)
        config.profiles = stored + [.init(profile: new, group: Self.random())]
        return new
    }

    func renameProfile(_ id: String, _ name: String) {
        let clean = Profile.clean(name)
        guard !clean.isEmpty, let index = stored.firstIndex(where: { $0.profile.id == id }) else { return }
        config.profiles?[index].profile.name = clean
        profilesChanged()
        sendState()
    }

    /// Puts another profile on the screen. What played before is saved for the old one first.
    func chooseProfile(_ id: String) {
        guard id != activeProfile, stored.contains(where: { $0.profile.id == id }) else { return }
        TVPlayback.shared.stop()
        config.active = id
        TVNavigation.shared.path = []
        Homes.shared.show(id)
        count()
        sendState()
        let home = Homes.shared.current
        home.trakt.returned()
        Task { await home.app.refreshIfOld() }
        log("changed the profile")
    }

    /// Removes a profile with all it had on this Apple TV, and unlinks its devices from it. The last one stays.
    func removeProfile(_ id: String) {
        guard stored.count > 1, stored.contains(where: { $0.profile.id == id }) else { return }
        if id == activeProfile, let other = profiles.first(where: { $0.id != id }) { chooseProfile(other.id) }
        // Each of them chooses again, also when one profile is left. Otherwise its history would end up with someone else's.
        for index in config.devices.indices where profile(of: config.devices[index]) == id { config.devices[index].profile = "" }
        let left = links(of: id)
        config.profiles?.removeAll { $0.profile.id == id }
        for link in left { end(link) }
        Homes.shared.erase(id)
        profilesChanged()
        count()
    }

    /// A device chooses its profile, or makes one.
    private func chooseProfile(for link: HubLink, _ data: Data, id: String) {
        let wanted = Self.body(Message.ProfileSet.self, data)
        guard let index = config.devices.firstIndex(where: { $0.id == link.deviceId }),
              let new = wanted?.name.map({ add($0) }) ?? profiles.first(where: { $0.id == wanted?.id }) else {
            return send(link, "error", Message.Problem(code: "profile"), id: id)
        }
        // The old profile's devices no longer recognise this one.
        if let old = profile(of: config.devices[index]), old != new.id { regroup(old) }
        config.devices[index].profile = new.id
        send(link, "profile.done", Message.ProfileDone(profile: new), id: id)
        for other in links where other.deviceId == link.deviceId { end(other) }
        profilesChanged()
        count()
    }

    /// A device has left the profile, so the others get a new key to recognise each other with.
    private func regroup(_ profile: String) {
        if let index = stored.firstIndex(where: { $0.profile.id == profile }) { config.profiles?[index].group = Self.random() }
    }

    /// The device connects again, for its new profile.
    private func end(_ link: HubLink) {
        link.isOver = true
        link.close(afterSending: true)
    }

    // MARK: Network

    func listen() {
        guard listener == nil else { return }
        let listener = HubListener(name: config.name, kind: Self.kind)
        listener.onReady = { [weak self] port in
            self?.problem = nil
            self?.log("listening on port \(port)")
        }
        listener.onFailure = { [weak self] error in
            self?.listener = nil
            self?.problem = "AirTV cannot be reached by your iPad or iPhone. Close AirTV on this Apple TV and open it again."
            self?.log("not listening, \((error as NSError).domain) \((error as NSError).code)")
        }
        listener.onConnection = { [weak self] in self?.accept($0) }
        self.listener = listener
        listener.start()
        checking?.cancel()
        checking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.checkEvery))
                guard !Task.isCancelled, let self else { return }
                for link in self.links { link.check() }
            }
        }
    }

    /// tvOS stops an app soon after it has left the screen, and nothing can connect to it then.
    func stopListening() {
        checking?.cancel()
        listener?.stop()
        listener = nil
        cancelPairing()
        for link in links { link.close(afterSending: true) }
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
            if self.pairing?.link === link { self.endPairing() }
            self.count()
        }
        link.open()
    }

    private func count() { connected = Set(links(of: activeProfile).compactMap(\.deviceId)).count }
    private var known: [HubLink] { links.filter { $0.deviceId != nil && !$0.isOver } }
    /// The connected devices of a profile.
    func links(of profile: String) -> [HubLink] { known.filter { $0.profile == profile } }

    func send(_ link: HubLink, _ type: String, _ body: some Encodable, id: String = UUID().uuidString) {
        if let data = try? JSONEncoder().encode(Message.Envelope(type: type, id: id, body: body)) { link.send(data) }
    }

    private func tellActive(_ type: String, _ body: some Encodable) { for link in links(of: activeProfile) { send(link, type, body) } }

    private func refuse(_ link: HubLink, _ code: String, id: String = UUID().uuidString) {
        log("refused, \(code)")
        send(link, "error", Message.Problem(code: code), id: id)
        link.close(afterSending: true)
    }

    // MARK: Messages from an iPad or iPhone

    private struct Header: Decodable {
        var v: Int?
        var type: String
        var id: String?
    }

    private struct Control: Decodable {
        var action: String
        var number: Double?
        var text: String?

        private enum Key: CodingKey { case action, value }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            action = try fields.decode(String.self, forKey: .action)
            number = try? fields.decode(Double.self, forKey: .value)
            text = try? fields.decode(String.self, forKey: .value)
        }
    }

    static func body<Body: Decodable>(_ type: Body.Type, _ data: Data) -> Body? {
        try? JSONDecoder().decode(Message.Content<Body>.self, from: data).body
    }

    private func receive(_ link: HubLink, _ data: Data) {
        guard !link.isOver else { return }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { return refuse(link, "badMessage") }
        let id = header.id ?? UUID().uuidString
        guard header.v == Message.version else { return refuse(link, "version", id: id) }
        switch header.type {
        case "pair.start": return startPairing(link, data)
        case "pair.code": return checkCode(link, data, id: id)
        case "hello": return welcome(link, data, id: id)
        default: break
        }
        guard link.deviceId != nil else { return refuse(link, "notPaired", id: id) }
        switch header.type {
        case "profile.set": return chooseProfile(for: link, data, id: id)
        case "device.forget": return forget(link.deviceId, of: link.profile)
        default: break
        }
        guard let profile = link.profile else {
            if header.type == "handoff", let handoff = Self.body(Message.Handoff.self, data) {
                send(link, "failed", Message.Failed(file: handoff.file, reason: "noProfile"), id: id)
            }
            return
        }
        switch header.type {
        case "handoff":
            guard let handoff = Self.body(Message.Handoff.self, data) else { return refuse(link, "badMessage", id: id) }
            guard profile == activeProfile || !isBusy || handoff.replaces == true else {
                return send(link, "failed", Message.Failed(file: handoff.file, reason: "busy"), id: id)
            }
            chooseProfile(profile)
            // Whoever hands over a video is watching.
            TVNavigation.shared.people = nil
            TVPlayback.shared.open(handoff)
        case "control":
            // What plays belongs to another profile.
            guard profile == activeProfile, let control = Self.body(Control.self, data) else { return }
            TVPlayback.shared.control(control.action, number: control.number, text: control.text)
        case "tv.rename":
            rename(Self.body(Message.Rename.self, data)?.tvName ?? "")
        default:
            Homes.shared.home(profile).tv.receive(header.type, data, from: link)
        }
    }

    private func welcome(_ link: HubLink, _ data: Data, id: String) {
        guard let hello = Self.body(Message.Hello.self, data),
              let device = config.devices.first(where: { $0.id == hello.deviceId && $0.secretHash == Self.hash(hello.secret) }) else {
            return refuse(link, "notPaired", id: id)
        }
        link.deviceId = device.id
        link.profile = profile(of: device)
        link.offset = (Self.now - hello.time).rounded()
        count()
        let home = link.profile.map { Homes.shared.home($0) }
        let state = state(for: link)
        link.busy = state.busy
        let about = about(link.profile)
        send(link, "welcome", Message.Welcome(
            tvName: config.name,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            time: Self.now,
            state: state,
            appOpen: true,
            // Without a profile, nothing is asked from the device yet.
            hasKey: home.map { !$0.app.key.isEmpty } ?? true,
            library: home?.tv.library ?? "",
            trakt: home?.trakt.isSignedIn ?? false,
            stremio: home?.stremio.forTV.map { Message.StremioEntry(address: $0.address, name: $0.name) } ?? [],
            sharesAddons: true,
            look: home?.appearance.changed ?? 0,
            kind: Self.kind,
            app: Bundle.main.bundleIdentifier,
            isEmpty: home?.app.positions.records.isEmpty ?? false,
            profiles: about.profiles,
            profile: about.profile,
            group: about.group
        ), id: id)
        home?.tv.welcome(link)
    }

    // MARK: What plays

    /// Tells every device what it may know about it.
    func sendState() {
        for link in known {
            let state = state(for: link)
            // The devices of other profiles are only told when that changes.
            if link.profile != activeProfile, link.busy == state.busy { continue }
            link.busy = state.busy
            send(link, "state", state)
        }
    }

    private func state(for link: HubLink) -> Message.State {
        if link.profile == activeProfile { return TVPlayback.shared.state }
        var state = Message.State.idle
        if isBusy { state.busy = active?.name }
        return state
    }

    private var isBusy: Bool { !["idle", "ended", "error"].contains(TVPlayback.shared.state.status) }

    func started(_ body: Message.Started) { tellActive("started", body) }
    func failed(_ body: Message.Failed) { tellActive("failed", body) }

    // MARK: Pairing

    private func startPairing(_ link: HubLink, _ data: Data) {
        guard let body = Self.body(Message.PairStart.self, data) else { return refuse(link, "badMessage") }
        endPairing()
        let new = String(format: "%06d", Int.random(in: 0..<1_000_000))
        let name = String(body.deviceName.prefix(60))
        pairing = Pairing(
            link: link, deviceId: String(body.deviceId.prefix(100)), deviceName: name.isEmpty ? "iPad" : name, code: new,
            timer: Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.codeLife))
                if !Task.isCancelled { self?.cancelPairing() }
            }
        )
        code = new
    }

    private func checkCode(_ link: HubLink, _ data: Data, id: String) {
        guard var now = pairing, now.link === link else { return send(link, "error", Message.Problem(code: "codeExpired"), id: id) }
        guard Self.body(Message.PairCode.self, data)?.code == now.code else {
            now.tries += 1
            pairing = now
            if now.tries >= Self.codeTries { endPairing() }
            return send(link, "error", Message.Problem(code: pairing == nil ? "codeExpired" : "wrongCode"), id: id)
        }
        let secret = Self.random()
        // With one profile there is nothing to choose. Otherwise the device chooses next, even when it had a profile before.
        let only = stored.count == 1 ? stored[0].profile.id : ""
        let old = config.devices.filter { $0.id == now.deviceId }
        let all = config.devices.filter { $0.id != now.deviceId } + [.init(id: now.deviceId, name: now.deviceName, secretHash: Self.hash(secret), profile: only)]
        for gone in (only.isEmpty ? old : []) + all.dropLast(Self.mostDevices) { if let left = profile(of: gone) { regroup(left) } }
        config.devices = all.suffix(Self.mostDevices)
        for other in links where other.deviceId == now.deviceId && other !== link { end(other) }
        link.deviceId = now.deviceId
        link.profile = only.isEmpty ? nil : only
        endPairing()
        count()
        let about = about(link.profile)
        send(link, "pair.done", Message.PairDone(
            tvId: config.tvId, tvName: config.name, secret: secret, profiles: about.profiles, profile: about.profile, group: about.group
        ), id: id)
        profilesChanged()
        log("paired a device")
    }

    /// The code has run out, or Cancel was chosen here.
    func cancelPairing() {
        let link = pairing?.link
        endPairing()
        if let link { send(link, "error", Message.Problem(code: "codeExpired")) }
    }

    private func endPairing() {
        pairing?.timer.cancel()
        pairing = nil
        code = nil
    }

    /// Unlinks a device of the profile on the screen, from the TV itself.
    func unlink(_ device: LinkedDevice) {
        guard devices(of: activeProfile).contains(where: { $0.id == device.id }) else { return }
        forget(device.id, of: activeProfile)
    }

    private func forget(_ deviceId: String?, of profile: String?) {
        guard let deviceId else { return }
        config.devices.removeAll { $0.id == deviceId }
        for other in links where other.deviceId == deviceId { end(other) }
        guard let profile else { return }
        regroup(profile)
        // Without a device, nothing that came from one stays.
        if devices(of: profile).isEmpty { Homes.shared.home(profile).app.clearSavedData() }
        profilesChanged()
        count()
    }

    /// Everything saved for a profile is being removed.
    func forgetDevices(of profile: String) {
        if profile == activeProfile { TVPlayback.shared.stop() }
        let others = config.devices.filter { self.profile(of: $0) != profile }
        config.devices = others
        for link in links(of: profile) { end(link) }
    }

    private func rename(_ text: String) {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !clean.isEmpty, clean != config.name else { return }
        config.name = clean
        listener?.rename(clean)
    }

    // MARK: Helpers

    static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }
    private static func random() -> String { (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined() }
    private static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func log(_ text: String) { EventLog.shared.add("Hub: \(text)") }
}
