import Foundation

/// Runs the app's own connection code on a Mac against the TV service. Started by `tv/test/connection.mjs`.
@main
struct LinkCheck {
    static let session = TVSession()
    static var started = false
    static var status = ""

    static func main() {
        session.onClose = { fail("dropped, \($0)") }
        session.onMessage = { type, body in
            if type == "started" { started = true }
            if type == "state" { status = body["status"] as? String ?? "" }
        }
        session.open(host: "127.0.0.1", ports: [8766], fingerprint: nil) { result in
            if case .failure(let error) = result { fail(error.summary) }
            session.send("pair.start", ["deviceId": "check", "deviceName": "Check"])
            print("CODE?")
            fflush(stdout)
            DispatchQueue.global().async {
                let code = readLine() ?? ""
                DispatchQueue.main.async { pair(code) }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { fail("took too long") }
        dispatchMain()
    }

    static func pair(_ code: String) {
        session.request("pair.code", ["code": code]) { result in
            guard case .success(let body) = result, let secret = body["secret"] as? String else { return fail("not paired") }
            session.request("hello", ["deviceId": "check", "secret": secret, "time": Date().timeIntervalSince1970 * 1000, "lastSync": 0]) { result in
                if case .failure(let error) = result { fail(error.summary) }
                play()
            }
        }
    }

    static func play() {
        session.send("handoff", [
            "file": "test:0:0", "link": "http://localhost:9200/video/first", "title": "Check", "folder": "", "position": 0, "duration": 300,
            "audio": 0, "subtitle": "off", "srt": [], "next": [], "tracks": ["audio": [], "text": []], "deviceName": "Check",
        ])
        // Long enough to see the TV's regular checks, which close a connection that does not answer them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) {
            if !started { fail("no started message") }
            if (session.link?.pings ?? 0) < 3 { fail("no checks seen") }
            session.send("control", ["action": "pause"])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if status != "paused" { fail("not paused, but \(status)") }
                refuse()
            }
        }
    }

    /// A TV with another identity must be refused.
    static func refuse() {
        session.onClose = { _ in }
        session.open(host: "127.0.0.1", ports: [8766], fingerprint: "0") { result in
            guard case .failure(.identityChanged) = result else { return fail("accepted another identity") }
            print("PASSED")
            exit(0)
        }
    }

    static func fail(_ reason: String) {
        print("FAILED: \(reason)")
        exit(1)
    }
}
