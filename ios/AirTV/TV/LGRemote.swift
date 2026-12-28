import Foundation

/// LG's own remote control connection. It opens AirTV, reads whether the TV is on, and sets the volume.
@MainActor
final class LGRemote {
    private var link: WebSocketLink?
    private var waiting: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var registering: CheckedContinuation<String, Error>?

    private static let basic = ["LAUNCH", "CLOSE", "CONTROL_AUDIO", "READ_APP_STATUS", "READ_INSTALLED_APPS", "READ_RUNNING_APPS"]
    private static let power = ["READ_POWER_STATE", "CONTROL_POWER"]
    private static let keyName = "lg"

    /// Connects, and asks for permission on the TV the first time. The TV shows LG's own prompt.
    func connect(host: String) async throws {
        do {
            try await register(host: host, permissions: Self.basic + Self.power)
        } catch TVError.refused {
            try await register(host: host, permissions: Self.basic)
        }
    }

    func launchAirTV() async throws {
        _ = try await call("system.launcher/launch", ["id": "app.airtv.tv"])
    }

    /// Opens LG's YouTube app, at a video when there is one. People report that TVs differ in which of the two ways works.
    func launchYouTube(_ video: YouTubeVideo?, asLink: Bool) async throws {
        var request: [String: Any] = ["id": "youtube.leanback.v4"]
        if let video {
            if asLink {
                let start = video.start > 0 ? "&t=\(video.start)" : ""
                request["params"] = ["contentTarget": "https://www.youtube.com/tv?v=\(video.id)\(start)"]
            } else {
                request["contentId"] = "v=\(video.id)"
            }
        }
        _ = try await call("system.launcher/launch", request)
    }

    /// Opens the TV's Twitch app and names the channel in the two ways that apps on LG TVs read. LG does not say whether Twitch reads either.
    func launchTwitch(_ channel: String) async throws {
        let reply = try await call("com.webos.applicationManager/listApps")
        let apps = reply["apps"] as? [[String: Any]] ?? []
        guard let app = apps.first(where: { ($0["title"] as? String)?.lowercased().contains("twitch") == true })?["id"] as? String else { throw TVError.refused("noTwitch") }
        _ = try await call("system.launcher/launch", ["id": app, "contentId": channel, "params": ["contentTarget": "https://www.twitch.tv/\(channel)"]])
    }

    /// Such as Active, Active Standby or Suspend.
    func powerState() async throws -> String {
        let reply = try await call("com.webos.service.tvpower/power/getPowerState")
        return [reply["state"], reply["processing"]].compactMap { $0 as? String }.joined(separator: ", ")
    }

    var isOpen: Bool { link != nil }

    /// From 0 to 100.
    func volume() async throws -> Double? {
        let reply = try await call("audio/getVolume")
        let inner = reply["volumeStatus"] as? [String: Any]
        return (inner?["volume"] ?? reply["volume"]).flatMap { ($0 as? NSNumber)?.doubleValue }
    }

    func setVolume(_ level: Int) async throws { _ = try await call("audio/setVolume", ["volume": level]) }

    func stepVolume(up: Bool) async throws { _ = try await call(up ? "audio/volumeUp" : "audio/volumeDown") }

    func close() { link?.close() }

    private func register(host: String, permissions: [String]) async throws {
        close()
        guard let link = WebSocketLink(host: host, port: 3001, path: "/", expected: nil) else { throw TVError.noAnswer }
        try await link.open()
        link.onText = { [weak self] in self?.receive($0) }
        link.onClose = { [weak self] in self?.closed() }
        self.link = link
        var payload: [String: Any] = [
            "forcePairing": false,
            "pairingType": "PROMPT",
            "manifest": ["manifestVersion": 1, "appVersion": "1.0", "permissions": permissions],
        ]
        if let key = Keychain.data(Self.keyName).flatMap({ String(data: $0, encoding: .utf8) }) { payload["client-key"] = key }
        let key: String = try await withCheckedThrowingContinuation { continuation in
            registering = continuation
            send(["type": "register", "id": "register", "payload": payload])
            Task {
                try? await Task.sleep(for: .seconds(60))
                self.finishRegistering(.failure(TVError.noAnswer))
            }
        }
        Keychain.set(Data(key.utf8), for: Self.keyName)
    }

    private func call(_ uri: String, _ payload: [String: Any] = [:]) async throws -> [String: Any] {
        guard link != nil else { throw TVError.closed }
        let id = UUID().uuidString
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            send(["type": "request", "id": id, "uri": "ssap://\(uri)", "payload": payload])
            Task {
                try? await Task.sleep(for: .seconds(5))
                self.waiting.removeValue(forKey: id)?.resume(throwing: TVError.noAnswer)
            }
        }
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        link?.send(data)
    }

    private func finishRegistering(_ result: Result<String, Error>) {
        registering?.resume(with: result)
        registering = nil
    }

    private func closed() {
        link = nil
        finishRegistering(.failure(TVError.closed))
        waiting.values.forEach { $0.resume(throwing: TVError.closed) }
        waiting = [:]
    }

    private func receive(_ data: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let payload = message["payload"] as? [String: Any] ?? [:]
        let id = message["id"] as? String ?? ""
        let failed = message["type"] as? String == "error"
        // The TV's own error text starts with a number, such as "401 insufficient permissions".
        let code = String((message["error"] as? String ?? "unknown").prefix(60))
        if id == "register" {
            if failed { finishRegistering(.failure(TVError.refused(code))) }
            if message["type"] as? String == "registered", let key = payload["client-key"] as? String { finishRegistering(.success(key)) }
        } else if let continuation = waiting.removeValue(forKey: id) {
            if failed { continuation.resume(throwing: TVError.refused(code)) } else { continuation.resume(returning: payload) }
        }
    }
}
