import Foundation

/// Everything shown on a title's page.
struct TitleDetails: Codable, Equatable, Sendable {
    struct Person: Codable, Equatable, Identifiable, Sendable {
        var id: Int
        var name: String
        /// The character for actors, or the job.
        var role: String
        var photo: String?
    }

    struct Season: Codable, Equatable, Sendable {
        var number: Int
        var name: String
    }

    var summary: TitleSummary
    var tagline: String
    /// The length of the movie, or of a usual episode.
    var minutes: Int?
    /// The age rating, such as PG-13.
    var certificate: String?
    /// The first release, such as 2020-03-01.
    var released: String?
    /// Such as Ended or Returning Series.
    var status: String?
    /// Networks for shows, or production companies for movies.
    var studios: [String]
    var languages: [String]
    var countries: [String]
    var cast: [Person]
    /// Who created the show, or directed and wrote the movie.
    var makers: [Person]
    var seasons: [Season]
    /// A video on YouTube.
    var trailer: String?
}

struct EpisodeDetails: Codable, Equatable, Sendable {
    var number: Int
    var name: String
    var overview: String
    var still: String?
    var minutes: Int?
    var aired: String?
}

/// Reads The Movie Database's replies. Fields that are missing or odd are left out, so that a page always opens.
enum MovieDatabaseReply {
    static let castLimit = 20
    /// The Movie Database refuses anything further.
    static let pageLimit = 500

    static func genres(_ data: Data) -> [Int: String] {
        let list = items(object(data)["genres"])
        return Dictionary(list.compactMap { item in whole(item["id"]).flatMap { id in text(item["name"]).map { (id, $0) } } }) { first, _ in first }
    }

    static func results(_ data: Data, kind: Guess.Kind, genres: [Int: String]) -> [TitleSummary] {
        items(object(data)["results"]).compactMap { item in
            summary(item, kind, (item["genre_ids"] as? [Any] ?? []).compactMap { whole($0).flatMap { genres[$0] } })
        }
    }

    /// One page of a list. Without a kind, every item says what it is, and people are left out.
    static func page(_ data: Data, kind: Guess.Kind?, genres: [Guess.Kind: [Int: String]]) -> ExplorePage {
        let reply = object(data)
        let titles = items(reply["results"]).compactMap { item -> TitleSummary? in
            guard let kind = kind ?? ["movie": .movie, "tv": .show][text(item["media_type"]) ?? ""] else { return nil }
            return summary(item, kind, (item["genre_ids"] as? [Any] ?? []).compactMap { whole($0).flatMap { genres[kind]?[$0] } })
        }
        return ExplorePage(titles: titles, hasMore: (whole(reply["page"]) ?? 1) < min(whole(reply["total_pages"]) ?? 1, pageLimit))
    }

    static func details(_ data: Data, kind: Guess.Kind) -> TitleDetails? {
        let item = object(data)
        guard let summary = summary(item, kind, names(item["genres"])) else { return nil }
        let credits = item["credits"] as? [String: Any] ?? [:]
        let crew = items(credits["crew"]).compactMap { person($0, role: text($0["job"]) ?? "") }
        let directors = crew.filter { $0.role == "Director" }
        let writers = crew.filter { ["Screenplay", "Writer"].contains($0.role) }
        let creators = items(item["created_by"]).compactMap { person($0, role: "Creator") }
        let videos = items((item["videos"] as? [String: Any])?["results"]).filter { text($0["site"]) == "YouTube" && text($0["type"]) == "Trailer" }
        return TitleDetails(
            summary: summary,
            tagline: text(item["tagline"]) ?? "",
            minutes: whole(item["runtime"]) ?? (item["episode_run_time"] as? [Any])?.lazy.compactMap(whole).first,
            certificate: certificate(item, kind),
            released: text(item["release_date"]) ?? text(item["first_air_date"]),
            status: text(item["status"]),
            studios: Array((kind == .show ? names(item["networks"]) : names(item["production_companies"])).prefix(3)),
            languages: items(item["spoken_languages"]).compactMap { text($0["english_name"]) },
            countries: item["origin_country"] as? [String] ?? [],
            cast: items(credits["cast"]).prefix(castLimit).compactMap { person($0, role: text($0["character"]) ?? "") },
            makers: unique(kind == .show ? creators : directors + writers.prefix(3)),
            seasons: items(item["seasons"]).compactMap { season in
                whole(season["season_number"]).map { .init(number: $0, name: text(season["name"]) ?? "Season \($0)") }
            },
            trailer: text((videos.first { $0["official"] as? Bool == true } ?? videos.first)?["key"])
        )
    }

    static func episodes(_ data: Data) -> [EpisodeDetails] {
        items(object(data)["episodes"]).compactMap { item in
            guard let number = whole(item["episode_number"]) else { return nil }
            return EpisodeDetails(
                number: number, name: text(item["name"]) ?? "Episode \(number)", overview: text(item["overview"]) ?? "", still: text(item["still_path"]),
                minutes: whole(item["runtime"]), aired: text(item["air_date"])
            )
        }
    }

    // MARK: Parts

    private static func summary(_ item: [String: Any], _ kind: Guess.Kind, _ genres: [String]) -> TitleSummary? {
        guard let id = whole(item["id"]), let name = text(item[kind == .movie ? "title" : "name"]) else { return nil }
        let date = text(item[kind == .movie ? "release_date" : "first_air_date"])
        let votes = whole(item["vote_count"]) ?? 0
        return TitleSummary(
            id: TitleID(kind, id), name: name, originalName: text(item[kind == .movie ? "original_title" : "original_name"]) ?? name,
            year: date.flatMap { Int($0.prefix(4)) }, overview: text(item["overview"]) ?? "", genres: genres,
            rating: votes > 0 ? (item["vote_average"] as? NSNumber)?.doubleValue : nil,
            poster: text(item["poster_path"]), backdrop: text(item["backdrop_path"]), popularity: (item["popularity"] as? NSNumber)?.doubleValue ?? 0,
            language: text(item["original_language"]), themes: themes(item)
        )
    }

    /// Movies and shows list them under different names. They are there only when asked for.
    private static func themes(_ item: [String: Any]) -> [String]? {
        guard let keywords = item["keywords"] as? [String: Any] else { return nil }
        return names(keywords["keywords"] ?? keywords["results"])
    }

    /// The number of the keyword with exactly this name.
    static func keyword(_ data: Data, _ name: String) -> Int? {
        let all = items(object(data)["results"])
        return (all.first { text($0["name"])?.lowercased() == name.lowercased() } ?? all.first).flatMap { whole($0["id"]) }
    }

    private static func certificate(_ item: [String: Any], _ kind: Guess.Kind) -> String? {
        let places = items((item[kind == .movie ? "release_dates" : "content_ratings"] as? [String: Any])?["results"])
        let american = places.first { text($0["iso_3166_1"]) == "US" }
        if kind == .show { return text(american?["rating"]) }
        return items(american?["release_dates"]).lazy.compactMap { text($0["certification"]) }.first
    }

    private static func person(_ item: [String: Any], role: String) -> TitleDetails.Person? {
        guard let id = whole(item["id"]), let name = text(item["name"]) else { return nil }
        return .init(id: id, name: name, role: role, photo: text(item["profile_path"]))
    }

    /// Someone who both directed and wrote a movie appears once, with both jobs.
    private static func unique(_ people: [TitleDetails.Person]) -> [TitleDetails.Person] {
        people.reduce(into: []) { all, person in
            if let index = all.firstIndex(where: { $0.id == person.id }) { all[index].role += ", \(person.role)" } else { all.append(person) }
        }
    }

    private static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
    private static func items(_ value: Any?) -> [[String: Any]] { (value as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
    private static func names(_ value: Any?) -> [String] { items(value).compactMap { text($0["name"]) } }
    private static func text(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private static func whole(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
}
