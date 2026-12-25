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
    case browse(Filter)
    case search(String)

    /// The rows on the Explore page.
    static let rows: [ExploreList] = [.trending(.movie), .trending(.show), .inCinemas, .topRated(.movie), .topRated(.show)]

    var title: String {
        switch self {
        case .trending(.movie): "Movies people are watching"
        case .trending(.show): "TV shows people are watching"
        case .inCinemas: "In cinemas"
        case .topRated(.movie): "Highest rated movies"
        case .topRated(.show): "Highest rated TV shows"
        case .browse(let filter): filter.kind == .movie ? "Browse movies" : "Browse TV shows"
        case .search: "Search"
        }
    }

    /// Nil when movies and shows come mixed, each marked with its own kind.
    var kind: Guess.Kind? {
        switch self {
        case .trending(let kind), .topRated(let kind): kind
        case .inCinemas: .movie
        case .browse(let filter): filter.kind
        case .search: nil
        }
    }

    /// The address and options of a request. The TV has the same list in moviedb.ts. `theme` is the number of the chosen theme.
    func request(page: Int, theme: Int? = nil) -> (path: String, items: [String: String]) {
        var items = ["page": String(page)]
        switch self {
        case .trending(let kind): return ("trending/\(kind.path)/week", items)
        case .inCinemas: return ("movie/now_playing", items)
        case .topRated(let kind): return ("\(kind.path)/top_rated", items)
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
            if let rating = filter.rating {
                items["vote_average.gte"] = String(rating)
                // A handful of votes says little.
                items["vote_count.gte"] = "50"
            }
            return ("discover/\(filter.kind.path)", items)
        }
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
