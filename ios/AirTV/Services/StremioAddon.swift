import Foundation

/// Calls a Stremio addon, read-only: its manifest and the streams it offers for one title.
/// Only titles are sent to the addon, never the TorBox key. Addresses are never logged.
struct StremioAddon: Sendable {
    /// The addon's address, without `manifest.json` or a trailing slash.
    let address: String
    /// The addon's own name, once its manifest has answered.
    let name: String

    init?(address: String, name: String = "") {
        guard let normalized = StremioRule.normalize(address) else { return nil }
        self.address = normalized
        self.name = name
    }

    /// The addon's name from its manifest.
    func manifest() async throws -> String {
        let data = try await get("manifest.json")
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = reply["name"] as? String, !name.isEmpty else { throw StremioError.badManifest }
        return name
    }

    /// The streams for one title, by The Movie Database's ID. When the addon gives none, IMDb's ID is tried if it is known.
    /// Torrentio answers an empty list for `tmdb:` IDs rather than an error, so an empty answer also tries IMDb.
    func streams(_ title: TitleID, season: Int?, episode: Int?, imdb: String?) async throws -> [StremioStream] {
        let label = name.isEmpty ? (URL(string: address)?.host ?? "") : name
        let fromTmdb: [StremioStream]
        var tmdbProblem: Error?
        do {
            let path = StremioRule.streamPath("tmdb:\(title.number)", kind: title.kind, season: season, episode: episode)
            fromTmdb = try Self.parse(try await get(path), addon: label)
        } catch let error as StremioError where error == .notFound || error == .badReply || error == .refused {
            fromTmdb = []
            tmdbProblem = StremioError.notFound
        }
        guard fromTmdb.isEmpty, let imdb, !imdb.isEmpty else {
            if fromTmdb.isEmpty, let tmdbProblem { throw tmdbProblem }
            return fromTmdb
        }
        // IMDb's ID works for series too, with the season and episode after it.
        let imdbPath = StremioRule.streamPath(imdb, kind: title.kind, season: season, episode: episode)
        do {
            return try Self.parse(try await get(imdbPath), addon: label)
        } catch {
            // The addon knew neither ID. The empty TMDB answer is still a truthful answer.
            if (error as? StremioError) == .notFound { return fromTmdb }
            throw error
        }
    }

    private func get(_ path: String) async throws -> Data {
        guard let url = URL(string: "\(address)/\(path)") else { throw StremioError.noAnswer }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result: (Data, URLResponse)
        do {
            result = try await Self.session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw StremioError.noAnswer
        }
        let (body, response) = result
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return body
        case 404: throw StremioError.notFound
        case 400..<500: throw StremioError.refused
        default: throw StremioError.noAnswer
        }
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    static func parse(_ data: Data, addon: String = "") throws -> [StremioStream] {
        try StremioRule.parse(data, addon: addon)
    }
}
