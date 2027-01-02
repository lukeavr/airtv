import Foundation

/// The Stremio addons, and what they offer. It follows the main app's `StremioStore`, and is used on the main thread unless something says otherwise.
/// Addresses can hold keys, so they are kept in the Keychain and never logged.
final class Addons {
    static let shared = Addons()

    private struct Saved: Codable {
        /// The IDs, in the order in which the addons were added here.
        var order: [String]
        var entries: [AddonEntry]
        var filter = StreamFilter()
    }

    /// The addons that were added or removed, which the TV and its devices share.
    private var list = AddonList()
    /// Why an addon did not answer, without its address.
    private(set) var problems: [String: String] = [:]
    /// What the list of streams shows, for every title until it is changed.
    var filter = StreamFilter() { didSet { if filter != oldValue { save() } } }

    var all: [(address: String, name: String)] { list.shown.compactMap { entry in entry.address.map { ($0, entry.name ?? "") } } }
    var isReady: Bool { !list.order.isEmpty }
    /// What other devices have to know, also of the addons that were removed.
    var shared: [AddonEntry] { list.all }
    var forTV: [Message.StremioEntry] { all.map { .init(address: $0.address, name: $0.name) } }

    private init() {
        if let saved = Keychain.data("addons").flatMap({ try? JSONDecoder().decode(Saved.self, from: $0) }) {
            let known = Dictionary(saved.entries.map { ($0.id, $0) }) { first, _ in first }
            list = AddonList(saved.order.compactMap { id in known[id].flatMap { entry in entry.address.map { (id, $0, entry.name ?? "") } } }, known: saved.entries, now: nowInMilliseconds)
            filter = saved.filter
        } else if let given = Kept.load()?.addons {
            // Version 1.0 could not use them yet, and kept them from the file that was imported.
            _ = add(given.map { ($0.address, $0.name ?? "") })
            save()
        }
    }

    private func save() { Keychain.set(try? JSONEncoder().encode(Saved(order: list.order, entries: list.all, filter: filter)), for: "addons") }

    // MARK: Which ones there are

    private func add(_ given: [(address: String, name: String)]) -> [AddonEntry] {
        given.compactMap { addon in
            StremioRule.normalize(addon.address).flatMap { list.set(Old.digest($0), address: $0, name: addon.name, again: true, now: nowInMilliseconds) }
        }
    }

    /// Adds the addons of a file. They are not asked first.
    func restore(_ given: [(address: String, name: String)]) { changed(add(given)) }

    private func changed(_ entries: [AddonEntry]) {
        guard !entries.isEmpty else { return }
        save()
        TV.shared.sendAddons(entries)
        Change.addons.post()
    }

    /// Checks the address with the addon, then keeps it.
    func add(_ text: String, done: @escaping (Error?) -> Void) {
        guard let addon = StremioAddon(address: text) else { return done(StremioError.badUrl) }
        Work.attempt({ try addon.manifest() }) { result in
            switch result {
            case .failure(let error): done(error)
            case .success(let name):
                self.problems[addon.address] = nil
                self.changed([self.list.set(Old.digest(addon.address), address: addon.address, name: name, now: nowInMilliseconds)].compactMap { $0 })
                done(nil)
            }
        }
    }

    func remove(_ address: String) {
        problems[address] = nil
        changed([list.set(Old.digest(address), address: nil, name: nil, now: nowInMilliseconds)].compactMap { $0 })
    }

    /// Asks the addon for its name again, to see whether it answers.
    func test(_ address: String, done: @escaping (String?) -> Void) {
        guard let addon = StremioAddon(address: address) else { return }
        Work.attempt({ try addon.manifest() }) { result in
            switch result {
            case .success(let name):
                self.problems[address] = nil
                // It can have been removed while it was asked.
                if self.all.contains(where: { $0.address == address }) { self.changed([self.list.set(Old.digest(address), address: address, name: name, now: nowInMilliseconds)].compactMap { $0 }) }
                done(nil)
            case .failure(let error):
                self.problems[address] = (error as? StremioError)?.errorDescription ?? "This addon is not responding."
                done(self.problems[address])
            }
        }
    }

    /// Takes in what the TV knows, without sending anything.
    func merge(_ entries: [AddonEntry]) {
        let new = entries.filter { entry in
            if !entry.isRemoved, let address = entry.address, StremioRule.normalize(address) == nil || Old.digest(address) != entry.id { return false }
            return list.put(entry)
        }
        guard !new.isEmpty else { return }
        save()
        Change.addons.post()
    }

    /// Forgets them on this device only.
    func clear() {
        (list, problems, filter) = (AddonList(), [:], StreamFilter())
        Keychain.set(nil as Data?, for: "addons")
    }

    // MARK: Asking them

    var emptyList: StreamList { StreamList(all) }

    /// Asks every addon at once. `answered` gets the list each time one of them has answered, so that nothing waits for the slowest.
    func streams(of id: TitleID, season: Int?, episode: Int?, _ job: Job, answered: @escaping (StreamList) -> Void) {
        var list = emptyList
        let clients = all.compactMap { StremioAddon(address: $0.address, name: $0.name) }
        Work.run({ Titles.shared.imdbID(id) }) { imdb in
            for client in clients {
                Work.run({ () -> (streams: [StremioStream], problems: [String]) in
                    let label = client.name.isEmpty ? URL(string: client.address)?.host ?? "An addon" : client.name
                    do {
                        let found = try client.streams(id, season: season, episode: episode, imdb: imdb)
                        return (found.streams, found.notes.map { "\(label): \($0)" })
                    } catch {
                        let problem = (error as? StremioError) ?? .noAnswer
                        // Not knowing a title is no problem.
                        return ([], problem == .notFound ? [] : ["\(label): \(problem.localizedDescription)"])
                    }
                }) { found in
                    guard !job.isCancelled else { return }
                    list.take(client.address, found.streams, found.problems)
                    answered(list)
                }
            }
        }
    }

    /// Makes a stream ready to play. A torrent is added to TorBox, and waited for while TorBox downloads it. An addon's own link only has to lead
    /// to a video. Runs in the background.
    func playable(_ stream: StremioStream, name: String, id: TitleID, season: Int?, episode: Int?, _ job: Job) throws -> Video {
        let model = Model.shared
        var source = Source(id: id.description, name: name, kind: id.kind, season: season, episode: episode, provider: stream.addon)
        if let link = stream.link {
            let address = try StreamLink.follow(link)
            try job.check()
            (source.link, source.fileName) = (link, stream.fileName)
            let file = FileID(linked: id, season.map { .init(season: $0, episode: episode ?? 1) })
            return try Work.main {
                model.remember(source, for: file)
                model.take(link: address, for: file)
                guard let video = model.video(file) else { throw TorBoxError.ended }
                return video
            }
        }
        let key = Work.main { model.key }
        guard !key.isEmpty else { throw TorBoxError.key }
        let torbox = TorBox(key: key)
        var item = try add(stream, to: torbox)
        let start = Date()
        var chosen: TorBoxReply.RawFile?
        while chosen == nil {
            try job.check()
            if item?.id == nil { item = try torbox.torrent(hash: stream.hash, fresh: true) }
            if let current = item, current.ready == true, !current.files.isEmpty {
                chosen = StremioRule.pickVideo(from: current.files, index: stream.fileIndex, fileName: stream.fileName)
            }
            if chosen != nil { break }
            if Date().timeIntervalSince(start) > 15 * 60 { throw TorBoxError.notResponding }
            Thread.sleep(forTimeInterval: 2)
            if let id = item?.id { item = try torbox.torrent(id: id, fresh: true) }
        }
        guard let chosen, let item, let number = item.id else { throw TorBoxError.notResponding }
        let download = Download(
            kind: .torrent, id: number, name: item.name ?? stream.fileName ?? name, added: Date(), ready: true,
            files: item.files.map { .init(id: $0.id, path: $0.path, size: $0.size, infected: $0.infected, zipped: $0.zipped) }, hash: stream.hash.lowercased()
        )
        let file = FileID(kind: .torrent, download: number, file: chosen.id)
        let _: Void? = Work.wait(60) { done in model.addTorrent(download) { done(()) } }
        return try Work.main {
            guard let video = model.library.videos[file] else { throw TorBoxError.notResponding }
            model.remember(source, for: file)
            return video
        }
    }

    /// Nil when the torrent has to be found by its hash.
    private func add(_ stream: StremioStream, to torbox: TorBox) throws -> TorBoxReply.Created? {
        do {
            // What is in TorBox's cache is ready at once.
            if try torbox.cached([stream.hash]).contains(stream.hash.lowercased()) { return try torbox.add(magnet: stream.magnet, cachedOnly: true, queued: false) }
            let queued = try torbox.add(magnet: stream.magnet, cachedOnly: false, queued: true)
            guard let number = queued.queuedId else { return queued }
            // A queued torrent gets its ID once TorBox starts it.
            try torbox.startQueued(number)
            return nil
        } catch TorBoxError.duplicate { return nil }
    }
}
