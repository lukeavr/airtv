import SwiftUI

/// The library as movies and shows, with what The Movie Database says about them. Everything found is kept on this device.
@MainActor
@Observable
final class TitleStore {
    /// The one of the profile on the screen.
    static var shared: TitleStore { Homes.shared.current.titles }
    @ObservationIgnored private let home: Home

    private(set) var catalogue = Catalogue()
    /// The titles of the local library, with their files when TorBox has them.
    private(set) var localCards: [TitleCard]
    /// What the Library shows. Everything that belongs to files, such as Continue Watching and Trakt, uses the whole catalogue instead.
    var shown: [TitleCard] { home.local.source == .local ? localCards : catalogue.cards }
    /// The files have been arranged at least once.
    private(set) var isReady = false
    /// How many titles still have to be looked up.
    private(set) var waiting = 0
    private(set) var key: String
    private(set) var problem: String?
    /// Languages of names that iOS could translate after downloading them.
    private(set) var missingLanguages: Set<String> {
        didSet { UserDefaults.standard.set(missingLanguages.sorted(), forKey: home.choice("missingLanguages")) }
    }

    @ObservationIgnored private var library = Library()
    @ObservationIgnored private var matches: Matches
    @ObservationIgnored private let matchesFile: SavedFile<Matches>
    private(set) var genres: [Guess.Kind: [Int: String]] = [:]
    /// Titles seen in Explore since the app opened, so that their pages can open.
    @ObservationIgnored private var seen: [TitleID: TitleSummary] = [:]
    @ObservationIgnored private var arranging: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var learning: Task<Void, Never>?
    @ObservationIgnored private var details: [TitleID: TitleDetails] = [:]
    /// Marked shows whose lists of episodes have been asked for, for the tick on their posters.
    @ObservationIgnored private var asked: Set<TitleID> = []
    /// Not ignored, so that names on the screen follow when an episode's name arrives.
    private var episodes: [String: [EpisodeDetails]] = [:]

    private static let atOnce = 6
    private static let showEvery = 40
    /// Trakt allows 500 questions in five minutes, and keeping the history in step needs some of them.
    private nonisolated static let betweenTrakt = Duration.milliseconds(800)
    private static let detailLife: TimeInterval = 7 * 24 * 60 * 60

    init(_ home: Home) {
        self.home = home
        matchesFile = home.file("matches")
        matches = matchesFile.load() ?? Matches()
        key = Keychain.text(home.secret("tmdb")) ?? ""
        missingLanguages = Set(UserDefaults.standard.stringArray(forKey: home.choice("missingLanguages")) ?? [])
        localCards = home.local.library.cards(Catalogue())
        matches.useNewestRules()
    }

    // MARK: The key

    func useKey(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try await MovieDatabase(key: key).check()
        Keychain.set(key, for: home.secret("tmdb"))
        self.key = key
        problem = nil
        lookUp()
    }

    // MARK: A file with settings

    /// What the file gets: every match, with what The Movie Database says about the titles.
    var known: Matches { matches }

    /// Takes in the matches and the key of a file. The key is not checked here: The Movie Database says so when it is wrong.
    func restore(_ given: Matches?, key new: String?) {
        if let given {
            matches.restore(given)
            save()
        }
        if let new, new != key {
            Keychain.set(new, for: home.secret("tmdb"))
            key = new
            problem = nil
        }
        Task {
            await arrange()
            lookUp()
        }
    }

    func removeKey() {
        looking?.cancel()
        Keychain.set(nil as String?, for: home.secret("tmdb"))
        key = ""
        waiting = 0
        learning?.cancel()
    }

    func clear() {
        removeKey()
        arranging?.cancel()
        (matches, library, catalogue, isReady) = (Matches(), Library(), Catalogue(), false)
        (details, episodes, seen, asked, missingLanguages) = ([:], [:], [:], [], [])
        learning?.cancel()
        localCards = []
        matchesFile.delete()
        try? FileManager.default.removeItem(at: Self.folder)
        Pictures.clear()
    }

    // MARK: Matching

    func libraryChanged(_ library: Library) {
        self.library = library
        Task {
            await arrange()
            lookUp()
        }
    }

    private func arrange() async {
        arranging?.cancel()
        let (library, matches) = (library, matches)
        let task = Task {
            let made = await Task.detached(priority: .userInitiated) { Catalogue(library, matches) }.value
            guard !Task.isCancelled else { return }
            catalogue = made
            localCards = home.local.library.cards(made)
            isReady = true
            // A list that did not arrive is asked for again.
            asked = []
            if waiting == 0 {
                home.tv.libraryChanged()
                home.trakt.sync(after: 5)
            }
        }
        arranging = task
        await task.value
    }

    /// The local library has changed, here or on another device.
    func localChanged() {
        localCards = home.local.library.cards(catalogue)
        learnThemes()
    }

    /// Asks once for each title of the local library what it is about, for the filters. Lists in Explore do not say.
    private func learnThemes() {
        guard learning == nil, !key.isEmpty else { return }
        learning = Task {
            let database = MovieDatabase(key: key)
            while !Task.isCancelled, let entry = home.local.library.titles.first(where: { $0.themes == nil }) {
                if let known = matches.titles[entry.id], let themes = known.themes {
                    home.local.learn(entry.id, themes: themes, language: known.language)
                } else {
                    // Without an answer, it is asked again after the next change.
                    guard let found = try? await database.themes(entry.id), !Task.isCancelled else { break }
                    home.local.learn(entry.id, themes: found.themes ?? [], language: found.language)
                }
            }
            learning = nil
        }
    }

    /// Looks up every title that has not been looked up before, a few at a time.
    private func lookUp() {
        looking?.cancel()
        guard !key.isEmpty else { return }
        learnThemes()
        let database = MovieDatabase(key: key)
        looking = Task {
            let wanted = catalogue.guesses.filter { matches.needsLookup($0.key) }.map(\.value)
            waiting = wanted.count
            guard !wanted.isEmpty else {
                home.tv.libraryChanged()
                await listEpisodes()
                await addThemes(database)
                return await askTrakt(database)
            }
            do {
                let genres = try await allGenres(database)
                var (next, found, near) = (0, 0, 0)
                try await withThrowingTaskGroup(of: Found.self) { group in
                    func addOne() {
                        guard next < wanted.count else { return }
                        let guess = wanted[next]
                        next += 1
                        group.addTask { try await Self.find(guess, database, genres[guess.kind] ?? [:]) }
                    }
                    for _ in 0..<Self.atOnce { addOne() }
                    while let one = try await group.next() {
                        try Task.checkCancellation()
                        matches.entries[one.key] = .init(title: one.title?.id, time: .now)
                        if let title = one.title {
                            matches.titles[title.id] = title
                            found += 1
                        } else if one.hadResults {
                            near += 1
                        }
                        if let language = one.missingLanguage { missingLanguages.insert(language) }
                        waiting -= 1
                        if waiting > 0, waiting % Self.showEvery == 0 {
                            save()
                            await arrange()
                        }
                        addOne()
                    }
                }
                problem = nil
                EventLog.shared.add("Titles: \(found) of \(wanted.count) found, \(near) had other results, \(wanted.count - found - near) had none")
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
                EventLog.shared.add("Titles: stopped, \(error is MovieDatabase.Failure ? "\(error)" : "error")")
            }
            waiting = 0
            save()
            await arrange()
            // What was not found as an episode can be looked up as a movie now.
            if problem == nil, !Task.isCancelled { lookUp() }
        }
    }

    /// Lists the episodes of shows that files were linked to by hand, so that those files find their season and episode.
    private func listEpisodes() async {
        var listed: [TitleID: [ListedEpisode]] = [:]
        for id in catalogue.linked {
            // Without an answer, the list from before stays.
            listed[id] = matches.listed?[id]
            guard let seasons = await details(id)?.seasons else { continue }
            var all: [ListedEpisode]? = []
            for season in seasons {
                guard !Task.isCancelled else { return }
                guard let episodes = await episodeList(id, season: season.number) else {
                    all = nil
                    break
                }
                all?.append(contentsOf: episodes.map { .init(season: season.number, number: $0.number, name: $0.name, aired: $0.aired) })
            }
            if let all { listed[id] = all }
        }
        guard !Task.isCancelled, listed != matches.listed ?? [:] else { return }
        matches.listed = listed
        save()
        await arrange()
    }

    /// Asks once for each title what it is about and which language it was made in, for the filters. Searches do not say.
    private func addThemes(_ database: MovieDatabase) async {
        let wanted = catalogue.known.filter { matches.titles[$0]?.themes == nil }.sorted { $0.description < $1.description }
        guard !wanted.isEmpty else { return }
        for start in stride(from: 0, to: wanted.count, by: Self.atOnce) {
            let some = wanted[start..<min(start + Self.atOnce, wanted.count)]
            let found = await withTaskGroup(of: (TitleID, TitleSummary?).self) { group in
                for id in some { group.addTask { (id, try? await database.themes(id)) } }
                return await group.reduce(into: [TitleID: TitleSummary]()) { $0[$1.0] = $1.1 }
            }
            guard !Task.isCancelled else { return }
            for (id, new) in found {
                matches.titles[id]?.themes = new.themes ?? []
                matches.titles[id]?.language = new.language
            }
        }
        save()
        await arrange()
    }

    /// Looks up in Trakt what The Movie Database did not match. This goes on in the background, slowly enough for Trakt's limits.
    private func askTrakt(_ database: MovieDatabase) async {
        guard !Task.isCancelled, let trakt = home.trakt.finder else { return }
        let wanted = catalogue.guesses.filter { matches.needsTrakt($0.key) }.sorted { $0.key < $1.key }
        guard !wanted.isEmpty else { return }
        var (asked, found) = (0, 0)
        do {
            for (key, guess) in wanted {
                let match = try await Self.find(guess, trakt)
                // What people read comes from The Movie Database, as for every other title.
                var title: TitleSummary?
                if let match {
                    do { title = try await database.details(match.id).summary } catch MovieDatabase.Failure.unknown {}
                }
                try Task.checkCancellation()
                asked += 1
                if let title {
                    matches.titles[title.id] = title
                    matches.entries[key] = .init(title: title.id, time: .now, askedTrakt: true)
                    found += 1
                } else {
                    matches.entries[key]?.askedTrakt = true
                }
                if asked % Self.showEvery == 0 { save() }
            }
        } catch {
            if !Task.isCancelled { EventLog.shared.add("Titles: Trakt stopped, \((error as? TraktFailure).map { "\($0)" } ?? "error")") }
        }
        save()
        guard asked > 0 else { return }
        EventLog.shared.add("Titles: Trakt found \(found) of \(asked) that were left")
        guard found > 0, !Task.isCancelled else { return }
        await arrange()
        await addThemes(database)
    }

    private nonisolated static func find(_ guess: Guess, _ trakt: TraktClient) async throws -> TitleSummary? {
        try await Task.sleep(for: betweenTrakt)
        if let match = TitleMatch.byOtherName(for: guess, in: try await trakt.search(Title.undivided(guess.name), guess.kind, exact: true)) { return match }
        let bare = Title.undivided(Title.bare(guess.name))
        guard !guess.isStrict, !bare.isEmpty else { return nil }
        try await Task.sleep(for: betweenTrakt)
        return TitleMatch.best(for: guess, in: try await trakt.search(bare, guess.kind, exact: false))
    }

    private struct Found: Sendable {
        var key: String
        var title: TitleSummary?
        var missingLanguage: String?
        /// The Movie Database had something, but nothing close enough.
        var hadResults = false
    }

    private nonisolated static func find(_ guess: Guess, _ database: MovieDatabase, _ genres: [Int: String]) async throws -> Found {
        var found = Found(key: guess.key)
        func best(_ results: [TitleSummary]) -> TitleSummary? {
            if !results.isEmpty { found.hadResults = true }
            return TitleMatch.best(for: guess, in: results)
        }
        do {
            if guess.kind == .movie, let year = guess.releaseYear,
               let match = best(try await database.search(guess.name, .movie, year: year, genres: genres)) {
                found.title = match
                return found
            }
            for text in Title.queries(for: guess.name) {
                if let match = best(try await database.search(text, guess.kind, genres: genres)) {
                    found.title = match
                    return found
                }
                if guess.isStrict { return found }
            }
            let name = Title.undivided(Title.bare(guess.name))
            guard let language = Translator.language(of: name) else { return found }
            // The Movie Database knows many titles in other languages. Its answer is then fetched again in English.
            if let match = best(try await database.search(name, guess.kind, language: language, genres: genres)) {
                found.title = try await database.details(match.id).summary
                return found
            }
            let (english, isMissing) = await Translator.translate(name, from: language)
            if isMissing { found.missingLanguage = language }
            guard let english else { return found }
            var translated = guess
            translated.name = english
            for text in Title.queries(for: english).prefix(2) where found.title == nil {
                found.title = TitleMatch.best(for: translated, in: try await database.search(text, guess.kind, genres: genres))
            }
        } catch MovieDatabase.Failure.unknown {
            // One odd name does not stop the others.
        }
        return found
    }

    /// A language has been downloaded, so names in it can be tried again.
    func canTranslate(_ language: String) async {
        missingLanguages.remove(language)
        for (key, guess) in catalogue.guesses where matches.entries[key]?.title == nil && matches.entries[key]?.isChosen != true
            && Translator.language(of: Title.undivided(Title.bare(guess.name))) == language {
            matches.entries[key] = nil
        }
        lookUp()
    }

    private func save() { matchesFile.save(matches) }

    #if os(tvOS)
    /// Takes in what a paired iPad or iPhone found, so that both show the same titles. What was chosen by hand there counts here too.
    func take(_ part: MatchesForTV.Part) async {
        if !part.movieKey.isEmpty, part.movieKey != key {
            Keychain.set(part.movieKey, for: home.secret("tmdb"))
            key = part.movieKey
            problem = nil
        }
        matches.merge(part)
        guard part.part == part.parts - 1 else { return }
        save()
        await arrange()
        lookUp()
    }
    #else
    /// The matches as an Apple TV gets them.
    func forAppleTV(version: String) -> [MatchesForTV.Part] { MatchesForTV.parts(matches, version: version, movieKey: key) }
    #endif

    /// Movies and shows whose names share words with the card, or with one of its files. The closest come first.
    func suggestions(for card: TitleCard) async throws -> [TitleSummary] {
        let file = card.entries.first.map { Title.undated(Title.spaced(($0.video.fileName as NSString).deletingPathExtension)).text } ?? ""
        let names = [card.name, Title.undivided(Title.bare(file))]
        var texts = names.flatMap { Title.queries(for: $0) }
        if let language = Translator.language(of: names[0]), let english = await Translator.translate(names[0], from: language).name { texts.insert(english, at: 0) }
        // Single words come last, the longest first, because they say most.
        let words: [String] = names.flatMap { Guess.plain($0).split(separator: " ").map(String.init) }
        let telling: Set<String> = Set(words).filter { $0.count > 3 && !$0.allSatisfy(\.isNumber) }
        texts += telling.sorted { ($0.count, $1) > ($1.count, $0) }.prefix(4)
        var (tried, found): (Set<String>, [TitleID: TitleSummary]) = ([], [:])
        for text in texts where found.count < 20 && tried.insert(text.lowercased()).inserted {
            for title in try await explore(.search(text), page: 1).titles { found[title.id] = title }
        }
        return Array(TitleMatch.ranked(Array(found.values), for: card.name).prefix(20))
    }

    private func allGenres(_ database: MovieDatabase) async throws -> [Guess.Kind: [Int: String]] {
        for kind in [Guess.Kind.movie, .show] where genres[kind] == nil { genres[kind] = try await database.genres(kind) }
        return genres
    }

    /// Uses this title for the card's files from now on. Nil means that it is not in The Movie Database.
    func choose(_ title: TitleSummary?, for card: TitleCard) async {
        if let title { matches.titles[title.id] = title }
        for key in card.keys { matches.entries[key] = .init(title: title?.id, time: .now, isChosen: true) }
        save()
        await arrange()
        lookUp()
    }

    // MARK: Explore

    func explore(_ list: ExploreList, page: Int) async throws -> ExplorePage {
        let database = MovieDatabase(key: key)
        let found = try await database.explore(list, page: page, genres: try await allGenres(database))
        for title in found.titles { seen[title.id] = title }
        return found
    }

    // MARK: What comes next

    /// The next episodes of a show, also from other folders, or the videos after this one in its folder.
    func following(_ video: Video, limit: Int = 50) -> [Video] {
        let positions = home.app.positions
        return catalogue.card(for: video.id)?.episodes(after: video, limit: limit, positions) ?? Array(home.app.library.following(video).prefix(limit))
    }

    func next(after video: Video) -> SkipPart.Next {
        if following(video, limit: 1).isEmpty { return .nothing }
        return catalogue.card(for: video.id)?.kind == .show && catalogue.entry(for: video.id)?.season != nil ? .episode : .video
    }

    // MARK: Marking as watched

    /// What can be marked, from the lists of episodes that have been loaded so far.
    func marking(_ card: TitleCard, _ range: TitleCard.Range) -> Marking {
        let id = card.summary?.id
        return Marking(card, range, home.app.positions, seasons: seasons(id), today: Self.today, canAsk: !key.isEmpty) { season in list(id, season) }
    }

    /// Marks a title or a part of it, also what is not in TorBox. The lists of episodes are loaded first. Returns what to say when one did not arrive.
    func mark(_ card: TitleCard, _ range: TitleCard.Range, watched: Bool) async -> String? {
        if watched, let id = card.ownTitle, id.kind == .show { await loadLists(id, for: range) }
        let marking = marking(card, range)
        let files = marking.files(watched: watched)
        if !files.isEmpty { home.app.mark(files, watched: watched) }
        guard watched, !marking.isWhole else { return nil }
        return files.isEmpty ? "The list of episodes could not be loaded, so nothing was marked. Try again in a moment."
            : "The list of episodes could not be loaded in full, so some episodes were not marked. Try again in a moment."
    }

    /// Whether the poster has a tick. For a marked show that is not in TorBox, the lists of episodes are loaded when they are not here yet.
    func isDone(_ card: TitleCard) -> Bool {
        let id = card.summary?.id
        if let isDone = card.isDone(home.app.positions, seasons: seasons(id), today: Self.today, episodes: { list(id, $0) }) { return isDone }
        if let id, !key.isEmpty, asked.insert(id).inserted { Task { await loadLists(id, for: .all) } }
        return false
    }

    /// Loads the lists of a show that was started, so that its menus know whether all of it has been watched.
    func prepareMarks(_ card: TitleCard) async {
        guard let id = card.ownTitle, id.kind == .show, marking(card, .all).offersUnwatched else { return }
        await loadLists(id, for: .all)
    }

    /// Changes when a list of episodes arrives. Reading it makes a view that draws its ticks later follow along.
    var loadedLists: Int { episodes.count }

    private func seasons(_ id: TitleID?) -> [Int]? { id.flatMap { details[$0] }?.seasons.map(\.number) }
    private func list(_ id: TitleID?, _ season: Int) -> [EpisodeDetails]? { id.flatMap { episodes[Self.name($0, season)] } }

    private func loadLists(_ id: TitleID, for range: TitleCard.Range) async {
        let wanted = Marking.seasons(for: range, of: await details(id)?.seasons.map(\.number)) ?? []
        await withTaskGroup(of: Void.self) { group in
            for season in wanted { group.addTask { _ = await self.episodeList(id, season: season) } }
        }
    }

    /// The date on this device, as The Movie Database writes it.
    private static var today: String {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: .now)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: Names

    /// The name of a movie or an episode, or the file's own name when it is not known.
    func name(of video: Video) -> String { catalogue.name(of: video, episodes: episodes(for: video)) }
    func caption(for video: Video) -> Caption { catalogue.caption(for: video, episodes: episodes(for: video)) }

    /// The names of the episodes, when they have been loaded.
    private func episodes(for video: Video) -> [EpisodeDetails] {
        guard let id = video.id.linkedTitle ?? catalogue.card(for: video.id)?.summary?.id, let season = place(of: video)?.season else { return [] }
        return episodes[Self.name(id, season)] ?? []
    }

    /// The name of an episode, when its season has been loaded. This only reads what is already on this device.
    func episodeName(_ id: TitleID, _ place: TitleCard.Place) -> String? {
        guard let name = episodes[Self.name(id, place.season)]?.first(where: { $0.number == place.episode })?.name, !name.isEmpty else { return nil }
        return name
    }

    /// The card in the library, or one without files for a title of the local library or of Explore.
    func card(_ id: String) -> TitleCard? {
        catalogue.card(id) ?? TitleID(id).flatMap { seen[$0] ?? home.local.library[$0]?.summary }.map { title in
            TitleCard(id: id, kind: title.id.kind, name: title.name, year: title.year, summary: title)
        }
    }

    /// The movie or show that a video belongs to, also when it plays through an addon's own link. Nil for a video of a folder.
    func card(of video: Video) -> TitleCard? {
        if let id = video.id.linkedTitle {
            return card(id.description) ?? TitleCard(id: id.description, kind: id.kind, name: video.folderName)
        }
        return catalogue.card(for: video.id).flatMap { $0.isCollection ? nil : $0 }
    }

    func place(of video: Video) -> TitleCard.Place? { video.id.linkedPlace ?? catalogue.entry(for: video.id)?.place }

    /// Where a video carries on. The place belongs to the movie or episode, so it is kept when it plays from another file or addon.
    func start(of video: Video) -> Double {
        let (positions, stremio) = (home.app.positions, home.stremio)
        var others: [FileID] = []
        let entry = catalogue.entry(for: video.id)
        if let card = catalogue.card(for: video.id), !card.isCollection {
            others += card.versions(season: entry?.season, episode: entry?.episodes.first).map(\.id)
        }
        // What the library could not match is still known by the addon it came from.
        let source = stremio.source(of: video.id)
        if let title = video.id.linkedTitle ?? source.flatMap({ TitleID($0.id) }) ?? card(of: video)?.summary?.id {
            let place = place(of: video) ?? source?.place
            if title.kind == .movie || place != nil {
                others.append(FileID(linked: title, place))
                others += stremio.files(of: title, place)
                others += catalogue.cards.first { $0.id == title.description && !$0.isCollection }?.versions(season: place?.season, episode: place?.episode).map(\.id) ?? []
            }
        }
        return positions.start(of: video.id, or: others)
    }

    /// Looks up a show that is not in the library, so that its page can open and its picture shows.
    @discardableResult
    func learn(_ id: TitleID) async -> TitleSummary? {
        if let known = catalogue.card(id.description)?.summary ?? seen[id] ?? home.local.library[id]?.summary { return known }
        guard let found = await details(id)?.summary else { return nil }
        seen[id] = found
        return found
    }

    // MARK: Details

    private static let folder = URL.airTV.appending(path: "titles")
    private static func file<Value: Codable>(_ name: String) -> SavedFile<Value> { SavedFile("titles/\(name)") }

    /// What is already on this device comes first. It is refreshed after a week.
    func details(_ id: TitleID) async -> TitleDetails? {
        let file: SavedFile<TitleDetails> = Self.file("\(id.kind.rawValue)-\(id.number)")
        let saved = details[id] ?? file.load()
        if let saved, file.isNewer(than: Self.detailLife) || key.isEmpty {
            details[id] = saved
            return saved
        }
        guard !key.isEmpty, let new = try? await MovieDatabase(key: key).details(id) else {
            // An old copy is better than none.
            details[id] = saved
            return saved
        }
        details[id] = new
        file.save(new)
        return new
    }

    private static func name(_ id: TitleID, _ season: Int) -> String { "\(id.kind.rawValue)-\(id.number)-\(season)" }

    func episodes(_ id: TitleID, season: Int) async -> [EpisodeDetails] {
        let name = Self.name(id, season)
        let file: SavedFile<[EpisodeDetails]> = Self.file(name)
        let saved = episodes[name] ?? file.load()
        if let saved, file.isNewer(than: Self.detailLife) || key.isEmpty {
            if episodes[name] == nil { episodes[name] = saved }
            return saved
        }
        guard !key.isEmpty, let new = try? await MovieDatabase(key: key).episodes(id, season: season) else { return saved ?? [] }
        episodes[name] = new
        file.save(new)
        return new
    }

    /// The episodes of one season, or nil when The Movie Database could not be read and none are saved on this device.
    func episodeList(_ id: TitleID, season: Int) async -> [EpisodeDetails]? {
        let name = Self.name(id, season)
        let file: SavedFile<[EpisodeDetails]> = Self.file(name)
        let saved = episodes[name] ?? file.load()
        if let saved, file.isNewer(than: Self.detailLife) || key.isEmpty {
            if episodes[name] == nil { episodes[name] = saved }
            return saved
        }
        guard !key.isEmpty else { return saved }
        guard let new = try? await MovieDatabase(key: key).episodes(id, season: season) else {
            if let saved, episodes[name] == nil { episodes[name] = saved }
            return saved
        }
        episodes[name] = new
        file.save(new)
        return new
    }
}
