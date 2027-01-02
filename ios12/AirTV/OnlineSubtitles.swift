import Foundation

/// Finds English subtitles online for a movie or episode, and lines them up with the video. Only the title's IMDb ID and the episode are sent.
/// What says that it waits runs in the background.
enum OnlineSubtitles {
    /// A subtitle that was on when a video was left, so that it is on again the next time.
    private struct Kept: Codable {
        var file: String
        var subtitle: String
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        return URLSession(configuration: settings)
    }()

    // MARK: Finding. This waits.

    /// Best first. Empty when there are none, and nil when the service did not answer.
    static func find(for item: TraktItem, fileName: String, link: String, duration: Double) -> [FoundSubtitle]? {
        guard let imdb = Titles.shared.imdbID(item.title), let path = SubtitleRules.path(imdb: imdb, kind: item.title.kind, season: item.place?.season, episode: item.place?.episode) else { return [] }
        guard let data = try? get(URL(string: "https://opensubtitles-v3.strem.io")!.adding(path: path)), let all = SubtitleRules.candidates(data, fileName: fileName) else {
            EventLog.shared.add("Subtitles: no answer")
            return nil
        }
        // When the video's own subtitles appear, if its index says so.
        let reference = all.isEmpty ? [] : (try? URL(string: link).map { url in
            try SubtitleIndex.times { from, count in
                guard let data = Fetch.wait(for: url, from: from, count: count) else { throw URLError(.badServerResponse) }
                return data
            }
        }) ?? []
        var found: [FoundSubtitle] = []
        for batch in 0..<SubtitleRules.batches {
            let some = Array(all.dropFirst(batch * SubtitleRules.batch).prefix(SubtitleRules.batch))
            guard !some.isEmpty else { break }
            var texts = [String](repeating: "", count: some.count)
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: some.count) { index in
                let text = (try? self.text(some[index].file)) ?? ""
                lock.lock()
                texts[index] = text
                lock.unlock()
            }
            let chosen = SubtitleRules.choose(zip(some, texts).map { (candidate: $0, text: $1) }, reference: reference, duration: duration)
            if chosen.first?.isSynced == true {
                found = chosen
                break
            }
            // Those that only this device can show are left out as soon as there is one that the TV can show too.
            found += chosen
            if found.contains(where: { $0.worksOnTV }) { found.removeAll { !$0.worksOnTV } }
            // Without times to compare with, more downloads would not help to choose.
            if reference.isEmpty, found.contains(where: { $0.worksOnTV }) { break }
        }
        EventLog.shared.add("Subtitles: \(all.count) listed, \(reference.count) tracks to compare with, \(found.filter { $0.isSynced }.count) fit")
        return Array(found.prefix(SubtitleRules.shown))
    }

    /// The subtitle as a file on this device, lined up with the video.
    static func file(_ subtitle: WebSubtitle) throws -> URL {
        let text = try text(subtitle.file)
        let isStyled = SubtitleRules.isStyled(text)
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(subtitle.file).\(isStyled ? "ass" : "srt")")
        try Data((isStyled ? text : moved(text, by: subtitle)).utf8).write(to: place, options: .atomic)
        return place
    }

    /// VLC cannot change the speed of subtitles, so the times themselves are changed.
    static func moved(_ text: String, by subtitle: WebSubtitle) -> String {
        guard subtitle.shift != 0 || subtitle.speed != 1 else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { line -> String in
            guard line.contains("-->") else { return line }
            let times = Old.groups("(\\d+):(\\d\\d):(\\d\\d)[,.](\\d{1,3})", in: line).compactMap { match -> Double? in
                guard let hours = Double(match[1]), let minutes = Double(match[2]), let seconds = Double(match[3]), let rest = Double("0.\(match[4])") else { return nil }
                return max(0, (hours * 3600 + minutes * 60 + seconds + rest) * subtitle.speed + subtitle.shift)
            }
            guard times.count == 2 else { return line }
            return times.map { time in
                let all = Int((time * 1000).rounded())
                return String(format: "%02d:%02d:%02d,%03d", all / 3_600_000, all / 60000 % 60, all / 1000 % 60, all % 1000)
            }.joined(separator: " --> ")
        }.joined(separator: "\n")
    }

    private static func text(_ file: String) throws -> String {
        let data = try get(URL(string: "https://subs5.strem.io")!.adding(path: "en/download/subencoding-stremio-utf8/src-api/file/\(file)"))
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? ""
    }

    private static func get(_ url: URL) throws -> Data {
        let (data, response) = try session.answer(to: URLRequest(url: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    // MARK: Keeping what was chosen. On the main thread.

    private static let saved = SavedFile<[Kept]>("web-subtitles")
    private static var kept = saved.load() ?? []

    static func kept(for video: FileID) -> WebSubtitle? { kept.first { $0.file == video.description }.flatMap { WebSubtitle($0.subtitle) } }

    /// Nil forgets it.
    static func keep(_ subtitle: WebSubtitle?, for video: FileID) {
        let file = video.description
        guard kept.first(where: { $0.file == file })?.subtitle != subtitle?.text else { return }
        kept.removeAll { $0.file == file }
        if let subtitle { kept.append(Kept(file: file, subtitle: subtitle.text)) }
        kept = Array(kept.suffix(300))
        saved.save(kept)
    }

    static func clear() {
        kept = []
        saved.delete()
    }
}
