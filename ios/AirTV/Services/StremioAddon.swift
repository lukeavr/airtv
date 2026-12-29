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

    /// What the addon offers for one title, and what it says besides that. IMDb's ID is asked first, because every addon knows it, and
    /// The Movie Database's when that gives none.
    func streams(_ title: TitleID, season: Int?, episode: Int?, imdb: String?) async throws -> (streams: [StremioStream], notes: [String]) {
        let label = name.isEmpty ? (URL(string: address)?.host ?? "") : name
        func ask(_ id: String) async throws -> (streams: [StremioStream], notes: [String]) {
            let data = try await get(StremioRule.streamPath(id, kind: title.kind, season: season, episode: episode), limit: 30)
            return (try StremioRule.parse(data, addon: label), StremioRule.notes(data))
        }
        var first: (streams: [StremioStream], notes: [String])?
        if let imdb, !imdb.isEmpty {
            do {
                let found = try await ask(imdb)
                if !found.streams.isEmpty || !found.notes.isEmpty { return found }
                first = found
            } catch StremioError.notFound {
                // It may know the other ID.
            }
        }
        do {
            return try await ask("tmdb:\(title.number)")
        } catch let error as StremioError {
            // Many addons do not know The Movie Database's IDs. The empty answer to IMDb's is still a truthful answer.
            if let first { return first }
            throw error == .badReply || error == .refused ? StremioError.notFound : error
        }
    }

    /// An addon that searches while it is asked can need longer than 15 seconds.
    private func get(_ path: String, limit: TimeInterval = 15) async throws -> Data {
        guard let url = URL(string: "\(address)/\(path)") else { throw StremioError.noAnswer }
        var request = URLRequest(url: url)
        request.timeoutInterval = limit
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let result: (Data, URLResponse)
        do {
            result = try await Self.session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .appTransportSecurityRequiresSecureConnection {
            throw StremioError.notSecure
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
}

/// Follows an addon's own link to the address of the video itself. That one goes to the player, and to other devices.
/// The TV has the same rules in `tv/service/src/stremio.ts`.
enum StreamLink {
    /// Smaller than this is no movie or episode.
    private static let smallest: Int64 = 10_000_000
    /// The videos with which addons say that something is wrong are smaller than this. A larger one with such an address is played.
    private static let noticeSize: Int64 = 25_000_000
    private static let hops = 10

    /// An addon answers with a short video of its own when it has no video yet, which must not be played as if it were the movie.
    static func follow(_ link: String) async throws -> String {
        guard var address = StremioRule.webLink(link) else { throw TorBoxError.ended }
        for _ in 0...hops {
            try Task.checkCancellation()
            guard let url = URL(string: address) else { throw TorBoxError.ended }
            let response: HTTPURLResponse
            do {
                response = try await peek(url)
            } catch let error as URLError {
                switch error.code {
                case .cancelled: throw CancellationError()
                case .notConnectedToInternet: throw TorBoxError.offline
                // The player can open such an address, although it cannot be looked at here first.
                case .appTransportSecurityRequiresSecureConnection: return address
                default: throw TorBoxError.ended
                }
            }
            if (300..<400).contains(response.statusCode), let place = response.value(forHTTPHeaderField: "Location") {
                guard let next = StremioRule.webLink(URL(string: place, relativeTo: url)?.absoluteString) else { throw TorBoxError.ended }
                address = next
                continue
            }
            guard response.statusCode == 200 || response.statusCode == 206 else { throw TorBoxError.ended }
            let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
            let total = response.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) }
                ?? (response.statusCode == 200 ? response.value(forHTTPHeaderField: "Content-Length").flatMap { Int64($0) } : nil) ?? 0
            let isNotice = StremioRule.isNotice(address) ? total < noticeSize : total > 0 && total < smallest && !type.contains("mpegurl")
            if isNotice {
                let waits = ["downloading", "queued", "caching"].contains { address.lowercased().contains($0) }
                throw waits ? TorBoxError.waiting : TorBoxError.ended
            }
            if type.hasPrefix("text/html") || type.hasPrefix("application/json") { throw TorBoxError.ended }
            return address
        }
        throw TorBoxError.ended
    }

    /// Whether the address of a video no longer works, so that the addon has to be asked for a new one.
    static func isGone(_ address: String) async -> Bool {
        guard let url = URL(string: address) else { return true }
        do {
            return [401, 403, 404, 410].contains(try await peek(url).statusCode)
        } catch {
            return (error as? URLError)?.code != .appTransportSecurityRequiresSecureConnection
        }
    }

    /// Asks for the first byte only, without following a redirect. A video is never downloaded.
    private static func peek(_ url: URL) async throws -> HTTPURLResponse {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return response
    }

    /// The service behind an addon can need a while before it gives the video.
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 60
        return URLSession(configuration: settings, delegate: StaysHere(), delegateQueue: nil)
    }()

    private final class StaysHere: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) { completionHandler(nil) }
    }
}
