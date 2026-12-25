import Foundation

/// Asks TheIntroDB where the intro, recap and credits of a video are. Only the title's number, the episode and the length are sent.
@MainActor
final class SkipTimes {
    static let shared = SkipTimes()

    private var known: [String: [SkipPart]] = [:]

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private init() {}

    /// Empty when nobody has added times yet. A video plays just as well without them.
    func parts(of video: Video, duration: Double) async -> [SkipPart] {
        guard duration > 0, let item = TraktMerge.item(for: video.id, in: TitleStore.shared.catalogue) else { return [] }
        let key = "\(item.key) \(Int(duration))"
        if let parts = known[key] { return parts }
        let (path, items) = SkipPart.path(for: item, duration: duration)
        let address = URL(string: "https://api.theintrodb.org")!.appending(path: path)
            .appending(queryItems: items.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) })
        guard let (data, response) = try? await Self.session.data(from: address), let status = (response as? HTTPURLResponse)?.statusCode else {
            EventLog.shared.add("Skip times: no answer")
            return []
        }
        guard status == 200 || status == 404 else {
            EventLog.shared.add("Skip times: refused, \(status)")
            return []
        }
        let parts = status == 200 ? SkipPart.read(data, duration: duration) : []
        known[key] = parts
        EventLog.shared.add("Skip times: \(parts.isEmpty ? "none" : parts.map(\.kind.rawValue).joined(separator: ", "))")
        return parts
    }
}
