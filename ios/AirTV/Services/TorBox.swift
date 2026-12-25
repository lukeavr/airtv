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

    var errorDescription: String? {
        switch self {
        case .key: "TorBox did not accept this key. Check it and try again."
        case .gone: "This video is no longer in TorBox."
        case .offline: "You are offline."
        case .notResponding: "TorBox is not responding."
        case .limit(let text): text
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

    private func call(_ path: String, _ query: [String: String] = [:]) async throws -> Any {
        var url = Self.base.appending(path: "v1/api/\(path)")
        if !query.isEmpty { url.append(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        var waits = [2, 5]
        var waitedForLimit = false
        while true {
            do {
                let (body, response) = try await Self.session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status < 500 { return try TorBoxReply.data(body) }
            } catch let failure as TorBoxReply.Failure {
                switch failure.code {
                case "BAD_TOKEN", "NO_AUTH", "AUTH_ERROR": throw TorBoxError.key
                case "ITEM_NOT_FOUND": throw TorBoxError.gone
                case "RATE_LIMIT_EXCEEDED" where !waitedForLimit:
                    waitedForLimit = true
                    try await Task.sleep(for: .seconds(60))
                    continue
                case let code where Self.limits.contains(code):
                    throw TorBoxError.limit(failure.detail.isEmpty ? "TorBox has reached a limit on your account." : failure.detail)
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
}
