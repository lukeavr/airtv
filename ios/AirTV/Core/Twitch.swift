import Foundation

/// A live channel on Twitch, and how to read what Twitch says about it. The LG TV has the same rules in `shared/twitch.ts` and
/// `tv/service/src/twitch.ts`.
struct TwitchChannel: Hashable, Sendable {
    /// In lowercase, as in the channel's address.
    let name: String

    private static let letters = Set("abcdefghijklmnopqrstuvwxyz0123456789_")
    private static let filePrefix = "twitch:"

    /// Reads a channel's name or a link to it, such as `twitch.tv/name`.
    init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let place = text.range(of: "twitch.tv/") {
            text = String(text[place.upperBound...].prefix { !"/?#".contains($0) })
        } else if text.hasPrefix("@") {
            text.removeFirst()
        }
        guard (1...25).contains(text.count), text.allSatisfy(Self.letters.contains) else { return nil }
        name = text
    }

    /// Pages of Twitch's site whose address looks like that of a channel.
    private static let pages: Set<String> = [
        "about", "activate", "activity", "annual-recap", "bits", "broadcast", "browse", "categories", "clips", "creatorcamp", "directory", "discover",
        "downloads", "drops", "explore", "feed", "following", "friends", "giftcards", "home", "inventory", "jobs", "legal", "login", "logout", "messages",
        "moderator", "notifications", "p", "passport", "popout", "prime", "privacy", "products", "redeem", "search", "settings", "signup", "store",
        "subscriptions", "team", "turbo", "user", "videos", "wallet",
    ]

    /// Reads the address of a channel's own page on Twitch's site. Its other pages, such as its old videos, are not the live stream.
    init?(site address: URL) {
        guard let host = address.host()?.lowercased(), ["twitch.tv", "www.twitch.tv", "m.twitch.tv"].contains(host) else { return nil }
        let parts = address.pathComponents.filter { $0 != "/" }
        guard parts.count == 1, let channel = TwitchChannel(parts[0]), !Self.pages.contains(channel.name) else { return nil }
        self = channel
    }

    /// Reads the ID that a TV uses for what it plays.
    init?(file: String) {
        guard file.hasPrefix(Self.filePrefix) else { return nil }
        let rest = String(file.dropFirst(Self.filePrefix.count))
        guard let channel = TwitchChannel(rest), channel.name == rest else { return nil }
        self = channel
    }

    /// Takes the place of a file's ID in messages between devices, such as `twitch:name`.
    var file: String { Self.filePrefix + name }
}

/// One of the pictures that a channel offers.
struct TwitchQuality: Hashable, Sendable {
    /// Such as "1080p60", or "Audio only".
    var name: String
    var link: String
    /// Bits a second.
    var bandwidth: Int
    var isAudioOnly: Bool
}

enum TwitchFailure: Error, Equatable {
    /// The channel is not live, or does not exist.
    case offline
    /// Twitch gave no stream. The code is for the report.
    case refused(String)
    case noAnswer

    /// In one word for a paired device, as in `FailReason`.
    var reason: String { self == .offline ? "offline" : "twitch" }

    var text: String {
        switch self {
        case .offline: "This channel is not live."
        case .refused: "Twitch did not give a stream. Try again, or open the Twitch app."
        case .noAnswer: "Twitch did not answer. Check your connection and try again."
        }
    }

    var code: String {
        switch self {
        case .offline: "offline"
        case .refused(let code): code
        case .noAnswer: "no answer"
        }
    }
}

/// How Twitch's own website asks for a stream, for somebody who is not signed in. Twitch does not document this, so it can stop working.
enum TwitchRule {
    /// The website's own number. It is the same for everybody.
    static let client = "kimne78kx3ncx6brgo4mv6wki5h1ko"
    private static let query = "ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9"

    struct Pass: Equatable, Sendable {
        var value: String
        var signature: String
    }

    static func passRequest(_ channel: TwitchChannel) -> Data {
        let body: [String: Any] = [
            "operationName": "PlaybackAccessToken",
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": query]],
            "variables": ["isLive": true, "login": channel.name, "isVod": false, "vodID": "", "playerType": "embed", "platform": "site"],
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func pass(status: Int, _ data: Data) throws -> Pass {
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let content = reply?["data"] as? [String: Any] else { throw TwitchFailure.refused("pass \(status)") }
        // Twitch answers without a pass when there is no such channel.
        guard let pass = content["streamPlaybackAccessToken"] as? [String: Any] else { throw TwitchFailure.offline }
        guard let value = pass["value"] as? String, let signature = pass["signature"] as? String else { throw TwitchFailure.refused("bad pass") }
        return Pass(value: value, signature: signature)
    }

    /// The address of the list of qualities.
    static func list(_ channel: TwitchChannel, _ pass: Pass, number: Int) -> URL? {
        let fields = [
            ("platform", "web"), ("p", String(number)), ("allow_source", "true"), ("allow_audio_only", "true"),
            ("playlist_include_framerate", "true"), ("multigroup_video", "true"), ("supported_codecs", "h264"), ("fast_bread", "true"),
            ("sig", pass.signature), ("token", pass.value),
        ]
        // URLComponents leaves a plus as it is, which a server reads as a space.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let query = fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&")
        return URL(string: "https://usher.ttvnw.net/api/v2/channel/hls/\(channel.name).m3u8?\(query)")
    }

    /// The qualities in a channel's list, best first, with the sound alone last.
    static func qualities(status: Int, _ data: Data) throws -> [TwitchQuality] {
        if status == 404 { throw TwitchFailure.offline }
        let text = String(decoding: data, as: UTF8.self)
        guard status == 200, text.hasPrefix("#EXTM3U") else { throw TwitchFailure.refused("list \(status)") }
        var found: [TwitchQuality] = []
        var fields: [String: String]?
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                fields = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if !line.hasPrefix("#"), let now = fields {
                fields = nil
                let height = now["RESOLUTION"]?.split(separator: "x").last.flatMap { Int($0) }
                let rate = now["FRAME-RATE"].flatMap(Double.init).map { Int($0.rounded()) } ?? 0
                let name = height.map { "\($0)p\(rate > 30 ? String(rate) : "")" } ?? "Audio only"
                // Two sizes can have the same name, and the first one is the channel's own.
                guard !found.contains(where: { $0.name == name }) else { continue }
                found.append(TwitchQuality(name: name, link: line, bandwidth: now["BANDWIDTH"].flatMap(Int.init) ?? 0, isAudioOnly: height == nil))
            }
        }
        guard !found.isEmpty else { throw TwitchFailure.refused("empty list") }
        return found.sorted { ($0.isAudioOnly ? -1 : $0.bandwidth) > ($1.isAudioOnly ? -1 : $1.bandwidth) }
    }

    /// The quality chosen last, or the best one when the channel does not have it.
    static func choose(_ wanted: String?, from all: [TwitchQuality]) -> TwitchQuality? { all.first { $0.name == wanted } ?? all.first }

    /// Reads fields such as `BANDWIDTH=1,CODECS="a,b"`.
    private static func attributes(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var (key, value, isKey, isQuoted) = ("", "", true, false)
        for letter in text + "," {
            switch letter {
            case "\"": isQuoted.toggle()
            case "=" where isKey: isKey = false
            case "," where !isQuoted:
                result[key] = value
                (key, value, isKey) = ("", "", true)
            default: if isKey { key.append(letter) } else { value.append(letter) }
            }
        }
        return result
    }
}

// MARK: The owner's own sign-in, on a TV

/// A followed channel that is live.
struct TwitchLive: Hashable, Identifiable, Sendable {
    var channel: TwitchChannel
    /// As the channel writes it.
    var name: String
    var title: String
    var game: String
    var viewers: Int
    var picture: URL?

    var id: String { channel.name }
    /// The game, and how many are watching.
    var detail: String { ([game].filter { !$0.isEmpty } + ["\(Self.short(viewers)) watching"]).joined(separator: "  ·  ") }

    /// 950, 1.2K or 34K.
    static func short(_ count: Int) -> String {
        count < 1000 ? "\(count)" : count < 10000 ? count / 100 % 10 == 0 ? "\(count / 1000)K" : "\(count / 1000).\(count / 100 % 10)K" : "\(count / 1000)K"
    }

    static func read(_ data: Data, stamp: Int) -> [TwitchLive] {
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (reply?["data"] as? [[String: Any]] ?? []).compactMap { one in
            guard let login = one["user_login"] as? String, let channel = TwitchChannel(file: "twitch:" + login) else { return nil }
            let picture = (one["thumbnail_url"] as? String)?.replacingOccurrences(of: "{width}", with: "440").replacingOccurrences(of: "{height}", with: "248")
            return TwitchLive(
                channel: channel, name: (one["user_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? login, title: one["title"] as? String ?? "",
                game: one["game_name"] as? String ?? "", viewers: one["viewer_count"] as? Int ?? 0, picture: picture.flatMap { URL(string: "\($0)?t=\(stamp)") }
            )
        }
    }
}

extension TwitchFailure {
    /// What went wrong while signing in.
    var signInText: String {
        switch self {
        case .refused("client"): "Twitch does not know this Client ID. Check it in AirTV on your iPhone or iPad."
        case .refused("code"): "The code has run out. Sign in again."
        default: "Twitch did not answer. Try again."
        }
    }
}

/// Twitch's documented way to sign in on a device without a keyboard, with a public application of the owner's own, so that there is no secret.
extension TwitchRule {
    /// Only which channels are followed.
    static let scope = "user:read:follows"

    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    static func device(status: Int, _ data: Data) throws -> (device: String, code: String, wait: Double) {
        guard status < 500 else { throw TwitchFailure.noAnswer }
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let device = reply?["device_code"] as? String, let code = reply?["user_code"] as? String else { throw TwitchFailure.refused("client") }
        return (device, code, max(1, reply?["interval"] as? Double ?? 5))
    }

    /// Nil while the code has not been entered yet.
    static func tokens(status: Int, _ data: Data) throws -> (access: String, refresh: String)? {
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if status >= 500 || reply?["message"] as? String == "authorization_pending" { return nil }
        guard status == 200, let access = reply?["access_token"] as? String, let refresh = reply?["refresh_token"] as? String else { throw TwitchFailure.refused("code") }
        return (access, refresh)
    }

    static func person(status: Int, _ data: Data) -> (id: String, name: String)? {
        let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200, let id = reply?["user_id"] as? String, !id.isEmpty, id.allSatisfy(\.isNumber) else { return nil }
        return (id, reply?["login"] as? String ?? "")
    }
}
