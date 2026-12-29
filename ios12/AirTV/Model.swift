import Foundation

/// Where a video that was added from an addon came from. It has the shape of the main app's `StremioStore.Source`, so that it survives an import.
struct Source: Codable, Equatable {
    var id: String
    var name: String
    var kind: Guess.Kind
    var season: Int?
    var episode: Int?
    var provider: String
    var link: String?
    var fileName: String?

    var showPlace: ShowPlace? {
        guard let id = TitleID(id), id.kind == .show, let season, let episode else { return nil }
        return ShowPlace(show: id.number, season: season, episodes: [episode])
    }
}

/// The key, the library and what was watched. Everything here is used on the main thread, and what takes long runs behind it.
final class Model {
    static let shared = Model()

    private(set) var key = Keychain.text("torbox") ?? ""

    // MARK: Library

    private(set) var library = Library()
    /// The saved lists have been read, or there are none.
    private(set) var isLoaded = false
    private(set) var isRefreshing = false
    /// What went wrong with the last refresh, as one text.
    private(set) var problem: String?

    private var downloads: [FileID.Kind: [Download]] = [:]
    private var index: SearchIndex?
    private var refreshed: Date?
    private var refreshedFresh: Date?
    private var building = 0
    private let builder = DispatchQueue(label: "app.airtv.library", qos: .userInitiated)
    private let saver = DispatchQueue(label: "app.airtv.save", qos: .utility)

    private static let refreshAfter: TimeInterval = 10 * 60
    private static let freshAfter: TimeInterval = 30

    // MARK: Watching

    private(set) var positions: Positions
    private(set) var upNext: UpNextList
    private(set) var tracks: [String: FolderTracks]
    /// By file ID. The links in it can hold an addon's settings, so it stays in the Keychain.
    private(set) var sources: [String: Source]
    private(set) var local: LocalLibrary
    private var links: [FileID: (link: String, time: Date)] = [:]
    /// TorBox allows 3 hours.
    private static let linkLife: TimeInterval = (2 * 60 + 45) * 60

    private let positionsFile = SavedFile<Positions>("positions")
    private let upNextFile = SavedFile<UpNextList>("up-next")
    private let tracksFile = SavedFile<[String: FolderTracks]>("tracks")
    private let localFile = SavedFile<LocalLibrary>("local")
    private func file(for kind: FileID.Kind) -> SavedFile<[Download]> { SavedFile("list-\(kind.rawValue)") }

    private init() {
        positions = positionsFile.load() ?? Positions()
        upNext = upNextFile.load() ?? UpNextList()
        tracks = tracksFile.load() ?? [:]
        local = localFile.load() ?? LocalLibrary()
        sources = Keychain.data("sources").flatMap { try? JSONDecoder().decode([String: Source].self, from: $0) } ?? [:]
    }

    /// Reads the saved lists, and then asks TorBox for new ones.
    func start() {
        let files = FileID.Kind.torBox.map { ($0, file(for: $0)) }
        Work.run({ files.reduce(into: [FileID.Kind: [Download]]()) { $0[$1.0] = $1.1.load() } }) { saved in
            self.downloads = saved.merging(self.downloads) { $1 }
            self.rebuild { self.refresh(ifOlderThan: 0) }
        }
    }

    // MARK: The key

    /// Checks a key with TorBox, then keeps it.
    func useKey(_ text: String, done: @escaping (Error?) -> Void) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Work.attempt({ try TorBox(key: key).check() }) { result in
            if case .failure(let error) = result { return done(error) }
            self.take(key: key)
            TV.shared.keyChanged()
            done(nil)
        }
    }

    /// The key comes from a file. TorBox says so when it is wrong.
    func take(key text: String) {
        guard text != key else { return }
        Keychain.set(text, for: "torbox")
        key = text
        links = [:]
        refresh(ifOlderThan: 0)
    }

    func clear() {
        Keychain.set(nil as String?, for: "torbox")
        Keychain.set(nil as Data?, for: "sources")
        FileID.Kind.torBox.forEach { file(for: $0).delete() }
        positionsFile.delete()
        upNextFile.delete()
        tracksFile.delete()
        localFile.delete()
        (key, downloads, links, sources, tracks) = ("", [:], [:], [:], [:])
        (positions, upNext, local, problem, refreshed) = (Positions(), UpNextList(), LocalLibrary(), nil, nil)
        rebuild()
        Change.positions.post()
    }

    // MARK: Loading the library

    func refreshIfOld() { refresh(ifOlderThan: Self.refreshAfter) }

    /// Pulling down asks TorBox for a fresh copy, at most once every 30 seconds.
    func pullToRefresh(done: @escaping () -> Void = {}) {
        let fresh = refreshedFresh.map { Date().timeIntervalSince($0) > Self.freshAfter } ?? true
        if fresh { refreshedFresh = Date() }
        refresh(ifOlderThan: 0, fresh: fresh, done: done)
        TV.shared.check()
    }

    private func refresh(ifOlderThan age: TimeInterval, fresh: Bool = false, done: @escaping () -> Void = {}) {
        guard !key.isEmpty, !isRefreshing else { return done() }
        if let refreshed, Date().timeIntervalSince(refreshed) < age { return done() }
        isRefreshing = true
        Change.library.post()
        let (torbox, begin) = (TorBox(key: key), Date())
        let group = DispatchGroup()
        var (failures, hasChanged): ([(kind: FileID.Kind, error: Error)], Bool) = ([], false)
        for kind in FileID.Kind.torBox {
            group.enter()
            Work.attempt({ try torbox.downloads(kind, fresh: fresh) }) { result in
                defer { group.leave() }
                // The key was changed or removed meanwhile.
                guard torbox.key == self.key else { return }
                switch result {
                case .success(let list):
                    if self.downloads[kind] != list {
                        self.downloads[kind] = list
                        hasChanged = true
                        let file = self.file(for: kind)
                        self.saver.async { file.save(list) }
                    }
                    self.log("List \(kind.rawValue): \(list.count) downloads, \(list.reduce(0) { $0 + $1.files.count }) files, \(seconds(Date().timeIntervalSince(begin)))")
                case .failure(let error):
                    failures.append((kind, error))
                    self.log("List \(kind.rawValue): failed, \((error as? TorBoxError)?.code ?? "error")")
                }
            }
        }
        group.notify(queue: .main) {
            self.isRefreshing = false
            // Another key came in meanwhile, and nothing has been asked with it yet.
            guard torbox.key == self.key else { return self.refresh(ifOlderThan: 0, done: done) }
            let errors = failures.compactMap { $0.error as? TorBoxError }
            self.problem = errors.contains(.key) ? "TorBox did not accept your key. Enter a new one in Settings."
                : errors.contains(.offline) ? "Offline. This is your saved library."
                : failures.first.map { "\($0.kind.title) could not be loaded. \($0.error.localizedDescription)" }
            if failures.isEmpty { self.refreshed = Date() }
            let finish = {
                if failures.isEmpty, !self.library.videos.isEmpty {
                    self.positions.prune(existing: Set(self.library.videos.keys.map(\.description)).union(self.sources.keys), now: nowInMilliseconds)
                }
                Change.library.post()
                done()
            }
            if hasChanged { self.rebuild(finish) } else { finish() }
        }
    }

    /// Arranges the library again, away from the main thread so that the screen stays smooth.
    func rebuild(_ done: @escaping () -> Void = {}) {
        building += 1
        let (number, all, showHidden) = (building, FileID.Kind.torBox.flatMap { downloads[$0] ?? [] }, Options.showHidden)
        builder.async {
            let library = Library(all, showHidden: showHidden)
            let index = SearchIndex(library)
            DispatchQueue.main.async {
                if number == self.building {
                    (self.library, self.index, self.isLoaded) = (library, index, true)
                    Titles.shared.libraryChanged(library)
                    Change.library.post()
                }
                done()
            }
        }
    }

    func search(_ text: String, done: @escaping ([LibraryItem]) -> Void) {
        let index = index
        Work.run({ index?.search(text) ?? [] }, then: done)
    }

    // MARK: Links

    /// Waits for TorBox, so this must not run on the main thread. Links are kept in memory only.
    func link(to id: FileID, renew: Bool = false) throws -> String {
        let (saved, key) = Work.main { (links[id], self.key) }
        if !renew, let saved, Date().timeIntervalSince(saved.time) < Self.linkLife { return saved.link }
        let link = try TorBox(key: key).link(to: id)
        Work.main { links[id] = (link, Date()) }
        return link
    }

    // MARK: Positions

    var continueWatching: [ShelfItem] {
        Titles.shared.catalogue.shelf(positions, upNext, videos: library.videos) { self.sources[$0.description]?.showPlace }
    }

    private func savePositions() {
        let (positions, file) = (positions, positionsFile)
        saver.async { file.save(positions) }
        Change.positions.post()
    }

    func save(_ video: Video, position: Double, duration: Double, watched: Bool) {
        positions.put(PositionRecord(
            file: video.id.description, title: Titles.shared.name(of: video), folder: video.folderName, position: position, duration: duration,
            watched: watched, changed: nowInMilliseconds, device: ThisDevice.name
        ))
        savePositions()
    }

    /// Marks videos in this order, so that the last one is the newest. The TV hears about it at once when it is connected.
    func mark(_ videos: [Video], watched: Bool) {
        let start = nowInMilliseconds - Double(videos.count)
        for (index, video) in videos.enumerated() {
            let old = positions[video.id]
            positions.put(PositionRecord(
                file: video.id.description, title: Titles.shared.name(of: video), folder: video.folderName, position: 0, duration: old?.duration ?? 0,
                watched: watched, marked: watched ? true : nil, changed: max(start + Double(index + 1), (old?.changed ?? 0) + 1), device: ThisDevice.name
            ))
        }
        savePositions()
        TV.shared.sendPositions()
    }

    /// Forgets where every started file of this title was left, so that an older one does not take its place.
    func removeFromContinueWatching(_ item: ShelfItem) {
        let catalogue = Titles.shared.catalogue
        switch item {
        case .video(let video, _):
            if let show = catalogue.showPlace(of: video.id)?.show ?? sources[video.id.description]?.showPlace?.show { hide(show) }
            let all = catalogue.card(for: video.id).map { !$0.isCollection ? $0.entries.map(\.video) : [video] } ?? [video]
            mark(all.filter { video in positions[video.id].map { !$0.watched && ($0.position > 0 || $0.next == true) } ?? false }, watched: false)
        case .missing(let next):
            hide(next.show)
        }
    }

    private func hide(_ show: Int) {
        var new = upNext
        new.hide(show)
        if merge(new) { TV.shared.sendUpNext() }
    }

    /// Takes in what the TV or a file knows. Returns whether any of it was new.
    @discardableResult
    func merge(_ list: UpNextList) -> Bool {
        guard upNext.merge(list) else { return false }
        let (new, file) = (upNext, upNextFile)
        saver.async { file.save(new) }
        Change.positions.post()
        return true
    }

    @discardableResult
    func merge(_ records: [PositionRecord]) -> Bool {
        let changed = records.filter { positions.put($0) }
        if !changed.isEmpty { savePositions() }
        return !changed.isEmpty
    }

    /// Remembers a track chosen by hand for the other videos in the folder.
    func remember(in folder: String, _ change: (inout FolderTracks) -> Void) {
        change(&tracks[folder, default: FolderTracks()])
        saveTracks()
    }

    private func saveTracks() {
        let (new, file) = (tracks, tracksFile)
        saver.async { file.save(new) }
    }

    // MARK: The local library

    @discardableResult
    func merge(local entries: [LocalEntry]) -> Bool {
        let changed = entries.filter { local.put($0) }
        if !changed.isEmpty { localChanged() }
        return !changed.isEmpty
    }

    func set(_ title: TitleSummary, isIn: Bool) {
        guard let entry = local.set(title, isIn: isIn, now: nowInMilliseconds) else { return }
        localChanged()
        TV.shared.sendLocal([entry])
    }

    private func localChanged() {
        let (new, file) = (local, localFile)
        saver.async { file.save(new) }
        Titles.shared.localChanged()
    }

    // MARK: From a file

    /// Adds what was watched. The newest record of each video wins, as between devices.
    func restore(_ records: [PositionRecord], _ next: UpNextList?, _ given: [String: FolderTracks], _ sources: [String: Source]) {
        self.sources.merge(sources) { here, _ in here }
        Keychain.set(try? JSONEncoder().encode(self.sources), for: "sources")
        let now = nowInMilliseconds
        // A time that is still to come would win from everything that is watched until then.
        let known = records.map { record -> PositionRecord in
            var record = record
            record.changed = min(record.changed, now)
            return record
        }
        if merge(known) { TV.shared.sendAllPositions() }
        if var next {
            next.read = min(next.read, now)
            if merge(next) { TV.shared.sendUpNext() }
        }
        tracks.merge(given) { here, _ in here }
        saveTracks()
        Change.positions.post()
    }

    func restore(local entries: [LocalEntry]) {
        let changed = local.restore(entries, now: nowInMilliseconds)
        guard !changed.isEmpty else { return }
        localChanged()
        TV.shared.sendLocal(changed)
    }

    private func log(_ text: String) { EventLog.shared.add(text) }
}
