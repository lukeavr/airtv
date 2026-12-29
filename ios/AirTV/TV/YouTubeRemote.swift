import Foundation

/// Works YouTube's own app on a TV, the way YouTube's phone app does. YouTube does not document this connection, so it can change at any time.
///
/// The screen's ID is the only thing kept, in the Keychain, for each TV.
@MainActor @Observable
final class YouTubeRemote {
    enum Problem: Error {
        /// YouTube's answer, by its HTTP status.
        case status(Int)
        case unreadable
        case notPaired
        case notConnected

        var summary: String {
            switch self {
            case .status(let code): "answer \(code)"
            case .unreadable: "an answer that cannot be read"
            case .notPaired: "not paired"
            case .notConnected: "not connected"
            }
        }
    }

    private(set) var state = YouTubeState()
    /// When `state` was read, to count on from there.
    private(set) var read = Date.now
    private(set) var isConnected = false
    private(set) var isPaired = false

    /// Runs after each change that the TV tells, and when the connection opens or ends.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private let tv: String
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var listening: Task<Void, Never>?

    private struct Session {
        var token: String
        var id = ""
        var group = ""
        /// The number of the last event that arrived.
        var last = 0
        var request = 1
        var commands = 0
    }

    private static let base = "https://www.youtube.com/api/lounge/"
    private static let store = "youtube-screens"
    /// The same for each connection, so that the TV does not take a second one for another phone.
    private static let device = UUID().uuidString

    init(tv: String) {
        self.tv = tv
        isPaired = Self.screens[tv] != nil
    }

    private static var screens: [String: String] {
        get { Keychain.data(store).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
        set { Keychain.set(newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue), for: store) }
    }

    static func forgetAll() { screens = [:] }

    /// The place in the video now, counted on since the TV last said it.
    func position(at now: Date) -> Double {
        guard state.status == .playing else { return state.position }
        let counted = state.position + max(0, now.timeIntervalSince(read))
        return state.duration > 0 ? min(counted, state.duration) : counted
    }

    // MARK: Pairing and connecting

    /// Takes the code from YouTube's settings on the TV, under Link with TV code.
    func pair(code: String) async throws {
        let answer = try await object("pairing/get_screen", ["pairing_code": code.filter(\.isNumber)])
        guard let screen = answer["screen"] as? [String: Any], let id = screen["screenId"] as? String else { throw Problem.unreadable }
        Self.screens[tv] = id
        isPaired = true
    }

    func forget() {
        disconnect()
        Self.screens[tv] = nil
        isPaired = false
    }

    func connect() async throws {
        disconnect()
        try await open()
    }

    /// What the TV plays stays known while this runs, so that a connection that ran out can be opened again unnoticed.
    private func open() async throws {
        guard let screen = Self.screens[tv] else { throw Problem.notPaired }
        let answer = try await object("pairing/get_lounge_token_batch", ["screen_ids": screen])
        guard let token = (answer["screens"] as? [[String: Any]])?.first?["loungeToken"] as? String else { throw Problem.unreadable }
        var new = Session(token: token)
        let text = try await self.text("bc/bind", query: ["RID": "1", "VER": "8", "CVER": "1", "auth_failure_option": "send_error"], form: [
            "app": "web", "mdx-version": "3", "name": "AirTV", "id": Self.device, "device": "REMOTE_CONTROL",
            "capabilities": "que,dsdtr,atp,vsp", "magnaKey": "cloudPairedDevice", "ui": "false", "theme": "cl", "loungeIdToken": token,
        ])
        let events = YouTubeEventReader.events(in: text)
        new.id = events.first { $0.name == "c" }?.text ?? ""
        new.group = events.first { $0.name == "S" }?.text ?? ""
        guard !new.id.isEmpty, !new.group.isEmpty else { throw Problem.unreadable }
        session = new
        isConnected = true
        take(events)
        guard isConnected else { throw Problem.notConnected }
        listening = Task { [weak self] in await self?.listen() }
    }

    func disconnect() {
        listening?.cancel()
        listening = nil
        session = nil
        isConnected = false
        state = YouTubeState()
        changed()
    }

    // MARK: Commands

    func play(_ video: YouTubeVideo) async throws {
        try await send("setPlaylist", ["videoId": video.id, "videoIds": video.id, "currentIndex": "0", "currentTime": String(video.start)])
    }

    func resume() async throws { try await send("play") }
    func pause() async throws { try await send("pause") }
    func stop() async throws { try await send("stopVideo") }
    /// By its height. 0 is automatic.
    func setQuality(_ height: Int) async throws { try await send("setVideoQuality", ["qualityLevel": String(height)]) }
    func seek(to seconds: Double) async throws { try await send("seekTo", ["newTime": String(Int(max(0, seconds)))]) }

    private func send(_ command: String, _ values: [String: String] = [:]) async throws {
        guard var current = session else { throw Problem.notConnected }
        current.commands += 1
        current.request += 1
        session = current
        var form = ["count": "1", "ofs": String(current.commands), "req0__sc": command]
        for (name, value) in values { form["req0_" + name] = value }
        do {
            _ = try await text("bc/bind", query: query(current, request: String(current.request)), form: form)
        } catch Problem.status(let code) {
            // The TV's app was closed, or the connection ran out.
            if [400, 401, 404, 410].contains(code), session?.id == current.id { disconnect() }
            throw Problem.status(code)
        }
    }

    // MARK: What the TV says

    /// YouTube holds each request open for a while and sends what happens over it.
    private func listen() async {
        var failures = 0
        while !Task.isCancelled, let current = session, failures < 4 {
            do {
                var query = query(current, request: "rpc")
                query["CI"] = "0"
                query["TYPE"] = "xmlhttp"
                var request = URLRequest(url: try Self.url("bc/bind", query))
                request.timeoutInterval = 300
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                try Self.check(response)
                var reader = YouTubeEventReader()
                for try await line in bytes.lines {
                    let events = reader.add(line)
                    if events.isEmpty { continue }
                    failures = 0
                    take(events)
                }
            } catch Problem.status(let code) where [400, 401, 404, 410].contains(code) {
                log("the connection ended, answer \(code)")
                break
            } catch {
                failures += 1
            }
            if Task.isCancelled { return }
            try? await Task.sleep(for: .seconds(1))
        }
        if Task.isCancelled { return }
        // YouTube ends a connection after a while, and the network can be away for a moment. The TV plays on.
        session = nil
        for delay in [0, 2, 5, 10] {
            try? await Task.sleep(for: .seconds(delay))
            if Task.isCancelled { return }
            if (try? await open()) != nil { return log("connected again") }
        }
        if !Task.isCancelled { disconnect() }
    }

    private func take(_ events: [YouTubeEvent]) {
        for event in events {
            if let last = session?.last { session?.last = max(last, event.number) }
            let before = state.status
            state.take(event)
            if ["nowPlaying", "onStateChange"].contains(event.name) { read = .now }
            if state.status != before { log(state.status.rawValue) }
            // Only the names of the values, never what is in them.
            if event.name == "nowPlaying" { log("now playing has \(event.values.keys.sorted().joined(separator: ", "))") }
            if event.name == "loungeScreenDisconnected" {
                log("the TV left, \(event.values["reason"]?.prefix(40) ?? "no reason")")
                disconnect()
                return
            }
        }
        changed()
    }

    // MARK: Requests

    private func query(_ session: Session, request: String) -> [String: String] {
        ["name": "AirTV", "loungeIdToken": session.token, "SID": session.id, "AID": String(session.last), "gsessionid": session.group,
         "device": "REMOTE_CONTROL", "app": "youtube-desktop", "VER": "8", "v": "2", "RID": request]
    }

    private func object(_ path: String, _ form: [String: String]) async throws -> [String: Any] {
        let text = try await text(path, form: form)
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { throw Problem.unreadable }
        return object
    }

    private func text(_ path: String, query: [String: String] = [:], form: [String: String]) async throws -> String {
        var request = URLRequest(url: try Self.url(path, query))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.encode(form).utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response)
        return String(decoding: data, as: UTF8.self)
    }

    private static func check(_ response: URLResponse) throws {
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw Problem.unreadable }
        guard code == 200 else { throw Problem.status(code) }
    }

    private static func url(_ path: String, _ query: [String: String]) throws -> URL {
        guard let url = URL(string: base + path + (query.isEmpty ? "" : "?" + encode(query))) else { throw Problem.unreadable }
        return url
    }

    private static func encode(_ values: [String: String]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }

    private func log(_ text: String) { EventLog.shared.add("YouTube on the TV: \(text)") }
}
