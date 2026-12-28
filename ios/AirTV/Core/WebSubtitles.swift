import Foundation

/// An English subtitle found online, and how it is lined up with the video. The TV has the same rules in `shared/subtitles.ts`.
struct WebSubtitle: Equatable, Hashable, Sendable {
    /// Asks the TV to find English subtitles for the video.
    static let auto = "web:auto"
    /// How far one press moves subtitles, in seconds.
    static let step = 0.25

    /// The number of its file at the service.
    var file: String
    /// Seconds added to every line, after its time is multiplied by `speed`.
    var shift = 0.0
    var speed = 1.0
}

extension WebSubtitle {
    /// Reads text such as `web:1951976249:-1280:1.042709`: the file, the shift in milliseconds and the speed.
    init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "web", (1...15).contains(parts[1].count), parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
              let shift = Int(parts[2]), let speed = Double(parts[3]), speed > 0, speed < 10 else { return nil }
        self.init(file: parts[1], shift: Double(shift) / 1000, speed: speed)
    }

    var text: String { "web:\(file):\(Int((shift * 1000).rounded())):\((speed * 1_000_000).rounded() / 1_000_000)" }
}

/// An English subtitle to choose from.
struct FoundSubtitle: Equatable, Hashable, Sendable {
    var subtitle: WebSubtitle
    /// The release it was made for.
    var release: String
    /// Lined up with the times of the video's own subtitles.
    var isSynced: Bool
    /// The TV shows SRT only.
    var worksOnTV = true

    var name: String {
        ["English", isSynced ? "synced" : nil, worksOnTV ? nil : "not on the TV", release.isEmpty ? nil : release].compactMap { $0 }.joined(separator: ", ")
    }
}

/// Choosing and lining up English subtitles. The TV has the same rules in `tv/service/src/subtitles.ts`.
enum SubtitleRules {
    /// An English subtitle that the search listed.
    struct Candidate: Equatable, Sendable {
        var file: String
        var release: String
    }

    struct Alignment: Equatable, Sendable {
        /// The share of lines that start when a line of the reference does.
        var score = 0.0
        var shift = 0.0
        var speed = 1.0
    }

    /// How many subtitles are downloaded at a time, and how often another few are tried when none of them fit.
    static let batch = 6
    static let batches = 3
    static let shown = 5
    /// A forced or broken file holds only a few lines.
    private static let fewestLines = 20
    /// Below this share, the subtitle is for another cut or another title.
    private static let fits = 0.4
    /// The furthest that subtitles are moved, in seconds.
    private static let range = 120.0
    private static let step = 0.05
    private static let film = 24000.0 / 1001
    private static let speeds = [1, 25 / film, film / 25, 24 / film, film / 24, 25.0 / 24, 24.0 / 25]

    private static let sources = [
        "bluray": "disc", "bdrip": "disc", "brrip": "disc", "bdremux": "disc", "hddvd": "disc", "web": "web", "webrip": "web", "webdl": "web",
        "amzn": "web", "nf": "web", "atvp": "web", "dsnp": "web", "hmax": "web", "hdtv": "tv", "pdtv": "tv", "dvdrip": "dvd", "dvd": "dvd",
    ]
    private static let cuts = ["extended", "unrated", "theatrical", "remastered", "uncut", "imax", "directors"]

    private static func words(_ name: String) -> [String] {
        name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }

    /// The service's path for a movie, or for one episode of a show.
    static func path(imdb: String, kind: Guess.Kind, season: Int?, episode: Int?) -> String? {
        guard kind == .show else { return "subtitles/movie/\(imdb).json" }
        guard let season, let episode else { return nil }
        return "subtitles/series/\(imdb):\(season):\(episode).json"
    }

    /// How well a release name fits the video's file name.
    static func nameScore(_ release: String, _ fileName: String) -> Double {
        let theirs = words(release)
        let ours = words(fileName.replacing(#/\.[A-Za-z0-9]{2,4}$/#, with: ""))
        let source = { (list: [String]) in list.lazy.compactMap { sources[$0] }.first }
        var score = 0.0
        // The group that made a release comes last in its name.
        if let group = ours.last, group.count > 2, theirs.contains(group) { score += 4 }
        if let theirSource = source(theirs), let ourSource = source(ours) { score += theirSource == ourSource ? 3 : -1 }
        for cut in cuts where theirs.contains(cut) != ours.contains(cut) { score -= 2 }
        if theirs.contains("forced") { score -= 10 }
        return score + Double(Set(theirs).intersection(ours).count) / Double(max(1, ours.count))
    }

    /// Reads the search's answer: English only, without doubles, with the best names first. Nil when it is something else.
    static func candidates(_ data: Data, fileName: String) -> [Candidate]? {
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = reply["subtitles"] as? [[String: Any]] else { return nil }
        var seen: Set<String> = []
        var found: [Candidate] = []
        for item in list {
            guard let language = item["lang"] as? String, ["eng", "en"].contains(language.lowercased()),
                  let match = (item["url"] as? String)?.firstMatch(of: #//file/([0-9]{1,15})$/#) else { continue }
            let file = String(match.1)
            guard seen.insert(file).inserted else { continue }
            let names = [item["movieReleaseName"], item["subtitleFileName"]].compactMap { $0 as? String }
            found.append(Candidate(file: file, release: String((names.first { !$0.isEmpty } ?? "").prefix(200))))
        }
        return found.enumerated().map { (place: $0.offset, candidate: $0.element, score: nameScore($0.element.release, fileName)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.place < $1.place }.map(\.candidate)
    }

    /// When each line of an SRT file starts, in seconds.
    static func lines(_ text: String) -> [Double] {
        text.matches(of: #/(\d+):(\d\d):(\d\d)[,.](\d{1,3})\s*-->/#).compactMap { match in
            guard let hours = Double(match.1), let minutes = Double(match.2), let seconds = Double(match.3),
                  let rest = Double("0.\(match.4)") else { return nil }
            return hours * 3600 + minutes * 60 + seconds + rest
        }.sorted()
    }

    /// Styled subtitles, which only this device can show.
    static func isStyled(_ text: String) -> Bool { text.contains("[Events]") && text.contains("Dialogue:") }

    /// Finds the one shift and speed that put most lines at the times of the reference. Both lists are sorted.
    static func align(_ reference: [Double], _ lines: [Double]) -> Alignment {
        var best = Alignment()
        guard !reference.isEmpty, !lines.isEmpty else { return best }
        let size = Int((2 * range / step).rounded()) + 1
        for speed in speeds {
            // Every pair of a line and a time votes for the shift between them.
            var votes = [Int32](repeating: 0, count: size)
            var from = 0
            for line in lines {
                let time = line * speed
                while from < reference.count, reference[from] < time - range { from += 1 }
                var i = from
                while i < reference.count, reference[i] <= time + range {
                    votes[min(size - 1, max(0, Int(((reference[i] - time + range) / step).rounded())))] += 1
                    i += 1
                }
            }
            var (most, place) = (Int32(-1), 1)
            for i in 1..<(size - 1) {
                let sum = votes[i - 1] + votes[i] + votes[i + 1]
                if sum > most { (most, place) = (sum, i) }
            }
            var shift = Double(place) * step - range
            let near = lines.map { difference(reference, $0 * speed + shift) }.filter { abs($0) < 0.3 }.sorted()
            if !near.isEmpty { shift += near[near.count / 2] }
            let score = Double(lines.count { abs(difference(reference, $0 * speed + shift)) < 0.2 }) / Double(lines.count)
            if score > best.score { best = Alignment(score: score, shift: shift, speed: speed) }
        }
        return best
    }

    /// How far the closest of `times` is from `time`.
    private static func difference(_ times: [Double], _ time: Double) -> Double {
        var (low, high) = (0, times.count - 1)
        while low < high {
            let middle = (low + high) / 2
            if times[middle] < time { low = middle + 1 } else { high = middle }
        }
        let after = times[low] - time
        guard low > 0 else { return after }
        let before = times[low - 1] - time
        return -before < after ? before : after
    }

    /// Puts downloaded subtitles in order, best first. When any fit the video's own subtitles, only those are kept.
    /// Those that the TV cannot show are used only when there is nothing else.
    static func choose(_ files: [(candidate: Candidate, text: String)], reference: [[Double]], duration: Double) -> [FoundSubtitle] {
        var fitting: [(found: FoundSubtitle, score: Double)] = []
        var (others, late, styled): ([FoundSubtitle], [FoundSubtitle], [FoundSubtitle]) = ([], [], [])
        for (candidate, text) in files {
            var found = FoundSubtitle(subtitle: WebSubtitle(file: candidate.file), release: candidate.release, isSynced: false)
            if isStyled(text) {
                found.worksOnTV = false
                styled.append(found)
                continue
            }
            let lines = lines(text)
            guard lines.count >= fewestLines else { continue }
            if let best = reference.map({ align($0, lines) }).max(by: { $0.score < $1.score }), best.score >= fits {
                found.subtitle.shift = best.shift
                found.subtitle.speed = best.speed
                found.isSynced = true
                fitting.append((found, best.score))
            } else if duration > 0, lines[lines.count - 1] > duration + 30 {
                // Lines after the end of the video belong to a longer cut.
                late.append(found)
            } else {
                others.append(found)
            }
        }
        if !fitting.isEmpty { return fitting.sorted { $0.score > $1.score }.map(\.found) }
        return others.isEmpty && late.isEmpty ? styled : others + late
    }
}
