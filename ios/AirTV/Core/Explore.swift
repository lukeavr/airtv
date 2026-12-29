import Foundation

/// A list of titles to look around in. The Movie Database supplies them, whether or not they are in TorBox.
enum ExploreList: Hashable, Sendable {
    struct Filter: Hashable, Sendable {
        var kind: Guess.Kind
        /// The Movie Database's number for the genre.
        var genre: Int?
        /// The first year of ten, such as 1970.
        var decade: Int?
        /// One of `themes`.
        var theme: String?
        /// The lowest rating, from 0 to 10.
        var rating: Int?
        /// The language it was made in, such as `en`.
        var language: String?
        /// The `id` of a `Provider`.
        var provider: String?

        /// Nothing narrowed down. The kind and the provider stay, because they are what the page is about.
        var cleared: Filter { Filter(kind: kind, provider: provider) }

        /// The same for the other kind. Movies and shows have different genres.
        func with(_ kind: Guess.Kind) -> Filter {
            var changed = self
            (changed.kind, changed.genre) = (kind, kind == self.kind ? genre : nil)
            return changed
        }

        /// The same at another provider, which may have only shows.
        func with(_ provider: Provider) -> Filter {
            var changed = provider.has(kind) ? self : with(.show)
            changed.provider = provider.id
            return changed
        }
    }

    /// Themes to choose from, by The Movie Database's own names. The TV has the same list in explore.ts.
    static let themes = [
        "alien", "artificial intelligence", "based on novel or book", "based on true story", "christmas", "coming of age", "dinosaur", "dystopia",
        "friendship", "ghost", "heist", "high school", "magic", "martial arts", "monster", "murder", "musical", "ocean", "pirate",
        "post-apocalyptic future", "revenge", "road trip", "robot", "serial killer", "space travel", "sports", "spy", "superhero", "survival",
        "time travel", "vampire", "war", "world war ii", "zombie",
    ]
    static let languages = ["en", "af", "zu", "ar", "zh", "da", "nl", "fr", "de", "hi", "it", "ja", "ko", "no", "pl", "pt", "ru", "es", "sv", "tr"]
    static let ratings = [8, 7, 6, 5]

    case trending(Guess.Kind)
    case inCinemas
    case topRated(Guess.Kind)
    case atHome, comingSoon, newEpisodes
    /// Well rated, and seen by few.
    case gems(Guess.Kind)
    /// Titles that people liked together with this one.
    case like(TitleID, name: String)
    case browse(Filter)
    case search(String)

    /// The rows on the Explore page.
    static func rows(watched: [TitleSummary]) -> [ExploreList] {
        [.trending(.movie), .trending(.show)] + watched.map { .like($0.id, name: $0.name) }
            + [.inCinemas, .atHome, .comingSoon, .newEpisodes, .topRated(.movie), .topRated(.show), .gems(.movie), .gems(.show)]
    }

    /// The titles watched last, which other titles can be like.
    static func watched(_ catalogue: Catalogue, _ positions: Positions, count: Int = 2) -> [TitleSummary] {
        let last = catalogue.cards.compactMap { card -> (title: TitleSummary, time: Double)? in
            guard let title = card.summary, !card.isCollection else { return nil }
            let records = card.entries.compactMap { positions[$0.video.id] }.filter { $0.watched || $0.position >= 60 }
            return records.map(\.changed).max().map { (title, $0) }
        }
        var seen: Set<TitleID> = []
        return Array(last.sorted { $0.time > $1.time }.map(\.title).filter { seen.insert($0.id).inserted }.prefix(count))
    }

    var title: String {
        switch self {
        case .trending(.movie): "Movies people are watching"
        case .trending(.show): "TV shows people are watching"
        case .inCinemas: "In cinemas"
        case .topRated(.movie): "Highest rated movies"
        case .topRated(.show): "Highest rated TV shows"
        case .atHome: "New to watch at home"
        case .comingSoon: "Coming soon"
        case .newEpisodes: "New episodes this week"
        case .gems(.movie): "Hidden gems: movies"
        case .gems(.show): "Hidden gems: TV shows"
        case .like(_, let name): "Because you watched \(name)"
        case .browse(let filter): filter.provider.flatMap(Provider.named)?.name ?? (filter.kind == .movie ? "Browse movies" : "Browse TV shows")
        case .search: "Search"
        }
    }

    /// Nil when movies and shows come mixed, each marked with its own kind.
    var kind: Guess.Kind? {
        switch self {
        case .trending(let kind), .topRated(let kind), .gems(let kind): kind
        case .inCinemas, .atHome, .comingSoon: .movie
        case .newEpisodes: .show
        case .like(let title, _): title.kind
        case .browse(let filter): filter.kind
        case .search: nil
        }
    }

    /// The address and options of a request. The TV has the same list in moviedb.ts. `theme` is the number of the chosen theme.
    func request(page: Int, theme: Int? = nil, now: Date = .now) -> (path: String, items: [String: String]) {
        var items = ["page": String(page)]
        switch self {
        case .trending(let kind): return ("trending/\(kind.path)/week", items)
        case .inCinemas: return ("movie/now_playing", items)
        case .topRated(let kind): return ("\(kind.path)/top_rated", items)
        case .newEpisodes: return ("tv/on_the_air", items)
        case .like(let title, _): return ("\(title.kind.path)/\(title.number)/recommendations", items)
        case .atHome:
            items["sort_by"] = "popularity.desc"
            items["include_adult"] = "false"
            // Digital releases and discs. Dates are for one country, and the United States has the most.
            items["with_release_type"] = "4|5"
            items["region"] = "US"
            items["release_date.gte"] = Self.day(now, after: -90)
            items["release_date.lte"] = Self.day(now, after: 0)
            return ("discover/movie", items)
        case .comingSoon:
            items["sort_by"] = "popularity.desc"
            items["include_adult"] = "false"
            items["primary_release_date.gte"] = Self.day(now, after: 1)
            items["primary_release_date.lte"] = Self.day(now, after: 120)
            return ("discover/movie", items)
        case .gems(let kind):
            items["sort_by"] = "vote_average.desc"
            items["include_adult"] = "false"
            items["vote_average.gte"] = "7.3"
            items["vote_count.gte"] = "150"
            items["vote_count.lte"] = "900"
            return ("discover/\(kind.path)", items)
        case .search(let text):
            items["query"] = text
            items["include_adult"] = "false"
            return ("search/multi", items)
        case .browse(let filter):
            items["sort_by"] = "popularity.desc"
            items["include_adult"] = "false"
            if let genre = filter.genre { items["with_genres"] = String(genre) }
            if let decade = filter.decade {
                let date = filter.kind == .movie ? "primary_release_date" : "first_air_date"
                items["\(date).gte"] = "\(decade)-01-01"
                items["\(date).lte"] = "\(decade + 9)-12-31"
            }
            if let theme { items["with_keywords"] = String(theme) }
            if let language = filter.language { items["with_original_language"] = language }
            if let provider = filter.provider.flatMap(Provider.named) { items.merge(provider.items(filter.kind)) { $1 } }
            if let rating = filter.rating {
                items["vote_average.gte"] = String(rating)
                // A handful of votes says little.
                items["vote_count.gte"] = "50"
            }
            return ("discover/\(filter.kind.path)", items)
        }
    }

    /// A date such as 2026-12-25.
    private static func day(_ now: Date, after days: Int) -> String {
        (now + Double(days) * 24 * 60 * 60).formatted(.iso8601.year().month().day())
    }

    /// Newest first, back to the 1920s.
    static func decades(until year: Int = Calendar(identifier: .gregorian).component(.year, from: .now)) -> [Int] {
        stride(from: year / 10 * 10, through: 1920, by: -10).map { $0 }
    }
}

extension Guess.Kind {
    /// What The Movie Database calls it in addresses.
    var path: String { self == .movie ? "movie" : "tv" }
}

struct ExplorePage: Equatable, Sendable {
    var titles: [TitleSummary]
    var hasMore: Bool
}
