import Foundation

/// Finds English subtitles online for a movie or episode, and lines them up with the video.
/// Only the title's IMDb ID and the episode are sent.
@MainActor
final class SubtitleFinder {
    /// The one of the profile on the screen.
    static var shared: SubtitleFinder { Homes.shared.current.subtitles }
    private let home: Home

    /// A subtitle that was on when a video was left, so that it is on again the next time.
    private struct Kept: Codable {
        var file: String
        var subtitle: String
    }

    private static let keptLimit = 300
    private let saved: SavedFile<[Kept]>
    private var kept: [Kept]
    private var known: [FileID: [FoundSubtitle]] = [:]

    init(_ home: Home) {
        self.home = home
        saved = home.file("web-subtitles")
        kept = saved.load() ?? []
    }

    // MARK: Finding

    /// Best first. Empty when there are none, and nil when the service did not answer.
    func find(for video: Video, link: String, duration: Double) async -> [FoundSubtitle]? {
        if let found = known[video.id] { return found }
        guard let item = SkipTimes.shared.item(for: video), let imdb = await home.stremio.imdbID(item.title),
              let path = SubtitleRules.path(imdb: imdb, kind: item.title.kind, season: item.place?.season, episode: item.place?.episode) else { return [] }
        let name = video.fileName
        let result = await Task.detached(priority: .userInitiated) { await Self.search(path, fileName: name, link: link, duration: duration) }.value
        log(result.note)
        if let found = result.found, !found.isEmpty { known[video.id] = found }
        return result.found
    }

    private nonisolated static func search(_ path: String, fileName: String, link: String, duration: Double) async -> (found: [FoundSubtitle]?, note: String) {
        guard let data = try? await get(searchBase.appending(path: path)), let all = SubtitleRules.candidates(data, fileName: fileName) else {
            return (nil, "no answer")
        }
        guard !all.isEmpty else { return ([], "none listed") }
        let reference = await times(of: link)
        var found: [FoundSubtitle] = []
        for batch in 0..<SubtitleRules.batches {
            let some = Array(all.dropFirst(batch * SubtitleRules.batch).prefix(SubtitleRules.batch))
            guard !some.isEmpty else { break }
            let texts = await withTaskGroup(of: (Int, String).self) { group in
                for (index, candidate) in some.enumerated() {
                    group.addTask { (index, (try? await text(candidate.file)) ?? "") }
                }
                return await group.reduce(into: [Int: String]()) { $0[$1.0] = $1.1 }
            }
            let files = some.enumerated().map { (candidate: $0.element, text: texts[$0.offset] ?? "") }
            let chosen = SubtitleRules.choose(files, reference: reference, duration: duration)
            if chosen.first?.isSynced == true {
                found = chosen
                break
            }
            // Those that only this device can show are left out as soon as there is one that the TV can show too.
            found += chosen
            if found.contains(where: \.worksOnTV) { found.removeAll { !$0.worksOnTV } }
            // Without times to compare with, more downloads would not help to choose.
            if reference.isEmpty, found.contains(where: \.worksOnTV) { break }
        }
        let fitting = found.count(where: \.isSynced)
        return (Array(found.prefix(SubtitleRules.shown)), "\(all.count) listed, \(reference.count) tracks to compare with, \(fitting) fit")
    }

    /// When the video's own subtitles appear, if its index says so.
    private nonisolated static func times(of link: String) async -> [[Double]] {
        guard let url = URL(string: link) else { return [] }
        let times = try? await SubtitleIndex.times { from, length in
            var request = URLRequest(url: url)
            request.setValue("bytes=\(from)-\(from + length - 1)", forHTTPHeaderField: "Range")
            let (bytes, response) = try await session.bytes(for: request)
            // A server that ignores the range would send the whole video from its start.
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 206 || (status == 200 && from == 0) else { throw URLError(.badServerResponse) }
            var data = Data(capacity: length)
            for try await byte in bytes {
                data.append(byte)
                if data.count >= length { break }
            }
            return data
        }
        return times ?? []
    }

    /// The subtitle as a file on this device, for the player.
    func file(_ subtitle: WebSubtitle) async throws -> String {
        let text = try await Self.text(subtitle.file)
        let isStyled = SubtitleRules.isStyled(text)
        let url = URL.temporaryDirectory.appending(path: "subtitle-\(subtitle.file).\(isStyled ? "ass" : "srt")")
        try Data(text.utf8).write(to: url, options: .atomic)
        return url.path(percentEncoded: false)
    }

    // MARK: Keeping what was chosen

    func kept(for video: FileID) -> WebSubtitle? {
        kept.first { $0.file == video.description }.flatMap { WebSubtitle($0.subtitle) }
    }

    /// Nil forgets it.
    func keep(_ subtitle: WebSubtitle?, for video: FileID) {
        let file = video.description
        guard kept.first(where: { $0.file == file })?.subtitle != subtitle?.text else { return }
        kept.removeAll { $0.file == file }
        if let subtitle { kept.append(Kept(file: file, subtitle: subtitle.text)) }
        kept = kept.suffix(Self.keptLimit)
        saved.save(kept)
    }

    func clear() {
        kept = []
        known = [:]
        saved.delete()
    }

    // MARK: Network

    private nonisolated static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    private nonisolated static func base(_ address: String) -> URL {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["AIRTV_SUBTITLES"], let url = URL(string: text) { return url }
        #endif
        return URL(string: address)!
    }

    private nonisolated static var searchBase: URL { base("https://opensubtitles-v3.strem.io") }

    private nonisolated static func text(_ file: String) async throws -> String {
        let data = try await get(base("https://subs5.strem.io").appending(path: "en/download/subencoding-stremio-utf8/src-api/file/\(file)"))
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
    }

    private nonisolated static func get(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    private func log(_ text: String) { EventLog.shared.add("Subtitles: \(text)") }
}
