import Foundation

/// A movie or an episode as Trakt knows it, by its number in The Movie Database. Written as `movie:603` or `show:1399/1/2`.
struct TraktItem: Hashable, Sendable {
    var title: TitleID
    var place: TitleCard.Place?

    var key: String { place.map { "\(title)/\($0.season)/\($0.episode)" } ?? title.description }
}

/// What this device knows about the Trakt account. Kept between launches. Times are in milliseconds since 1970, as in watch positions.
struct TraktState: Codable, Equatable, Sendable {
    struct Paused: Codable, Equatable, Sendable {
        /// Trakt's number for this place, needed to remove it.
        var id: Int
        /// From 0 to 1.
        var share: Double
        /// Seconds, as Trakt knows it. Files differ a little.
        var length: Double
        var time: Double
    }

    /// The newest play of each movie and episode.
    var plays: [String: Double] = [:]
    var paused: [String: Paused] = [:]
    /// The record of each item that Trakt has been told about, by its time. A play removed on Trakt's site is not added again.
    var told: [String: Double] = [:]
    /// Trakt's own times of the last change, to see whether anything is new.
    var playsChanged: String?
    var pausedChanged: String?
    /// When every play was last read. In between, only new ones are.
    var allRead: Date?
}

/// What Trakt has to be told.
struct TraktNews: Equatable, Sendable {
    struct Play: Equatable, Sendable {
        var item: TraktItem
        var time: Double
    }

    struct Progress: Equatable, Sendable {
        var item: TraktItem
        /// From 0 to 1.
        var share: Double
        var time: Double
    }

    var plays: [Play] = []
    var progress: [Progress] = []
    /// Places on Trakt that are no longer true.
    var removed: [TraktItem] = []
    /// Everything looked at, to be remembered once Trakt has been told.
    var told: [String: Double] = [:]

    var isEmpty: Bool { plays.isEmpty && progress.isEmpty && removed.isEmpty }
}

/// Brings AirTV's watch positions and Trakt's history together. For each movie and episode, the newest action wins.
///
/// AirTV decides by itself what is being watched again. Trakt keeps every play, but shows new progress for a finished show only to
/// paying members.
struct TraktMerge: Sendable {
    private var files: [TraktItem: [Video]] = [:]
    /// One file can hold several episodes.
    private var items: [FileID: [TraktItem]] = [:]
    private let catalogue: Catalogue

    /// Trakt is told at most this many places at once, the newest first.
    private static let progressLimit = 20
    /// Shares closer than this are the same place.
    private static let sameShare = 0.01
    private static let shortest = 60.0

    init(_ catalogue: Catalogue) {
        self.catalogue = catalogue
        for card in catalogue.cards {
            // Seasons of other years on a card of their own are not the show that was found.
            guard let title = card.summary?.id, card.id == title.description, !card.isCollection else { continue }
            for entry in card.entries {
                var all = [TraktItem(title: title)]
                if let season = entry.season { all = entry.episodes.map { TraktItem(title: title, place: .init(season: season, episode: $0)) } }
                items[entry.video.id] = all
                for item in all { files[item, default: []].append(entry.video) }
            }
        }
    }

    private func newest(_ item: TraktItem, _ positions: Positions) -> PositionRecord? {
        files[item]?.compactMap { positions[$0.id] }.max { $0.changed < $1.changed }
    }

    private func holdsOne(_ file: String) -> Bool { FileID(file).flatMap { items[$0] }?.count == 1 }

    // MARK: From Trakt

    /// Records that are newer on Trakt than here.
    func fromTrakt(_ state: TraktState, _ positions: Positions) -> [PositionRecord] {
        var (done, new): (Set<FileID>, [PositionRecord]) = ([], [])
        for (item, videos) in files where state.plays[item.key] != nil || state.paused[item.key] != nil {
            let old = newest(item, positions)
            // The file watched last, or the largest.
            guard let video = videos.first(where: { $0.id.description == old?.file }) ?? videos.max(by: { ($0.size, $0.id.description) < ($1.size, $1.id.description) }),
                  let all = items[video.id], done.insert(video.id).inserted else { continue }
            let plays = all.compactMap { state.plays[$0.key] }
            // A file with two episodes has been watched when both have.
            let watched = plays.count == all.count ? plays.min() : nil
            let since = max(old?.changed ?? 0, watched ?? 0)
            var record = PositionRecord(
                file: video.id.description, title: old?.title ?? catalogue.name(of: video), folder: video.folderName,
                position: 0, duration: old?.duration ?? 0, watched: true, changed: 0, device: "Trakt"
            )
            if let paused = state.paused[item.key], all.count == 1, paused.time > since, paused.share < Positions.watchedShare {
                if let old, !old.watched, abs(old.share - paused.share) < Self.sameShare { continue }
                if record.duration <= 0 { record.duration = paused.length }
                record.position = paused.share * record.duration
                guard record.position >= Self.shortest else { continue }
                (record.watched, record.changed) = (false, paused.time)
                new.append(record)
            } else if let watched, watched > old?.changed ?? 0 {
                record.changed = watched
                new.append(record)
            }
        }
        return new
    }

    // MARK: To Trakt

    /// What has been watched here and is not on Trakt. `playing` are the files being watched now, which can wait until they are closed.
    func toTrakt(_ state: TraktState, _ positions: Positions, playing: Set<String> = []) -> TraktNews {
        var news = TraktNews()
        for item in files.keys {
            guard let record = newest(item, positions), record.changed > state.told[item.key] ?? 0, !playing.contains(record.file) else { continue }
            news.told[item.key] = record.changed
            let paused = state.paused[item.key]
            if record.watched {
                if Self.isNewPlay(record, after: state.plays[item.key]) { news.plays.append(.init(item: item, time: record.changed)) }
            } else if record.position >= Self.shortest, record.share < Positions.watchedShare, holdsOne(record.file) {
                let isKnown = paused.map { $0.time >= record.changed || abs($0.share - record.share) < Self.sameShare } ?? false
                // Something watched to the end elsewhere since then is not in progress.
                if !isKnown, record.changed > state.plays[item.key] ?? 0 {
                    news.progress.append(.init(item: item, share: record.share, time: record.changed))
                }
                continue
            }
            if let paused, record.changed > paused.time { news.removed.append(item) }
        }
        news.plays.sort { ($0.time, $0.item.key) < ($1.time, $1.item.key) }
        news.progress = Array(news.progress.sorted { $0.time > $1.time }.prefix(Self.progressLimit))
        news.removed.sort { $0.key < $1.key }
        return news
    }

    /// Watching something again counts from half its length after the last play. The end of a video can be saved several times.
    static func isNewPlay(_ record: PositionRecord, after last: Double?) -> Bool {
        guard let last else { return true }
        // A mark by hand says only that it has been watched at some time.
        guard record.position > 0 else { return false }
        return record.changed > last + max(record.duration / 2, 300) * 1000
    }
}
