import Foundation

struct TraktRequest: Equatable, Sendable {
    var method = "GET"
    var path: String
    var query: [String: String] = [:]
    var body: Data?
    /// Signing in happens at another address than everything else.
    var isSignIn = false
}

struct TraktReply: Sendable {
    var status: Int
    var data = Data()
    /// Seconds to wait before asking again.
    var retryAfter: Double?
}

enum TraktFailure: LocalizedError, Equatable {
    case noAnswer, signedOut, clientID, locked, busy
    case other(Int)

    var errorDescription: String? {
        switch self {
        case .noAnswer: "Trakt is not responding."
        case .signedOut: "Trakt asks you to sign in again."
        case .clientID: "Trakt did not accept this Client ID. Check it and try again."
        case .locked: "Trakt has locked this account. Trakt\u{2019}s support can help."
        case .busy: "Trakt is busy. AirTV will try again later."
        case .other(let status): "Trakt could not do this (\(status))."
        }
    }
}

struct TraktTokens: Codable, Equatable, Sendable {
    var access: String
    /// Works only once. Each renewal brings the next one.
    var refresh: String
    var expires: Date
}

/// The code that you enter on Trakt's site.
struct TraktCode: Equatable, Sendable {
    var device: String
    var user: String
    var address: URL
    var interval: Double
    var expires: Date
}

/// Calls to Trakt. It sends and receives only numbers of titles, times and places, never file names or links.
struct TraktClient: Sendable {
    var clientID: String
    /// Sends a request with the headers that Trakt asks for. The second value is the access token, when there is one.
    var send: @Sendable (TraktRequest, String?) async throws -> TraktReply
    var wait: @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }

    /// Trakt allows one change each second.
    private static let betweenChanges = 1.1
    private static let pageSize = 250
    private static let mostPages = 400
    private static let atOnce = 500
    private static let longestWait = 60.0
    /// The address that AirTV's entry on Trakt's site has. Signing in with a code never uses it.
    static let redirect = "airtv://trakt"

    // MARK: Signing in

    private struct CodeReply: Decodable {
        var device_code: String
        var user_code: String
        var verification_url: String
        var expires_in: Double
        var interval: Double
    }

    private struct TokenReply: Decodable {
        var access_token: String
        var refresh_token: String
        var expires_in: Double

        func tokens(_ now: Date) -> TraktTokens { .init(access: access_token, refresh: refresh_token, expires: now + expires_in) }
    }

    func code(now: Date = .now) async throws -> TraktCode {
        let reply = try await send(signIn("oauth/device/code", ["client_id": clientID]), nil)
        guard reply.status == 200 else {
            throw [400, 401, 403, 404].contains(reply.status) ? TraktFailure.clientID : Self.failure(reply.status)
        }
        guard let code = try? JSONDecoder().decode(CodeReply.self, from: reply.data), let address = URL(string: code.verification_url),
              address.scheme == "https" else { throw TraktFailure.noAnswer }
        return TraktCode(device: code.device_code, user: code.user_code, address: address, interval: max(1, code.interval), expires: now + code.expires_in)
    }

    /// Nil when the code can no longer be used.
    func tokens(for code: TraktCode) async throws -> TraktTokens? {
        var interval = code.interval
        while Date.now < code.expires {
            try await wait(interval)
            // The connection can be lost for a moment while Safari is open.
            guard let reply = try? await send(signIn("oauth/device/token", ["code": code.device, "client_id": clientID]), nil) else {
                try Task.checkCancellation()
                continue
            }
            switch reply.status {
            case 200: return try JSONDecoder().decode(TokenReply.self, from: reply.data).tokens(.now)
            case 429: interval += 1
            case 404, 409, 410, 418: return nil
            default: break
            }
        }
        return nil
    }

    func renewed(_ tokens: TraktTokens) async throws -> TraktTokens {
        let reply = try await send(signIn("oauth/token", [
            "refresh_token": tokens.refresh, "client_id": clientID, "redirect_uri": Self.redirect, "grant_type": "refresh_token",
        ]), nil)
        switch reply.status {
        case 200: return try JSONDecoder().decode(TokenReply.self, from: reply.data).tokens(.now)
        case 400, 401: throw TraktFailure.signedOut
        default: throw Self.failure(reply.status)
        }
    }

    func signOut(_ tokens: TraktTokens) async { _ = try? await send(signIn("oauth/revoke", ["token": tokens.access, "client_id": clientID]), nil) }

    private func signIn(_ path: String, _ body: [String: String]) -> TraktRequest {
        TraktRequest(method: "POST", path: path, body: try? JSONEncoder().encode(body), isSignIn: true)
    }

    // MARK: Calls

    private static func failure(_ status: Int) -> TraktFailure {
        switch status {
        case 401: .signedOut
        case 403: .clientID
        case 423: .locked
        case 429, 500...: .busy
        default: .other(status)
        }
    }

    private func call(_ request: TraktRequest, _ token: String?, allowing allowed: Set<Int> = []) async throws -> TraktReply {
        for attempt in 0..<3 {
            let reply = try await send(request, token)
            if (200..<300).contains(reply.status) || allowed.contains(reply.status) { return reply }
            let pause = reply.retryAfter ?? Double(2 << attempt)
            guard reply.status == 429, attempt < 2, pause <= Self.longestWait else { throw Self.failure(reply.status) }
            try await wait(pause)
        }
        throw TraktFailure.busy
    }

    private func get<Value: Decodable>(_ type: Value.Type, _ path: String, _ query: [String: String] = [:], token: String) async throws -> Value {
        let reply = try await call(TraktRequest(path: path, query: query), token)
        guard let value = try? JSONDecoder().decode(type, from: reply.data) else { throw TraktFailure.noAnswer }
        return value
    }

    func userName(_ token: String) async throws -> String {
        struct Reply: Decodable {
            struct User: Decodable { var username: String }
            var user: User
        }
        return try await get(Reply.self, "users/settings", token: token).user.username
    }

    // MARK: Reading

    private struct Activities: Decodable {
        struct Times: Decodable {
            var watched_at: String?
            var paused_at: String?
        }

        struct Shows: Decodable {
            var hidden_at: String?
            var dropped_at: String?
        }

        var movies: Times
        var episodes: Times
        var shows: Shows?
    }

    private struct Numbers: Decodable { var tmdb: Int? }
    private struct Named: Decodable { var ids: Numbers }

    private struct Movie: Decodable {
        var ids: Numbers
        var runtime: Double?
    }

    private struct Episode: Decodable {
        var season: Int
        var number: Int
        var runtime: Double?
        var first_aired: String?
    }

    /// A play, or a place where a video was left.
    private struct Entry: Decodable {
        var id: Int
        var watched_at: String?
        var paused_at: String?
        var progress: Double?
        var movie: Movie?
        var show: Named?
        var episode: Episode?

        var item: TraktItem? {
            if let movie { return movie.ids.tmdb.map { TraktItem(title: TitleID(.movie, $0)) } }
            guard let episode, let show = show?.ids.tmdb else { return nil }
            return TraktItem(title: TitleID(.show, show), place: .init(season: episode.season, episode: episode.number))
        }

        var length: Double { (movie?.runtime ?? episode?.runtime ?? 0) * 60 }
    }

    static func time(_ text: String?) -> Double? {
        guard let text else { return nil }
        let date = (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
        return date.map { ($0.timeIntervalSince1970 * 1000).rounded() }
    }

    static func text(_ time: Double) -> String {
        Date(timeIntervalSince1970: time / 1000).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    /// Brings the state up to date. When nothing has changed on Trakt, this is one short question.
    func update(_ state: inout TraktState, _ token: String, everything: Bool) async throws {
        let now = try await get(Activities.self, "sync/last_activities", token: token)
        let plays = "\(now.movies.watched_at ?? "") \(now.episodes.watched_at ?? "")"
        let paused = "\(now.movies.paused_at ?? "") \(now.episodes.paused_at ?? "")"
        state.showsChanged = "\(now.shows?.hidden_at ?? "") \(now.shows?.dropped_at ?? "")"
        let hasNewPlays = everything || plays != state.playsChanged
        if hasNewPlays {
            var new = everything ? [:] : state.plays
            for kind in ["movies", "episodes"] { try await readPlays(kind, into: &new, token, everything: everything) }
            (state.plays, state.playsChanged) = (new, plays)
            if everything { state.allRead = .now }
        }
        // A place also disappears when a video has been finished.
        if hasNewPlays || paused != state.pausedChanged {
            let entries = try await get([Lossy<Entry>].self, "sync/playback", ["extended": "full"], token: token).compactMap(\.value)
            state.paused = entries.reduce(into: [:]) { all, entry in
                guard let item = entry.item, let progress = entry.progress, let time = Self.time(entry.paused_at) else { return }
                if let old = all[item.key], old.time >= time { return }
                all[item.key] = .init(id: entry.id, share: min(1, max(0, progress / 100)), length: entry.length, time: time)
            }
            state.pausedChanged = paused
        }
    }

    /// The newest plays come first, so reading stops at a page that holds nothing new.
    private func readPlays(_ kind: String, into plays: inout [String: Double], _ token: String, everything: Bool) async throws {
        for page in 1...Self.mostPages {
            let entries = try await get([Lossy<Entry>].self, "sync/history/\(kind)", ["page": "\(page)", "limit": "\(Self.pageSize)"], token: token)
            var isNew = false
            for entry in entries.compactMap(\.value) {
                guard let item = entry.item, let time = Self.time(entry.watched_at), time > plays[item.key] ?? 0 else { continue }
                plays[item.key] = time
                isNew = true
            }
            if entries.isEmpty || !everything && !isNew { return }
        }
    }

    private struct Next: Decodable {
        struct Show: Decodable {
            var title: String?
            var ids: Numbers
        }

        struct Progress: Decodable {
            var last_watched_at: String?
            var next_episode: Episode?
        }

        var show: Show
        var progress: Progress

        var episode: UpNextEpisode? {
            guard let number = show.ids.tmdb, let next = progress.next_episode else { return nil }
            return UpNextEpisode(
                show: number, name: show.title ?? "", season: next.season, episode: next.number, time: TraktClient.time(progress.last_watched_at) ?? 0,
                release: TraktClient.time(next.first_aired).flatMap { $0 > Date.now.timeIntervalSince1970 * 1000 ? Release(time: $0) : nil }
            )
        }
    }

    private static let upNextPage = 100
    private static let upNextPages = 10

    /// The next episode of every show being watched. Trakt's own apps ask the same question for their Continue Watching shelf.
    func upNext(_ token: String) async throws -> [UpNextEpisode] {
        var (all, shows): ([UpNextEpisode], Set<Int>) = ([], [])
        // Trakt does not say how many pages there are, so reading stops at an empty one.
        for page in 1...Self.upNextPages {
            let entries = try await get(
                [Lossy<Next>].self, "sync/progress/up_next_nitro", ["intent": "continue", "page": "\(page)", "limit": "\(Self.upNextPage)"], token: token
            )
            if entries.isEmpty { break }
            for next in entries.compactMap({ $0.value?.episode }) where shows.insert(next.show).inserted { all.append(next) }
        }
        return all
    }

    private struct Found: Decodable {
        struct Show: Decodable {
            struct IDs: Decodable { var trakt: Int }
            var ids: IDs
        }

        var show: Show?
    }

    /// When an episode comes out, or nil when Trakt does not know.
    func release(_ show: Int, _ place: TitleCard.Place, _ token: String) async throws -> Double? {
        // Trakt's pages of a show go by its own number.
        guard let id = try await get([Lossy<Found>].self, "search/tmdb/\(show)", ["type": "show"], token: token).lazy.compactMap({ $0.value?.show?.ids.trakt }).first else { return nil }
        let reply = try await call(TraktRequest(path: "shows/\(id)/seasons/\(place.season)/episodes/\(place.episode)", query: ["extended": "full"]), token, allowing: [404])
        guard reply.status == 200 else { return nil }
        guard let episode = try? JSONDecoder().decode(Episode.self, from: reply.data) else { throw TraktFailure.noAnswer }
        return Self.time(episode.first_aired)
    }

    private struct Hidden: Decodable {
        var hidden_at: String?
        var show: Next.Show?
    }

    /// The shows that were hidden or dropped on Trakt, with when that was.
    func dropped(_ token: String) async throws -> [Int: Double] {
        var all: [Int: Double] = [:]
        for section in ["progress_watched", "dropped"] {
            for page in 1...Self.upNextPages {
                let entries = try await get(
                    [Lossy<Hidden>].self, "users/hidden/\(section)", ["type": "show", "page": "\(page)", "limit": "\(Self.upNextPage)"], token: token
                )
                if entries.isEmpty { break }
                for entry in entries.compactMap(\.value) {
                    guard let show = entry.show?.ids.tmdb else { continue }
                    all[show] = max(Self.time(entry.hidden_at) ?? 0, all[show] ?? 0)
                }
            }
        }
        return all
    }

    // MARK: Telling Trakt

    private struct Added: Encodable {
        struct IDs: Encodable { var tmdb: Int }
        struct Movie: Encodable {
            var ids: IDs
            var watched_at: String
        }
        struct Episode: Encodable {
            var number: Int
            var watched_at: String
        }
        struct Season: Encodable {
            var number: Int
            var episodes: [Episode]
        }
        struct Show: Encodable {
            var ids: IDs
            var seasons: [Season]
        }

        var movies: [Movie] = []
        var shows: [Show] = []

        init(_ plays: [TraktNews.Play]) {
            movies = plays.filter { $0.item.place == nil }.map { Movie(ids: IDs(tmdb: $0.item.title.number), watched_at: TraktClient.text($0.time)) }
            let episodes = plays.filter { $0.item.place != nil }
            shows = Dictionary(grouping: episodes) { $0.item.title.number }.sorted { $0.key < $1.key }.map { number, plays in
                let seasons = Dictionary(grouping: plays) { $0.item.place!.season }.sorted { $0.key < $1.key }
                return Show(ids: IDs(tmdb: number), seasons: seasons.map { season, plays in
                    Season(number: season, episodes: plays.map { Episode(number: $0.item.place!.episode, watched_at: TraktClient.text($0.time)) })
                })
            }
        }
    }

    private struct Scrobble: Encodable {
        struct Place: Encodable {
            var season: Int
            var number: Int
        }
        struct Title: Encodable { var ids: Added.IDs }

        var progress: Double
        var movie: Title?
        var show: Title?
        var episode: Place?
    }

    private func scrobble(_ path: String, _ item: TraktItem, _ share: Double, _ token: String) async throws {
        let title = Scrobble.Title(ids: .init(tmdb: item.title.number))
        var body = Scrobble(progress: (share * 10000).rounded() / 100)
        if let episode = item.place {
            (body.show, body.episode) = (title, .init(season: episode.season, number: episode.episode))
        } else {
            body.movie = title
        }
        _ = try await call(TraktRequest(method: "POST", path: path, body: try JSONEncoder().encode(body)), token, allowing: [404, 409, 422])
    }

    /// Shows on Trakt what is playing now, or that it has paused. Pausing never counts as a play.
    func show(_ step: TraktLive.Step, _ token: String) async throws {
        switch step {
        case .start(let look): try await scrobble("scrobble/start", look.item, look.share, token)
        case .pause(let look): try await scrobble("scrobble/pause", look.item, look.share, token)
        }
    }

    /// Tells Trakt what is new. The state remembers each step at once, so that nothing is sent twice when a later step fails.
    func tell(_ news: TraktNews, _ state: inout TraktState, _ token: String) async throws {
        for start in stride(from: 0, to: news.plays.count, by: Self.atOnce) {
            let some = Array(news.plays[start..<min(start + Self.atOnce, news.plays.count)])
            _ = try await call(TraktRequest(method: "POST", path: "sync/history", body: try JSONEncoder().encode(Added(some))), token)
            for play in some {
                state.plays[play.item.key] = max(play.time, state.plays[play.item.key] ?? 0)
                state.told[play.item.key] = play.time
            }
            try await wait(Self.betweenChanges)
        }
        for place in news.progress {
            // From 80% on, stopping would count as a play. AirTV counts one from 90%.
            let path = place.share < 0.79 ? "scrobble/stop" : "scrobble/pause"
            // Refused are places that are too short, titles that Trakt does not have, and ones finished a moment ago.
            try await scrobble(path, place.item, place.share, token)
            state.told[place.item.key] = place.time
            try await wait(Self.betweenChanges)
        }
        for item in news.removed {
            guard let id = state.paused[item.key]?.id else { continue }
            _ = try await call(TraktRequest(method: "DELETE", path: "sync/playback/\(id)"), token, allowing: [404])
            state.paused[item.key] = nil
            try await wait(Self.betweenChanges)
        }
        // Nothing had to be sent for the rest.
        state.told.merge(news.told) { max($0, $1) }
    }

    // MARK: Finding titles

    private struct Hit: Decodable {
        struct Title: Decodable {
            var title: String?
            var year: Int?
            var ids: Numbers
        }

        var movie: Title?
        var show: Title?
    }

    /// Looks a name up in Trakt, which also knows other names of a title. It needs no sign-in. `exact` finds only whole names.
    func search(_ name: String, _ kind: Guess.Kind, exact: Bool) async throws -> [TitleSummary] {
        // These mean something else to Trakt's search.
        let text = exact ? name : String(name.map { "+-&|!(){}[]^\"~*?:/\\".contains($0) ? " " : $0 })
        let path = "search/\(kind == .movie ? "movie" : "show")\(exact ? "/exact" : "")"
        let reply = try await call(TraktRequest(path: path, query: ["query": text, "limit": "10"]), nil, allowing: [404])
        guard reply.status != 404 else { return [] }
        guard let hits = try? JSONDecoder().decode([Lossy<Hit>].self, from: reply.data) else { throw TraktFailure.noAnswer }
        return hits.compactMap { hit in
            guard let found = kind == .movie ? hit.value?.movie : hit.value?.show, let number = found.ids.tmdb, let name = found.title else { return nil }
            return TitleSummary(id: TitleID(kind, number), name: name, originalName: name, year: found.year, overview: "", genres: [], popularity: 0)
        }
    }
}

/// An item that cannot be read does not spoil the rest of a list.
struct Lossy<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}
