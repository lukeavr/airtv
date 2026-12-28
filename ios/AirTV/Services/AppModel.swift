import Network
import SwiftUI

/// Everything the screens share: the key, the library, watch positions and settings.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var key = Keychain.text("torbox") ?? ""
    let settings = Settings()

    // MARK: Library

    private(set) var library = Library()
    /// Set once a list has been loaded or read from this device.
    private(set) var hasLibrary = false
    private(set) var isRefreshing = false
    private(set) var isOffline = false
    /// One line for each list that failed to load.
    private(set) var problems: [String] = []
    /// TorBox refused the saved key.
    var needsNewKey = false

    private var downloads: [FileID.Kind: [Download]] = [:]
    @ObservationIgnored private var searchIndex: SearchIndex?
    @ObservationIgnored private var building: Task<Void, Never>?
    private var refreshed: Date?
    private var refreshedFresh: Date?

    private static let refreshAfter: TimeInterval = 10 * 60
    private static let freshAfter: TimeInterval = 30

    // MARK: Watching

    private(set) var positions = SavedFile<Positions>("positions").load() ?? Positions()
    /// Trakt's Up Next, which decides the next episodes in Continue Watching.
    private(set) var upNext = SavedFile<UpNextList>("up-next").load() ?? UpNextList()
    private(set) var folderTracks = SavedFile<[String: FolderTracks]>("tracks").load() ?? [:]
    private var links: [FileID: (link: String, time: Date)] = [:]
    private static let linkLife: TimeInterval = (2 * 60 + 45) * 60

    // MARK: Network

    private let monitor = NWPathMonitor()
    private(set) var usesMobileData = false

    private init() {
        for kind in FileID.Kind.allCases {
            if let saved = Self.file(for: kind).load() {
                downloads[kind] = saved
                hasLibrary = true
            }
        }
        library = Library(allDownloads, showHidden: settings.showHidden)
        TitleStore.shared.libraryChanged(library)
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.usesMobileData = path.status == .satisfied && path.usesInterfaceType(.cellular)
            }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    private static func file(for kind: FileID.Kind) -> SavedFile<[Download]> { SavedFile("list-\(kind.rawValue)") }

    // MARK: The key

    /// Checks a key with TorBox, then keeps it.
    func useKey(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try await TorBox(key: key).check()
        Keychain.set(key, for: "torbox")
        self.key = key
        needsNewKey = false
        links = [:]
        await refresh(ifOlderThan: 0)
    }

    func removeKey() {
        Keychain.set(nil as String?, for: "torbox")
        key = ""
        links = [:]
    }

    func clearSavedData() {
        removeKey()
        for kind in FileID.Kind.allCases { Self.file(for: kind).delete() }
        downloads = [:]
        hasLibrary = false
        problems = []
        refreshed = nil
        building?.cancel()
        library = Library()
        searchIndex = nil
        positions = Positions()
        SavedFile<Positions>("positions").delete()
        upNext = UpNextList()
        SavedFile<UpNextList>("up-next").delete()
        folderTracks = [:]
        SavedFile<[String: FolderTracks]>("tracks").delete()
        LocalStore.shared.clear()
        TitleStore.shared.clear()
        StremioStore.shared.clear()
        SubtitleFinder.shared.clear()
        TraktStore.shared.clear()
        TVModel.shared.forgetAll()
        settings.reset()
        Appearance.shared.reset()
    }

    // MARK: Loading the library

    func refreshIfOld() async { await refresh(ifOlderThan: Self.refreshAfter) }

    /// Pulling down asks TorBox for a fresh copy, at most once every 30 seconds, and brings Trakt in step too.
    /// Trakt's exchange runs alongside the TorBox refresh, so the TorBox lists are refreshed even while Trakt is
    /// signed out, busy or slow. Both are awaited before this returns, and the paired TV is checked last so that
    /// the TV bar shows if it is playing. `TraktStore.syncNow` waits for a running sync and then runs a fresh one.
    func pullToRefresh() async {
        let fresh = refreshedFresh.map { Date.now.timeIntervalSince($0) > Self.freshAfter } ?? true
        if fresh { refreshedFresh = .now }
        let trakt = Task { await TraktStore.shared.syncNow() }
        await refresh(ifOlderThan: 0, fresh: fresh)
        await trakt.value
        await TVModel.shared.check()
    }

    private func refresh(ifOlderThan age: TimeInterval, fresh: Bool = false) async {
        guard !key.isEmpty, !isRefreshing else { return }
        if let refreshed, Date.now.timeIntervalSince(refreshed) < age { return }
        isRefreshing = true
        defer { isRefreshing = false }
        let begin = Date.now
        let torbox = TorBox(key: key)
        var failures: [(kind: FileID.Kind, error: TorBoxError)] = []
        var hasChanged = false
        await withTaskGroup(of: LoadedList.self) { group in
            for kind in FileID.Kind.allCases {
                group.addTask {
                    do { return LoadedList(kind: kind, result: .success(try await torbox.downloads(kind, fresh: fresh))) }
                    catch { return LoadedList(kind: kind, result: .failure(error)) }
                }
            }
            for await loaded in group {
                let kind = loaded.kind
                switch loaded.result {
                case .success(let list):
                    if downloads[kind] != list {
                        downloads[kind] = list
                        hasChanged = true
                        let file = Self.file(for: kind)
                        Task.detached { file.save(list) }
                        // The first time, each list appears as it arrives.
                        if library.items.isEmpty { await rebuild() }
                    }
                    let files = list.reduce(0) { $0 + $1.files.count }
                    log("List \(kind.rawValue): \(list.count) downloads, \(files) files, \(seconds(Date.now.timeIntervalSince(begin)))")
                case .failure(let error):
                    guard let error = error as? TorBoxError else { continue }
                    failures.append((kind, error))
                    log("List \(kind.rawValue): failed, \(error.code)")
                }
            }
        }
        if hasChanged { await rebuild() }
        if failures.count < FileID.Kind.allCases.count { hasLibrary = true }
        isOffline = failures.contains { $0.error == .offline }
        needsNewKey = failures.contains { $0.error == .key }
        problems = failures.filter { $0.error != .offline && $0.error != .key }
            .sorted { $0.kind.rawValue < $1.kind.rawValue }
            .map { "\($0.kind.title) could not be loaded. \($0.error.localizedDescription)" }
        if failures.isEmpty {
            refreshed = .now
            positions.prune(existing: Set(library.videos.keys.map(\.description)), now: Self.now)
        }
    }

    private var allDownloads: [Download] { FileID.Kind.allCases.flatMap { downloads[$0] ?? [] } }

    /// Arranges the library again, away from the main thread so that the screen stays smooth.
    func rebuild() async {
        building?.cancel()
        let (all, showHidden) = (allDownloads, settings.showHidden)
        let task = Task {
            let made = await Task.detached {
                let library = Library(all, showHidden: showHidden)
                return (library: library, index: SearchIndex(library))
            }.value
            guard !Task.isCancelled else { return }
            (library, searchIndex) = (made.library, made.index)
            TitleStore.shared.libraryChanged(library)
        }
        building = task
        await task.value
    }

    /// Runs away from the main thread, so that typing never waits for it.
    func search(_ text: String) async -> [LibraryItem] {
        let (index, library) = (searchIndex, library)
        return await Task.detached { (index ?? SearchIndex(library)).search(text) }.value
    }

    // MARK: Adding a torrent from an addon

    /// Puts a torrent that has just been added to TorBox into the library, so that it can be played, handed to the TV, and found again.
    func addTorrent(_ download: Download) async {
        var list = downloads[.torrent] ?? []
        if let index = list.firstIndex(where: { $0.id == download.id }) { list[index] = download } else { list.append(download) }
        downloads[.torrent] = list
        let file = Self.file(for: .torrent)
        Task.detached { file.save(list) }
        hasLibrary = true
        await rebuild()
    }

    #if os(tvOS)
    // MARK: From a paired iPad or iPhone

    /// The key was checked there.
    func take(key text: String) async {
        guard text != key else { return }
        Keychain.set(text, for: "torbox")
        key = text
        needsNewKey = false
        links = [:]
        await refresh(ifOlderThan: 0)
    }
    #endif

    /// A link that another device handed over with its video.
    func take(link: String, for id: FileID) { links[id] = (link, .now) }

    /// Something was added to TorBox a moment ago.
    func refreshNow() async { await refresh(ifOlderThan: 20, fresh: true) }

    // MARK: Links

    /// A link to a file. Links are kept in memory only, for less than the 3 hours that TorBox allows.
    func link(to id: FileID, renew: Bool = false) async throws -> String {
        if !renew, let saved = links[id], Date.now.timeIntervalSince(saved.time) < Self.linkLife { return saved.link }
        let link = try await TorBox(key: key).link(to: id)
        links[id] = (link, .now)
        return link
    }

    // MARK: Positions

    var continueWatching: [ShelfItem] {
        TitleStore.shared.catalogue.shelf(positions, upNext, videos: library.videos) { StremioStore.shared.source(of: $0)?.showPlace }
    }

    var startedShows: [Int: [ShowPlay]] {
        TitleStore.shared.catalogue.startedShows(positions) { StremioStore.shared.source(of: $0)?.showPlace }
    }

    func isContinuing(_ video: Video) -> Bool { continueWatching.contains { $0.video == video } }

    func save(_ video: Video, position: Double, duration: Double, watched: Bool) {
        positions.put(PositionRecord(
            file: video.id.description, title: TitleStore.shared.name(of: video), folder: video.folderName, position: position, duration: duration,
            watched: watched, changed: Self.now, device: ThisDevice.name
        ))
        SavedFile<Positions>("positions").save(positions)
        #if os(tvOS)
        TVModel.shared.sendPositions()
        #endif
    }

    func mark(_ video: Video, watched: Bool) { mark([video], watched: watched) }

    /// Marks videos in this order, so that the last one is the newest. The TV hears about it at once when it is connected.
    func mark(_ videos: [Video], watched: Bool) {
        let start = Self.now - Double(videos.count)
        for (index, video) in videos.enumerated() {
            let old = positions[video.id]
            positions.put(PositionRecord(
                file: video.id.description, title: TitleStore.shared.name(of: video), folder: video.folderName, position: 0, duration: old?.duration ?? 0,
                watched: watched, marked: watched ? true : nil, changed: max(start + Double(index + 1), (old?.changed ?? 0) + 1), device: ThisDevice.name
            ))
        }
        SavedFile<Positions>("positions").save(positions)
        TVModel.shared.sendPositions()
        TraktStore.shared.sync(after: 3)
    }

    /// Forgets where every started file of this title was left, so that an older one does not take its place.
    /// A next episode that has been watched before keeps its mark.
    func removeFromContinueWatching(_ video: Video) {
        if let show = TitleStore.shared.catalogue.showPlace(of: video.id)?.show ?? StremioStore.shared.source(of: video.id)?.showPlace?.show { hideNext(show) }
        let card = TitleStore.shared.catalogue.card(for: video.id)
        let all = card.map { !$0.isCollection ? $0.entries.map(\.video) : [video] } ?? [video]
        mark(all.filter { video in positions[video.id].map { !$0.watched && ($0.position > 0 || $0.next == true) } ?? false }, watched: false)
    }

    /// The same for a next episode that is not in the library.
    func removeFromContinueWatching(_ next: UpNextEpisode) {
        hideNext(next.show)
        let all = TitleStore.shared.catalogue.cards.filter { !$0.isCollection && $0.summary?.id == next.title }.flatMap(\.entries).map(\.video)
        let started = all.filter { video in positions[video.id].map { !$0.watched && $0.position > 0 } ?? false }
        if !started.isEmpty { mark(started, watched: false) }
    }

    /// Leaves a show out of Continue Watching until another episode of it is played. Nothing changes on Trakt.
    func hideNext(_ show: Int) {
        var new = upNext
        new.hide(show)
        if merge(new) { TVModel.shared.sendUpNext() }
    }

    /// Takes in Trakt's Up Next, or the list that the TV has. Returns whether any of it was new.
    @discardableResult
    func merge(_ list: UpNextList) -> Bool {
        guard upNext.merge(list) else { return false }
        SavedFile<UpNextList>("up-next").save(upNext)
        return true
    }

    /// The account on this device has changed. The TV forgets the list too.
    func forgetUpNext() {
        guard upNext != UpNextList() else { return }
        merge(UpNextList(read: Self.now))
        TVModel.shared.sendUpNext()
    }

    /// Takes in what the TV, another device or Trakt knows. Returns whether any of it was new.
    @discardableResult
    func merge(_ records: [PositionRecord]) -> Bool {
        let changed = records.filter { positions.put($0) }
        if !changed.isEmpty { SavedFile<Positions>("positions").save(positions) }
        return !changed.isEmpty
    }

    /// Remembers a track chosen by hand for the other videos in the folder.
    func remember(in folder: String, _ change: (inout FolderTracks) -> Void) {
        change(&folderTracks[folder, default: FolderTracks()])
        SavedFile<[String: FolderTracks]>("tracks").save(folderTracks)
    }

    private static var now: Double { (Date.now.timeIntervalSince1970 * 1000).rounded() }
    private func log(_ text: String) { EventLog.shared.add(text) }
}

/// One of TorBox's lists. This must stay a struct: when the kind was passed beside the result in a pair,
/// Swift 6.3's optimiser gave every list the first kind.
private struct LoadedList: Sendable {
    var kind: FileID.Kind
    var result: Result<[Download], Error>
}

/// Choices kept between launches.
@MainActor
@Observable
final class Settings {
    enum MobileData: String, CaseIterable, Identifiable {
        case ask, allow, never
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    var audioLanguage: String { didSet { store.set(audioLanguage, forKey: "audioLanguage") } }
    /// Empty when subtitles are off.
    var subtitleLanguage: String { didSet { store.set(subtitleLanguage, forKey: "subtitleLanguage") } }
    var mobileData: MobileData { didSet { store.set(mobileData.rawValue, forKey: "mobileData") } }
    var showHidden: Bool { didSet { store.set(showHidden, forKey: "showHidden") } }
    /// The exact name of the shortcut that wakes the TV, for the backup method.
    var wakeShortcut: String { didSet { store.set(wakeShortcut, forKey: "wakeShortcut") } }
    /// This person's other iPhones and iPads can control what plays here, and the other way round.
    var sharesPlayback: Bool { didSet { store.set(sharesPlayback, forKey: "sharesPlayback") } }
    /// YouTube and Twitch are only shown after they are switched on.
    var youTube: Bool {
        didSet {
            guard youTube != oldValue else { return }
            store.set(youTube, forKey: "youTube")
            youTubeChanged = (Date.now.timeIntervalSince1970 * 1000).rounded()
        }
    }
    /// When YouTube was last switched on or off, in milliseconds since 1970, or 0.
    private(set) var youTubeChanged: Double { didSet { store.set(youTubeChanged, forKey: "youTubeChanged") } }
    var twitch: Bool { didSet { store.set(twitch, forKey: "twitch") } }
    var sort: SortOrder { didSet { store.set(sort.rawValue, forKey: "sort") } }

    private let store = UserDefaults.standard

    init() {
        audioLanguage = store.string(forKey: "audioLanguage") ?? "en"
        subtitleLanguage = store.string(forKey: "subtitleLanguage") ?? ""
        mobileData = MobileData(rawValue: store.string(forKey: "mobileData") ?? "") ?? .ask
        showHidden = store.bool(forKey: "showHidden")
        wakeShortcut = store.string(forKey: "wakeShortcut") ?? ""
        sharesPlayback = store.object(forKey: "sharesPlayback") as? Bool ?? true
        youTube = store.bool(forKey: "youTube")
        youTubeChanged = store.double(forKey: "youTubeChanged")
        twitch = store.bool(forKey: "twitch")
        sort = SortOrder(rawValue: store.string(forKey: "sort") ?? "") ?? .name
    }

    func reset() {
        (audioLanguage, subtitleLanguage, mobileData, showHidden, sort, wakeShortcut) = ("en", "", .ask, false, .name, "")
        sharesPlayback = true
        (youTube, twitch) = (false, false)
        youTubeChanged = 0
    }

    /// What the bottom bar and More have.
    var places: BarPlaces { BarPlaces(youTube: youTube, twitch: twitch) }
}
