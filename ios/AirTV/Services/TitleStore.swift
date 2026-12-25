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

    @ObservationIgnored private var library = Library()
    @ObservationIgnored private var matches = SavedFile<Matches>("matches").load() ?? Matches()
    private(set) var genres: [Guess.Kind: [Int: String]] = [:]
    /// Titles seen in Explore since the app opened, so that their pages can open.
    @ObservationIgnored private var seen: [TitleID: TitleSummary] = [:]
    @ObservationIgnored private var arranging: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var details: [TitleID: TitleDetails] = [:]
    @ObservationIgnored private var episodes: [String: [EpisodeDetails]] = [:]

    private static let atOnce = 6
    private static let showEvery = 40
    private static let detailLife: TimeInterval = 7 * 24 * 60 * 60

    private init() {}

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
        (details, episodes, seen) = ([:], [:], [:])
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
            if waiting == 0 { TVModel.shared.libraryChanged() }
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
            guard !wanted.isEmpty else { return TVModel.shared.libraryChanged() }
            do {
                let genres = try await allGenres(database)
                var (next, found) = (0, 0)
                try await withThrowingTaskGroup(of: Found.self) { group in
                    func addOne() {
                        guard next < wanted.count else { return }
                        let guess = wanted[next]
                        next += 1
                        group.addTask { Found(key: guess.key, title: try await Self.find(guess, database, genres[guess.kind] ?? [:])) }
                    }
                    for _ in 0..<Self.atOnce { addOne() }
                    while let one = try await group.next() {
                        try Task.checkCancellation()
                        matches.entries[one.key] = .init(title: one.title?.id, time: .now)
                        if let title = one.title {
                            matches.titles[title.id] = title
                            found += 1
                        }
                        waiting -= 1
                        if waiting > 0, waiting % Self.showEvery == 0 {
                            save()
                            await arrange()
                        }
                        addOne()
                    }
                }
                problem = nil
                EventLog.shared.add("Titles: \(found) of \(wanted.count) found")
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
        }
    }

    private struct Found: Sendable {
        var key: String
        var title: TitleSummary?
    }

    private nonisolated static func find(_ guess: Guess, _ database: MovieDatabase, _ genres: [Int: String]) async throws -> TitleSummary? {
        do {
            if guess.kind == .movie, let year = guess.year,
               let match = TitleMatch.best(for: guess, in: try await database.search(guess.name, .movie, year: year, genres: genres)) { return match }
            return TitleMatch.best(for: guess, in: try await database.search(guess.name, guess.kind, genres: genres))
        } catch MovieDatabase.Failure.unknown {
            // One odd name does not stop the others.
            return nil
        }
    }

    private func save() { SavedFile<Matches>("matches").save(matches) }

    /// Titles to choose from by hand.
    func search(_ text: String, _ kind: Guess.Kind) async throws -> [TitleSummary] {
        let database = MovieDatabase(key: key)
        return try await database.search(text, kind, genres: try await allGenres(database)[kind] ?? [:])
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

    func episodes(_ id: TitleID, season: Int) async -> [EpisodeDetails] {
        let name = "\(id.kind.rawValue)-\(id.number)-\(season)"
        let file: SavedFile<[EpisodeDetails]> = Self.file(name)
        let saved = episodes[name] ?? file.load()
        if let saved, file.isNewer(than: Self.detailLife) || key.isEmpty {
            episodes[name] = saved
            return saved
        }
        guard !key.isEmpty, let new = try? await MovieDatabase(key: key).episodes(id, season: season) else { return saved ?? [] }
        episodes[name] = new
        file.save(new)
        return new
    }
}
