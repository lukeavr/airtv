import Foundation

enum TorBoxError: LocalizedError, Equatable {
    /// TorBox did not accept the key.
    case key
    /// The file has left TorBox.
    case gone
    case offline
    case notResponding
    /// TorBox's own explanation, for limits on the account.
    case limit(String)

    /// The torrent is already in TorBox.
    case duplicate
    /// TorBox would not take the torrent.
    case refused
    /// TorBox does not have the torrent in its cache.
    case notCached
    /// The addon's own link leads to no video.
    case ended
    /// The addon's service is still fetching the video.
    case waiting

    var errorDescription: String? {
        switch self {
        case .key: "TorBox did not accept this key. Check it and try again."
        case .gone: "This video is no longer in TorBox."
        case .offline: "You are offline."
        case .notResponding: "TorBox is not responding."
        case .limit(let text): text
        case .duplicate: "This torrent is already in TorBox."
        case .refused: "TorBox did not take this torrent."
        case .notCached: "This torrent is not cached in TorBox."
        case .ended: "The addon’s link does not lead to the video any more. Choose a stream again."
        case .waiting: "The debrid service is still fetching this video. Try again in a few minutes, or choose another stream."
        }
    }

    /// For the problem report.
    var code: String {
        switch self {
        case .key: "key"
        case .gone: "gone"
        case .offline: "offline"
        case .notResponding: "not responding"
        case .limit: "limit"
        case .duplicate: "duplicate"
        case .refused: "refused"
        case .notCached: "not cached"
        case .ended: "ended"
        case .waiting: "waiting"
        }
    }
}

/// Calls to TorBox. Addresses that hold the key are never logged.
struct TorBox: Sendable {
    var key: String

    private static let pageSize = 1000
    private static let limits: Set = [
        "DAILY_BANDWIDTH_LIMIT_EXCEEDED", "MONTHLY_LIMIT", "COOLDOWN_LIMIT", "PLAN_RESTRICTED_FEATURE", "RATE_LIMIT_EXCEEDED",
    ]

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private static var base: URL {
        #if DEBUG
        // The tests use a stand-in for TorBox.
        if let text = ProcessInfo.processInfo.environment["AIRTV_TORBOX"], let url = URL(string: text) { return url }
        #endif
        return URL(string: "https://api.torbox.app")!
    }

    func check() async throws { _ = try await call("user/me") }

    /// Loads every download of one kind. `fresh` asks TorBox not to use its own saved copy.
    func downloads(_ kind: FileID.Kind, fresh: Bool) async throws -> [Download] {
        var all: [Download] = []
        var offset = 0
        while true {
            var query = ["limit": "\(Self.pageSize)", "offset": "\(offset)"]
            if fresh { query["bypass_cache"] = "true" }
            let page = TorBoxReply.downloads(try await call("\(kind.path)/mylist", query), kind: kind)
            all += page.downloads
            if page.count < Self.pageSize { return all }
            offset += Self.pageSize
        }
    }

    func link(to id: FileID) async throws -> String {
        let query = ["token": key, id.kind.idName: "\(id.download)", "file_id": "\(id.file)"]
        guard let link = try await call("\(id.kind.path)/requestdl", query) as? String else { throw TorBoxError.notResponding }
        return link
    }

    /// Whether a link itself is refused, as opposed to a slow or broken connection.
    static func isRefused(_ link: String) async -> Bool {
        guard let url = URL(string: link) else { return true }
        var request = URLRequest(url: url)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (_, response) = try? await session.bytes(for: request) else { return false }
        return [401, 403, 404, 410].contains((response as? HTTPURLResponse)?.statusCode)
    }

    /// Which of these torrents are cached in TorBox. Hashes are in lowercase hex.
    func cached(_ hashes: [String]) async throws -> Set<String> {
        let unique = Array(Set(hashes.map { $0.lowercased() })).filter { StremioRule.hexHash($0) != nil }
        guard !unique.isEmpty else { return [] }
        var found: Set<String> = []
        // TorBox takes about 100 hashes in one call.
        for start in stride(from: 0, to: unique.count, by: 100) {
            let some = Array(unique[start..<min(start + 100, unique.count)])
            let query = some.map { URLQueryItem(name: "hash", value: $0) } + [URLQueryItem(name: "format", value: "list")]
            let data = try await call("torrents/checkcached", queryItems: query)
            found.formUnion(TorBoxReply.cached(data))
        }
        return found
    }

    /// Adds a torrent by its magnet link. `cachedOnly` makes TorBox refuse rather than download it.
    /// `queued` puts it in TorBox's queue. It answers as soon as TorBox has taken the torrent.
    func add(magnet: String, cachedOnly: Bool = false, queued: Bool = false) async throws -> TorBoxReply.Created {
        var fields = [("magnet", magnet), ("details", "true")]
        if cachedOnly { fields.append(("add_only_if_cached", "true")) }
        if queued { fields.append(("as_queued", "true")) }
        let data = try await call("torrents/createtorrent", method: "POST", body: Self.form(fields))
        guard let made = TorBoxReply.created(data) else { throw TorBoxError.notResponding }
        return made
    }

    /// One torrent in the account, with its files, by its ID. `fresh` asks TorBox not to use its own saved copy.
    func torrent(id: Int, fresh: Bool = false) async throws -> TorBoxReply.Created {
        var query = [URLQueryItem(name: "id", value: "\(id)")]
        if fresh { query.append(URLQueryItem(name: "bypass_cache", value: "true")) }
        let data = try await call("torrents/myitem", queryItems: query)
        guard let made = TorBoxReply.created(data) else { throw TorBoxError.gone }
        return made
    }

    /// Starts a queued torrent, so that it moves into the account's downloads and is worked on.
    func startQueued(_ queuedId: Int) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["operation": "start", "queued_id": queuedId])
        _ = try await call("queued/controlqueued", queryItems: [], method: "POST", body: (body: body, contentType: "application/json"))
    }

    /// Finds the torrent in the account that has this hash. Used when TorBox says that it is already there.
    func torrent(hash: String, fresh: Bool = false) async throws -> TorBoxReply.Created? {
        let wanted = hash.lowercased()
        var offset = 0
        while true {
            var query = [URLQueryItem(name: "limit", value: "\(Self.pageSize)"), URLQueryItem(name: "offset", value: "\(offset)")]
            if fresh { query.append(URLQueryItem(name: "bypass_cache", value: "true")) }
            let data = try await call("torrents/mylist", queryItems: query)
            let items = data as? [Any] ?? []
            let found = items.compactMap { $0 as? [String: Any] }.first { (($0["hash"] as? String)?.lowercased() ?? "") == wanted }
            if let found { return TorBoxReply.created(found) }
            if items.count < Self.pageSize { return nil }
            offset += Self.pageSize
        }
    }

    /// Builds a multipart/form body for TorBox's form calls.
    private static func form(_ fields: [(String, String)]) -> (body: Data, contentType: String) {
        let boundary = "airtv-\(UUID().uuidString)"
        var text = ""
        for (name, value) in fields {
            text += "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
        }
        text += "--\(boundary)--\r\n"
        return (Data(text.utf8), "multipart/form-data; boundary=\(boundary)")
    }

    private func call(_ path: String, _ query: [String: String] = [:], method: String = "GET", body: (body: Data, contentType: String)? = nil) async throws -> Any {
        try await call(path, queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }, method: method, body: body)
    }

    private func call(_ path: String, queryItems: [URLQueryItem], method: String = "GET", body: (body: Data, contentType: String)? = nil) async throws -> Any {
        var url = Self.base.appending(path: "v1/api/\(path)")
        if !queryItems.isEmpty { url.append(queryItems: queryItems) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body.body
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        }

        var waits = [2, 5]
        var waitedForLimit = false
        while true {
            do {
                let (data, response) = try await Self.session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status < 500 { return try TorBoxReply.data(data) }
            } catch let failure as TorBoxReply.Failure {
                switch failure.code {
                case "BAD_TOKEN", "NO_AUTH", "AUTH_ERROR": throw TorBoxError.key
                case "ITEM_NOT_FOUND": throw TorBoxError.gone
                case "DUPLICATE_ITEM": throw TorBoxError.duplicate
                case "DOWNLOAD_NOT_CACHED": throw TorBoxError.notCached
                case "RATE_LIMIT_EXCEEDED" where !waitedForLimit:
                    waitedForLimit = true
                    try await Task.sleep(for: .seconds(60))
                    continue
                case let code where Self.limits.contains(code):
                    throw TorBoxError.limit(failure.detail.isEmpty ? "TorBox has reached a limit on your account." : failure.detail)
                case let code where Self.refusals.contains(code):
                    throw TorBoxError.refused
                default: throw TorBoxError.notResponding
                }
            } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed].contains(error.code) {
                throw TorBoxError.offline
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cancelled {
                throw CancellationError()
            } catch {}
            guard !waits.isEmpty else { throw TorBoxError.notResponding }
            try await Task.sleep(for: .seconds(waits.removeFirst()))
        }
    }

    /// TorBox refused the torrent itself, such as one that is not a valid magnet, or too large for the plan.
    private static let refusals: Set = [
        "BOZO_TORRENT", "DOWNLOAD_TOO_LARGE", "MISSING_REQUIRED_OPTION", "INVALID_HASH", "MISSING_DATA", "INVALID_OPTION",
        "TOOMANY_OPTIONS", "TOO_MANY_OPTIONS", "URL_NOT_ALLOWED", "BAD_REQUEST", "DIFF_ISSUE", "UNSUPPORTED_SITE",
    ]
}
