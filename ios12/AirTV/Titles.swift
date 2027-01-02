import Foundation
import NaturalLanguage

/// The name that the main app's own code has for it.
typealias TitleStore = Titles

/// The library as movies and shows, with what The Movie Database says about them. Everything found is kept on this device.
/// It follows the main app's `TitleStore`, and is used on the main thread. What is marked as waiting runs in the background instead.
final class Titles {
    static let shared = Titles()

    private(set) var catalogue = Catalogue()
    /// The titles of the local library, with their files when TorBox has them.
    private(set) var localCards: [TitleCard] = []
    /// What the Library shows.
    var shown: [TitleCard] { Options.source == .local ? localCards : catalogue.cards }
    /// The files have been arranged at least once.
    private(set) var isReady = false
    /// How many titles still have to be looked up.
    private(set) var waiting = 0
    private(set) var key = Keychain.text("tmdb") ?? ""
    private(set) var problem: String?

    private var library = Library()
    /// Nil until the saved ones have been read.
    private var matches: Matches?
    private let file = SavedFile<Matches>("matches")
    private let saver = DispatchQueue(label: "app.airtv.titles", qos: .utility)
    private let arranger = DispatchQueue(label: "app.airtv.arrange", qos: .userInitiated)
    private var arranging = 0
    private var looking = Job()
    private var details: [TitleID: TitleDetails] = [:]
    private var episodes: [String: [EpisodeDetails]] = [:]
    private var imdb: [TitleID: String] = [:]
    /// Marked shows whose lists of episodes have been asked for, for the tick on their posters.
    private var asked: Set<TitleID> = []
    /// The names of the genres, by The Movie Database's numbers for them. Known once Explore has asked for them.
    private(set) var genres: [Guess.Kind: [Int: String]] = [:]

    private static let atOnce = 4
    private static let showEvery = 40
    private static let detailLife: TimeInterval = 7 * 24 * 60 * 60

    private init() {}

    /// Reads what was found before. The matches of a large library take a moment.
    func start(done: @escaping () -> Void) {
        let file = file
        Work.run({ () -> Matches in
            var saved = file.load() ?? Matches()
            saved.useNewestRules()
            return saved
        }) { saved in
            self.matches = saved
            done()
        }
    }

    // MARK: The key

    func useKey(_ text: String, done: @escaping (Error?) -> Void) {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Work.attempt({ try MovieDatabase(key: key).check() }) { result in
            if case .failure(let error) = result { return done(error) }
            self.take(key: key)
            self.lookUp()
            done(nil)
        }
    }

    private func take(key new: String) {
        Keychain.set(new, for: "tmdb")
        (key, problem) = (new, nil)
    }

    /// Takes in the matches and the key of a file. The Movie Database says so when the key is wrong.
    func restore(_ given: Matches?, key new: String?) {
        if let given {
            matches?.restore(given)
            save()
        }
        if let new, new != key { take(key: new) }
        arrange { self.lookUp() }
    }

    /// What an exported file gets.
    var known: Matches? { matches }

    func clear() {
        looking.cancel()
        Keychain.set(nil as String?, for: "tmdb")
        (key, waiting, problem, matches, library, catalogue, localCards) = ("", 0, nil, Matches(), Library(), Catalogue(), [])
        (details, episodes, imdb, asked) = ([:], [:], [:], [])
        file.delete()
        try? FileManager.default.removeItem(at: URL.airTV.adding(path: "titles"))
        Change.titles.post()
    }

    // MARK: Matching

    func libraryChanged(_ library: Library) {
        self.library = library
        arrange { self.lookUp() }
    }

    func localChanged() {
        localCards = Model.shared.local.cards(catalogue)
        Change.titles.post()
    }

    private func arrange(_ done: @escaping () -> Void = {}) {
        guard let matches else { return done() }
        arranging += 1
        let (number, library, local) = (arranging, library, Model.shared.local)
        arranger.async {
            let made = Catalogue(library, matches)
            let cards = local.cards(made)
            DispatchQueue.main.async {
                // A newer one is on its way, and goes on from there.
                guard number == self.arranging else { return }
                (self.catalogue, self.localCards, self.isReady) = (made, cards, true)
                // A list that did not arrive is asked for again.
                self.asked = []
                Change.titles.post()
                if self.waiting == 0 {
                    TV.shared.libraryChanged()
                    TraktAccount.shared.sync(after: 2)
                }
                done()
            }
        }
    }

    private func save() {
        guard let matches else { return }
        let file = file
        saver.async { file.save(matches) }
    }

    /// Looks up every title that has not been looked up before, a few at a time.
    private func lookUp() {
        looking.cancel()
        guard !key.isEmpty, let matches, isReady else { return }
        let job = Job()
        looking = job
        let database = MovieDatabase(key: key)
        let wanted = catalogue.guesses.filter { matches.needsLookup($0.key) }.map(\.value)
        waiting = wanted.count
        guard !wanted.isEmpty else {
            TV.shared.libraryChanged()
            return learnMore(database, job)
        }
        Change.titles.post()
        Work.attempt({ try [Guess.Kind.movie, .show].reduce(into: [:]) { $0[$1] = try database.genres($1) } }) { (result: Result<[Guess.Kind: [Int: String]], Error>) in
            guard !job.isCancelled else { return }
            switch result {
            case .failure(let error): self.finishLookUp(error, found: 0, of: wanted.count)
            case .success(let genres): self.find(wanted, database, genres, job)
            }
        }
    }

    private func find(_ wanted: [Guess], _ database: MovieDatabase, _ genres: [Guess.Kind: [Int: String]], _ job: Job) {
        let group = DispatchGroup()
        let lock = NSLock()
        var (next, found): (Int, Int) = (0, 0)
        var failure: Error?
        func take() -> Guess? {
            lock.lock()
            defer { lock.unlock() }
            guard failure == nil, !job.isCancelled, next < wanted.count else { return nil }
            next += 1
            return wanted[next - 1]
        }
        for _ in 0..<min(Self.atOnce, wanted.count) {
            DispatchQueue.global(qos: .utility).async(group: group) {
                while let guess = take() {
                    do {
                        let title = try Self.find(guess, database, genres[guess.kind] ?? [:])
                        Work.main {
                            guard !job.isCancelled else { return }
                            self.matches?.entries[guess.key] = .init(title: title?.id, time: Date())
                            if let title {
                                self.matches?.titles[title.id] = title
                                found += 1
                            }
                            self.waiting -= 1
                            if self.waiting > 0, self.waiting % Self.showEvery == 0 {
                                self.save()
                                self.arrange()
                            }
                        }
                    } catch {
                        lock.lock()
                        failure = failure ?? error
                        lock.unlock()
                    }
                }
            }
        }
        group.notify(queue: .main) {
            guard !job.isCancelled else { return }
            self.finishLookUp(failure, found: found, of: wanted.count)
        }
    }

    private func finishLookUp(_ error: Error?, found: Int, of count: Int) {
        waiting = 0
        problem = error?.localizedDescription
        EventLog.shared.add("Titles: \(found) of \(count) found" + (error == nil ? "" : ", stopped, \((error as? MovieDatabase.Failure).map { "\($0)" } ?? "error")"))
        save()
        // What was not found as an episode can be looked up as a movie now.
        arrange { if error == nil { self.lookUp() } }
    }

    private static func find(_ guess: Guess, _ database: MovieDatabase, _ genres: [Int: String]) throws -> TitleSummary? {
        do {
            if guess.kind == .movie, let year = guess.releaseYear,
               let match = TitleMatch.best(for: guess, in: try database.search(guess.name, .movie, year: year, genres: genres)) { return match }
            for text in Title.queries(for: guess.name) {
                if let match = TitleMatch.best(for: guess, in: try database.search(text, guess.kind, genres: genres)) { return match }
                if guess.isStrict { return nil }
            }
            let name = Title.undivided(Title.bare(guess.name))
            // The Movie Database knows many titles in other languages. Its answer is then fetched again in English.
            guard let language = language(of: name),
                  let match = TitleMatch.best(for: guess, in: try database.search(name, guess.kind, language: language, genres: genres)) else { return nil }
            return try database.details(match.id).summary
        } catch MovieDatabase.Failure.unknown {
            // One odd name does not stop the others.
            return nil
        }
    }

    private static func language(of name: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(name)
        let guesses = recognizer.languageHypotheses(withMaximum: 5)
        guard let best = guesses.max(by: { $0.value < $1.value }), best.key != .english, best.value >= 0.5, guesses[.english, default: 0] < 0.2 else { return nil }
        return best.key.rawValue
    }

    /// Lists the episodes of shows that files were linked to by hand, and asks once for each title what it is about. The TV's filters use that.
    private func learnMore(_ database: MovieDatabase, _ job: Job) {
        guard let matches else { return }
        let (linked, known) = (catalogue.linked, catalogue.known.filter { matches.titles[$0]?.themes == nil }.sorted { $0.description < $1.description })
        let missing = linked.filter { matches.listed?[$0] == nil }
        guard !missing.isEmpty || !known.isEmpty else { return }
        Work.run({ () -> (listed: [TitleID: [ListedEpisode]], titles: [TitleID: TitleSummary]) in
            var listed: [TitleID: [ListedEpisode]] = [:]
            for id in missing where !job.isCancelled {
                guard let seasons = try? database.details(id).seasons else { continue }
                listed[id] = try? seasons.flatMap { season in
                    try database.episodes(id, season: season.number).map { ListedEpisode(season: season.number, number: $0.number, name: $0.name, aired: $0.aired) }
                }
            }
            var titles: [TitleID: TitleSummary] = [:]
            for id in known where !job.isCancelled { titles[id] = try? database.themes(id) }
            return (listed, titles)
        }) { found in
            guard !job.isCancelled, !found.listed.isEmpty || !found.titles.isEmpty else { return }
            let listed = self.matches?.listed ?? [:]
            self.matches?.listed = listed.merging(found.listed) { $1 }
            for (id, new) in found.titles {
                self.matches?.titles[id]?.themes = new.themes ?? []
                self.matches?.titles[id]?.language = new.language
            }
            self.save()
            self.arrange()
        }
    }

    /// Uses this title for the card's files from now on. Nil means that it is not in The Movie Database.
    func choose(_ title: TitleSummary?, for card: TitleCard) {
        if let title { matches?.titles[title.id] = title }
        for key in card.keys { matches?.entries[key] = .init(title: title?.id, time: Date(), isChosen: true) }
        save()
        arrange { self.lookUp() }
    }

    /// Movies and shows with this name, for choosing by hand. The closest come first.
    func search(_ text: String, done: @escaping (Result<[TitleSummary], Error>) -> Void) {
        let database = MovieDatabase(key: key)
        Work.attempt({
            let all = try [Guess.Kind.movie, .show].flatMap { try database.search(text, $0, genres: (try? database.genres($0)) ?? [:]) }
            return Array(TitleMatch.ranked(all, for: text).prefix(40))
        }, then: done)
    }

    // MARK: What comes next

    /// The next episodes of a show, also from other folders, or the videos after this one in its folder.
    func following(_ video: Video, limit: Int = 50) -> [Video] {
        catalogue.card(for: video.id)?.episodes(after: video, limit: limit, Model.shared.positions) ?? Array(Model.shared.library.following(video).prefix(limit))
    }

    /// Where a video carries on. The place belongs to the movie or episode, so it is kept when another file of it plays.
    func start(of video: Video) -> Double {
        var others: [FileID] = []
        let entry = catalogue.entry(for: video.id)
        if let card = catalogue.card(for: video.id), !card.isCollection {
            others = card.versions(season: entry?.season, episode: entry?.episodes.first).map(\.id)
            if let title = card.summary?.id, title.kind == .movie || entry?.place != nil { others.append(FileID(linked: title, entry?.place)) }
        } else if let title = video.id.linkedTitle, let card = catalogue.card(title.description) {
            others = card.versions(season: video.id.linkedPlace?.season, episode: video.id.linkedPlace?.episode).map(\.id)
        }
        return Model.shared.positions.start(of: video.id, or: others)
    }

    // MARK: Names

    func name(of video: Video) -> String { catalogue.name(of: video, episodes: names(for: video)) }
    func caption(for video: Video) -> Caption { catalogue.caption(for: video, episodes: names(for: video)) }

    /// The names of the episodes, when they have been loaded.
    private func names(for video: Video) -> [EpisodeDetails] {
        guard let id = video.id.linkedTitle ?? catalogue.card(for: video.id)?.summary?.id, let season = video.id.linkedPlace?.season ?? catalogue.entry(for: video.id)?.season else { return [] }
        return episodes[Self.name(id, season)] ?? []
    }

    // MARK: Marking as watched. The rules are the main app's, in `Marking`.

    /// What can be marked, from the lists of episodes that have been loaded so far.
    func marking(_ card: TitleCard, _ range: TitleCard.Range) -> Marking {
        let id = card.summary?.id
        return Marking(card, range, Model.shared.positions, seasons: seasons(id), today: Self.today, canAsk: !key.isEmpty) { list(id, $0) }
    }

    /// Marks a title or a part of it, also what is not in TorBox. The lists of episodes are loaded first. `done` gets what to say when one did not arrive.
    func mark(_ card: TitleCard, _ range: TitleCard.Range, watched: Bool, done: @escaping (String?) -> Void) {
        let finish = {
            let marking = self.marking(card, range)
            let files = marking.files(watched: watched)
            if !files.isEmpty { Model.shared.mark(files, watched: watched) }
            guard watched, !marking.isWhole else { return done(nil) }
            done(files.isEmpty ? "The list of episodes could not be loaded, so nothing was marked. Try again in a moment."
                : "The list of episodes could not be loaded in full, so some episodes were not marked. Try again in a moment.")
        }
        guard watched, let id = card.ownTitle, id.kind == .show else { return finish() }
        Work.run({ self.loadLists(id, for: range) }) { finish() }
    }

    /// Whether the poster has a tick. For a marked show that is not in TorBox, the lists of episodes are loaded when they are not here yet.
    func isDone(_ card: TitleCard) -> Bool {
        let id = card.summary?.id
        if let isDone = card.isDone(Model.shared.positions, seasons: seasons(id), today: Self.today, episodes: { list(id, $0) }) { return isDone }
        if let id, !key.isEmpty, asked.insert(id).inserted { Work.run({ self.loadLists(id, for: .all) }) { Change.titles.post() } }
        return false
    }

    /// The same for a title that need not be in the library.
    func isDone(_ title: TitleSummary) -> Bool { isDone(card(title)) }

    func card(_ title: TitleSummary) -> TitleCard {
        catalogue.card(title.id.description) ?? TitleCard(id: title.id.description, kind: title.id.kind, name: title.name, year: title.year, summary: title)
    }

    /// Loads the lists of a show that was started, so that its menus know whether all of it has been watched.
    func prepareMarks(_ card: TitleCard) {
        guard let id = card.ownTitle, id.kind == .show, marking(card, .all).offersUnwatched else { return }
        Work.run({ self.loadLists(id, for: .all) })
    }

    private func seasons(_ id: TitleID?) -> [Int]? { id.flatMap { details[$0] }?.seasons.map(\.number) }
    private func list(_ id: TitleID?, _ season: Int) -> [EpisodeDetails]? { id.flatMap { episodes[Self.name($0, season)] } }

    /// Waits for the answers, so it cannot run on the main thread.
    private func loadLists(_ id: TitleID, for range: TitleCard.Range) {
        let known: TitleDetails? = details(id)
        let wanted = Marking.seasons(for: range, of: known?.seasons.map(\.number)) ?? []
        // A few at a time, because a long show has dozens of seasons.
        let (line, room) = (DispatchGroup(), DispatchSemaphore(value: 4))
        for season in wanted {
            room.wait()
            DispatchQueue.global(qos: .userInitiated).async(group: line) {
                _ = self.episodeList(id, season: season)
                room.signal()
            }
        }
        line.wait()
    }

    /// The date on this device, as The Movie Database writes it.
    private static var today: String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Details

    private static func name(_ id: TitleID, _ season: Int) -> String { "\(id.kind.rawValue)-\(id.number)-\(season)" }

    /// What is on this device already comes first. It is refreshed after a week, so `done` can be called twice.
    func details(_ id: TitleID, done: @escaping (TitleDetails) -> Void) {
        if let known = details[id] { return done(known) }
        load("\(id.kind.rawValue)-\(id.number)", { try $0.details(id) }) { (value: TitleDetails) in
            self.details[id] = value
            done(value)
        }
    }

    func episodes(_ id: TitleID, season: Int, done: @escaping ([EpisodeDetails]) -> Void) {
        let name = Self.name(id, season)
        if let known = episodes[name] { return done(known) }
        load(name, { try $0.episodes(id, season: season) }) { (value: [EpisodeDetails]) in
            self.episodes[name] = value
            done(value)
        }
    }

    private func load<Value: Codable>(_ name: String, _ ask: @escaping (MovieDatabase) throws -> Value, done: @escaping (Value) -> Void) {
        let (file, key) = (SavedFile<Value>("titles/\(name)"), key)
        Work.run({ () -> Bool in
            if let saved = file.load() {
                DispatchQueue.main.async { done(saved) }
                if key.isEmpty || file.isNewer(than: Self.detailLife) { return true }
            }
            guard !key.isEmpty, let new = try? ask(MovieDatabase(key: key)) else { return false }
            file.save(new)
            DispatchQueue.main.async { done(new) }
            return true
        })
    }

    // MARK: Waiting for an answer. None of this can run on the main thread.

    /// What is known about a title, or nil when The Movie Database has to be asked and does not answer.
    func details(_ id: TitleID) -> TitleDetails? {
        if let known = Work.main({ details[id] }) { return known }
        guard let found: TitleDetails = read("\(id.kind.rawValue)-\(id.number)", { try $0.details(id) }) else { return nil }
        Work.main { details[id] = found }
        return found
    }

    func episodeList(_ id: TitleID, season: Int) -> [EpisodeDetails]? {
        let name = Self.name(id, season)
        if let known = Work.main({ episodes[name] }) { return known }
        guard let found: [EpisodeDetails] = read(name, { try $0.episodes(id, season: season) }) else { return nil }
        Work.main { episodes[name] = found }
        return found
    }

    private func read<Value: Codable>(_ name: String, _ ask: (MovieDatabase) throws -> Value) -> Value? {
        let (file, key) = (SavedFile<Value>("titles/\(name)"), Work.main { self.key })
        if key.isEmpty || file.isNewer(than: Self.detailLife), let saved = file.load() { return saved }
        guard !key.isEmpty, let new = try? ask(MovieDatabase(key: key)) else { return file.load() }
        file.save(new)
        return new
    }

    /// The name and pictures of a title, also when it is not in the library.
    func learn(_ id: TitleID) -> TitleSummary? { Work.main { matches?.titles[id] } ?? details(id)?.summary }

    /// For subtitles, and for addons that do not know The Movie Database's own number.
    func imdbID(_ id: TitleID) -> String? {
        let (known, key) = Work.main { (imdb[id], self.key) }
        if let known { return known }
        guard !key.isEmpty, let found = try? MovieDatabase(key: key).imdbID(id) else { return nil }
        Work.main { imdb[id] = found }
        return found
    }

    func explore(_ list: ExploreList, page: Int) throws -> ExplorePage {
        let (key, known) = Work.main { (self.key, genres) }
        let database = MovieDatabase(key: key)
        var names = known
        for kind in [Guess.Kind.movie, .show] where names[kind] == nil { names[kind] = try database.genres(kind) }
        if names != known { Work.main { genres = names } }
        return try database.explore(list, page: page, genres: names)
    }

    /// The matches as an Apple TV gets them.
    func forAppleTV(version: String) -> [MatchesForTV.Part] { matches.map { MatchesForTV.parts($0, version: version, movieKey: key) } ?? [] }
}
