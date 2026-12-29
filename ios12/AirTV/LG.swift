import Foundation

/// LG's own remote control connection. It opens AirTV, reads whether the TV is on, and changes the volume. Used on the main thread.
final class LG {
    typealias Reply = Result<[String: Any], LinkError>

    private var link: TVLink?
    private var waiting: [String: (Reply) -> Void] = [:]

    private static let basic = ["LAUNCH", "CLOSE", "CONTROL_AUDIO", "READ_APP_STATUS", "READ_INSTALLED_APPS", "READ_RUNNING_APPS"]
    private static let power = ["READ_POWER_STATE", "CONTROL_POWER"]
    private static let keyName = "lg"

    var isOpen: Bool { link != nil }
    static var isAllowed: Bool { Keychain.data(keyName) != nil }

    /// Connects, and asks for permission on the TV the first time. The TV shows LG's own prompt.
    func connect(host: String, done: @escaping (Result<Void, LinkError>) -> Void) {
        register(host, Self.basic + Self.power) { result in
            if case .failure(.refused) = result { self.register(host, Self.basic, done) } else { done(result) }
        }
    }

    private func register(_ host: String, _ permissions: [String], _ done: @escaping (Result<Void, LinkError>) -> Void) {
        close()
        guard let link = TVLink(host: host, port: 3001, path: "/", expected: nil) else { return done(.failure(.noAnswer)) }
        link.open { result in
            if case .failure(let error) = result { return done(.failure(error)) }
            self.link = link
            link.onText = { [weak self] in self?.receive($0) }
            link.onClose = { [weak self, weak link] _ in
                guard let self, self.link === link else { return }
                self.closed()
            }
            var payload: [String: Any] = [
                "forcePairing": false, "pairingType": "PROMPT",
                "manifest": ["manifestVersion": 1, "appVersion": "1.0", "permissions": permissions],
            ]
            if let key = Keychain.text(Self.keyName) { payload["client-key"] = key }
            self.send(["type": "register", "id": "register", "payload": payload], limit: 60) { reply in
                switch reply {
                case .success(let payload):
                    if let key = payload["client-key"] as? String { Keychain.set(key, for: Self.keyName) }
                    done(.success(()))
                case .failure(let error): done(.failure(error))
                }
            }
        }
    }

    /// `handover` says that a video follows, so that AirTV does not ask who is watching.
    func launchAirTV(handover: Bool, done: @escaping (Reply) -> Void) {
        call("system.launcher/launch", ["id": "app.airtv.tv", "params": handover ? ["handover": true] : [:]], done: done)
    }

    /// Whether the TV is really on. Some TVs answer while they sleep, and some do not share this, which counts as on.
    func isAwake(done: @escaping (Bool) -> Void) {
        call("com.webos.service.tvpower/power/getPowerState") { reply in
            guard case .success(let body) = reply else { return done(true) }
            let state = [body["state"], body["processing"]].compactMap { $0 as? String }.joined(separator: ", ")
            done(!["Standby", "Suspend", "Power Off"].contains { state.contains($0) })
        }
    }

    func stepVolume(up: Bool, done: @escaping (Reply) -> Void) { call(up ? "audio/volumeUp" : "audio/volumeDown", done: done) }

    func close() {
        let old = link
        closed()
        old?.close()
    }

    private func call(_ uri: String, _ payload: [String: Any] = [:], done: @escaping (Reply) -> Void) {
        guard link != nil else { return done(.failure(.closed)) }
        send(["type": "request", "id": UUID().uuidString, "uri": "ssap://\(uri)", "payload": payload], limit: 5, done: done)
    }

    private func send(_ message: [String: Any], limit: Double, done: @escaping (Reply) -> Void) {
        guard let id = message["id"] as? String, let data = try? JSONSerialization.data(withJSONObject: message) else { return done(.failure(.closed)) }
        waiting[id] = done
        link?.send(data)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self, weak link] in
            // A later connection can wait for the same name.
            guard let self, self.link === link else { return }
            self.waiting.removeValue(forKey: id)?(.failure(.noAnswer))
        }
    }

    private func closed() {
        link = nil
        let all = waiting.values
        waiting = [:]
        all.forEach { $0(.failure(.closed)) }
    }

    private func receive(_ data: Data) {
        guard let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let id = message["id"] as? String else { return }
        let type = message["type"] as? String
        // While the person is asked, the TV first answers that it is asking.
        if id == "register", type == "response" { return }
        guard let done = waiting.removeValue(forKey: id) else { return }
        // The TV's own error text starts with a number, such as "401 insufficient permissions".
        if type == "error" { return done(.failure(.refused(String((message["error"] as? String ?? "unknown").prefix(60))))) }
        done(.success(message["payload"] as? [String: Any] ?? [:]))
    }
}
