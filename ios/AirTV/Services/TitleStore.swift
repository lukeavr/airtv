import SwiftUI

/// The library as movies and shows, with what The Movie Database says about them. Everything found is kept on this device.
@MainActor
@Observable
final class TitleStore {
    static let shared = TitleStore()

    private(set) var catalogue = Catalogue()
    /// The files have been arranged at least once.
    private(set) var isReady = false
    /// How many titles still have to be looked up.
    private(set) var waiting = 0
    private(set) var key = Keychain.text("tmdb") ?? ""
    private(set) var problem: String?
    /// Languages of names that iOS could translate after downloading them.
    private(set) var missingLanguages = Set(UserDefaults.standard.stringArray(forKey: "missingLanguages") ?? []) {
        didSet { UserDefaults.standard.set(missingLanguages.sorted(), forKey: "missingLanguages") }
    }

    @ObservationIgnored private var library = Library()
    @ObservationIgnored private var matches = SavedFile<Matches>("matches").load() ?? Matches()
    private(set) var genres: [Guess.Kind: [Int: String]] = [:]
    /// Titles seen in Explore since the app opened, so that their pages can open.
    @ObservationIgnored private var seen: [TitleID: TitleSummary] = [:]
    @ObservationIgnored private var arranging: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var details: [TitleID: TitleDetails] = [:]
    /// Not ignored, so that names on the screen follow when an episode's name arrives.
    private var episodes: [String: [EpisodeDetails]] = [:]

    private static let atOnce = 6
    private static let showEvery = 40
    private static let detailLife: TimeInterval = 7 * 24 * 60 * 60

    private init() { matches.useNewestRules() }

    // MARK: The key

    func useKey(_ text: String) async throws {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try await MovieDatabase(key: key).check()
        Keychain.set(key, for: "tmdb")
        self.key = key
        problem = nil
        lookUp()
    }

    func removeKey() {
        looking?.cancel()
        Keychain.set(nil as String?, for: "tmdb")
        key = ""
        waiting = 0
    }

    func clear() {
        removeKey()
        arranging?.cancel()
        (matches, library, catalogue, isReady) = (Matches(), Library(), Catalogue(), false)
        (details, episodes, seen, missingLanguages) = ([:], [:], [:], [])
        SavedFile<Matches>("matches").delete()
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
            isReady = true
            if waiting == 0 {
                TVModel.shared.libraryChanged()
                TraktStore.shared.sync(after: 5)
            }
        }
        arranging = task
        await task.value
    }

    /// Looks up every title that has not been looked up before, a few at a time.
    private func lookUp() {
        looking?.cancel()
        guard !key.isEmpty else { return }
        let database = MovieDatabase(key: key)
        looking = Task {
            let wanted = catalogue.guesses.filter { matches.needsLookup($0.key) }.map(\.value)
            waiting = wanted.count
            guard !wanted.isEmpty else {
                TVModel.shared.libraryChanged()
                return await addThemes(database)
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

    private func save() { SavedFile<Matches>("matches").save(matches) }

    /// Movies and shows whose names share words with the card, or with one of its files. The closest come first.
    func suggestions(for card: TitleCard) async throws -> [TitleSummary] {
        let file = card.entries.first.map { Title.undated(Title.spaced(($0.video.fileName as NSString).deletingPathExtension)).text } ?? ""
        let names = [card.name, Title.undivided(Title.bare(file))]
        var texts = names.flatMap { Title.queries(for: $0) }
        if let language = Translator.language(of: names[0]), let english = await Translator.translate(names[0], from: language).name { texts.insert(english, at: 0) }
        // Single words come last, the longest first, because they say most.
        texts += Set(names.flatMap { Guess.plain($0).split(separator: " ") }).filter { $0.count > 3 && !$0.allSatisfy(\.isNumber) }
            .sorted { ($0.count, $1) > ($1.count, $0) }.prefix(4).map(String.init)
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
    }

    // MARK: Explore

    func explore(_ list: ExploreList, page: Int) async throws -> ExplorePage {
        let database = MovieDatabase(key: key)
        let found = try await database.explore(list, page: page, genres: try await allGenres(database))
        for title in found.titles { seen[title.id] = title }
        return found
    }

    // MARK: Names

    /// The name of a movie or an episode, or the file's own name when it is not known.
    func name(of video: Video) -> String { catalogue.name(of: video, episodes: episodes(for: video)) }
    func caption(for video: Video) -> Caption { catalogue.caption(for: video, episodes: episodes(for: video)) }

    /// The names of the episodes, when they have been loaded.
    private func episodes(for video: Video) -> [EpisodeDetails] {
        guard let id = catalogue.card(for: video.id)?.summary?.id, let season = catalogue.entry(for: video.id)?.season else { return [] }
        return episodes[Self.name(id, season)] ?? []
    }

    /// The card in the library, or one without files for a title that was found in Explore.
    func card(_ id: String) -> TitleCard? {
        catalogue.card(id) ?? TitleID(id).flatMap { seen[$0] }.map { title in
            TitleCard(id: id, kind: title.id.kind, name: title.name, year: title.year, summary: title)
        }
    }

    // MARK: Details

    private static let folder = URL.applicationSupportDirectory.appending(path: "titles")
    private static func file<Value: Codable>(_ name: String) -> SavedFile<Value> { SavedFile("titles/\(name)") }

    /// What is already on this device comes first. It is refreshed after a week.
    func details(_ id: TitleID) async -> TitleDetails? {
        let file: SavedFile<TitleDetails> = Self.file("\(id.kind.rawValue)-\(id.number)")
        let saved = details[id] ?? file.load()
        if let saved, file.isNewer(than: Self.detailLife) || key.isEmpty {
            details[id] = saved
            return saved
        }
        guard !key.isEmpty, let new = try? await MovieDatabase(key: key).details(id) else { return saved }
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
}
