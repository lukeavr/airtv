import Foundation

/// Calls to The Movie Database. Only the names of movies and shows are sent, never file names or links.
struct MovieDatabase: Sendable {
    enum Failure: LocalizedError {
        case key, noAnswer
        /// It does not know what was asked for.
        case unknown

        var errorDescription: String? {
            switch self {
            case .key: "The Movie Database did not accept this key. Check it and try again."
            case .noAnswer: "The Movie Database is not responding."
            case .unknown: "The Movie Database does not have this."
            }
        }
    }

    /// Either of the two kinds of key: the short one, or the long "read access token".
    var key: String

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        settings.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: settings)
    }()

    private static let base: URL = {
        #if DEBUG
        // The tests use a stand-in.
        if let text = ProcessInfo.processInfo.environment["AIRTV_TMDB"], let url = URL(string: text) { return url }
        #endif
        return URL(string: "https://api.themoviedb.org")!
    }()

    enum PictureSize: String {
        case person = "w185", poster = "w342", wide = "w780", full = "w1280"
    }

    static func picture(_ path: String, _ size: PictureSize) -> URL? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["AIRTV_TMDB"] != nil { return base.appending(path: "picture\(path)") }
        #endif
        return URL(string: "https://image.tmdb.org/t/p/\(size.rawValue)\(path)")
    }

    func check() async throws { _ = try await call("configuration") }

    func genres(_ kind: Guess.Kind) async throws -> [Int: String] { MovieDatabaseReply.genres(try await call("genre/\(kind.path)/list")) }

    func search(_ text: String, _ kind: Guess.Kind, year: Int? = nil, language: String? = nil, genres: [Int: String]) async throws -> [TitleSummary] {
        var items = ["query": text, "include_adult": "false"]
        if let year { items["year"] = String(year) }
        // Names come back in this language.
        if let language { items["language"] = language }
        return MovieDatabaseReply.results(try await call("search/\(kind.path)", items), kind: kind, genres: genres)
    }

    func explore(_ list: ExploreList, page: Int, genres: [Guess.Kind: [Int: String]]) async throws -> ExplorePage {
        var theme: Int?
        if case .browse(let filter) = list, let name = filter.theme {
            theme = MovieDatabaseReply.keyword(try await call("search/keyword", ["query": name]), name)
            if theme == nil { return ExplorePage(titles: [], hasMore: false) }
        }
        let (path, items) = list.request(page: page, theme: theme)
        return MovieDatabaseReply.page(try await call(path, items), kind: list.kind, genres: genres)
    }

    func details(_ id: TitleID) async throws -> TitleDetails {
        let extra = id.kind == .movie ? "credits,release_dates,videos" : "credits,content_ratings,videos"
        let data = try await call("\(id.kind.path)/\(id.number)", ["append_to_response": extra])
        guard let details = MovieDatabaseReply.details(data, kind: id.kind) else { throw Failure.noAnswer }
        return details
    }

    /// The title once more, with its themes.
    func themes(_ id: TitleID) async throws -> TitleSummary? {
        MovieDatabaseReply.details(try await call("\(id.kind.path)/\(id.number)", ["append_to_response": "keywords"]), kind: id.kind)?.summary
    }

    func episodes(_ id: TitleID, season: Int) async throws -> [EpisodeDetails] {
        MovieDatabaseReply.episodes(try await call("tv/\(id.number)/season/\(season)"))
    }

    /// The title's IMDb ID, such as `tt0133093`, for addons that do not take The Movie Database's ID.
    func imdbID(_ id: TitleID) async throws -> String? {
        let data = try await call("\(id.kind.path)/\(id.number)/external_ids")
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let imdb = reply["imdb_id"] as? String else { return nil }
        return StremioRule.imdbID(imdb)
    }

    private func call(_ path: String, _ items: [String: String] = [:]) async throws -> Data {
        var items = items
        var request = URLRequest(url: Self.base)
        // The long key is sent as a header, the short one in the address.
        if key.count > 40 { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") } else { items["api_key"] = key }
        request.url = Self.base.appending(path: "3/\(path)").appending(queryItems: items.map { URLQueryItem(name: $0.key, value: $0.value) })
        for attempt in 0..<3 {
            guard let (data, response) = try? await Self.session.data(for: request) else {
                try Task.checkCancellation()
                throw Failure.noAnswer
            }
            switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
            case 200: return data
            case 401: throw Failure.key
            case 429: try await Task.sleep(for: .seconds(2 * (attempt + 1)))
            case 400..<500: throw Failure.unknown
            default: throw Failure.noAnswer
            }
        }
        throw Failure.noAnswer
    }
}
