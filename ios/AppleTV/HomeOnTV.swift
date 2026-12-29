import SwiftUI

/// One profile's side of the connection with iPads and iPhones: what its own devices send, and what they are told.
///
/// The code that this app shares with the iPad and iPhone app asks its home for the TV that it is linked to. On an Apple TV, this is the answer.
@MainActor
@Observable
final class HomeOnTV {
    @ObservationIgnored private unowned let home: Home
    @ObservationIgnored private let hub = TVModel.shared

    /// The online services that a device switched on or off last.
    private var online: Message.Online?
    var showsYouTube: Bool { online?.youTube ?? false }
    var showsTwitch: Bool { online?.twitch ?? false }

    /// What the owner chose for Twitch on this TV.
    let twitch: TwitchAccount
    /// The number that signing in to Twitch needs, from a device.
    var twitchClient: String? { online?.twitchClient }

    /// The live channels that played here last, newest first.
    private(set) var channels: [String]
    private static let mostChannels = 12

    func watched(_ channel: TwitchChannel) {
        guard channels.first != channel.name else { return }
        channels = Array(([channel.name] + channels.filter { $0 != channel.name }).prefix(Self.mostChannels))
        UserDefaults.standard.set(channels, forKey: home.choice("channels"))
    }

    /// Changes to the library are made one after another, in the order in which they came.
    @ObservationIgnored private var inbox: Task<Void, Never>?
    @ObservationIgnored private let libraryVersion: SavedFile<String>

    private static let mostRecords = 500

    init(_ home: Home) {
        self.home = home
        libraryVersion = home.file("library-version")
        twitch = TwitchAccount(home)
        channels = UserDefaults.standard.stringArray(forKey: home.choice("channels")) ?? []
        online = UserDefaults.standard.data(forKey: home.choice("online")).flatMap { try? JSONDecoder().decode(Message.Online.self, from: $0) }
    }

    // MARK: What the shared code asks of the TV that an iPad is paired with

    // An Apple TV has no TV of its own.
    let paired: PairedTV? = nil
    let allPaired: [PairedTV] = []
    let isOwnVideo = false
    let state: Message.State? = nil
    let isPlaying = false
    let livePosition = 0.0
    func setTrakt(_ tokens: TraktTokens?, clientID: String) {}
    /// Paired devices have the addons they use themselves. The ones added here stay here, as on an LG TV.
    /// The iPad and the iPhone make the library that everything else follows.
    func libraryChanged() {}

    /// Everything saved for this profile is being removed.
    func forgetAll() {
        libraryVersion.delete()
        channels = []
        twitch.signOut()
        UserDefaults.standard.removeObject(forKey: home.choice("channels"))
        hub.forgetDevices(of: home.id)
    }

    private var links: [HubLink] { hub.links(of: home.id) }

    // MARK: Messages from its devices

    /// Something that a device of this profile sent, which changes only this profile.
    func receive(_ type: String, _ data: Data, from link: HubLink) {
        let app = home.app
        switch type {
        case "key.set":
            guard let key = TVModel.body(Message.KeySet.self, data)?.torboxKey, !key.isEmpty else { return }
            then { await app.take(key: key) }
        case "trakt.set":
            if let given = TVModel.body(Message.TraktSet.self, data) { home.trakt.use(given) }
        case "stremio.set":
            if let given = TVModel.body(Message.StremioSet.self, data) { sendAddons(home.stremio.mergeOld(given.addons), except: link) }
        case "addons":
            if let entries = TVModel.body(AddonList.Message.self, data)?.entries { receiveAddons(link, entries) }
        case "look.set":
            if let look = TVModel.body(Message.Look.self, data) { home.appearance.take(look) }
        case "online.set":
            guard var new = TVModel.body(Message.Online.self, data) else { return }
            // The same choice again can add what an app from before 0.35 left out.
            let isMore = new.changed == online?.changed && online?.twitch == nil && new.twitch != nil
            guard new.changed > (online?.changed ?? 0) || isMore else { return }
            // Each device has its own field for the Client ID, and one without it does not take it away.
            new.twitchClient = new.twitchClient ?? online?.twitchClient
            online = new
            UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: home.choice("online"))
        case "matches":
            guard let part = TVModel.body(MatchesForTV.Part.self, data) else { return }
            then { [weak self] in await self?.take(part) }
        case "library":
            guard let old = TVModel.body(OldLibrary.self, data) else { return }
            then { [weak self] in
                await self?.take(.init(version: old.version, part: old.part, parts: old.parts, movieKey: old.movieKey ?? "", entries: [:], titles: []))
            }
        case "choices":
            guard let choices = TVModel.body(Message.Choices.self, data) else { return }
            let hidden = app.settings.showHidden
            (app.settings.audioLanguage, app.settings.subtitleLanguage) = (choices.audioLanguage, choices.subtitleLanguage)
            guard hidden != choices.showHidden else { return }
            app.settings.showHidden = choices.showHidden
            then { await app.rebuild() }
        case "upnext":
            guard let list = TVModel.body(UpNextList.self, data), app.merge(list) else { return }
            for other in links where other !== link { hub.send(other, "upnext", app.upNext) }
        case "local":
            if let entries = TVModel.body(LocalLibrary.Message.self, data)?.entries { receiveLocal(link, entries) }
        case "positions":
            if let records = TVModel.body(Message.Positions.self, data)?.records { receivePositions(link, records) }
        default: break
        }
    }

    /// The library as an app from before Apple TVs sends it. Only the key and the version are of use here.
    private struct OldLibrary: Decodable {
        var version: String
        var part: Int
        var parts: Int
        var movieKey: String?
    }

    private func then(_ work: @escaping @MainActor () async -> Void) {
        let before = inbox
        inbox = Task {
            await before?.value
            await work()
        }
    }

    private func take(_ part: MatchesForTV.Part) async {
        await home.titles.take(part)
        guard part.part == part.parts - 1 else { return }
        libraryVersion.save(part.version)
        // The device has seen something new in TorBox, or a title was chosen there.
        await home.app.refreshNow()
    }

    /// The version of the names here. Empty when there are none, or when tvOS has cleared them away.
    var library: String {
        let names: SavedFile<Matches> = home.file("matches")
        return FileManager.default.fileExists(atPath: names.url.path) ? libraryVersion.load() ?? "" : ""
    }

    /// What a device gets first, once it has been welcomed.
    func welcome(_ link: HubLink) {
        link.sent = 0
        sendPositions(to: link)
        if home.app.upNext.read > 0 { hub.send(link, "upnext", home.app.upNext) }
        send(home.local.library.all, to: link)
        send(home.stremio.shared, to: link)
    }

    // MARK: The local library

    /// Sends every device what was added to the local library here, or removed from it.
    func sendLocal(_ entries: [LocalEntry]) { for link in links { send(entries, to: link) } }

    private func send(_ entries: [LocalEntry], to link: HubLink) {
        let own = entries.map { entry in
            var entry = entry
            entry.changed -= link.offset
            return entry
        }
        for start in stride(from: 0, to: own.count, by: LocalLibrary.messageSize) {
            hub.send(link, "local", LocalLibrary.Message(entries: Array(own[start..<min(start + LocalLibrary.messageSize, own.count)])))
        }
    }

    private func receiveLocal(_ link: HubLink, _ entries: [LocalEntry]) {
        let new = home.local.merge(entries.prefix(LocalLibrary.messageSize).map { entry in
            var entry = entry
            entry.changed = min(entry.changed + link.offset, TVModel.now)
            return entry
        })
        for other in links where other !== link { send(new, to: other) }
    }

    // MARK: Addons

    /// Sends every device which addons were added here or removed.
    func sendAddons(_ entries: [AddonEntry], except: HubLink? = nil) { for link in links where link !== except { send(entries, to: link) } }

    private func send(_ entries: [AddonEntry], to link: HubLink) {
        guard !entries.isEmpty else { return }
        hub.send(link, "addons", AddonList.Message(entries: entries.map { entry in
            var entry = entry
            entry.changed -= link.offset
            return entry
        }))
    }

    private func receiveAddons(_ link: HubLink, _ entries: [AddonEntry]) {
        let new = home.stremio.merge(entries.prefix(500).map { entry in
            var entry = entry
            entry.changed = min(entry.changed + link.offset, TVModel.now)
            return entry
        })
        sendAddons(new, except: link)
    }

    // MARK: Positions

    /// Sends every device what has changed here since the last time.
    func sendPositions() { for link in links { sendPositions(to: link) } }

    /// Records from Trakt can be older than what was sent last, so everything is sent once more. The devices keep the newest of each.
    func sendAllPositions() {
        for link in links { link.sent = 0 }
        sendPositions()
    }

    private func sendPositions(to link: HubLink) {
        let changed = home.app.positions.changed(since: link.sent)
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
            hub.send(link, "positions", Message.Positions(records: Array(own[start..<min(start + Self.mostRecords, own.count)])))
        }
    }

    private func receivePositions(_ link: HubLink, _ records: [PositionRecord]) {
        let app = home.app
        let accepted = records.prefix(Self.mostRecords).map { record in
            var record = record
            record.changed = min(record.changed + link.offset, TVModel.now)
            return record
        }
        .filter { record in app.positions.records[record.file].map { $0.changed < record.changed } ?? true }
        guard app.merge(accepted) else { return }
        for other in links where other !== link { send(accepted, to: other) }
        home.trakt.sync(after: 10)
    }

    func sendUpNext() { for link in links { hub.send(link, "upnext", home.app.upNext) } }
    func traktChanged() { for link in links { hub.send(link, "trakt", Message.TraktState(signedIn: home.trakt.isSignedIn)) } }

    /// Asks the connected devices to bring their library and Trakt history in step, which sends the result here.
    func check() async { for link in links { hub.send(link, "refresh", Message.Empty()) } }
}
