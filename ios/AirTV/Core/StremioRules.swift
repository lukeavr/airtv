import Foundation

/// One stream an addon offers: a torrent, with what the addon says about it.
struct StremioStream: Identifiable, Equatable, Sendable {
    /// The addon's own name.
    var addon = ""
    /// What the addon calls the stream, usually the file's name.
    var title: String
    /// Such as "4K, HDR".
    var quality: String
    var seeders: Int?
    /// The release's languages, such as flags or "Multi Audio", capped so that the list stays short.
    var languages: [String] = []
    /// Whether the addon says the stream has subtitles.
    var subtitles = false
    /// In bytes.
    var size: Int64?
    /// The torrent's hash, in lowercase hex.
    var hash: String
    /// The magnet link to give to TorBox.
    var magnet: String
    /// The video file inside the torrent, when the addon says which one.
    var fileIndex: Int?
    /// The video's file name, when the addon says it.
    var fileName: String?

    var id: String { "\(addon)|\(hash)|\(fileIndex.map(String.init) ?? "")|\(title)" }
}

/// Why an addon did not answer. It never holds the addon's address.
enum StremioError: LocalizedError, Equatable, Sendable {
    case badUrl, notFound, badManifest, badReply, refused, noAnswer

    var errorDescription: String? {
        switch self {
        case .badUrl: "That is not an addon address."
        case .notFound: "This addon does not know this title."
        case .badManifest: "This addon did not answer with its name."
        case .badReply: "This addon answered with something else than streams."
        case .refused: "This addon refused the question."
        case .noAnswer: "This addon is not responding."
        }
    }

    /// For the problem report, without the address.
    var code: String {
        switch self {
        case .badUrl: "badUrl"
        case .notFound: "notFound"
        case .badManifest: "badManifest"
        case .badReply: "badReply"
        case .refused: "refused"
        case .noAnswer: "noAnswer"
        }
    }
}

/// Rules for Stremio addons, shared with the TV, which has the same ones in `tv/service/src/stremio.ts`.
enum StremioRule {
    /// Trackers added to a magnet that does not name any, so that TorBox has somewhere to look for peers.
    static let defaultTrackers = [
        "udp://tracker.opentrackr.org:1337/announce",
        "udp://open.stealth.si:80/announce",
        "udp://tracker.torrent.eu.org:451/announce",
        "udp://exodus.desync.com:6969/announce",
    ]

    private static let videoTypes: Set<String> = ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts", "mpg", "mpeg", "wmv", "flv"]
    private static let sampleSize: Int64 = 300_000_000

    /// The highest quality first, then the most seeders, then the largest.
    static func sorted(_ found: [StremioStream]) -> [StremioStream] {
        found.sorted { first, second in
            if first.quality.isEmpty != second.quality.isEmpty { return !first.quality.isEmpty }
            if (first.seeders ?? -1) != (second.seeders ?? -1) { return (first.seeders ?? -1) > (second.seeders ?? -1) }
            return (first.size ?? 0) > (second.size ?? 0)
        }
    }

    // MARK: The addon's address

    /// The addon's address without `manifest.json` or a trailing slash. Nil when it is not an http(s) address.
    static func normalize(_ text: String) -> String? {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/manifest.json") { path.removeLast("/manifest.json".count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.path = path
        guard let url = parts.url else { return nil }
        var address = url.absoluteString
        while address.hasSuffix("/") { address.removeLast() }
        return address
    }

    /// Such as `stream/movie/tmdb:603.json`, or `stream/series/tt123:1:2.json`.
    static func streamPath(_ id: String, kind: Guess.Kind, season: Int?, episode: Int?) -> String {
        let type = kind == .movie ? "movie" : "series"
        var wanted = id
        if let season {
            wanted += ":\(season)"
            if let episode { wanted += ":\(episode)" }
        }
        return "stream/\(type)/\(wanted).json"
    }

    /// IMDb's ID as the addon expects it, with `tt` in front.
    static func imdbID(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.lowercased().hasPrefix("tt") ? trimmed : "tt\(trimmed)"
    }

    // MARK: Streams

    /// Reads an addon's answer to a stream request.
    static func parse(_ data: Data, addon: String = "") throws -> [StremioStream] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StremioError.badReply }
        guard let list = object["streams"] as? [Any] else { throw StremioError.badReply }
        return list.compactMap { $0 as? [String: Any] }.compactMap { item in
            let name = item["name"] as? String ?? ""
            let title = (item["title"] as? String ?? item["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hints = item["behaviorHints"] as? [String: Any] ?? [:]
            let fileName = (hints["filename"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let magnet = (item["magnet"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let link = resolveLink(item["url"] as? String ?? "")
            // Only torrents can be added to TorBox. A direct link has nothing to add, unless it is a debrid resolve link.
            guard let hash = hash(infoHash: item["infoHash"] as? String, magnet: magnet) ?? link?.hash else { return nil }
            let all = [title, name, fileName ?? ""].joined(separator: " ")
            let first = title.split(whereSeparator: \.isNewline).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            let shown = first.isEmpty ? (fileName ?? name.replacingOccurrences(of: "\n", with: " ")) : first
            guard !shown.isEmpty else { return nil }
            var index = (item["fileIdx"] as? NSNumber).flatMap { $0.intValue >= 0 ? $0.intValue : nil }
            if index == nil { index = link?.fileIndex }
            let languages = streamLanguages(title)
            return StremioStream(
                addon: addon,
                title: shown,
                quality: Title.quality(of: all),
                seeders: seeders(all),
                languages: languages,
                subtitles: hasSubtitles(hints),
                size: size(all, hints["videoSize"] as? NSNumber),
                hash: hash,
                magnet: magnet ?? magnetLink(hash: hash, name: fileName ?? shown, trackers: trackers(item)),
                fileIndex: index,
                fileName: fileName
            )
        }
    }

    /// How many languages of one stream are shown beside the peers, before the rest are counted.
    static let shownLanguages = 3
    private static let languageLabels: Set<String> = ["dubbed", "multi audio", "multi subs", "dual audio"]

    /// A flag such as 🇬🇧, made of two regional indicator symbols.
    static func isFlag(_ text: String) -> Bool {
        let scalars = Array(text.filter { !$0.isWhitespace }.unicodeScalars)
        guard scalars.count >= 2, scalars.count % 2 == 0 else { return false }
        return scalars.allSatisfy { $0.value >= 0x1F1E6 && $0.value <= 0x1F1FF }
    }

    private static func isLanguageToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return false }
        if languageLabels.contains(trimmed.lowercased()) || isFlag(trimmed) { return true }
        // A language name with no flag in Torrentio's table, such as "afrikaans".
        guard trimmed.range(of: "^[A-Za-z][A-Za-z -]{2,20}$", options: .regularExpression) != nil else { return false }
        return trimmed.range(of: "(?i)\\b(?:mkv|mp4|avi|mov|webm|torrent)\\b", options: .regularExpression) == nil
    }

    /// The languages Torrentio names in the last line of a stream's title, such as "🇬🇧 / 🇷🇺 / Multi Subs".
    static func streamLanguages(_ title: String) -> [String] {
        let lines = title.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let last = lines.last, !last.contains("👤"), !last.contains("💾"), !last.contains("⚙") else { return [] }
        let tokens = last.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty, tokens.allSatisfy(isLanguageToken) else { return [] }
        // A plain word on its own could be a file name, so one of them has to be a flag or an addon label.
        guard tokens.contains(where: { isFlag($0) || languageLabels.contains($0.lowercased()) }) else { return [] }
        return Array(tokens.prefix(20))
    }

    /// The languages as the list shows them: the first few, then how many were left out.
    static func languageLine(_ languages: [String]) -> String {
        guard !languages.isEmpty else { return "" }
        let shown = languages.prefix(shownLanguages).joined(separator: " ")
        let rest = languages.count - shownLanguages
        return rest > 0 ? "\(shown) +\(rest)" : shown
    }

    /// Whether subtitles are known to be available for the stream: Torrentio with a TorBox key sets `behaviorHints.videoHash`
    /// to the file's OpenSubtitles hash. Streams without it get no subtitle mark.
    static func hasSubtitles(_ hints: [String: Any]) -> Bool {
        guard let hash = hints["videoHash"] as? String else { return false }
        return !hash.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The torrent's hash, in lowercase hex, from `infoHash` or from a magnet's `xt=urn:btih:`.
    static func hash(infoHash: String?, magnet: String?) -> String? {
        if let infoHash, let found = hexHash(infoHash) { return found }
        guard let magnet, let range = magnet.range(of: "btih:([A-Za-z0-9]+)", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let found = String(String(magnet[range]).dropFirst("btih:".count))
        return hexHash(found) ?? base32Hex(found)
    }

    /// The torrent's hash and file index from a debrid link, such as
    /// `/resolve/torbox/<key>/<hash>/<name>/<index>/<file>`. Torrentio with a TorBox key answers only links.
    static func resolveLink(_ url: String) -> (hash: String, fileIndex: Int?)? {
        guard let path = URLComponents(string: url)?.percentEncodedPath else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard let at = parts.firstIndex(of: "resolve"), parts.count > at + 3 else { return nil }
        let raw = parts[at + 3]
        let decoded = raw.removingPercentEncoding ?? raw
        guard let hash = hexHash(decoded) ?? base32Hex(decoded) else { return nil }
        let index = parts.count > at + 5 ? parts[at + 5] : ""
        return (hash, Int(index))
    }

    /// A 40 character hex hash, in lowercase.
    static func hexHash(_ text: String) -> String? {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard lower.count == 40, lower.allSatisfy({ $0.isHexDigit }) else { return nil }
        return lower
    }

    /// A 32 character base32 hash, such as magnets sometimes hold, as 40 hex characters.
    static func base32Hex(_ text: String) -> String? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        let chars = Array(text.uppercased())
        guard chars.count == 32 else { return nil }
        var buffer = 0
        var bits = 0
        var bytes: [UInt8] = []
        for char in chars {
            guard let index = alphabet.firstIndex(of: char) else { return nil }
            buffer = (buffer << 5) | index
            bits += 5
            while bits >= 8 {
                bits -= 8
                bytes.append(UInt8((buffer >> bits) & 0xff))
            }
            buffer &= bits == 0 ? 0 : (1 << bits) - 1
        }
        guard bytes.count == 20 else { return nil }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func magnetLink(hash: String, name: String, trackers: [String]) -> String {
        var parts = ["xt=urn:btih:\(hash.lowercased())"]
        if !name.isEmpty { parts.append("dn=\(encoded(name))") }
        for tracker in trackers { parts.append("tr=\(encoded(tracker))") }
        return "magnet:?" + parts.joined(separator: "&")
    }

    /// The same escaping as the TV's `encodeURIComponent`, with a plus for a space.
    private static func encoded(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value).replacingOccurrences(of: "%20", with: "+")
    }

    /// The trackers the addon names in `sources`, such as `tracker:udp://host:port/announce`.
    private static func trackers(_ item: [String: Any]) -> [String] {
        let sources = (item["sources"] as? [Any] ?? []).compactMap { $0 as? String }
        let found = sources.compactMap { text -> String? in
            guard text.hasPrefix("tracker:") else { return nil }
            let tracker = String(text.dropFirst("tracker:".count)).trimmingCharacters(in: .whitespaces)
            return tracker.isEmpty ? nil : tracker
        }
        return found.isEmpty ? defaultTrackers : found
    }

    /// Such as `👤 120` or `Seeders: 12`.
    static func seeders(_ text: String) -> Int? {
        guard let groups = captured("(?:👤|seeders?)\\s*[:=]?\\s*(\\d+)", in: text), let first = groups.first else { return nil }
        return Int(first)
    }

    /// Such as `💾 2.1 GB`, the size the addon says the video is, or a size written plainly.
    static func size(_ text: String, _ videoSize: NSNumber?) -> Int64? {
        if let videoSize, videoSize.int64Value > 0 { return videoSize.int64Value }
        for pattern in ["(?:💾|size)\\s*[:=]?\\s*([\\d.,]+)\\s*(TB|GB|MB)", "([\\d.,]+)\\s*(TB|GB|MB)"] {
            guard let groups = captured(pattern, in: text), groups.count >= 2, let number = Double(groups[0].replacingOccurrences(of: ",", with: ".")) else { continue }
            switch groups[1].uppercased() {
            case "TB": return Int64(number * 1e12)
            case "GB": return Int64(number * 1e9)
            default: return Int64(number * 1e6)
            }
        }
        return nil
    }

    /// The parts of the first match of `pattern` that are in brackets, in order.
    private static func captured(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1 else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    // MARK: Choosing the file

    /// The video to play in a torrent. `fileName` is the addon's file name; `index` is its `fileIdx`.
    /// Without either, the largest video that is not a sample is used.
    static func pickVideo(from files: [TorBoxReply.RawFile], index: Int?, fileName: String? = nil) -> TorBoxReply.RawFile? {
        let playable = files.filter { !$0.infected && !$0.zipped && videoTypes.contains(($0.path as NSString).pathExtension.lowercased()) }
        if let fileName, !fileName.isEmpty {
            let wanted = (fileName as NSString).lastPathComponent.lowercased()
            if let found = playable.first(where: { ($0.path as NSString).lastPathComponent.lowercased() == wanted || $0.path.lowercased() == fileName.lowercased() }) {
                return found
            }
        }
        if let index, files.indices.contains(index) {
            let wanted = files[index]
            if let found = playable.first(where: { $0.id == wanted.id && $0.path == wanted.path }) { return found }
        }
        let real = playable.filter { !isSample($0) }
        let pool = real.isEmpty ? playable : real
        return pool.max { ($0.size, $0.id) < ($1.size, $1.id) }
    }

    private static func isSample(_ file: TorBoxReply.RawFile) -> Bool {
        guard file.size < sampleSize else { return false }
        return file.path.lowercased().split { !$0.isLetter && !$0.isNumber }.contains("sample")
    }
}
