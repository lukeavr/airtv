import UIKit

/// Finds the TV, pairs with it, keeps the connection open and hands a video over.
final class TVTest {
    private let session = TVSession()
    private let finder = TVFinder()
    private unowned let screen: UIViewController
    private var askedAt = Date()
    private var isTelling = false
    var status: (String?) -> Void = { _ in }
    private(set) var isConnected = false

    init(screen: UIViewController) {
        self.screen = screen
        session.onClose = { [weak self] reason in
            guard let self = self else { return }
            if self.isConnected { Report.add("TV: connection closed, \(reason)") }
            self.isConnected = false
        }
        session.onMessage = { [weak self] type, body in self?.receive(type, body) }
    }

    func find() {
        status("Looking for the TV. Keep AirTV open on it.")
        var tvs: [(name: String, host: String, port: Int)] = []
        finder.start { name, host, port, after in
            guard !tvs.contains(where: { $0.name == name }) else { return }
            tvs.append((name, host, port))
            Report.add(String(format: "TV: found by name after %.1f s", after))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.finder.stop()
            self.status(nil)
            if tvs.isEmpty { Report.add("TV: not found by name in 5 s") }
            let list = UIAlertController(title: tvs.isEmpty ? "No TV found" : "Choose your TV", message: nil, preferredStyle: .alert)
            for tv in tvs { list.addAction(UIAlertAction(title: tv.name, style: .default) { _ in self.connect(tv.host, ports: [tv.port]) }) }
            list.addAction(UIAlertAction(title: "Type its address", style: .default) { _ in
                Ask.text("The TV's address", message: "It is in the TV's network settings.", old: Store.secret("host"), on: self.screen) {
                    self.connect($0, ports: TVSession.ports)
                }
            })
            list.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            self.screen.present(list, animated: true)
        }
    }

    private func connect(_ host: String, ports: [Int]) {
        status("Connecting")
        let isKnown = Store.secret("host") == host && Store.secret("tv") != nil
        session.open(host: host, ports: ports, fingerprint: isKnown ? Store.secret("fingerprint") : nil) { result in
            self.status(nil)
            if case .failure(let error) = result { return self.fail("connect", error) }
            Report.add("TV: secure connection open")
            Store.set(host, for: "host")
            if isKnown, let secret = Store.secret("tv") { self.hello(secret) } else { self.pair() }
        }
    }

    private func pair() {
        session.send("pair.start", ["deviceId": Store.deviceId, "deviceName": "iPad Air test"])
        Ask.text("Code on the TV", message: "Type the six digits that the TV shows.", old: nil, isNumber: true, on: screen) { code in
            self.session.request("pair.code", ["code": code.filter { $0.isNumber }]) { result in
                switch result {
                case .failure(let error): self.fail("pair", error)
                case .success(let body):
                    guard let secret = body["secret"] as? String else { return self.fail("pair", .refused("no secret")) }
                    Store.set(secret, for: "tv")
                    Store.set(self.session.link?.fingerprint, for: "fingerprint")
                    Report.add("TV: paired")
                    self.hello(secret)
                }
            }
        }
    }

    private func hello(_ secret: String) {
        let now = Date().timeIntervalSince1970 * 1000
        session.request("hello", ["deviceId": Store.deviceId, "secret": secret, "time": now, "lastSync": now]) { result in
            switch result {
            case .failure(.refused("notPaired")):
                Store.set(nil, for: "tv")
                Report.add("TV: does not know this iPad any more. Connect again to pair.")
                Ask.tell("Connect again", "The TV does not know this iPad any more, so it will ask for a new code.", on: self.screen)
            case .failure(let error): self.fail("sign in", error)
            case .success(let body):
                self.isConnected = true
                Report.add("TV: connected, AirTV \(body["appVersion"] ?? "?") on the TV, open \(body["appOpen"] ?? "?")")
                Ask.tell("Connected to the TV", "Now choose a video and play it on the TV.", on: self.screen)
                let link = self.session.link
                DispatchQueue.main.asyncAfter(deadline: .now() + 35) {
                    guard let link = link, link === self.session.link else { return }
                    Report.add("TV: still connected after 35 s, answered \(link.pings) checks")
                }
            }
        }
    }

    func play(_ link: URL) {
        askedAt = Date()
        isTelling = true
        status("Waiting for the TV")
        session.send("handoff", [
            "file": "test:0:0", "link": link.absoluteString, "title": "iPad test", "folder": "", "position": 0, "duration": 0,
            "audio": 0, "subtitle": "off", "srt": [], "next": [], "tracks": ["audio": [], "text": []], "deviceName": "iPad Air test",
        ])
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
            guard self.isTelling, Date().timeIntervalSince(self.askedAt) >= 39 else { return }
            self.isTelling = false
            self.status(nil)
            Report.add("TV: no video after 40 s")
        }
    }

    private func receive(_ type: String, _ body: [String: Any]) {
        switch type {
        case "started" where isTelling:
            isTelling = false
            status(nil)
            Report.add(String(format: "TV: video started after %.1f s", Date().timeIntervalSince(askedAt)))
            let alert = UIAlertController(title: "Playing on the TV", message: "Try pausing it from here.", preferredStyle: .alert)
            control(alert)
        case "failed" where isTelling:
            isTelling = false
            status(nil)
            Report.add("TV: video failed, \(body["reason"] ?? "?")")
            Ask.tell("The TV could not play it", "\(body["reason"] ?? "")", on: screen)
        case "error":
            let code = body["code"] as? String ?? "unknown"
            Report.add("TV: refused, \(code)")
            let tell = { Ask.tell("The TV refused", code == "appClosed" ? "Open AirTV on the TV first." : code, on: self.screen) }
            if let shown = screen.presentedViewController { shown.dismiss(animated: true, completion: tell) } else { tell() }
        default: break
        }
    }

    /// An alert closes with every button, so it is shown again until Stop.
    private func control(_ alert: UIAlertController) {
        for (title, action) in [("Pause", "pause"), ("Play", "play")] {
            alert.addAction(UIAlertAction(title: title, style: .default) { _ in
                self.session.send("control", ["action": action])
                Report.add("TV: sent \(action)")
                self.control(UIAlertController(title: "Playing on the TV", message: nil, preferredStyle: .alert))
            })
        }
        alert.addAction(UIAlertAction(title: "Stop", style: .destructive) { _ in
            self.session.send("control", ["action": "stop"])
            // Takes the test out of Continue Watching.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.session.send("positions", ["records": [[
                    "file": "test:0:0", "title": "iPad test", "folder": "", "position": 0, "duration": 0, "watched": false,
                    "changed": Date().timeIntervalSince1970 * 1000, "device": "iPad Air test",
                ]]])
            }
        })
        screen.present(alert, animated: true)
    }

    private func fail(_ step: String, _ error: LinkError) {
        Report.add("TV: could not \(step), \(error.summary)")
        Ask.tell("Could not \(step)", error.summary, on: screen)
    }

    // MARK: Waking

    func wake() {
        Ask.text(
            "The TV's MAC address", message: "It is in MagicPacket. Switch the TV off and wait a minute before you tap OK.",
            old: Store.secret("mac"), on: screen
        ) { text in
            guard let mac = Wake.bytes(text) else { return Ask.tell("That is not a MAC address", "It has 12 letters and digits.", on: self.screen) }
            Store.set(text, for: "mac")
            self.sendWake(mac)
        }
    }

    private func sendWake(_ mac: [UInt8]) {
        let began = Date()
        for delay in [0.0, 3, 8] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let result = Wake.send(mac)
                Report.add("Wake: iOS sent \(result.sent) of \(result.tried) signals\(result.error == 0 ? "" : ", error \(result.error)")")
            }
        }
        if let host = Store.secret("host") {
            Wake.answers(host) { before in
                Report.add("Wake: the TV's port \(before ? "already answered" : "did not answer") before the signal")
                if !before { self.waitForTV(host, since: began) }
            }
        }
        let alert = UIAlertController(title: "Signal sent", message: "Did the TV switch on? Give it 20 seconds.", preferredStyle: .alert)
        for answer in ["Yes", "No"] {
            alert.addAction(UIAlertAction(title: answer, style: .default) { _ in
                Report.add("Wake: did the TV switch on? \(answer), after \(Int(Date().timeIntervalSince(began))) s")
            })
        }
        screen.present(alert, animated: true)
    }

    private func waitForTV(_ host: String, since began: Date) {
        Wake.answers(host) { isOn in
            let time = Date().timeIntervalSince(began)
            if isOn { return Report.add(String(format: "Wake: the TV answered after %.1f s", time)) }
            if time > 45 { return Report.add("Wake: the TV did not answer in 45 s") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.waitForTV(host, since: began) }
        }
    }
}

enum Ask {
    static func text(
        _ title: String, message: String, old: String?, isSecret: Bool = false, isNumber: Bool = false, on screen: UIViewController,
        done: @escaping (String) -> Void
    ) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = old
            field.isSecureTextEntry = isSecret
            field.keyboardType = isNumber ? .numberPad : .asciiCapable
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            let text = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !text.isEmpty { done(text) }
        })
        screen.present(alert, animated: true)
    }

    static func tell(_ title: String, _ message: String, on screen: UIViewController) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        screen.present(alert, animated: true)
    }
}
