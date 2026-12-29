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

    struct KnownRelease: Codable, Equatable, Sendable {
        /// Nil when Trakt does not know it.
        var time: Double?
        var read: Double
    }

    struct Left: Codable, Equatable, Sendable {
        var share: Double
        var time: Double
    }

    /// The newest play of each movie and episode.
    var plays: [String: Double] = [:]
    var paused: [String: Paused] = [:]
    /// The record of each item that Trakt has been told about, by its time. A play removed on Trakt's site is not added again.
    var told: [String: Double] = [:]
    /// Places that showing what plays has left on Trakt from this device. AirTV's own record says whether they count.
    var left: [String: Left]?
    /// Trakt's own times of the last change, to see whether anything is new.
    var playsChanged: String?
    var pausedChanged: String?
    /// When a show was last hidden or dropped on Trakt.
    var showsChanged: String?
    /// The changes that Up Next was last read for.
    var upNextFor: String?
    /// What Trakt said about episodes that may not be out yet, by their key.
    var releases: [String: KnownRelease]?
    /// When every play was last read. In between, only new ones are.
    var allRead: Date?

    /// Changes whenever Up Next can have changed. The number is of AirTV's own rules, so that an update reads it again.
    var changes: String { "3 \(playsChanged ?? "") \(showsChanged ?? "")" }

    mutating func told(_ step: TraktLive.Step, at time: Date) {
        guard case .pause(let look) = step else { return }
        left = (left ?? [:]).merging([look.item.key: .init(share: look.share, time: time.timeIntervalSince1970 * 1000)]) { $1 }
    }

    /// The place on Trakt comes from watching here a moment before. Trakt's clock can differ a little.
    fileprivate func isOwn(_ key: String) -> Bool {
        guard let paused = paused[key], let left = left?[key] else { return false }
        return abs(paused.share - left.share) < 0.01 && abs(paused.time - left.time) < 120_000
    }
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
    /// Something was left for the device that it was watched on.
    var isWaiting = false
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
    /// How long another device has to tell Trakt what was watched on it. After that, this one does.
    static let othersFirst = 10 * 60 * 1000.0
    private static let shortest = 60.0
    /// A play that Trakt already has this close to a mark is the same play. The TV tells Trakt itself for a mark made on it,
    /// and the two clocks can differ a little; the TV uses the same five minutes to recognise a play the iPad added first.
    private static let sameMark = 5 * 60 * 1000.0

    /// `links` are the titles that play through an addon's own link, which are in no card.
    init(_ catalogue: Catalogue, links: [Video] = []) {
        self.catalogue = catalogue
        for video in links {
            guard let item = Self.item(for: video.id, in: catalogue) else { continue }
            items[video.id] = [item]
            files[item, default: []].append(video)
        }
        for card in catalogue.cards {
            for entry in card.entries {
                let all = Self.items(of: entry, on: card)
                items[entry.video.id] = all
                for item in all { files[item, default: []].append(entry.video) }
            }
        }
    }

    private static func items(of entry: TitleCard.Entry, on card: TitleCard) -> [TraktItem] {
        // Seasons of other years on a card of their own are not the show that was found.
        guard let title = card.summary?.id, card.id == title.description, !card.isCollection else { return [] }
        guard let season = entry.season else { return [TraktItem(title: title)] }
        return entry.episodes.map { TraktItem(title: title, place: .init(season: season, episode: $0)) }
    }

    /// The movie or episode in this file, when it is the only one and Trakt can know it.
    static func item(for file: FileID, in catalogue: Catalogue) -> TraktItem? {
        if let title = file.linkedTitle { return TraktItem(title: title, place: file.linkedPlace) }
        guard let card = catalogue.card(for: file), let entry = catalogue.entry(for: file) else { return nil }
        let all = items(of: entry, on: card)
        return all.count == 1 ? all[0] : nil
    }

    private func newest(_ item: TraktItem, _ positions: Positions) -> PositionRecord? {
        files[item]?.compactMap { positions[$0.id] }.max { $0.changed < $1.changed }
    }

    private func holdsOne(_ file: String) -> Bool { FileID(file).flatMap { items[$0] }?.count == 1 }

    // MARK: From Trakt

    /// Records that are newer on Trakt than here. `knowsNext` is whether Trakt's Up Next says which episodes come next.
    func fromTrakt(_ state: TraktState, _ positions: Positions, knowsNext: Bool = false) -> [PositionRecord] {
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
            if let paused = state.paused[item.key], !state.isOwn(item.key), all.count == 1, paused.time > since, paused.share < Positions.watchedShare {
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
        // Up Next also knows about rewatching, and never changes what has been watched.
        if knowsNext { return new }
        // Until Up Next has been read: the next episode in the library after the latest play of a show.
        for card in catalogue.cards {
            guard card.kind == .show, !card.isCollection, let title = card.summary?.id, card.id == title.description else { continue }
            let prefix = "\(title.description)/"
            var latest: (time: Double, place: TitleCard.Place)?
            for (key, time) in state.plays where key.hasPrefix(prefix) {
                let parts = key.dropFirst(prefix.count).split(separator: "/")
                guard parts.count == 2, let season = Int(parts[0]), let episode = Int(parts[1]) else { continue }
                if latest == nil || time > latest!.time { latest = (time, TitleCard.Place(season: season, episode: episode)) }
            }
            guard let latest else { continue }
            let order = { (place: TitleCard.Place) in (place.season == 0 ? Int.max : place.season, place.episode) }
            guard let next = card.places.first(where: { order($0) > order(latest.place) }) else { continue }
            let nextItem = TraktItem(title: title, place: next)
            if let paused = state.paused[nextItem.key], paused.time > latest.time { continue }
            guard let video = card.version(season: next.season, episode: next.episode, positions), items[video.id]?.count == 1 else { continue }
            let existing = card.record(season: next.season, episode: next.episode, positions)
            // A watched episode, or one left partway, already says where the show stands.
            if existing?.watched == true || (existing?.position ?? 0) > 0 { continue }
            new.append(PositionRecord(
                file: video.id.description, title: positions[video.id]?.title ?? catalogue.name(of: video), folder: video.folderName,
                position: 0, duration: positions[video.id]?.duration ?? 0, watched: false, next: true, changed: latest.time, device: "Trakt"
            ))
        }
        return new
    }

    // MARK: To Trakt

    /// What has been watched here and is not on Trakt. `playing` are the files being watched now, which can wait until they are closed.
    /// `tellsItself` says whether another device tells Trakt what is watched on it. That keeps two devices from adding the same play.
    func toTrakt(
        _ state: TraktState, _ positions: Positions, playing: Set<String> = [], now: Double = 0, tellsItself: (String) -> Bool = { _ in false }
    ) -> TraktNews {
        var news = TraktNews()
        for item in files.keys {
            guard let record = newest(item, positions), !playing.contains(record.file), record.next != true else { continue }
            // It ended, or a watched video was only looked at again.
            let isOver = record.watched && state.isOwn(item.key)
            guard record.changed > state.told[item.key] ?? 0 || isOver else { continue }
            // A play, or a mark by hand, waits for the device that made it to tell Trakt itself. That keeps the TV and
            // this device from both adding the same play; a mark made on this device is always told from here.
            if record.position > 0 || record.marked == true, now - record.changed < Self.othersFirst, tellsItself(record.device) {
                news.isWaiting = true
                continue
            }
            news.told[item.key] = record.changed
            let paused = state.paused[item.key]
            if record.watched {
                if record.changed > state.told[item.key] ?? 0 {
                    // A mark by hand is a play at the time it was marked, even when Trakt has an older play of it.
                    // A play that Trakt already has from about that time is the same play, whoever told it.
                    let marked = record.marked == true
                    let alreadyPlayed = marked && state.plays[item.key].map { $0 >= record.changed - Self.sameMark } == true
                    if !alreadyPlayed, marked || Self.isNewPlay(record, after: state.plays[item.key]) {
                        news.plays.append(.init(item: item, time: record.changed))
                    }
                }
            } else if record.position >= Self.shortest, record.share < Positions.watchedShare, holdsOne(record.file) {
                let isKnown = paused.map { $0.time >= record.changed || abs($0.share - record.share) < Self.sameShare } ?? false
                // Something watched to the end elsewhere since then is not in progress.
                if !isKnown, record.changed > state.plays[item.key] ?? 0 {
                    news.progress.append(.init(item: item, share: record.share, time: record.changed))
                }
                continue
            }
            if let paused, record.changed > paused.time || isOver { news.removed.append(item) }
        }
        news.plays.sort { ($0.time, $0.item.key) < ($1.time, $1.item.key) }
        news.progress = Array(news.progress.sorted { $0.time > $1.time }.prefix(Self.progressLimit))
        news.removed.sort { $0.key < $1.key }
        return news
    }

    /// Watching something again counts from half its length after the last play. The end of a video can be saved several times.
    /// A mark by hand is handled on its own in `toTrakt`.
    static func isNewPlay(_ record: PositionRecord, after last: Double?) -> Bool {
        guard let last else { return true }
        // A mark by hand or a watched video that was only looked at again has no position of its own.
        guard record.position > 0 else { return false }
        return record.changed > last + max(record.duration / 2, 300) * 1000
    }
}

/// Decides when Trakt has to hear what is playing now. Trakt follows the time by itself, so it needs to know only when a video starts,
/// pauses or skips.
struct TraktLive: Sendable {
    /// What plays at one moment.
    struct Look: Equatable, Sendable {
        var item: TraktItem
        /// Seconds.
        var position: Double
        var duration: Double

        var share: Double { duration > 0 ? min(1, max(0, position / duration)) : 0 }
    }

    enum Step: Equatable, Sendable {
        case start(Look)
        case pause(Look)
    }

    /// What Trakt shows, and when it was told.
    private(set) var shown: (look: Look, time: Date)?
    /// The last place seen of what Trakt shows.
    private var last: Look?
    private var isNew = false

    /// A larger difference from what Trakt expects is a skip, or a long wait for the network.
    private static let drift = 30.0

    /// Call this every few seconds, with nil when nothing plays. A change counts when it is still there the next time, so that a short
    /// pause, a row of skips or the move to the TV is not told.
    mutating func look(_ now: Look?, at time: Date) -> Step? {
        if let now, now.item == shown?.look.item { last = now }
        guard differs(now, time) else {
            isNew = false
            return nil
        }
        guard isNew else {
            isNew = true
            return nil
        }
        if let old = shown?.look, now?.item != old.item { return .pause(last ?? old) }
        return now.map { .start($0) }
    }

    /// Another device shows the video now, so nothing is said about its end here.
    mutating func handedOver() { (shown, last, isNew) = (nil, nil, false) }

    /// What to say when nothing plays any more.
    var ending: Step? { shown.map { .pause(last ?? $0.look) } }

    /// Trakt has been told, or cannot be told this.
    mutating func told(_ step: Step, at time: Date) {
        // After a pause, another video can follow at once.
        isNew = step.isPause
        switch step {
        case .start(let look): (shown, last) = ((look, time), look)
        case .pause: (shown, last) = (nil, nil)
        }
    }

    private func differs(_ now: Look?, _ time: Date) -> Bool {
        guard let shown, let now, now.item == shown.look.item else { return shown != nil || now != nil }
        return abs(now.position - shown.look.position - time.timeIntervalSince(shown.time)) > Self.drift
    }
}

extension TraktLive.Step {
    var isPause: Bool { if case .pause = self { true } else { false } }
}
