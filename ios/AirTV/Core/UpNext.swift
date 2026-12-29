import Foundation

/// When an episode that is not out yet comes out. The TV has the same rules in titles.ts.
struct Release: Codable, Equatable, Hashable, Sendable {
    /// Milliseconds since 1970, from Trakt.
    var time: Double?
    /// The day, such as 2027-01-05, when only The Movie Database knows it.
    var day: String?

    /// A moment that has just passed still counts, because Trakt takes a while to list the episode as next.
    private static let lateBy = 24 * 60 * 60 * 1000.0

    /// Nil for an episode that has been out for a while. `time` is what Trakt says, and `day` what The Movie Database says.
    static func upcoming(time: Double?, day: String?, now: Double, zone: TimeZone = .current) -> Release? {
        if let time { return time > now - lateBy ? Release(time: time) : nil }
        if let day { return day >= text(now, "-", zone) ? Release(day: day) : nil }
        return Release()
    }

    func isOut(_ now: Double, zone: TimeZone = .current) -> Bool {
        if let time { return time <= now }
        return day.map { $0 <= Self.text(now, "-", zone) } ?? false
    }

    /// Such as "Releasing on 2027/01/05 at 21:00", in this device's time zone.
    func text(zone: TimeZone = .current) -> String {
        if let time {
            let parts = Self.parts(time, zone)
            return "Releasing on \(Self.text(time, "/", zone)) at \(Self.two(parts.hour!)):\(Self.two(parts.minute!))"
        }
        return day.map { "Releasing on \($0.replacingOccurrences(of: "-", with: "/"))" } ?? "Release date not known"
    }

    private static func parts(_ time: Double, _ zone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: time / 1000))
    }

    private static func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }

    private static func text(_ time: Double, _ mark: String, _ zone: TimeZone) -> String {
        let parts = parts(time, zone)
        return ["\(parts.year!)", two(parts.month!), two(parts.day!)].joined(separator: mark)
    }
}

/// The next episode of a show that Trakt lists in Up Next, which is also what its own Continue Watching shelf uses.
struct UpNextEpisode: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The show's number in The Movie Database.
    var show: Int
    var name: String
    var season: Int
    var episode: Int
    /// When an episode of the show was last watched, in milliseconds since 1970.
    var time: Double
    /// The path of a wide picture, for a show that is not in the library.
    var backdrop: String?
    /// What Trakt has as next, when the play that was made last says otherwise.
    var listed: TitleCard.Place?
    /// Trakt does not list the show. AirTV added it, because an earlier episode was played last.
    var added: Bool?
    /// For an episode that was not out yet when the list was read.
    var release: Release?

    var id: Int { show }
    var title: TitleID { TitleID(.show, show) }
    var place: TitleCard.Place { .init(season: season, episode: episode) }

    /// Trakt counts on from the furthest episode. When an earlier one was played last, the show carries on after that one instead.
    /// `after` is the episode that follows it.
    func overridden(by play: ShowPlay, after: TitleCard.Place?) -> UpNextEpisode {
        guard let after, play.place.isBefore(place), after.isBefore(place) else { return self }
        var new = self
        (new.season, new.episode, new.listed, new.time) = (after.season, after.episode, place, max(time, play.time))
        return new
    }
}

/// The play of a show that was made last.
struct ShowPlay: Equatable, Sendable {
    var place: TitleCard.Place
    var time: Double
}

/// A show that was gone back to.
struct ShowReturn: Equatable, Sendable {
    var show: Int
    /// The last play.
    var play: ShowPlay
    /// The last episode that was played or started before.
    var furthest: TitleCard.Place

    /// The card for it. `after` is the episode that follows the last play. One beyond the furthest is left to Trakt, which knows whether
    /// it is out yet.
    func next(_ name: String, after: TitleCard.Place?) -> UpNextEpisode? {
        guard let after, !furthest.isBefore(after) else { return nil }
        return UpNextEpisode(show: show, name: name, season: after.season, episode: after.episode, time: play.time, added: true)
    }
}

extension TitleCard.Place {
    func isBefore(_ other: Self) -> Bool { (season, episode) < (other.season, other.episode) }
}

extension TraktState {
    /// The last play of each show in Trakt's history, by the show's number. Specials do not say where a show has got to.
    /// Of episodes marked at the same moment, the furthest counts.
    var lastPlays: [Int: ShowPlay] {
        var all: [Int: ShowPlay] = [:]
        for (key, time) in plays where key.hasPrefix("show:") {
            let numbers = key.dropFirst(5).split(separator: "/").compactMap { Int($0) }
            guard numbers.count == 3, numbers[1] > 0 else { continue }
            let new = ShowPlay(place: .init(season: numbers[1], episode: numbers[2]), time: time)
            if let old = all[numbers[0]], old.time > time || old.time == time && new.place.isBefore(old.place) { continue }
            all[numbers[0]] = new
        }
        return all
    }

    /// A finished show that was started again leaves the shelf when nothing of it was played for this long.
    private static let returnsFor = 90 * 24 * 60 * 60 * 1000.0

    /// Shows that Up Next lacks because the furthest episode was played last: what comes next may not be out yet. The newest come first.
    func caughtUp(besides listed: Set<Int>, dropped: [Int: Double]) -> [ShowReturn] {
        let furthest = furthestPlays
        return lastPlays.compactMap { show, play in
            guard !listed.contains(show), furthest[show] == play.place, play.time > dropped[show] ?? 0 else { return nil }
            return ShowReturn(show: show, play: play, furthest: play.place)
        }.sorted { ($0.play.time, $1.show) > ($1.play.time, $0.show) }
    }

    private var furthestPlays: [Int: TitleCard.Place] {
        var furthest: [Int: TitleCard.Place] = [:]
        for key in plays.keys where key.hasPrefix("show:") {
            let numbers = key.dropFirst(5).split(separator: "/").compactMap { Int($0) }
            guard numbers.count == 3, numbers[1] > 0 else { continue }
            let place = TitleCard.Place(season: numbers[1], episode: numbers[2])
            if furthest[numbers[0]]?.isBefore(place) ?? true { furthest[numbers[0]] = place }
        }
        return furthest
    }

    /// Shows that Up Next lacks, although their last play is of an earlier episode than one played or `started` before. The newest come first.
    /// `dropped` has when shows were hidden or dropped on Trakt. A later play brings them back.
    func returns(besides listed: Set<Int>, started: [Int: [ShowPlay]], dropped: [Int: Double], now: Double) -> [ShowReturn] {
        let furthest = furthestPlays
        var all: [ShowReturn] = []
        for (show, play) in lastPlays where !listed.contains(show) {
            // What was left partway has a card already, so it always gives way to a later play of an earlier episode.
            let left = (started[show] ?? []).filter { $0.time < play.time && play.place.isBefore($0.place) }.map(\.place)
            if left.isEmpty, now - play.time > Self.returnsFor || play.time <= dropped[show] ?? 0 { continue }
            let last = (left + [furthest[show] ?? play.place]).reduce(play.place) { $0.isBefore($1) ? $1 : $0 }
            if play.place.isBefore(last) { all.append(.init(show: show, play: play, furthest: last)) }
        }
        return all.sorted { ($0.play.time, $1.show) > ($1.play.time, $0.show) }
    }
}

/// Trakt's Up Next as it was last read. The TV keeps the same list, and the newest reading wins.
struct UpNextList: Codable, Equatable, Sendable {
    /// Nil until Trakt has answered once. AirTV then works out the next episodes itself.
    var episodes: [UpNextEpisode]?
    /// Milliseconds since 1970.
    var read = 0.0
    /// Shows removed from Continue Watching, with the time their entry had. A later play brings the show back.
    var hidden: [String: Double] = [:]

    /// The episodes to show, without the ones removed by hand. Nil when nothing is known.
    var shown: [UpNextEpisode]? { episodes?.filter { $0.time > hidden["\($0.show)"] ?? -1 } }

    mutating func hide(_ show: Int) {
        guard let entry = episodes?.first(where: { $0.show == show }) else { return }
        hidden["\(show)"] = max(entry.time, hidden["\(show)"] ?? 0)
    }

    /// Takes in a reading, or what another device knows. Returns whether anything changed.
    @discardableResult
    mutating func merge(_ other: UpNextList) -> Bool {
        let before = self
        if other.read > read { (episodes, read) = (other.episodes, other.read) }
        hidden.merge(other.hidden) { max($0, $1) }
        let shows = Set((episodes ?? []).map { "\($0.show)" })
        hidden = hidden.filter { shows.contains($0.key) }
        return self != before
    }
}

/// One card of Continue Watching.
enum ShelfItem: Equatable, Identifiable, Sendable {
    /// A video in the library: one that was started, or the next episode of a show.
    case video(Video, isNext: Bool)
    /// The next episode of a show, when the library does not have it.
    case missing(UpNextEpisode)

    var id: String {
        switch self {
        case .video(let video, _): video.id.description
        case .missing(let episode): "next:\(episode.show)"
        }
    }

    var video: Video? { if case .video(let video, _) = self { video } else { nil } }
}

/// The episodes that a file holds.
struct ShowPlace: Equatable, Sendable {
    var show: Int
    var season: Int
    var episodes: [Int]
}

extension Catalogue {
    func showPlace(of file: FileID) -> ShowPlace? {
        if let title = file.linkedTitle, let place = file.linkedPlace { return ShowPlace(show: title.number, season: place.season, episodes: [place.episode]) }
        guard let card = card(for: file), !card.isCollection, let id = card.summary?.id, id.kind == .show,
              let entry = entry(for: file), let season = entry.season, !entry.episodes.isEmpty else { return nil }
        return ShowPlace(show: id.number, season: season, episodes: entry.episodes)
    }

    /// The episodes that were left partway, by show.
    func startedShows(_ positions: Positions, source: (FileID) -> ShowPlace? = { _ in nil }) -> [Int: [ShowPlay]] {
        var all: [Int: [ShowPlay]] = [:]
        for record in positions.started {
            guard let file = FileID(record.file), let known = showPlace(of: file) ?? source(file), known.season > 0, let episode = known.episodes.first else { continue }
            all[known.show, default: []].append(.init(place: .init(season: known.season, episode: episode), time: record.changed))
        }
        return all
    }

    /// Continue Watching: what was started, and the next episode of each show from Trakt's Up Next. Each show has one card, for
    /// whatever happened last. `source` knows videos from addons that the library could not match, and `links` are the titles that play
    /// through an addon's own link. The TV has the same rules in titles.ts.
    func shelf(
        _ positions: Positions, _ upNext: UpNextList, videos: [FileID: Video], links: [FileID: Video] = [:], source: (FileID) -> ShowPlace? = { _ in nil }
    ) -> [ShelfItem] {
        let find = { (records: [PositionRecord]) in
            continuing(records.compactMap { FileID($0.file).flatMap { videos[$0] ?? links[$0] } }, positions)
        }
        guard let episodes = upNext.shown else {
            // Without Trakt's list, AirTV's own next episodes count.
            return find(positions.continueWatching).map { .video($0, isNext: positions[$0.id]?.next == true) }
        }
        func place(_ file: FileID) -> ShowPlace? { showPlace(of: file) ?? source(file) }
        let wanted = Dictionary(episodes.map { ($0.show, $0) }) { first, _ in first }

        // Trakt hears of an episode a moment after it was finished here.
        var finished: Set<Int> = []
        for record in positions.records.values where record.watched {
            guard let file = FileID(record.file), let known = place(file), let next = wanted[known.show], record.changed > next.time else { continue }
            if known.season == next.season, known.episodes.contains(next.episode) { finished.insert(known.show) }
        }

        var found: [(item: ShelfItem, time: Double)] = []
        var started: Set<Int> = []
        for video in find(positions.started) {
            let time = positions[video.id]?.changed ?? 0
            if let known = place(video.id) {
                if started.contains(known.show) { continue }
                if let next = wanted[known.show], !finished.contains(known.show), next.time > time,
                   known.season != next.season || !known.episodes.contains(next.episode) { continue }
                started.insert(known.show)
            }
            found.append((.video(video, isNext: false), time))
        }
        var cards: [Int: [TitleCard]] = [:]
        for card in self.cards where !card.isCollection {
            if let id = card.summary?.id, id.kind == .show, wanted[id.number] != nil { cards[id.number, default: []].append(card) }
        }
        for next in wanted.values where !started.contains(next.show) && !finished.contains(next.show) {
            let video = cards[next.show]?.lazy.compactMap { $0.version(season: next.season, episode: next.episode, positions) }.first
            found.append((video.map { .video($0, isNext: true) } ?? .missing(next), next.time))
        }
        return found.sorted { ($0.time, $1.item.id) > ($1.time, $0.item.id) }.prefix(Positions.continueLimit).map(\.item)
    }
}
