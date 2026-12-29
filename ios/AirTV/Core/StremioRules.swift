import Foundation

/// The debrid services that the streams can be filtered by.
enum DebridService: String, Codable, CaseIterable, Sendable {
    case torbox, realdebrid

    var name: String { self == .torbox ? "TorBox" : "Real-Debrid" }
}

/// One stream an addon offers: a torrent, or the addon's own link to the video, with what the addon says about it.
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
    /// The torrent's hash, in lowercase hex. Empty for a link.
    var hash = ""
    /// The magnet link to give to TorBox. Empty for a link.
    var magnet = ""
    /// The addon's own link to the video. Nil for a torrent. It can hold the addon's settings, so it is never logged.
    var link: String?
    /// The debrid service it plays through, when that is known. AirTV gives every torrent to TorBox.
    var service: DebridService?
    /// The addon says that its service still has to fetch the video.
    var waits = false
    /// The video file inside the torrent, when the addon says which one.
    var fileIndex: Int?
    /// The video's file name, when the addon says it.
    var fileName: String?

    var id: String { "\(addon)|\(hash)|\(link ?? "")|\(fileIndex.map(String.init) ?? "")|\(title)" }
}

/// Why an addon did not answer. It never holds the addon's address.
enum StremioError: LocalizedError, Equatable, Sendable {
    case badUrl, notFound, badManifest, badReply, refused, noAnswer, notSecure

    var errorDescription: String? {
        switch self {
        case .badUrl: "That is not an addon address."
        case .notFound: "This addon does not know this title."
        case .badManifest: "This addon did not answer with its name."
        case .badReply: "This addon answered with something else than streams."
        case .refused: "This addon refused the question."
        case .noAnswer: "This addon is not responding."
        case .notSecure: "This device only allows addons on the internet whose address begins with https."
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
        case .notSecure: "notSecure"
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

    /// The best first: what can play at once, then the highest quality, the most seeders and the largest. The TV has the same rule in
    /// `shared/streams.ts`.
    static func isBetter(_ first: StremioStream, _ second: StremioStream) -> Bool {
        if first.waits != second.waits { return !first.waits }
        let ranks = (rank(first.quality), rank(second.quality))
        if ranks.0 != ranks.1 { return ranks.0 < ranks.1 }
        if (first.seeders ?? -1) != (second.seeders ?? -1) { return (first.seeders ?? -1) > (second.seeders ?? -1) }
        return (first.size ?? 0) > (second.size ?? 0)
    }

    /// A stream without a known quality comes last.
    private static func rank(_ quality: String) -> Int {
        let ranks = ["4K", "1080p", "720p", "SD"]
        return ranks.firstIndex(of: quality.components(separatedBy: ", ")[0]) ?? ranks.count
    }

    // MARK: The addon's address

    /// The addon's address without `manifest.json` or a trailing slash. Nil when it is not an http(s) address.
    static func normalize(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An addon's Install button gives the same address with Stremio's own name in front.
        if text.lowercased().hasPrefix("stremio://") { text = "https://" + text.dropFirst("stremio://".count) }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.fragment = nil
        // The settings in an address can hold an escaped slash, which has to stay as it is.
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/manifest.json") { path.removeLast("/manifest.json".count) }
        while path.hasSuffix("/") { path.removeLast() }
        parts.percentEncodedPath = path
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

    /// Reads an addon's answer to a stream request: torrents, and the addon's own links to a video.
    static func parse(_ data: Data, addon: String = "") throws -> [StremioStream] {
        try items(data).filter(isPlayable).compactMap { item in
            let name = item["name"] as? String ?? ""
            let isTitled = item["title"] is String
            let title = (item["title"] as? String ?? item["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hints = item["behaviorHints"] as? [String: Any] ?? [:]
            let fileName = (hints["filename"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let magnet = (item["magnet"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let link = resolveLink(item["url"] as? String ?? "")
            let hash = hash(infoHash: item["infoHash"] as? String, magnet: magnet) ?? link?.hash
            let all = [title, name, fileName ?? ""].joined(separator: " ")
            // Comet, for one, has a picture in front of the name.
            let first = (title.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
                .replacingOccurrences(of: "^(?:📄|📁|🎬|ℹ)\u{FE0F}?\\s*", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            // The newer `description` often begins with something else than a name.
            let shown = [isTitled ? first : fileName ?? "", isTitled ? fileName ?? "" : first, name.replacingOccurrences(of: "\n", with: " ")].first { !$0.isEmpty }
            guard let shown else { return nil }
            var index = (item["fileIdx"] as? NSNumber).flatMap { $0.intValue >= 0 ? $0.intValue : nil }
            if index == nil { index = link?.fileIndex }
            return StremioStream(
                addon: addon,
                title: shown,
                quality: Title.quality(of: all),
                seeders: seeders(all),
                languages: streamLanguages(title),
                subtitles: hasSubtitles(hints, title),
                size: size(all, hints["videoSize"] as? NSNumber),
                hash: hash ?? "",
                magnet: hash.map { magnet ?? magnetLink(hash: $0, name: fileName ?? shown, trackers: trackers(item)) } ?? "",
                link: hash == nil ? webLink(item["url"]) : nil,
                service: service(item, hasHash: hash != nil, addon: addon),
                waits: hash == nil && matches("[⏳⬇]|\\buncached\\b|\\bdownload\\]", name),
                fileIndex: index,
                fileName: fileName
            )
        }
    }

    private static func items(_ data: Data) throws -> [[String: Any]] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = object["streams"] as? [Any] else { throw StremioError.badReply }
        return list.compactMap { $0 as? [String: Any] }
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// An address that a video can be asked from.
    static func webLink(_ url: Any?) -> String? {
        guard let text = (url as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), matches("^https?://[^/]", text) else { return nil }
        return text
    }

    /// A short video with which an addon says that something is wrong, such as `/static/exceptions/invalid_config.mp4`.
    static func isNotice(_ url: String) -> Bool { matches("/(?:static|videos)/(?:[^?#]*/)?[a-z0-9_-]+\\.mp4(?:[?#]|$)", url) }

    /// A torrent, or a link to a video that needs nothing more than the link.
    private static func isPlayable(_ item: [String: Any]) -> Bool {
        if hash(infoHash: item["infoHash"] as? String, magnet: item["magnet"] as? String) != nil { return true }
        guard let link = webLink(item["url"]), !isNotice(link), !matches("[❌⚠🚫]", item["name"] as? String ?? "") else { return false }
        // Neither the TV's player nor a handoff can send an addon's own headers along.
        let hints = item["behaviorHints"] as? [String: Any]
        return ((hints?["proxyHeaders"] as? [String: Any])?["request"] as? [String: Any] ?? [:]).isEmpty
    }

    /// What an addon says besides its streams: an error it shows as a stream, and how many streams AirTV has no way to play.
    /// Lines without a video that are no error, such as statistics, are left out.
    static func notes(_ data: Data) -> [String] {
        var (notes, others): ([String], Int) = ([], 0)
        for item in (try? items(data)) ?? [] where !isPlayable(item) {
            let name = item["name"] as? String ?? ""
            let text = item["title"] as? String ?? item["description"] as? String ?? ""
            if matches("[❌⚠🚫]|\\berror\\b", name) || isNotice(item["url"] as? String ?? "") {
                let says = [line(text), line(name)].first { !$0.isEmpty }
                if let says, !notes.contains(says) { notes.append(says) }
            } else if ["nzbUrl", "ytId", "url", "rarUrls", "zipUrls", "7zipUrls", "tgzUrls", "tarUrls"].contains(where: { item[$0] != nil && !(item[$0] is NSNull) }) {
                others += 1
            }
        }
        if others > 0 { notes.append(others == 1 ? "1 stream is of a kind that AirTV cannot play." : "\(others) streams are of a kind that AirTV cannot play.") }
        return Array(notes.prefix(4))
    }

    /// In one line and without addresses.
    private static func line(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: "(?i)https?://\\S+", with: "", options: .regularExpression)
        return String(plain.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ").prefix(160))
    }

    /// The debrid service a stream plays through. A torrent goes to TorBox. For a link it is in the address, as with Torrentio and
    /// MediaFusion, or in the short name that addons put in the stream's name, such as `[RD+]`.
    private static func service(_ item: [String: Any], hasHash: Bool, addon: String) -> DebridService? {
        if hasHash { return .torbox }
        if let found = captured("/(?:resolve|playback|usenet)/(torbox|realdebrid)/", in: item["url"] as? String ?? "")?.first {
            return DebridService(rawValue: found.lowercased())
        }
        func find(_ words: String, isShort: Bool) -> DebridService? {
            // The short names are in capitals. "1.2 TB" is a size.
            func has(_ pattern: String) -> Bool { words.range(of: pattern, options: .regularExpression) != nil }
            if matches("tor ?box", words) || isShort && has("(?:^|[^A-Za-z0-9.])(?<![\\d.] ?)(?:TB|TRB)(?![A-Za-z0-9])") { return .torbox }
            if matches("real[ -]?debrid", words) || isShort && has("(?:^|[^A-Za-z0-9])RD(?![A-Za-z0-9])") { return .realdebrid }
            return nil
        }
        return find(item["name"] as? String ?? "", isShort: true)
            ?? find("\(item["title"] as? String ?? "")\n\(item["description"] as? String ?? "")", isShort: false) ?? find(addon, isShort: true)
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

    /// Languages by their name, as the flag that Torrentio shows for them.
    private static let flags = [
        "english": "🇬🇧", "japanese": "🇯🇵", "russian": "🇷🇺", "italian": "🇮🇹", "portuguese": "🇵🇹", "spanish": "🇪🇸", "latino": "🇲🇽", "korean": "🇰🇷",
        "chinese": "🇨🇳", "taiwanese": "🇹🇼", "french": "🇫🇷", "german": "🇩🇪", "dutch": "🇳🇱", "hindi": "🇮🇳", "telugu": "🇮🇳", "tamil": "🇮🇳", "malayalam": "🇮🇳",
        "kannada": "🇮🇳", "marathi": "🇮🇳", "punjabi": "🇮🇳", "gujarati": "🇮🇳", "bengali": "🇧🇩", "polish": "🇵🇱", "lithuanian": "🇱🇹", "latvian": "🇱🇻",
        "estonian": "🇪🇪", "czech": "🇨🇿", "slovakian": "🇸🇰", "slovak": "🇸🇰", "slovenian": "🇸🇮", "hungarian": "🇭🇺", "romanian": "🇷🇴", "bulgarian": "🇧🇬",
        "serbian": "🇷🇸", "croatian": "🇭🇷", "ukrainian": "🇺🇦", "greek": "🇬🇷", "danish": "🇩🇰", "finnish": "🇫🇮", "swedish": "🇸🇪", "norwegian": "🇳🇴",
        "turkish": "🇹🇷", "arabic": "🇸🇦", "persian": "🇮🇷", "hebrew": "🇮🇱", "vietnamese": "🇻🇳", "indonesian": "🇮🇩", "malay": "🇲🇾", "thai": "🇹🇭",
        "multi": "Multi Audio", "🌎": "Multi Audio", "💃🏻": "🇲🇽",
    ]

    /// What an addon writes before a stream's subtitles. "Multi Subs" is one of Torrentio's languages instead.
    private static let subtitleMark = "(?i)📝|\\bsubtitles?:|(?<!multi )\\bsubs /"
    private static let languageMark = "(?i)🌐|🌎|🌍|🗣|\\blanguages?:"

    /// The languages in a part of a line. With `isMarked`, words that are no language are left out; otherwise every word has to be one.
    private static func readLanguages(_ text: some StringProtocol, isMarked: Bool) -> [String] {
        let tokens = text.split { "/|,+•·".contains($0) }
            .map { $0.replacingOccurrences(of: "\u{FE0F}", with: "").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { flags[$0.lowercased()] ?? $0 }
        let isKnown = { (token: String) in isFlag(token) || languageLabels.contains(token.lowercased()) }
        if isMarked { return tokens.filter { isKnown($0) || isLanguageToken($0) && !["unknown", "none"].contains($0.lowercased()) } }
        // A plain word on its own could be a file name, so one of them has to be a flag or an addon label.
        return tokens.allSatisfy(isLanguageToken) && tokens.contains(where: isKnown) ? tokens : []
    }

    /// The languages of a stream, as flags where they have one. Torrentio and Comet have a line of flags, such as "🇬🇧 / 🇷🇺 / Multi Subs".
    /// MediaFusion and AIOStreams put a mark in front, such as "🌐 English + Hindi" or "Languages: English".
    static func streamLanguages(_ title: String) -> [String] {
        let lines = title.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for line in lines.reversed() where !["👤", "💾", "⚙"].contains(where: { mark in line.unicodeScalars.contains(mark.unicodeScalars.first!) }) {
            let spoken = String(line[..<(line.range(of: subtitleMark, options: .regularExpression)?.lowerBound ?? line.endIndex)])
            var found = readLanguages(spoken, isMarked: false)
            if found.isEmpty, let mark = spoken.range(of: languageMark, options: .regularExpression) { found = readLanguages(spoken[mark.upperBound...], isMarked: true) }
            if !found.isEmpty {
                var seen: Set<String> = []
                return Array(found.filter { seen.insert($0).inserted }.prefix(20))
            }
        }
        return []
    }

    /// The languages as the list shows them: the first few, then how many were left out.
    static func languageLine(_ languages: [String]) -> String {
        guard !languages.isEmpty else { return "" }
        let shown = languages.prefix(shownLanguages).joined(separator: " ")
        let rest = languages.count - shownLanguages
        return rest > 0 ? "\(shown) +\(rest)" : shown
    }

    /// Whether subtitles are known to be available for the stream: `behaviorHints.videoHash` is the file's OpenSubtitles hash, and
    /// AIOStreams also names the subtitles in the file. Streams without either get no subtitle mark.
    static func hasSubtitles(_ hints: [String: Any], _ text: String = "") -> Bool {
        if let hash = hints["videoHash"] as? String, !hash.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return text.split(whereSeparator: \.isNewline).contains { part in
            let line = String(part)
            return line.range(of: subtitleMark, options: .regularExpression).map { !readLanguages(line[$0.upperBound...], isMarked: true).isEmpty } ?? false
        }
    }

    /// The torrent's hash, in lowercase hex, from `infoHash` or from a magnet's `xt=urn:btih:`.
    static func hash(infoHash: String?, magnet: String?) -> String? {
        if let infoHash, let found = hexHash(infoHash) { return found }
        guard let magnet, let range = magnet.range(of: "btih:([A-Za-z0-9]+)", options: [.regularExpression, .caseInsensitive]) else { return nil }
        let found = String(String(magnet[range]).dropFirst("btih:".count))
        return hexHash(found) ?? base32Hex(found)
    }

    /// The torrent's hash and file index from a link that goes through TorBox, so that AirTV can add the torrent by itself:
    /// `/resolve/torbox/<key>/<hash>/<name>/<index>/<file>` from Torrentio, and `/streaming_provider/<settings>/playback/torbox/<hash>/…`
    /// from MediaFusion. Links for other services are played as they are.
    static func resolveLink(_ url: String) -> (hash: String, fileIndex: Int?)? {
        guard let path = URLComponents(string: url)?.percentEncodedPath else { return nil }
        let parts = path.split(separator: "/").map(String.init)
        if let at = parts.firstIndex(of: "streaming_provider") {
            guard parts.count > at + 4, parts[at + 2] == "playback", parts[at + 3] == "torbox" else { return nil }
            return hexHash(parts[at + 4]).map { ($0, nil) }
        }
        guard let at = parts.firstIndex(of: "resolve"), parts.count > at + 3, parts[at + 1] == "torbox" else { return nil }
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
        guard let groups = captured("(?:👤|👥|🌱|⇄|seeders?)\\s*[:=]?\\s*(\\d+)", in: text), let first = groups.first else { return nil }
        return Int(first)
    }

    /// Such as `💾 2.1 GB`, the size the addon says the video is, or a size written plainly.
    static func size(_ text: String, _ videoSize: NSNumber?) -> Int64? {
        if let videoSize, videoSize.int64Value > 0 { return videoSize.int64Value }
        for pattern in ["(?:💾|📦|size)\\s*[:=]?\\s*([\\d.,]+)\\s*(TB|GB|MB)", "([\\d.,]+)\\s*(TB|GB|MB)"] {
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
