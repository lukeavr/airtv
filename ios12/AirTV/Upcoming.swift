import Foundation

/// What comes after a video, and which movie or episode it is.
enum Upcoming {
    struct Episode: Equatable {
        var title: TitleID
        var name: String
        var place: TitleCard.Place

        /// The library's own file of it, if it has one.
        var video: Video? {
            guard let card = Titles.shared.catalogue.card(title.description), !card.isCollection else { return nil }
            return card.version(season: place.season, episode: place.episode, Model.shared.positions)
        }
    }

    /// The movie or episode in a video: from the library, or from the addon that it came from. On the main thread.
    static func item(for video: Video) -> TraktItem? {
        let catalogue = Titles.shared.catalogue
        if let item = TraktMerge.item(for: video.id, in: catalogue) { return item }
        // A show split over several years still has its number when the card itself belongs to another ID.
        if let card = catalogue.card(for: video.id), !card.isCollection, let id = card.summary?.id, let entry = catalogue.entry(for: video.id) {
            if card.kind == .movie { return TraktItem(title: id) }
            if let season = entry.season, entry.episodes.count == 1 { return TraktItem(title: id, place: .init(season: season, episode: entry.episodes[0])) }
        }
        guard let source = Model.shared.source(of: video.id), let title = TitleID(source.id), title.kind == source.kind else { return nil }
        if source.kind == .movie { return TraktItem(title: title) }
        return source.place.map { TraktItem(title: title, place: $0) }
    }

    static func name(of item: TraktItem, _ video: Video) -> String {
        Titles.shared.catalogue.card(item.title.description)?.name ?? Model.shared.source(of: video.id)?.name ?? video.folderName
    }

    /// The next episode, if The Movie Database lists one that is out. Waits, so it runs in the background.
    static func find(after item: TraktItem, name: String) -> (status: SkipPart.NextEpisode, episode: Episode?) {
        guard let place = item.place else { return (.unknown, nil) }
        guard case .known(let next) = EpisodeLookup.nextResult(item.title, place, using: Titles.shared) else { return (.unknown, nil) }
        guard let next else { return (.no, nil) }
        let day = Titles.shared.episodeList(item.title, season: next.season)?.first { $0.number == next.episode }?.aired
        if let day, Release.upcoming(time: nil, day: day, now: nowInMilliseconds)?.isOut(nowInMilliseconds) == false { return (.no, nil) }
        return (.yes, Episode(title: item.title, name: name, place: next))
    }
}

/// Finds where the intro, recap and credits of a video are: in its own chapters, and at TheIntroDB, SkipDB and IntroDB.
/// Only the title's number, the episode and the length are sent. It waits, so it runs in the background.
enum SkipFinder {
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private static let lock = NSLock()
    private static var known: [String: [SkipPart]] = [:]
    /// After this, whatever has been found is used without the rest.
    private static let patience = 8.0

    static func parts(of item: TraktItem?, duration: Double, chapters: [VideoChapter]) -> [SkipPart] {
        guard duration > 0 else { return [] }
        let key = "\(item?.key ?? "") \(Int(duration)) \(chapters.map { "\($0.start) \($0.title)" })"
        lock.lock()
        let saved = known[key]
        lock.unlock()
        if let saved { return saved }

        var (found, isWhole): ([SkipPart.Source: [SkipPart]], Bool) = ([.chapters: SkipPart.read(chapters, duration: duration, isEpisode: item?.place != nil)], true)
        let group = DispatchGroup()
        func ask(_ source: SkipPart.Source, _ address: @escaping () -> URL?, _ read: @escaping (Data) -> [SkipPart]) {
            DispatchQueue.global(qos: .utility).async(group: group) {
                guard let address = address() else { return }
                let reply = try? session.answer(to: URLRequest(url: address))
                let status = (reply?.1 as? HTTPURLResponse)?.statusCode ?? 0
                lock.lock()
                defer { lock.unlock() }
                if status == 200, let data = reply?.0 { found[source] = read(data) } else if status != 404 {
                    isWhole = false
                    EventLog.shared.add("Skip times from \(source.rawValue): \(status == 0 ? "no answer" : "refused, \(status)")")
                }
            }
        }
        if let item {
            ask(.theIntroDB, {
                let (path, items) = SkipPart.path(for: item, duration: duration)
                return URL(string: "https://api.theintrodb.org")!.adding(path: path).adding(queryItems: items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
            }) { SkipPart.read($0, duration: duration) }
            ask(.skipDB, { Titles.shared.imdbID(item.title).flatMap { SkipPart.address(at: .skipDB, imdb: $0, place: item.place, duration: duration) } }) { SkipPart.readSkipDB($0, duration: duration) }
            ask(.introDB, { Titles.shared.imdbID(item.title).flatMap { SkipPart.address(at: .introDB, imdb: $0, place: item.place, duration: duration) } }) { SkipPart.readIntroDB($0, duration: duration) }
        }
        let isDone = group.wait(timeout: .now() + patience) == .success
        lock.lock()
        defer { lock.unlock() }
        let chosen = SkipPart.combine(SkipPart.Source.allCases.map { ($0, found[$0] ?? []) })
        // Only the names of the sources are written down.
        EventLog.shared.add("Skip times: \(chosen.isEmpty ? "none" : chosen.map { "\($0.part.kind.rawValue) (\($0.source.rawValue))" }.joined(separator: ", "))")
        let parts = chosen.map(\.part)
        if isDone, isWhole { known[key] = parts }
        return parts
    }
}
