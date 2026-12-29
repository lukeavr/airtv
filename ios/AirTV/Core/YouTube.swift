import Foundation

/// A YouTube video or live, from a link or a bare ID.
struct YouTubeVideo: Equatable, Sendable {
    var id: String
    /// Where to start, in seconds.
    var start = 0

    init(id: String, start: Int = 0) { (self.id, self.start) = (id, start) }

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isID(text) {
            id = text
            return
        }
        guard let parts = URLComponents(string: text.contains("://") ? text : "https://" + text), let host = parts.host?.lowercased() else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        var found: String?
        if host == "youtu.be" {
            found = path.first
        } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            found = query("v") ?? (path.count > 1 && ["live", "shorts", "embed"].contains(path[0]) ? path[1] : nil)
        }
        guard let found, Self.isID(found) else { return nil }
        id = found
        start = Self.seconds(query("t") ?? query("start") ?? "")
    }

    static func isID(_ text: String) -> Bool {
        text.utf8.count == 11 && text.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
    }

    /// Reads 90, 90s and 1h2m3s.
    static func seconds(_ text: String) -> Int {
        if let plain = Int(text) { return max(0, plain) }
        var (total, digits) = (0, "")
        for letter in text.lowercased() {
            if letter.isNumber { digits.append(letter); continue }
            guard let number = Int(digits), number < 1_000_000, let unit = ["h": 3600, "m": 60, "s": 1][letter] else { return 0 }
            total += number * unit
            digits = ""
        }
        return digits.isEmpty ? total : 0
    }
}

/// A YouTube video that plays on YouTube's page on another iPhone or iPad, or is handed to it. In the messages between them it takes the place
/// of a file's ID, such as `youtube:<id>`, or `youtube:<id>:live` for a live one, which has no position.
struct YouTubeFile: Equatable, Sendable {
    var id: String
    var isLive = false

    init(id: String, isLive: Bool = false) { (self.id, self.isLive) = (id, isLive) }

    init?(file: String) {
        let parts = file.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 || parts.count == 3 && parts[2] == "live", parts[0] == "youtube", YouTubeVideo.isID(parts[1]) else { return nil }
        self.init(id: parts[1], isLive: parts.count == 3)
    }

    var file: String { "youtube:\(id)" + (isLive ? ":live" : "") }
}

/// One message from YouTube's remote connection, such as `nowPlaying` with its values.
struct YouTubeEvent: Equatable, Sendable {
    /// Its number, which the next request repeats.
    var number: Int
    var name: String
    /// The first value, when it is plain text. The session's own numbers come this way.
    var text: String?
    var values: [String: String] = [:]
}

/// Puts the lines of YouTube's answer back together. Each part is a length on its own line, and then a list in JSON that can take several lines.
struct YouTubeEventReader {
    private var part = ""

    mutating func add(_ line: String) -> [YouTubeEvent] {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        // The length is not needed: a part is whole once it can be read.
        if trimmed.isEmpty || part.isEmpty && Int(trimmed) != nil { return [] }
        part += line + "\n"
        guard trimmed.hasSuffix("]"), let list = try? JSONSerialization.jsonObject(with: Data(part.utf8)) as? [Any] else { return [] }
        part = ""
        return list.compactMap(Self.event)
    }

    static func events(in answer: String) -> [YouTubeEvent] {
        var reader = YouTubeEventReader()
        return answer.components(separatedBy: "\n").flatMap { reader.add($0) }
    }

    private static func event(_ item: Any) -> YouTubeEvent? {
        guard let item = item as? [Any], item.count > 1, let number = item[0] as? Int,
              let content = item[1] as? [Any], let name = content.first as? String else { return nil }
        var event = YouTubeEvent(number: number, name: name)
        guard content.count > 1 else { return event }
        event.text = content[1] as? String
        for (key, value) in content[1] as? [String: Any] ?? [:] {
            if let text = value as? String { event.values[key] = text } else if let list = value as? [Any] { event.values[key] = list.map { "\($0)" }.joined(separator: ",") } else if let number = value as? NSNumber { event.values[key] = number.stringValue }
        }
        return event
    }
}

/// What YouTube's app on the TV says that it is doing.
struct YouTubeState: Equatable, Sendable {
    enum Status: String, Sendable { case stopped, loading, playing, paused, advert }

    var status = Status.stopped
    var video: String?
    var position = 0.0
    var duration = 0.0
    /// The qualities that the TV offers for this video, and the one in use, by their height. 0 is automatic. Empty until the TV tells.
    var qualities: [Int] = []
    var quality: Int?

    mutating func take(_ event: YouTubeEvent) {
        switch event.name {
        case "nowPlaying":
            // Without a video, nothing is playing.
            guard let video = event.values["videoId"], !video.isEmpty else { self = YouTubeState(); return }
            if video != self.video { (qualities, quality) = ([], nil) }
            self.video = video
            read(event.values)
        case "onStateChange": read(event.values)
        case "onVideoQualityChanged":
            guard event.values["videoId"].map({ $0 == video }) ?? true else { return }
            quality = event.values["qualityLevel"].flatMap(Int.init) ?? quality
            let levels = (event.values["availableQualityLevels"] ?? "").split { !$0.isNumber }.compactMap { Int($0) }
            if !levels.isEmpty { qualities = YouTubeQuality.sorted(levels) }
        case "loungeScreenDisconnected": self = YouTubeState()
        default: break
        }
    }

    private mutating func read(_ values: [String: String]) {
        if let time = values["currentTime"].flatMap(Double.init), time.isFinite { position = max(0, time) }
        if let length = values["duration"].flatMap(Double.init), length.isFinite { duration = max(0, length) }
        switch values["state"].flatMap(Int.init) {
        case 1: status = .playing
        case 2: status = .paused
        case 0, 3, 5: status = .loading
        case 1081: status = .advert
        case .some: status = .stopped
        case nil: break
        }
    }
}

/// What YouTube's site is told about this device, so that it shows itself as it does in Safari.
enum YouTubeSite {
    /// What AirTV puts after the web view's own name, on YouTube's pages. The web view is the same browser as Safari, but its name has no version.
    /// Without one, YouTube takes it for an old browser and plays only 360p.
    static func safari(system: String, isPad: Bool) -> String {
        let version = system.split(separator: ".").prefix(2).joined(separator: ".")
        // An iPad's web view calls itself a Mac, as its Safari does.
        return isPad ? "Version/\(version) Safari/605.1.15" : "Version/\(version) Mobile/15E148 Safari/604.1"
    }

    /// Whether the pages of this host get that name. Nil for a host that keeps what the page before it had.
    /// Google's sign-in gets the web view's own name, because Google wants to know that it is inside an app.
    static func isYouTube(_ host: String) -> Bool? {
        let host = host.lowercased()
        if host.hasPrefix("accounts.") || host == "google.com" || host.hasSuffix(".google.com") { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com") ? true : nil
    }

    private static let (dark, light): (UInt64, UInt64) = (0x400, 0x80000)

    /// YouTube keeps its theme in one part of its cookie `PREF`, named f6, as bits. The other settings in the cookie stay as they are.
    static func preferences(_ old: String, isDark: Bool) -> String {
        var parts = old.split(separator: "&").map(String.init)
        let place = parts.firstIndex { $0.hasPrefix("f6=") }
        let bits = place.flatMap { UInt64(parts[$0].dropFirst(3), radix: 16) } ?? 0
        let new = "f6=" + String(bits & ~(dark | light) | (isDark ? dark : light), radix: 16)
        if let place { parts[place] = new } else { parts.append(new) }
        return parts.joined(separator: "&")
    }
}

/// The names of YouTube's qualities, for the choice on the remote.
enum YouTubeQuality {
    static let automatic = "Auto"

    static func name(_ height: Int) -> String { height == 0 ? automatic : "\(height)p" }
    static func height(_ name: String) -> Int? { name == automatic ? 0 : name.hasSuffix("p") ? Int(name.dropLast()) : nil }

    /// Automatic first, then the best.
    static func sorted(_ heights: [Int]) -> [Int] { Set(heights).sorted { $0 == 0 || $1 != 0 && $0 > $1 } }

    /// What the player on YouTube's page calls them.
    private static let words = [
        "auto": 0, "tiny": 144, "small": 240, "medium": 360, "large": 480, "hd720": 720, "hd1080": 1080, "hd1440": 1440, "hd2160": 2160, "highres": 4320,
    ]

    static func names(ofWords list: [String]) -> [String] { sorted(list.compactMap { words[$0] }).map(name) }
    static func word(ofName name: String) -> String? { height(name).flatMap { height in words.first { $0.value == height }?.key } }
}
