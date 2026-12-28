import SwiftUI

/// The Stremio addons the owner has added, and what they offer. Addresses are kept in the Keychain and sent to the TV.
/// An address is never logged, and neither is anything the addon answers with.
@MainActor
@Observable
final class StremioStore {
    /// The one of the profile on the screen.
    static var shared: StremioStore { Homes.shared.current.stremio }
    @ObservationIgnored private let home: Home

    /// The addons, in the order they were added, as normalized addresses.
    private(set) var addons: [String] = []
    /// The addon's own name once its manifest has answered.
    private(set) var names: [String: String] = [:]
    /// Why an addon did not answer, without its address.
    private(set) var problems: [String: String] = [:]
    /// Addons whose manifest is being fetched.
    private(set) var checking = Set<String>()
    /// Where a video that was added from an addon came from, by its file ID. Only its title number, season, episode and the
    /// addon's name are kept, so that skip times and the next episode can be found without the library knowing the addon.
    private(set) var sources: [String: Source] = [:]

    /// True when at least one addon is configured.
    var isReady: Bool { !addons.isEmpty }

    init(_ home: Home) {
        self.home = home
        key = home.secret("stremio")
        let saved = Self.load(key)
        addons = saved.addons
        names = saved.names
        sources = saved.sources ?? [:]
    }

    @ObservationIgnored private let key: String

    /// What is kept in the Keychain: the addons, in order, and the names their manifests gave.
    private struct Saved: Codable {
        var addons: [String]
        var names: [String: String] = [:]
        var sources: [String: Source]? = nil
    }

    private static func load(_ key: String) -> Saved {
        guard let text = Keychain.text(key), let data = text.data(using: .utf8) else { return Saved(addons: []) }
        if let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            let addons = saved.addons.compactMap { StremioRule.normalize($0) }.filter { !$0.isEmpty }
            return Saved(addons: addons, names: saved.names.filter { addons.contains($0.key) }, sources: saved.sources)
        }
        // A list of addresses on its own, from before names were kept.
        let list = (try? JSONDecoder().decode([String].self, from: data)) ?? []
        return Saved(addons: list.compactMap { StremioRule.normalize($0) }.filter { !$0.isEmpty })
    }

    private func save() {
        let text = (try? JSONEncoder().encode(Saved(addons: addons, names: names, sources: sources))).flatMap { String(data: $0, encoding: .utf8) }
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

        var showPlace: ShowPlace? {
            guard let id = TitleID(id), id.kind == .show, let season, let episode else { return nil }
            return ShowPlace(show: id.number, season: season, episodes: [episode])
        }
    }

    func source(of file: FileID) -> Source? { sources[file.description] }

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
            sources = sources.filter { videos.contains($0.key) || $0.key == file.description }
        }
        save()
    }

    #if os(tvOS)
    /// The addons of a paired iPad or iPhone, which are the ones to use here too.
    func take(_ given: [Message.StremioEntry]) {
        let known = given.prefix(20).compactMap { entry in StremioRule.normalize(entry.address).map { (address: $0, name: entry.name) } }
        addons = known.map(\.address)
        names = Dictionary(known.filter { !$0.name.isEmpty }.map { ($0.address, $0.name) }) { first, _ in first }
        problems = [:]
        save()
    }
    #endif

    /// Where a video that another device handed over came from.
    func take(_ source: Message.StreamSource, for file: FileID) {
        remember(Source(
            id: source.id, name: source.name, kind: source.kind == .show ? .show : .movie, season: source.season, episode: source.episode, provider: source.provider ?? ""
        ), for: file)
    }

    /// The same, for handing a video over.
    func handoffSource(of file: FileID) -> Message.StreamSource? {
        source(of: file).map {
            Message.StreamSource(
                id: $0.id, name: $0.name, kind: $0.kind == .show ? .show : .movie, season: $0.season, episode: $0.episode, provider: $0.provider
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
        addons.append(address)
        names[address] = name
        problems[address] = nil
        save()
        sync()
        return name
    }

    func remove(_ address: String) {
        addons.removeAll { $0 == address }
        names[address] = nil
        problems[address] = nil
        checking.remove(address)
        save()
        sync()
    }

    /// Asks the addon for its manifest again, to show its name or why it did not answer.
    func test(_ address: String) async {
        guard let addon = StremioAddon(address: address) else { return }
        checking.insert(address)
        defer { checking.remove(address) }
        do {
            names[address] = try await addon.manifest()
            problems[address] = nil
            save()
            sync()
        } catch {
            problems[address] = (error as? StremioError)?.errorDescription ?? "This addon is not responding."
        }
    }

    /// Forgets every addon. The TV is told, so that it forgets them too.
    func clear() {
        addons = []
        names = [:]
        problems = [:]
        checking = []
        sources = [:]
        Keychain.set(nil as String?, for: key)
        sync()
    }

    /// Tells the TV, which keeps its own copy so that it works without this device.
    private func sync() { home.tv.addonsChanged() }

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
        var problem: StremioError?
    }

    /// The streams of every addon for one title, or for an episode of a show, with what went wrong for each.
    func streams(of id: TitleID, season: Int? = nil, episode: Int? = nil) async -> (streams: [StremioStream], problems: [String]) {
        guard !addons.isEmpty else { return ([], []) }
        let imdb = await imdbID(id)
        let clients = addons.compactMap { StremioAddon(address: $0, name: names[$0] ?? "") }
        var streams: [StremioStream] = []
        var problems: [String] = []
        var results: [String: AddonAnswer] = [:]
        await withTaskGroup(of: AddonAnswer.self) { group in
            for client in clients {
                group.addTask {
                    do {
                        return AddonAnswer(address: client.address, streams: try await client.streams(id, season: season, episode: episode, imdb: imdb))
                    } catch {
                        return AddonAnswer(address: client.address, streams: [], problem: (error as? StremioError) ?? .noAnswer)
                    }
                }
            }
            for await answer in group { results[answer.address] = answer }
        }
        // Keep the order the addons were added in.
        for client in clients {
            guard let answer = results[client.address] else { continue }
            let label = client.name.isEmpty ? (URL(string: client.address)?.host ?? "An addon") : client.name
            streams += answer.streams
            if let problem = answer.problem, problem != .notFound, let shown = problem.errorDescription {
                problems.append("\(label): \(shown)")
            }
        }
        return (streams, Array(Set(problems)).sorted())
    }

    /// The title's IMDb ID, for subtitles and for addons that do not know The Movie Database's. Nil without a key or when it has none.
    func imdbID(_ id: TitleID) async -> String? {
        let key = home.titles.key
        guard !key.isEmpty else { return nil }
        return try? await MovieDatabase(key: key).imdbID(id)
    }

    // MARK: Playing a stream

    /// Adds the stream to TorBox and makes it playable. Returns the video to play.
    /// A cached torrent is added only if cached and is ready at once. One that is not cached is queued,
    /// asked to start, and waited for while TorBox downloads it. `progress` is told what to say while waiting.
    func addPlayable(
        _ stream: StremioStream, titleName: String, id: TitleID? = nil, season: Int? = nil, episode: Int? = nil,
        progress: @escaping @MainActor (String) -> Void = { _ in }
    ) async throws -> Video {
        let app = home.app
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
