import Foundation

/// Finds where the intro, recap and credits of a video are: in its own chapters, and at TheIntroDB, SkipDB and IntroDB.
/// Only the title's number, the episode and the length are sent.
@MainActor
final class SkipTimes {
    static let shared = SkipTimes()

    private var known: [String: [SkipPart]] = [:]
    private var chapters: [FileID: [VideoChapter]] = [:]

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private init() {}

    /// Empty when nothing is known yet. A video plays just as well without them.
    /// The chapters are known only while the video plays here, so they are remembered for the remote.
    func parts(of video: Video, duration: Double, chapters: [VideoChapter]? = nil) async -> [SkipPart] {
        guard duration > 0 else { return [] }
        if let chapters { self.chapters[video.id] = chapters }
        let chapters = self.chapters[video.id] ?? []
        let item = item(for: video)
        let key = "\(video.id) \(item?.key ?? "") \(Int(duration)) \(chapters.count)"
        if let parts = known[key] { return parts }

        let search = Search()
        let work = Task { await self.ask(item, duration: duration, search) }
        // After this, whatever has been found is used without the rest.
        let patience = Task {
            try? await Task.sleep(for: .seconds(6))
            search.isLate = true
        }
        let inFile = SkipPart.read(chapters, duration: duration, isEpisode: item?.place != nil)
        while !search.isDone, !search.isLate || (inFile.isEmpty && search.found.values.allSatisfy(\.isEmpty)) {
            guard (try? await Task.sleep(for: .seconds(0.1))) != nil else { break }
        }
        patience.cancel()
        guard !Task.isCancelled else {
            work.cancel()
            return []
        }

        let chosen = SkipPart.combine(SkipPart.Source.allCases.map { ($0, $0 == .chapters ? inFile : search.found[$0] ?? []) })
        let parts = chosen.map(\.part)
        // Only the names of the sources are written down.
        EventLog.shared.add("Skip times: \(chosen.isEmpty ? "none" : chosen.map { "\($0.part.kind.rawValue) (\($0.source.rawValue))" }.joined(separator: ", "))")
        if search.isDone, !search.hasFailed { known[key] = parts }
        return parts
    }

    /// What the databases have answered so far.
    @MainActor
    private final class Search {
        var found: [SkipPart.Source: [SkipPart]] = [:]
        var hasFailed = false
        var isDone = false
        var isLate = false
    }

    private func ask(_ item: TraktItem?, duration: Double, _ search: Search) async {
        defer { search.isDone = true }
        guard let item else { return }
        let first = Task {
            let (path, items) = SkipPart.path(for: item, duration: duration)
            let address = URL(string: "https://api.theintrodb.org")!.appending(path: path)
                .appending(queryItems: items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
            await self.ask(.theIntroDB, address, search) { SkipPart.read($0, duration: duration) }
        }
        if let imdb = await StremioStore.shared.imdbID(item.title) {
            let second = Task {
                let address = SkipPart.address(at: .skipDB, imdb: imdb, place: item.place, duration: duration)
                await self.ask(.skipDB, address, search) { SkipPart.readSkipDB($0, duration: duration) }
            }
            let address = SkipPart.address(at: .introDB, imdb: imdb, place: item.place, duration: duration)
            await ask(.introDB, address, search) { SkipPart.readIntroDB($0, duration: duration) }
            await second.value
        } else {
            // Two databases could not be asked, so this is looked up again the next time.
            search.hasFailed = true
        }
        await first.value
    }

    private func ask(_ source: SkipPart.Source, _ address: URL?, _ search: Search, read: (Data) -> [SkipPart]) async {
        guard let address else { return }
        let reply = try? await Self.session.data(from: address)
        let status = (reply?.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard let data = reply?.0, status == 200 || status == 404 else {
            search.hasFailed = true
            EventLog.shared.add("Skip times from \(source.rawValue): \(status == 0 ? "no answer" : "refused, \(status)")")
            return
        }
        search.found[source] = status == 200 ? read(data) : []
    }

    /// The movie or episode in a video: from the library, or from the addon it was added from when it is not in the library.
    func item(for video: Video) -> TraktItem? {
        if let item = TraktMerge.item(for: video.id, in: TitleStore.shared.catalogue) { return item }
        // A show split over several years, or a movie, still has its number when the card itself belongs to another ID.
        let titles = TitleStore.shared
        if let card = titles.catalogue.card(for: video.id), !card.isCollection, let id = card.summary?.id,
           let entry = titles.catalogue.entry(for: video.id) {
            if card.kind == .show {
                if let season = entry.season, entry.episodes.count == 1, let episode = entry.episodes.first {
                    return TraktItem(title: id, place: TitleCard.Place(season: season, episode: episode))
                }
            } else if card.kind == .movie {
                return TraktItem(title: id)
            }
        }
        guard let source = StremioStore.shared.source(of: video.id), let title = TitleID(source.id), title.kind == source.kind else { return nil }
        guard source.kind == .show else { return TraktItem(title: title) }
        guard let season = source.season, let episode = source.episode else { return nil }
        return TraktItem(title: title, place: TitleCard.Place(season: season, episode: episode))
    }
}
