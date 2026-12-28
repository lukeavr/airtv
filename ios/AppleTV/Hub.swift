import CryptoKit
import Network
import SwiftUI

/// Connects this Apple TV with iPads and iPhones. On an LG TV, AirTV's service does this (`tv/service/src/hub.ts`), with the same messages.
///
/// The iPad app has a class of the same name, for the other end of the connection. The code that both apps share tells it about changes here too.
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
        }

        var tvId = UUID().uuidString
        var name = UIDevice.current.name
        var devices: [Device] = []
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
    /// How many devices are connected.
    private(set) var connected = 0
    /// Why no device can connect.
    private(set) var problem: String?

    /// The online services that a device switched on or off last.
    private var online = UserDefaults.standard.data(forKey: TVModel.onlineKey).flatMap { try? JSONDecoder().decode(Message.Online.self, from: $0) }
    var showsYouTube: Bool { online?.youTube ?? false }
    private static let onlineKey = "online"

    @ObservationIgnored private var listener: HubListener?
    @ObservationIgnored private var links: [HubLink] = []
    @ObservationIgnored private var pairing: Pairing?
    @ObservationIgnored private var checking: Task<Void, Never>?
    /// Changes to the library are made one after another, in the order in which they came.
    @ObservationIgnored private var inbox: Task<Void, Never>?
    @ObservationIgnored private let libraryVersion = SavedFile<String>("library-version")

    static let kind = "appletv"
    private static let codeLife = 2 * 60.0
    private static let codeTries = 5
    private static let mostDevices = 10
    private static let mostLinks = 20
    private static let mostRecords = 500
    private static let checkEvery = 10.0

    // This must not use AppModel, which asks for the name while it is being made.
    private init() { save() }

    private func save() { Keychain.set(try? JSONEncoder().encode(config), for: "hub") }

    var name: String { config.name }
    var hasDevices: Bool { !config.devices.isEmpty }

    // MARK: What the shared code asks of the TV that an iPad is paired with

    // An Apple TV has no TV of its own.
    let paired: PairedTV? = nil
    let allPaired: [PairedTV] = []
    let isOwnVideo = false
    func forgetAll() { forget() }
    let state: Message.State? = nil
    let isPlaying = false
    let livePosition = 0.0
    func setTrakt(_ tokens: TraktTokens?, clientID: String) {}
    /// Paired devices have the addons they use themselves. The ones added here stay here, as on an LG TV.
    func addonsChanged() {}
    /// The iPad and the iPhone make the library that everything else follows.
    func libraryChanged() {}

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

    private func count() { connected = Set(known.compactMap(\.deviceId)).count }
    private var known: [HubLink] { links.filter { $0.deviceId != nil } }

    private func send(_ link: HubLink, _ type: String, _ body: some Encodable, id: String = UUID().uuidString) {
        if let data = try? JSONEncoder().encode(Message.Envelope(type: type, id: id, body: body)) { link.send(data) }
    }

    private func broadcast(_ type: String, _ body: some Encodable, except: HubLink? = nil) {
        for link in known where link !== except { send(link, type, body) }
    }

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

    /// The library as an app from before Apple TVs sends it. Only the key and the version are of use here.
    private struct OldLibrary: Decodable {
        var version: String
        var part: Int
        var parts: Int
        var movieKey: String?
    }

    private static func body<Body: Decodable>(_ type: Body.Type, _ data: Data) -> Body? {
        try? JSONDecoder().decode(Message.Content<Body>.self, from: data).body
    }

    private func receive(_ link: HubLink, _ data: Data) {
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
        let app = AppModel.shared
        switch header.type {
        case "key.set":
            guard let key = Self.body(Message.KeySet.self, data)?.torboxKey, !key.isEmpty else { return }
            then { await app.take(key: key) }
        case "handoff":
            guard let handoff = Self.body(Message.Handoff.self, data) else { return refuse(link, "badMessage", id: id) }
            TVPlayback.shared.open(handoff)
        case "control":
            guard let control = Self.body(Control.self, data) else { return }
            TVPlayback.shared.control(control.action, number: control.number, text: control.text)
        case "trakt.set":
            if let given = Self.body(Message.TraktSet.self, data) { TraktStore.shared.use(given) }
        case "stremio.set":
            if let given = Self.body(Message.StremioSet.self, data) { StremioStore.shared.take(given.addons) }
        case "look.set":
            if let look = Self.body(Message.Look.self, data) { Appearance.shared.take(look) }
        case "online.set":
            guard let new = Self.body(Message.Online.self, data), new.changed > (online?.changed ?? 0) else { return }
            online = new
            UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.onlineKey)
        case "matches":
            guard let part = Self.body(MatchesForTV.Part.self, data) else { return }
            then { [weak self] in await self?.take(part) }
        case "library":
            guard let old = Self.body(OldLibrary.self, data) else { return }
            then { [weak self] in
                await self?.take(.init(version: old.version, part: old.part, parts: old.parts, movieKey: old.movieKey ?? "", entries: [:], titles: []))
            }
        case "choices":
            guard let choices = Self.body(Message.Choices.self, data) else { return }
            let hidden = app.settings.showHidden
            (app.settings.audioLanguage, app.settings.subtitleLanguage) = (choices.audioLanguage, choices.subtitleLanguage)
            guard hidden != choices.showHidden else { return }
            app.settings.showHidden = choices.showHidden
            then { await app.rebuild() }
        case "upnext":
            guard let list = Self.body(UpNextList.self, data), app.merge(list) else { return }
            broadcast("upnext", app.upNext, except: link)
        case "local":
            if let entries = Self.body(LocalLibrary.Message.self, data)?.entries { receiveLocal(link, entries) }
        case "positions":
            guard let records = Self.body(Message.Positions.self, data)?.records else { return }
            receivePositions(link, records)
        case "tv.rename":
            rename(Self.body(Message.Rename.self, data)?.tvName ?? "")
        case "device.forget":
            forget(link)
        default: break
        }
    }

    private func then(_ work: @escaping @MainActor () async -> Void) {
        let before = inbox
        inbox = Task {
            await before?.value
            await work()
        }
    }

    private func take(_ part: MatchesForTV.Part) async {
        await TitleStore.shared.take(part)
        guard part.part == part.parts - 1 else { return }
        libraryVersion.save(part.version)
        // The device has seen something new in TorBox, or a title was chosen there.
        await AppModel.shared.refreshNow()
    }

    /// Empty when there is none, or when tvOS has cleared it away.
    private var library: String {
        FileManager.default.fileExists(atPath: SavedFile<Matches>("matches").url.path) ? libraryVersion.load() ?? "" : ""
    }

    private func welcome(_ link: HubLink, _ data: Data, id: String) {
        guard let hello = Self.body(Message.Hello.self, data),
              let device = config.devices.first(where: { $0.id == hello.deviceId && $0.secretHash == Self.hash(hello.secret) }) else {
            return refuse(link, "notPaired", id: id)
        }
        link.deviceId = device.id
        link.offset = (Self.now - hello.time).rounded()
        count()
        let app = AppModel.shared
        send(link, "welcome", Message.Welcome(
            tvName: config.name,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            time: Self.now,
            state: TVPlayback.shared.state,
            appOpen: true,
            hasKey: !app.key.isEmpty,
            library: library,
            trakt: TraktStore.shared.isSignedIn,
            stremio: StremioStore.shared.forTV.map { Message.StremioEntry(address: $0.address, name: $0.name) },
            look: Appearance.shared.changed,
            kind: Self.kind,
            app: Bundle.main.bundleIdentifier,
            isEmpty: app.positions.records.isEmpty
        ), id: id)
        link.sent = 0
        sendPositions(to: link)
        if app.upNext.read > 0 { send(link, "upnext", app.upNext) }
        send(LocalStore.shared.library.all, to: link)
    }

    // MARK: The local library

    /// Sends every device what was added to the local library here, or removed from it.
    func sendLocal(_ entries: [LocalEntry]) { for link in known { send(entries, to: link) } }

    private func send(_ entries: [LocalEntry], to link: HubLink) {
        let own = entries.map { entry in
            var entry = entry
            entry.changed -= link.offset
            return entry
        }
        for start in stride(from: 0, to: own.count, by: LocalLibrary.messageSize) {
            send(link, "local", LocalLibrary.Message(entries: Array(own[start..<min(start + LocalLibrary.messageSize, own.count)])))
        }
    }

    private func receiveLocal(_ link: HubLink, _ entries: [LocalEntry]) {
        let new = LocalStore.shared.merge(entries.prefix(LocalLibrary.messageSize).map { entry in
            var entry = entry
            entry.changed = min(entry.changed + link.offset, Self.now)
            return entry
        })
        for other in known where other !== link { send(new, to: other) }
    }

    // MARK: Positions

    /// Sends every device what has changed here since the last time.
    func sendPositions() { for link in known { sendPositions(to: link) } }

    /// Records from Trakt can be older than what was sent last, so everything is sent once more. The devices keep the newest of each.
    func sendAllPositions() {
        for link in known { link.sent = 0 }
        sendPositions()
    }

    private func sendPositions(to link: HubLink) {
        let changed = AppModel.shared.positions.changed(since: link.sent)
        guard let newest = changed.first else { return }
        link.sent = newest.changed
        send(changed, to: link)
    }

    private func send(_ records: [PositionRecord], to link: HubLink) {
        let own = records.map { record in
            var record = record
            record.changed -= link.offset
            return record
        }
        for start in stride(from: 0, to: own.count, by: Self.mostRecords) {
            send(link, "positions", Message.Positions(records: Array(own[start..<min(start + Self.mostRecords, own.count)])))
        }
    }

    private func receivePositions(_ link: HubLink, _ records: [PositionRecord]) {
        let app = AppModel.shared
        let accepted = records.prefix(Self.mostRecords).map { record in
            var record = record
            record.changed = min(record.changed + link.offset, Self.now)
            return record
        }
        .filter { record in app.positions.records[record.file].map { $0.changed < record.changed } ?? true }
        guard app.merge(accepted) else { return }
        for other in known where other !== link { send(accepted, to: other) }
        TraktStore.shared.sync(after: 10)
    }

    func sendUpNext() { broadcast("upnext", AppModel.shared.upNext) }
    func traktChanged() { broadcast("trakt", Message.TraktState(signedIn: TraktStore.shared.isSignedIn)) }

    /// Asks the connected devices to bring their library and Trakt history in step, which sends the result here.
    func check() async { broadcast("refresh", Message.Empty()) }

    // MARK: What plays

    func send(_ state: Message.State) { broadcast("state", state) }
    func started(_ body: Message.Started) { broadcast("started", body) }
    func failed(_ body: Message.Failed) { broadcast("failed", body) }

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
        let secret = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        let others = config.devices.filter { $0.id != now.deviceId }
        config.devices = (others + [.init(id: now.deviceId, name: now.deviceName, secretHash: Self.hash(secret))]).suffix(Self.mostDevices)
        link.deviceId = now.deviceId
        endPairing()
        count()
        send(link, "pair.done", Message.PairDone(tvId: config.tvId, tvName: config.name, secret: secret), id: id)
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

    private func forget(_ link: HubLink) {
        config.devices.removeAll { $0.id == link.deviceId }
        // Without a device, nothing that came from one stays.
        guard hasDevices else { return AppModel.shared.clearSavedData() }
        for other in links where other.deviceId == link.deviceId { other.close() }
    }

    /// Everything saved here is being removed.
    func forget() {
        TVPlayback.shared.stop()
        config.devices = []
        libraryVersion.delete()
        for link in known { link.close() }
    }

    private func rename(_ text: String) {
        let clean = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !clean.isEmpty, clean != config.name else { return }
        config.name = clean
        listener?.rename(clean)
    }

    // MARK: Helpers

    private static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }
    private static func hash(_ text: String) -> String { SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined() }
    private func log(_ text: String) { EventLog.shared.add("Hub: \(text)") }
}
