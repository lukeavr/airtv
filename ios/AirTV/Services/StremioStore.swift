import CryptoKit
import SwiftUI

/// The Stremio addons the owner has added, and what they offer. Addresses are kept in the Keychain and sent to the TV.
/// An address is never logged, and neither is anything the addon answers with.
@MainActor
@Observable
final class StremioStore {
    /// The one of the profile on the screen.
    static var shared: StremioStore { Homes.shared.current.stremio }
    @ObservationIgnored private let home: Home

    /// The addons that were added or removed, which the main TV and its devices share.
    private var list = AddonList()
    /// The addons, in the order they were added, as normalized addresses.
    var addons: [String] { list.shown.compactMap(\.address) }
    /// The addon's own name once its manifest has answered.
    var names: [String: String] {
        Dictionary(list.shown.compactMap { entry in entry.address.flatMap { address in entry.name.flatMap { $0.isEmpty ? nil : (address, $0) } } }) { first, _ in first }
    }
    /// Why an addon did not answer, without its address.
    private(set) var problems: [String: String] = [:]
    /// Addons whose manifest is being fetched.
    private(set) var checking = Set<String>()
    /// Where a video that was added from an addon came from, by its file ID: its title number, season, episode and the addon's name, so
    /// that skip times and the next episode can be found without the library knowing the addon. A title that plays through an addon's own
    /// link has that link too, because it is followed again each time. It can hold the addon's settings, and so it stays in the Keychain.
    private(set) var sources: [String: Source] = [:]
    /// What the list of streams shows, for every title until it is changed. It holds an addon's address, so it is in the Keychain too.
    var filter = StreamFilter() {
        didSet { if filter != oldValue { save() } }
    }

    /// True when at least one addon is configured.
    var isReady: Bool { !list.order.isEmpty }

    init(_ home: Home) {
        self.home = home
        key = home.secret("stremio")
        let saved = Self.load(key)
        list = AddonList(saved.addons.map { (Self.id($0), $0, saved.names[$0] ?? "") }, known: saved.entries ?? [], now: Self.now)
        sources = saved.sources ?? [:]
        filter = saved.filter ?? StreamFilter()
    }

    @ObservationIgnored private let key: String

    /// What is kept in the Keychain: the addons, in order, and the names their manifests gave.
    private struct Saved: Codable {
        var addons: [String]
        var names: [String: String] = [:]
        var sources: [String: Source]? = nil
        var filter: StreamFilter? = nil
        var entries: [AddonEntry]? = nil
    }

    private static func id(_ address: String) -> String { SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined() }
    private static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }

    private static func load(_ key: String) -> Saved {
        guard let text = Keychain.text(key), let data = text.data(using: .utf8) else { return Saved(addons: []) }
        if let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            let addons = saved.addons.compactMap { StremioRule.normalize($0) }.filter { !$0.isEmpty }
            return Saved(addons: addons, names: saved.names.filter { addons.contains($0.key) }, sources: saved.sources, filter: saved.filter, entries: saved.entries)
        }
        // A list of addresses on its own, from before names were kept.
        let list = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        return Saved(addons: list.compactMap { StremioRule.normalize($0) }.filter { !$0.isEmpty })
    }

    private func save() {
        let text = (try? JSONEncoder().encode(Saved(addons: addons, names: names, sources: sources, filter: filter, entries: list.all))).flatMap { String(data: $0, encoding: .utf8) }
        Keychain.set(text, for: key)
    }

    /// One video that was added from an addon: the title it belongs to and, for a show, its episode.
    struct Source: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var kind: Guess.Kind
        var season: Int?
        var episode: Int?
        /// The addon's own name, as it was when the stream was chosen.
        var provider: String
        /// The addon's own link, when the title plays through it.
        var link: String? = nil
        /// The name of the video's file, when the addon says it.
        var fileName: String? = nil

        var place: TitleCard.Place? { season.flatMap { season in episode.map { .init(season: season, episode: $0) } } }

        var showPlace: ShowPlace? {
            guard let id = TitleID(id), id.kind == .show, let season, let episode else { return nil }
            return ShowPlace(show: id.number, season: season, episodes: [episode])
        }
    }

    func source(of file: FileID) -> Source? { sources[file.description] }

    /// Every file that an addon gave for this movie or episode.
    func files(of title: TitleID, _ place: TitleCard.Place?) -> [FileID] {
        sources.filter { $0.value.id == title.description && (title.kind == .movie || $0.value.place == place) }.keys.compactMap { FileID($0) }
    }

    /// The addon that the show's last video from an addon came from, so that its next episode can come from there too.
    func provider(for show: TitleID) -> String? {
        let positions = home.app.positions
        return sources.filter { $0.value.id == show.description }.max {
            (positions.records[$0.key]?.changed ?? 0, $0.key) < (positions.records[$1.key]?.changed ?? 0, $1.key)
        }?.value.provider
    }

    /// Remembers where a video came from, once it is in the library.
    private func remember(_ source: Source?, for file: FileID) {
        guard let source else { return }
        sources[file.description] = source
        // Keep the list short. Old entries are only needed while their video is in the library.
        if sources.count > 300 {
            let videos = Set(home.app.library.videos.keys.map(\.description))
            sources = sources.filter { videos.contains($0.key) || $0.key == file.description || $0.value.link != nil }
        }
        // Of the addon links, the ones of the titles that were watched last are kept.
        let links = sources.filter { $0.value.link != nil && $0.key != file.description }.keys
        if links.count >= Self.linkLimit {
            let positions = home.app.positions
            for old in links.sorted(by: { positions.records[$0]?.changed ?? 0 > positions.records[$1]?.changed ?? 0 }).dropFirst(Self.linkLimit - 1) { sources[old] = nil }
        }
        save()
    }

    private static let linkLimit = 100

    // MARK: Titles that play through an addon's own link

    /// The ones that were watched, or were just chosen. The library holds only what is in TorBox, so these are not in it.
    var videos: [FileID: Video] {
        let files = Set(sources.lazy.filter { $0.value.link != nil }.map(\.key)).union(home.app.positions.records.keys.lazy.filter { $0.hasPrefix("link:") })
        return Dictionary(uniqueKeysWithValues: files.compactMap { FileID($0) }.compactMap { id in video(id).map { (id, $0) } })
    }

    /// Only the ones that Continue Watching can show. Marks can add hundreds of others.
    var startedVideos: [FileID: Video] {
        let started = home.app.positions.records.values.lazy.filter { !$0.watched && ($0.position > 0 || $0.next == true) && $0.file.hasPrefix("link:") }
        return Dictionary(uniqueKeysWithValues: started.compactMap { FileID($0.file) }.compactMap { id in video(id).map { (id, $0) } })
    }

    func video(_ id: FileID) -> Video? {
        guard id.kind == .link else { return nil }
        let (source, record) = (source(of: id), home.app.positions[id])
        // One that was watched on another device is known by its place only, until that device hands it over.
        guard let name = source?.name ?? record.map({ $0.folder.isEmpty ? $0.title : $0.folder }) else { return nil }
        let title = id.linkedPlace.map { "\(name), S\($0.season) E\($0.episode)" } ?? name
        return Video(id: id, title: title, fileName: source?.fileName ?? title, size: 0, added: .distantPast, folder: "link:\(id.download)", folderName: name)
    }

    /// Whether this device can open the title without asking the addons for their streams again.
    func canOpen(_ video: Video) -> Bool { video.id.kind != .link || source(of: video.id)?.link != nil }

    /// Follows the addon's link to the video. This happens each time, because the video's own address only works for a while.
    func follow(_ id: FileID) async throws -> String {
        guard let link = source(of: id)?.link else { throw TorBoxError.ended }
        return try await StreamLink.follow(link)
    }

    /// Another device says where the title that it plays came from, so that it can be moved here and resumed.
    func learn(from state: Message.State) {
        guard let source = state.source, source.link != nil, let id = state.file.flatMap({ FileID($0) }), id.kind == .link, handoffSource(of: id) != source else { return }
        take(source, for: id)
    }

    // MARK: Sharing the addons

    /// What other devices have to know, also of the addons that were removed.
    var shared: [AddonEntry] { list.all }

    /// Takes in what another device knows, without sending anything. Returns what was new.
    @discardableResult
    func merge(_ entries: [AddonEntry]) -> [AddonEntry] {
        let new = entries.filter { entry in
            if !entry.isRemoved, let address = entry.address, StremioRule.normalize(address) == nil || Self.id(address) != entry.id { return false }
            return list.put(entry)
        }
        guard !new.isEmpty else { return [] }
        problems = problems.filter { addons.contains($0.key) }
        save()
        return new
    }

    #if os(tvOS)
    /// An app from before addons were shared sends its whole list. It cannot say what was removed, so its addons are only added.
    func mergeOld(_ given: [Message.StremioEntry]) -> [AddonEntry] {
        merge(given.prefix(20).compactMap { entry in
            guard let address = StremioRule.normalize(entry.address), list.entries[Self.id(address)] == nil else { return nil }
            return AddonEntry(id: Self.id(address), changed: AddonList.before, address: address, name: entry.name)
        })
    }
    #endif

    /// Adds addons from a file, as if they were added now, and tells the TV and through it the other devices. The addons are not asked first.
    func restore(addons given: [(address: String, name: String)]) {
        changed(given.compactMap { addon in
            StremioRule.normalize(addon.address).flatMap { list.set(Self.id($0), address: $0, name: addon.name.isEmpty ? names[$0] ?? "" : addon.name, again: true, now: Self.now) }
        })
    }

    /// Adds where videos came from. What is known here already stays as it is.
    func restore(sources given: [String: Source]) {
        sources.merge(given) { here, _ in here }
        save()
    }

    /// Keeps a change that was made here, and tells the TV, which passes it on to the other devices.
    private func changed(_ entries: [AddonEntry]) {
        guard !entries.isEmpty else { return }
        save()
        home.tv.sendAddons(entries)
    }

    /// Where a video that another device handed over came from.
    func take(_ source: Message.StreamSource, for file: FileID) {
        remember(Source(
            id: source.id, name: source.name, kind: source.kind == .show ? .show : .movie, season: source.season, episode: source.episode, provider: source.provider ?? "",
            link: source.link, fileName: source.fileName
        ), for: file)
    }

    /// The same, for handing a video over.
    func handoffSource(of file: FileID) -> Message.StreamSource? {
        source(of: file).map {
            Message.StreamSource(
                id: $0.id, name: $0.name, kind: $0.kind == .show ? .show : .movie, season: $0.season, episode: $0.episode, provider: $0.provider,
                link: $0.link, fileName: $0.fileName
            )
        }
    }

    /// Checks the address with the addon, then keeps it. Returns the addon's name.
    @discardableResult
    func add(_ text: String) async throws -> String {
        guard let address = StremioRule.normalize(text) else { throw StremioError.badUrl }
        if addons.contains(address) { return names[address] ?? "Stremio addon" }
        guard let addon = StremioAddon(address: address) else { throw StremioError.badUrl }
        let name = try await addon.manifest()
        problems[address] = nil
        changed([list.set(Self.id(address), address: address, name: name, now: Self.now)].compactMap(\.self))
        return name
    }

    func remove(_ address: String) {
        problems[address] = nil
        checking.remove(address)
        changed([list.set(Self.id(address), address: nil, name: nil, now: Self.now)].compactMap(\.self))
    }

    /// Asks the addon for its manifest again, to show its name or why it did not answer.
    func test(_ address: String) async {
        guard let addon = StremioAddon(address: address) else { return }
        checking.insert(address)
        defer { checking.remove(address) }
        do {
            let name = try await addon.manifest()
            problems[address] = nil
            // It can have been removed while it was asked.
            if addons.contains(address) { changed([list.set(Self.id(address), address: address, name: name, now: Self.now)].compactMap(\.self)) }
        } catch {
            problems[address] = (error as? StremioError)?.errorDescription ?? "This addon is not responding."
        }
    }

    /// Forgets every addon on this device only. The TV and the other devices keep theirs.
    func clear() {
        list = AddonList()
        problems = [:]
        checking = []
        sources = [:]
        filter = StreamFilter()
        Keychain.set(nil as String?, for: key)
    }

    /// The stream's title without the addon's extra lines, if any.
    nonisolated static func describe(_ stream: StremioStream) -> String {
        let parts = stream.title.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.first ?? stream.title
    }

    /// The addons as the TV gets them: addresses and the names that have been learned.
    var forTV: [(address: String, name: String)] { addons.map { (address: $0, name: names[$0] ?? "") } }

    // MARK: Asking the addons

    /// What one addon answered, in a form that can cross tasks.
    private struct AddonAnswer: Sendable {
        var address: String
        var streams: [StremioStream]
        var problems: [String]
    }

    /// An empty list for a new question, with every addon still to answer.
    var emptyList: StreamList { StreamList(forTV) }

    /// Asks every addon at once for the streams of a title, or of an episode of a show. `answered` gets the list each time one of them
    /// has answered, so that nothing waits for the slowest.
    func streams(of id: TitleID, season: Int? = nil, episode: Int? = nil, answered: (StreamList) -> Void) async {
        var list = emptyList
        let clients = forTV.compactMap { StremioAddon(address: $0.address, name: $0.name) }
        guard !clients.isEmpty else { return }
        let imdb = await imdbID(id)
        await withTaskGroup(of: AddonAnswer?.self) { group in
            for client in clients {
                group.addTask {
                    let label = client.name.isEmpty ? URL(string: client.address)?.host ?? "An addon" : client.name
                    do {
                        let found = try await client.streams(id, season: season, episode: episode, imdb: imdb)
                        return AddonAnswer(address: client.address, streams: found.streams, problems: found.notes.map { "\(label): \($0)" })
                    } catch is CancellationError {
                        return nil
                    } catch {
                        let problem = (error as? StremioError) ?? .noAnswer
                        // Not knowing a title is no problem.
                        return AddonAnswer(address: client.address, streams: [], problems: problem == .notFound ? [] : ["\(label): \(problem.localizedDescription)"])
                    }
                }
            }
            for await answer in group {
                guard !Task.isCancelled else { return group.cancelAll() }
                guard let answer else { continue }
                list.take(answer.address, answer.streams, answer.problems)
                answered(list)
            }
        }
    }

    /// The title's IMDb ID, for subtitles and for addons that do not know The Movie Database's. Nil without a key or when it has none.
    func imdbID(_ id: TitleID) async -> String? {
        let key = home.titles.key
        guard !key.isEmpty else { return nil }
        return try? await MovieDatabase(key: key).imdbID(id)
    }

    // MARK: Playing a stream

    /// Adds the stream to TorBox and makes it playable. Returns the video to play. An addon's own link goes to no TorBox, and only has to
    /// lead to a video.
    /// A cached torrent is added only if cached and is ready at once. One that is not cached is queued,
    /// asked to start, and waited for while TorBox downloads it. `progress` is told what to say while waiting.
    func addPlayable(
        _ stream: StremioStream, titleName: String, id: TitleID? = nil, season: Int? = nil, episode: Int? = nil,
        progress: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> Video {
        let app = home.app
        if let link = stream.link {
            guard let id else { throw TorBoxError.ended }
            let address = try await StreamLink.follow(link)
            try Task.checkCancellation()
            let file = FileID(linked: id, season.map { .init(season: $0, episode: episode ?? 1) })
            remember(Source(
                id: id.description, name: titleName, kind: id.kind, season: season, episode: episode, provider: stream.addon, link: link, fileName: stream.fileName
            ), for: file)
            app.take(link: address, for: file)
            guard let video = video(file) else { throw TorBoxError.ended }
            return video
        }
        guard !app.key.isEmpty else { throw TorBoxError.key }
        let torbox = TorBox(key: app.key)
        let cached = try await torbox.cached([stream.hash]).contains(stream.hash.lowercased())
        progress("Adding to Torbox, please wait.")
        var item: TorBoxReply.Created?
        do {
            if cached {
                // It is in TorBox's cache, so it is added without downloading again.
                item = try await torbox.add(magnet: stream.magnet, cachedOnly: true, queued: false)
            } else {
                let queued = try await torbox.add(magnet: stream.magnet, cachedOnly: false, queued: true)
                if let queuedId = queued.queuedId {
                    // A queued torrent gets its ID once TorBox starts it; until then it is found by its hash.
                    try await torbox.startQueued(queuedId)
                } else {
                    item = queued
                }
            }
        } catch TorBoxError.duplicate {
            // It was added before, maybe by another app. Find it by its hash and use that.
            item = nil
        }
        return try await playable(item, stream: stream, titleName: titleName, id: id, season: season, episode: episode, torbox: torbox, app: app, progress: progress)
    }

    private func playable(
        _ first: TorBoxReply.Created?, stream: StremioStream, titleName: String, id: TitleID?, season: Int?, episode: Int?,
        torbox: TorBox, app: AppModel, progress: @escaping @MainActor (String) -> Void
    ) async throws -> Video {
        var item = first
        var file: TorBoxReply.RawFile?
        // A cached torrent is ready at once. One that had to be downloaded is waited for, a few seconds at a time.
        let start = Date.now
        let limit: TimeInterval = 15 * 60
        while file == nil {
            if item?.id == nil { item = try await torbox.torrent(hash: stream.hash, fresh: true) }
            if let current = item, current.ready == true, !current.files.isEmpty {
                file = StremioRule.pickVideo(from: current.files, index: stream.fileIndex, fileName: stream.fileName)
            }
            if let found = file { break }
            if Date.now.timeIntervalSince(start) > limit {
                throw TorBoxError.notResponding
            }
            progress("Adding to Torbox, please wait.")
            try await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { throw CancellationError() }
            if let id = item?.id {
                // The list is only updated every ten minutes unless it is asked to be fresh.
                item = try await torbox.torrent(id: id, fresh: true)
            }
        }
        guard let chosen = file, let torrentId = item?.id else { throw TorBoxError.notResponding }
        let kind = FileID.Kind.torrent
        let download = Download(
            kind: kind, id: torrentId, name: item?.name ?? stream.fileName ?? titleName,
            added: .now, ready: true,
            files: (item?.files ?? []).map { Download.File(id: $0.id, path: $0.path, size: $0.size, infected: $0.infected, zipped: $0.zipped) },
            hash: stream.hash.lowercased()
        )
        // The library gets the new video, so that playing, positions and the TV handoff work as for any other file.
        await app.addTorrent(download)
        let fileId = FileID(kind: kind, download: torrentId, file: chosen.id)
        guard let video = app.library.videos[fileId] else { throw TorBoxError.notResponding }
        if let id {
            remember(Source(id: id.description, name: titleName, kind: id.kind, season: season, episode: episode, provider: stream.addon), for: fileId)
        }
        return video
    }
}
