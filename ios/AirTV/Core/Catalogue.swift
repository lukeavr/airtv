import Foundation

/// A movie or show in The Movie Database, such as `movie:603`.
struct TitleID: Hashable, Codable, CustomStringConvertible, Sendable {
    var kind: Guess.Kind
    var number: Int

    var description: String { "\(kind.rawValue):\(number)" }

    init(_ kind: Guess.Kind, _ number: Int) { (self.kind, self.number) = (kind, number) }

    init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let kind = Guess.Kind(rawValue: String(parts[0])), let number = Int(parts[1]) else { return nil }
        self.init(kind, number)
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let id = TitleID(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a title ID"))
        }
        self = id
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Two lines about a video, for Control Centre and the lock screen.
struct Caption: Equatable, Sendable {
    /// The movie, or the episode's number and name.
    var title: String
    /// The series, or the year.
    var detail: String
}

/// What a card needs: enough to show the library without asking The Movie Database.
struct TitleSummary: Codable, Equatable, Hashable, Sendable {
    var id: TitleID
    var name: String
    var originalName: String
    var year: Int?
    var overview: String
    var genres: [String]
    /// From 0 to 10, or nil without votes.
    var rating: Double?
    /// Paths of pictures, such as `/abc.jpg`.
    var poster: String?
    var backdrop: String?
    var popularity: Double
    /// The language it was made in, such as `en`.
    var language: String?
    /// What it is about, such as "time travel". Nil until this has been asked for.
    var themes: [String]?
}

enum TitleMatch {
    /// The result that fits best, or nil when none is close enough. `results` is in The Movie Database's own order.
    static func best(for guess: Guess, in results: [TitleSummary]) -> TitleSummary? {
        let scored = results.enumerated().compactMap { place, result -> (score: Double, result: TitleSummary)? in
            guard let score = score(guess, result) else { return nil }
            // Between equals, the more popular title is more likely. The order given counts a little too.
            return (score + min(result.popularity, 100) / 1000 - Double(place) / 1000, result)
        }
        return scored.max { $0.score < $1.score }?.result
    }

    /// The result that a search for the exact name gave. Its own name can be another one, so something else has to agree: the year, or
    /// that nothing else has this name.
    static func byOtherName(for guess: Guess, in results: [TitleSummary]) -> TitleSummary? {
        if let same = best(for: guess, in: results) { return same }
        guard !guess.isDated, !guess.isStrict, short(guess.name).count > 1 else { return nil }
        if let year = guess.releaseYear {
            let sameYear = results.filter { $0.year == year }
            return sameYear.count == 1 ? sameYear[0] : nil
        }
        return results.count == 1 ? results[0] : nil
    }

    /// Everything that shares a word with the name, closest first, for choosing by hand.
    static func ranked(_ results: [TitleSummary], for name: String) -> [TitleSummary] {
        let wanted = short(name)
        return results.map { ($0, max(likeness(wanted, short($0.name)).value, likeness(wanted, short($0.originalName)).value)) }
            .sorted { ($0.1, $0.0.popularity) > ($1.1, $1.0.popularity) }.map(\.0)
    }

    private static func score(_ guess: Guess, _ result: TitleSummary) -> Double? {
        let wanted = short(guess.name)
        let (first, second) = (likeness(wanted, short(result.name)), likeness(wanted, short(result.originalName)))
        var best = first.value >= second.value ? first : second
        if guess.isStrict, best.value < 1 { return nil }
        // A short title with a long subtitle after it, or the other way round. The year has to agree then.
        if best.value < 0.6, best.isStart, let year = guess.releaseYear, year == result.year { best.value = 0.6 }
        guard best.value >= 0.6 else { return nil }
        // A date says that this is a recording, and one word is too little to go by then.
        if guess.isDated, wanted.count < 2 { return nil }
        var score = best.value
        if let year = guess.releaseYear, let found = result.year {
            switch abs(year - found) {
            case 0: score += 0.3
            case 1: score += 0.2
            // Release dates differ between countries, but not by this much. A show's name can hold the year of a season.
            default: guard guess.kind == .show || best.value == 1 && abs(year - found) <= 2 else { return nil }
            }
        } else if best.value < 0.85, !best.isPart {
            // Without a year, only a close name counts, or one name that holds the other.
            return nil
        }
        // The rest of a long file name can mention what the title is about.
        let about = Set(short("\(result.name) \(result.originalName) \(result.overview) \(result.genres.joined(separator: " "))"))
        let known = wanted.filter { $0.count > 3 && about.contains($0) }.count
        return score + 0.05 * Double(known) / Double(max(1, wanted.count))
    }

    /// How much two names have in common, from 0 to 1, whether one of them holds the other, and whether one begins with the other.
    private static func likeness(_ first: [Substring], _ second: [Substring]) -> (value: Double, isPart: Bool, isStart: Bool) {
        guard !first.isEmpty, !second.isEmpty else { return (0, false, false) }
        if first.joined() == second.joined() { return (1, false, false) }
        // "Story 2" is never "Story 3", or "Story".
        let numbers = { (words: [Substring]) in Set(words.filter { $0.allSatisfy(\.isNumber) }) }
        guard numbers(first) == numbers(second) else { return (0, false, false) }
        let shared = Set(first).intersection(second).count
        let same = Double(2 * shared) / Double(Set(first).count + Set(second).count) * 0.95
        let (short, long) = first.count < second.count ? (first, second) : (second, first)
        let share = Double(short.count) / Double(long.count)
        let isPart = short.count >= 2 && share >= 0.4
            && (0...(long.count - short.count)).contains { long[$0..<($0 + short.count)].elementsEqual(short) }
        let isStart = long.starts(with: short) && short.contains { $0.count > 3 }
        return isPart ? (max(same, 0.6 + share * 0.3), true, isStart) : (same, false, isStart)
    }

    private static func short(_ name: String) -> [Substring] {
        let words = Guess.plain(name).split(separator: " ")
        return words.count > 1 && ["the", "a", "an"].contains(words[0]) ? Array(words.dropFirst()) : words
    }
}

/// What has been found so far. Kept on this device.
struct Matches: Codable, Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        /// Nil when nothing fitted.
        var title: TitleID?
        var time: Date
        /// Chosen by hand, so it is never looked up again.
        var isChosen = false
        /// Trakt has been asked as well.
        var askedTrakt: Bool?
    }

    var entries: [String: Entry] = [:]
    var titles: [TitleID: TitleSummary] = [:]
    /// The episodes of shows that files were linked to by hand. Optional, because older versions did not save it.
    var listed: [TitleID: [ListedEpisode]]?
    /// Which rules for matching found them. Better rules try everything again that nothing fitted.
    private var rules: Int?
    private static let newestRules = 3

    mutating func useNewestRules() {
        guard rules != Self.newestRules else { return }
        rules = Self.newestRules
        entries = entries.filter { $0.value.title != nil || $0.value.isChosen }
    }

    /// Titles without a match are tried again after this long, because The Movie Database grows.
    private static let retryAfter: TimeInterval = 7 * 24 * 60 * 60

    func needsLookup(_ key: String, now: Date = .now) -> Bool {
        guard let entry = entries[key] else { return true }
        return entry.title == nil && !entry.isChosen && now.timeIntervalSince(entry.time) > Self.retryAfter
    }

    /// The Movie Database has been asked without a match, and Trakt has not.
    func needsTrakt(_ key: String) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.title == nil && !entry.isChosen && entry.askedTrakt != true
    }

    /// Takes in what another device found. It counts more than what was found here, because titles are chosen by hand there.
    mutating func merge(_ part: MatchesForTV.Part) {
        for title in part.titles { titles[title.id] = title }
        for (key, entry) in part.entries { entries[key] = entry }
        if let listed = part.listed { self.listed = (self.listed ?? [:]).merging(listed) { _, new in new } }
    }

    func summary(for key: String) -> TitleSummary? { entries[key]?.title.flatMap { titles[$0] } }
}

/// One card in the library, with every file that belongs to it.
struct TitleCard: Identifiable, Equatable, Hashable, Sendable {
    struct Entry: Equatable, Hashable, Sendable {
        var video: Video
        var season: Int?
        var episodes: [Int]

        /// The first episode in the file.
        var place: Place? { season.flatMap { season in episodes.first.map { Place(season: season, episode: $0) } } }
    }

    /// The title's ID, or the key of the guess when there is no match.
    var id: String
    var kind: Guess.Kind
    var name: String
    var year: Int?
    var summary: TitleSummary?
    /// Videos that are not versions or episodes of one title: a folder of home videos, or videos with similar names.
    var isCollection = false
    /// Set when the card holds everything in this folder.
    var folder: String?
    /// The guesses that led here. Usually one, but files can spell a name in different ways.
    var keys: Set<String> = []
    var entries: [Entry] = []
    /// When the title was added to the local library, for a card of that library.
    var saved: Date?

    var added: Date { saved ?? entries.map(\.video.added).max() ?? .distantPast }
    var size: Int64 { entries.reduce(0) { $0 + $1.video.size } }

    var seasons: [Int] {
        // Specials come last.
        Set(entries.compactMap(\.season)).sorted { ($0 == 0 ? .max : $0) < ($1 == 0 ? .max : $1) }
    }

    func episodes(in season: Int) -> [Int] { Set(entries.filter { $0.season == season }.flatMap(\.episodes)).sorted() }

    /// Every file for an episode, or for the movie, with the largest first.
    func versions(season: Int? = nil, episode: Int? = nil) -> [Video] {
        entries.filter { $0.season == season && (episode == nil || $0.episodes.contains(episode!)) }
            .map(\.video).sorted { ($0.size, $1.id.description) > ($1.size, $0.id.description) }
    }

    /// The record of the movie or episode from when it played through an addon's own link.
    private func linkRecord(_ place: Place?, _ positions: Positions) -> PositionRecord? {
        // Seasons of other years on a card of their own are not the show that was found.
        guard let title = summary?.id, id == title.description, !isCollection, (title.kind == .show) == (place != nil) else { return nil }
        let file = FileID(linked: title, place)
        return positions.linked.contains(file.download) ? positions[file] : nil
    }

    private static func newer(_ first: PositionRecord?, _ second: PositionRecord?) -> PositionRecord? {
        guard let first, let second else { return first ?? second }
        return second.changed > first.changed ? second : first
    }

    /// The newest record among all versions, also from an addon's own link, so that another source carries on from the same place.
    func record(season: Int? = nil, episode: Int? = nil, _ positions: Positions) -> PositionRecord? {
        let place = season.flatMap { season in episode.map { Place(season: season, episode: $0) } }
        return Self.newer(positions.newest(of: versions(season: season, episode: episode).map(\.id)), linkRecord(place, positions))
    }

    /// What counts for a file that a mark is meant for: its own record, or a newer one from an addon's link.
    private func latest(_ file: (video: Video, place: Place?), _ positions: Positions) -> PositionRecord? {
        Self.newer(positions[file.video.id], linkRecord(file.place, positions))
    }

    /// The version watched last, or the largest.
    func version(season: Int? = nil, episode: Int? = nil, _ positions: Positions) -> Video? {
        Self.usual(versions(season: season, episode: episode), positions)
    }

    private static func usual(_ all: [Video], _ positions: Positions) -> Video? {
        let watched = all.compactMap { video in positions[video.id].map { (video, $0.changed) } }
        return watched.max { $0.1 < $1.1 }?.0 ?? all.first
    }

    /// Gives every file of a show an episode, and no file of anything else.
    fileprivate mutating func arrange(_ listed: [ListedEpisode]) {
        guard kind == .show, !isCollection else {
            for index in entries.indices { (entries[index].season, entries[index].episodes) = (nil, []) }
            return
        }
        // A folder that was linked to a show by hand has no numbers, so its files follow each other by name.
        let loose = entries.indices.filter { entries[$0].episodes.isEmpty }.sorted { Library.inOrder(entries[$0].video.title, entries[$1].video.title) }
        let numbered = entries.filter { !$0.episodes.isEmpty }
        for (said, indices) in Dictionary(grouping: loose, by: { entries[$0].season }) {
            let season = said ?? 1
            // Beside episodes that are known, they come after the last one there is, so that none takes the place of a real episode.
            let hasCompany = numbered.contains { said == nil || $0.season == season }
            let last = hasCompany ? listed.lazy.filter { $0.season == season }.map(\.number).max() ?? 0 : 0
            let next = max(last, numbered.lazy.filter { $0.season == season }.flatMap(\.episodes).max() ?? 0) + 1
            for (offset, index) in indices.enumerated() { (entries[index].season, entries[index].episodes) = (season, [next + offset]) }
        }
    }

    struct Place: Codable, Equatable, Hashable, Sendable {
        var season: Int
        var episode: Int
    }

    /// Where a show carries on: the episode watched last, or the one after it when that one has been watched.
    func current(_ positions: Positions) -> Place? {
        let latest = entries.compactMap { entry -> (entry: Entry, record: PositionRecord)? in
            Self.newer(positions[entry.video.id], linkRecord(entry.season.flatMap { season in entry.episodes.last.map { .init(season: season, episode: $0) } }, positions)).map { (entry, $0) }
        }.max { $0.record.changed < $1.record.changed }
        guard let latest, let season = latest.entry.season, let episode = latest.entry.episodes.last else { return places.first }
        let place = Place(season: season, episode: episode)
        // Marking an episode as not watched leaves an empty record, which is a good place to start too.
        return latest.record.watched ? following(place) ?? place : place
    }

    /// Every episode in order.
    var places: [Place] { seasons.flatMap { season in episodes(in: season).map { Place(season: season, episode: $0) } } }

    func following(_ place: Place) -> Place? {
        let all = places
        return all.firstIndex(of: place).flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil }
    }

    /// The files of the episodes after this one, in the order of the show. The TV has the same rules in titles.ts. Another version in
    /// the same folder comes first, because it has the same quality and languages. Nil when the video is not an episode.
    func episodes(after video: Video, limit: Int, _ positions: Positions) -> [Video]? {
        guard kind == .show, !isCollection, let entry = entries.first(where: { $0.video.id == video.id }), let season = entry.season,
              let last = entry.episodes.last, let index = places.firstIndex(of: Place(season: season, episode: last)) else { return nil }
        var found: [Video] = []
        for place in places[(index + 1)...] {
            if found.count == limit { break }
            // Specials are listed last, but do not come after the other seasons.
            guard (place.season == 0) == (season == 0) else { continue }
            let all = versions(season: place.season, episode: place.episode)
            guard let next = all.first(where: { $0.folder == video.folder }) ?? version(season: place.season, episode: place.episode, positions),
                  next.id != video.id, !found.contains(where: { $0.id == next.id }) else { continue }
            found.append(next)
        }
        return found
    }

    // MARK: Marking as watched

    /// What a mark is meant for. The TV has the same rules in titles.ts.
    enum Range: Equatable, Sendable {
        case all
        case season(Int)
        case place(Place)
        /// Everything before this episode, and the episode itself.
        case upTo(Place)
    }

    /// The newest file of each episode in the range, in order. For anything but a show, every video, or one file of a movie.
    private func files(in range: Range, _ positions: Positions) -> [(video: Video, place: Place?)] {
        guard kind == .show, !isCollection else { return (isCollection ? entries.map(\.video) : [version(positions)].compactMap(\.self)).map { ($0, nil) } }
        // A long show has hundreds of episodes, so the files are gone through only once.
        var versions: [Place: [Video]] = [:]
        for entry in entries {
            guard let season = entry.season else { continue }
            for episode in entry.episodes { versions[Place(season: season, episode: episode), default: []].append(entry.video) }
        }
        let wanted = switch range {
        // Specials that are not in TorBox are marked by themselves, or with their season.
        case .all: places.filter { $0.season != 0 || versions[$0]?.contains { $0.id.kind != .link } == true }
        case .season(let season): places.filter { $0.season == season }
        case .place(let place): [place]
        case .upTo(let end):
            // Specials are listed last, but do not come after the other seasons.
            places.filter { ($0.season == 0) == (end.season == 0) && ($0.season, $0.episode) <= (end.season, end.episode) }
        }
        var seen: Set<FileID> = []
        return wanted.compactMap { place in
            let all = (versions[place] ?? []).sorted { ($0.size, $1.id.description) > ($1.size, $0.id.description) }
            return Self.usual(all, positions).map { ($0, place) }
        }
            .filter { seen.insert($0.video.id).inserted }
    }

    func isWatched(_ range: Range, _ positions: Positions) -> Bool {
        let files = files(in: range, positions)
        return !files.isEmpty && files.allSatisfy { latest($0, positions)?.watched == true }
    }

    /// Everything on the card has been watched. This is asked for every card on the screen, so it goes through the files only once.
    func isDone(_ positions: Positions) -> Bool {
        let records = entries.map { (entry: $0, record: positions[$0.video.id]) }
        let hasLinks = summary.map { positions.linked.contains(FileID(linked: $0.id, nil).download) } ?? false
        guard hasLinks || records.contains(where: { $0.record?.watched == true }) else { return false }
        if isCollection { return records.allSatisfy { $0.record?.watched == true } }
        guard kind == .show else { return record(positions)?.watched == true }
        var newest: [Place: PositionRecord?] = [:]
        for (entry, record) in records {
            guard let season = entry.season else { continue }
            for episode in entry.episodes {
                let place = Place(season: season, episode: episode)
                let old = newest[place] ?? nil
                newest[place] = .some(old.map { old in record.map { $0.changed > old.changed ? $0 : old } ?? old } ?? record)
            }
        }
        if hasLinks { for (place, record) in newest { newest[place] = .some(Self.newer(record, linkRecord(place, positions))) } }
        return !newest.isEmpty && newest.values.allSatisfy { $0?.watched == true }
    }

    /// Some of it has been watched, or started.
    func hasStarted(_ range: Range, _ positions: Positions) -> Bool {
        files(in: range, positions).contains { latest($0, positions).map { $0.watched || $0.position > 0 } ?? false }
    }

    /// The last episode of the range, when there are others before it.
    func end(of range: Range) -> Place? {
        guard kind == .show, !isCollection else { return nil }
        let end: Place? = switch range {
        case .season(let season): episodes(in: season).last.map { Place(season: season, episode: $0) }
        case .place(let place): place
        case .all, .upTo: nil
        }
        guard let end, let first = places.first(where: { ($0.season == 0) == (end.season == 0) }) else { return nil }
        if case .season(let season) = range { return first.season == season ? nil : end }
        return first == end ? nil : end
    }

    /// The files to change. The last one becomes the newest record, which is where a show carries on: after the last episode that
    /// was marked as watched, or at the first one marked as unwatched.
    func files(toMark range: Range, watched: Bool, _ positions: Positions) -> [Video] {
        let files = files(in: range, positions)
        guard watched else {
            return files.filter { latest($0, positions).map { $0.watched || $0.position > 0 } ?? false }.map(\.video).reversed()
        }
        return files.filter { latest($0, positions)?.watched != true || $0.video == files.last?.video }.map(\.video)
    }
}

/// The library as titles instead of files.
struct Catalogue: Equatable, Sendable {
    private(set) var cards: [TitleCard] = []
    /// Everything to look up, once for each title.
    private(set) var guesses: [String: Guess] = [:]
    /// The titles that were found in The Movie Database.
    private(set) var known: Set<TitleID> = []
    /// Shows with files that were linked by hand and do not say their episode in the usual way. Their episodes have to be listed.
    private(set) var linked: Set<TitleID> = []
    private var places: [FileID: (card: Int, entry: TitleCard.Entry)] = [:]

    init() {}

    /// A file on its way to a card.
    private struct Part {
        var entry: TitleCard.Entry
        var year: Int?
        var key: String
        var name: String
        var kind = Guess.Kind.movie
        var summary: TitleSummary?
        var isCollection = false
        var folder: String?
    }

    init(_ library: Library, _ matches: Matches) {
        let companions = library.videos.values.reduce(into: [String: Int]()) { $0[$1.folder, default: 0] += 1 }
        var all = library.videos.values.compactMap { video in
            Guess(file: video.fileName, path: video.path, companions: companions[video.folder] ?? 1).map { (video: video, guess: $0, series: $0.series) }
        }
        // The seasons of one show can each name their own year. All of them are looked up by the first.
        let shows = Dictionary(grouping: all.lazy.map(\.guess).filter { $0.kind == .show && $0.year != nil }, by: \.base)
            .mapValues { Self.runs($0.map { ($0.year!, $0.season ?? 1) }) }
        for index in all.indices {
            let guess = all[index].guess
            if guess.kind == .show, let year = guess.year { all[index].guess.year = shows[guess.base]?[year] ?? year }
        }
        // An episode of a show that was not found can be a movie, such as part of a collection.
        let sizes = all.reduce(into: [String: Int]()) { $0[$1.guess.key, default: 0] += 1 }
        for index in all.indices {
            let guess = all[index].guess
            guard guess.kind == .show, let entry = matches.entries[guess.key], entry.title == nil, !entry.isChosen,
                  let movie = guess.movie(isAlone: sizes[guess.key] == 1) else { continue }
            if matches.summary(for: movie.key) != nil { all[index].guess = movie } else { guesses[movie.key] = movie }
        }
        let series = all.reduce(into: [String: Int]()) { counts, one in
            if let key = one.series?.key { counts[key, default: 0] += 1 }
        }
        var parts: [String: [Part]] = [:]
        for (video, guess, similar) in all {
            let (key, hasCompany) = (guess.key, (companions[video.folder] ?? 1) > 1)
            var part = Part(entry: .init(video: video, season: guess.season, episodes: guess.episodes), year: guess.year, key: key, name: guess.name, kind: guess.kind)
            part.summary = matches.summary(for: key)
            var id = part.summary?.id.description ?? guess.base
            if guess.kind == .movie, part.summary == nil, matches.entries[key]?.isChosen != true {
                let saysLittle = guess.releaseYear == nil
                if let similar, series[similar.key, default: 0] > 1 {
                    if !saysLittle || !hasCompany { guesses[key] = guess }
                    // One word is too little to look a group up by. It can still be chosen by hand.
                    if similar.name.contains(" ") { guesses[similar.key] = similar }
                    (part.key, part.name) = (similar.key, similar.name)
                    part.summary = matches.summary(for: similar.key)
                    part.isCollection = part.summary == nil
                    if part.summary != nil { (part.entry.season, part.entry.episodes) = (similar.season, similar.episodes) }
                    id = part.summary?.id.description ?? "series:\(similar.base)"
                } else if saysLittle, hasCompany {
                    // "The beach" says too little to look up. Such videos stay together in their folder.
                    (part.key, part.name, part.folder) = ("folder:\(video.folder)", video.folderName, video.folder)
                    part.summary = matches.summary(for: part.key)
                    part.isCollection = part.summary == nil
                    id = part.summary?.id.description ?? part.key
                } else {
                    guesses[key] = guess
                    if saysLittle { id = "file:\(video.id)" }
                }
            } else {
                guesses[key] = guess
            }
            if matches.entries[part.key]?.isChosen == true, let title = part.summary {
                // The link says which title it is, so a year in the file's name no longer keeps it on a card of its own.
                part.year = nil
                if title.id.kind == .show, guess.kind == .movie {
                    linked.insert(title.id)
                    let place = LinkedEpisode.place(video, of: title, number: similar?.episodes.first, listed: matches.listed?[title.id] ?? [])
                    (part.entry.season, part.entry.episodes) = place
                }
            }
            parts[id, default: []].append(part)
        }
        Self.gather(&parts, matches)
        cards = parts.flatMap { Self.cards($0, $1, matches) }.sorted { Library.inOrder($0.name, $1.name) }
        known = Set(cards.compactMap { $0.summary?.id })
        for (index, card) in cards.enumerated() {
            for entry in card.entries { places[entry.video.id] = (index, entry) }
        }
    }

    /// Puts titles together that were not found and have almost the same name, such as "Garden walk A1" and "Garden walk B2".
    private static func gather(_ parts: inout [String: [Part]], _ matches: Matches) {
        // Two years mean two different videos, and a title chosen by hand stays as it is.
        let loose = parts.filter { _, all in
            all.allSatisfy { $0.kind == .movie && $0.summary == nil && !$0.isCollection && matches.entries[$0.key]?.isChosen != true }
                && Set(all.compactMap(\.year)).count < 2
        }
        let ids = loose.keys.sorted()
        for group in Alike.groups(ids.map { (loose[$0]![0].name, loose[$0]!.compactMap(\.year).first) }) {
            let names = group.map { loose[ids[$0]]![0].name }.sorted()
            var together: [Part] = []
            for place in group { together += parts.removeValue(forKey: ids[place]) ?? [] }
            for index in together.indices {
                (together[index].name, together[index].isCollection) = (Alike.name(names), true)
            }
            parts["alike:\(Guess.plain(names[0]))"] = together
        }
    }

    /// The first year of the show that each year belongs to. Later seasons in later years carry on with the same show, as in 2019 S1 and 2020 S2.
    /// A season that comes again in another year starts a different show, as in 2008 S1 and 2018 S1.
    static func runs(_ seasons: [(year: Int, season: Int)]) -> [Int: Int] {
        var starts: [Int: Int] = [:]
        var (start, latest): (Int?, Int) = (nil, 0)
        for (year, all) in Dictionary(grouping: seasons, by: \.year).sorted(by: { $0.key < $1.key }) {
            // Specials belong to any year.
            let numbers = all.map(\.season).filter { $0 > 0 }
            if start == nil || (numbers.min() ?? .max) <= latest { (start, latest) = (year, 0) }
            latest = max(latest, numbers.max() ?? 0)
            starts[year] = start
        }
        return starts
    }

    /// One card, or more when the names of the files hold years that do not belong together. Files without a year join the most likely one.
    private static func cards(_ id: String, _ parts: [Part], _ matches: Matches) -> [TitleCard] {
        var parts = parts
        if parts.contains(where: { ($0.summary?.id.kind ?? $0.kind) == .show && !$0.isCollection }) {
            let starts = runs(parts.compactMap { part in part.year.map { ($0, part.entry.season ?? 1) } })
            for index in parts.indices { parts[index].year = parts[index].year.flatMap { starts[$0] } }
        }
        let years = Set(parts.compactMap(\.year)).sorted()
        let release = parts.lazy.compactMap { $0.summary?.year }.first
        let main = years.first { $0 == release } ?? years.first
        return Dictionary(grouping: parts) { $0.year ?? main }.map { year, parts in
            // Files arrive in no particular order.
            let parts = parts.sorted { $0.entry.video.id.description < $1.entry.video.id.description }
            let (first, isSplit) = (parts[0], years.count > 1)
            let summary = first.summary
            var card = TitleCard(
                id: year == main ? id : "\(id)@\(year ?? 0)", kind: summary?.id.kind ?? first.kind, name: summary?.name ?? first.name,
                year: isSplit ? year : summary?.year ?? (first.isCollection ? nil : year), summary: summary,
                isCollection: first.isCollection, folder: isSplit || !first.isCollection ? nil : first.folder
            )
            if card.isCollection, isSplit, let year { card.name += ", \(year)" }
            card.keys = Set(parts.map(\.key))
            card.entries = parts.map(\.entry)
            card.arrange(summary.flatMap { matches.listed?[$0.id] } ?? [])
            return card
        }
    }

    /// An ID from before a title was matched still finds its card.
    func card(_ id: String) -> TitleCard? {
        if let card = cards.first(where: { $0.id == id || $0.keys.contains(id) }) { return card }
        return id.hasPrefix("file:") ? FileID(String(id.dropFirst(5))).flatMap(card(for:)) : nil
    }

    func card(for video: FileID) -> TitleCard? { places[video].map { cards[$0.card] } }
    func entry(for video: FileID) -> TitleCard.Entry? { places[video]?.entry }

    /// How a video is named outside AirTV. A file that belongs to no movie or show keeps its own name and its folder's.
    func caption(for video: Video, episodes: [EpisodeDetails] = []) -> Caption {
        if let place = video.id.linkedPlace {
            let number = "S\(place.season) E\(place.episode)"
            let name = episodes.first { $0.number == place.episode }?.name ?? ""
            return Caption(title: name.isEmpty || name == "Episode \(place.episode)" ? number : "\(number) · \(name)", detail: video.folderName)
        }
        guard let card = card(for: video.id), !card.isCollection, let entry = entry(for: video.id) else {
            return Caption(title: video.title, detail: video.id.kind == .link ? "" : video.folderName)
        }
        guard card.kind == .show, let season = entry.season, let first = entry.episodes.first, let last = entry.episodes.last else {
            return Caption(title: card.name, detail: card.year.map(String.init) ?? "")
        }
        let number = "S\(season) E\(first)" + (last != first ? "-\(last)" : "")
        let name = episodes.first { $0.number == first }?.name ?? ""
        // An unnamed episode is called Episode 3 there, which the number already says.
        return Caption(title: name.isEmpty || name == "Episode \(first)" ? number : "\(number) · \(name)", detail: card.name)
    }

    /// The same in one line, such as "Sea Life, S1 E3 · The reef".
    func name(of video: Video, episodes: [EpisodeDetails] = []) -> String {
        let caption = caption(for: video, episodes: episodes)
        if video.id.linkedPlace != nil { return caption.detail.isEmpty ? caption.title : "\(caption.detail), \(caption.title)" }
        guard let card = card(for: video.id), !card.isCollection else { return video.title }
        return card.kind == .show && !caption.detail.isEmpty ? "\(caption.detail), \(caption.title)" : caption.title
    }

    /// Whether this movie or episode has been watched, in any of its files.
    func isWatched(_ video: Video, _ positions: Positions) -> Bool {
        guard let card = card(for: video.id), !card.isCollection, let entry = entry(for: video.id) else { return positions[video.id]?.watched ?? false }
        return card.record(season: entry.season, episode: entry.episodes.first, positions)?.watched ?? false
    }

    /// Titles whose name has every word typed.
    func search(_ text: String) -> [TitleCard] { Self.search(text, in: cards) }

    static func search(_ text: String, in cards: [TitleCard]) -> [TitleCard] {
        let words = Guess.plain(text).split(separator: " ")
        guard !words.isEmpty else { return [] }
        return cards.filter { card in
            let names = Guess.plain("\(card.name) \(card.summary?.originalName ?? "")")
            return words.allSatisfy { names.contains($0) }
        }
    }

    /// What to continue, with each movie or show once. A file that was started is left out once another version of it was watched later.
    func continuing(_ videos: [Video], _ positions: Positions) -> [Video] {
        var seen: Set<String> = []
        return videos.filter { video in
            // A title that plays through an addon's link takes the place of its older files, and the other way round.
            if let title = video.id.linkedTitle {
                let place = video.id.linkedPlace
                let newest = card(title.description)?.record(season: place?.season, episode: place?.episode, positions)
                return (newest.map { $0.file == video.id.description } ?? true) && seen.insert(title.description).inserted
            }
            guard let place = places[video.id] else { return true }
            let card = cards[place.card]
            if card.isCollection { return true }
            let newest = card.record(season: place.entry.season, episode: place.entry.episodes.first, positions)
            return newest?.file == video.id.description && seen.insert(card.id).inserted
        }
    }

    static func == (first: Catalogue, second: Catalogue) -> Bool { first.cards == second.cards }
}
