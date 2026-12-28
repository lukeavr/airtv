import Foundation

/// Asks TheIntroDB where the intro, recap and credits of a video are. Only the title's number, the episode and the length are sent.
@MainActor
final class SkipTimes {
    static let shared = SkipTimes()

    private var known: [String: [SkipPart]] = [:]

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private init() {}

    /// Empty when nobody has added times yet. A video plays just as well without them.
    func parts(of video: Video, duration: Double) async -> [SkipPart] {
        guard duration > 0, let item = item(for: video) else { return [] }
        let key = "\(item.key) \(Int(duration))"
        if let parts = known[key] { return parts }
        let (path, items) = SkipPart.path(for: item, duration: duration)
        let address = URL(string: "https://api.theintrodb.org")!.appending(path: path)
            .appending(queryItems: items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
        guard let (data, response) = try? await Self.session.data(from: address), let status = (response as? HTTPURLResponse)?.statusCode else {
            EventLog.shared.add("Skip times: no answer")
            return []
        }
        guard status == 200 || status == 404 else {
            EventLog.shared.add("Skip times: refused, \(status)")
            return []
        }
        let parts = status == 200 ? SkipPart.read(data, duration: duration) : []
        known[key] = parts
        EventLog.shared.add("Skip times: \(parts.isEmpty ? "none" : parts.map(\.kind.rawValue).joined(separator: ", "))")
        return parts
    }

    /// The movie or episode in a video: from the library, or from the addon it was added from when it is not in the library.
    private func item(for video: Video) -> TraktItem? {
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
