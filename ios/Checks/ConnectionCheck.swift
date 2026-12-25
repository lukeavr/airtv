import Foundation

/// Runs the app's own connection code on a Mac against the TV service. Started by `tv/test/connection.mjs`.
/// It pairs, hands off a video, then stays connected for long enough to see the TV's regular checks.
@main
struct ConnectionCheck {
    static let video = "http://localhost:9200/video/first"

    @MainActor
    static func main() async {
        do {
            try await run()
            print("PASSED")
            exit(0)
        } catch {
            print("FAILED: \((error as? TVError)?.summary ?? "\(error)")")
            exit(1)
        }
    }

    @MainActor
    static func run() async throws {
        let connection = TVConnection()
        var closed: String?
        var started: Message.Started?
        var status = ""
        connection.onClose = { closed = $0 }
        connection.onMessage = { type, data in
            if type == "started" { started = TVConnection.body(Message.Started.self, data) }
            if type == "state" { status = TVConnection.body(Message.State.self, data)?.status ?? "" }
        }
        let begin = Date.now

        try await connection.open(host: "127.0.0.1", port: 8766, fingerprint: nil)
        connection.send("pair.start", Message.PairStart(deviceId: "check", deviceName: "Check"))
        print("CODE?")
        fflush(stdout)
        let code = await Task.detached { readLine() ?? "" }.value
        let done: Message.PairDone = try await connection.request("pair.code", Message.PairCode(code: code))
        _ = try await connection.hello(deviceId: "check", secret: done.secret)

        connection.send("handoff", Message.Handoff(
            file: "test:0:0", link: video, title: "Check", position: 100, duration: 300, deviceName: "Check",
            playAt: TVConnection.now + 7000 + connection.clockDifference
        ))
        while Date.now.timeIntervalSince(begin) < 45 {
            if let closed { throw TVError.refused("dropped after \(Int(Date.now.timeIntervalSince(begin))) s, \(closed)") }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let started else { throw TVError.refused("no started message") }
        print("Started at \(started.position), ready in \(started.loadTime ?? -1) s")

        connection.send("control", Message.Control(action: "pause"))
        try await Task.sleep(for: .seconds(2))
        guard status == "paused" else { throw TVError.refused("not paused, but \(status)") }

        // A TV with another identity must be refused.
        do {
            try await connection.open(host: "127.0.0.1", port: 8766, fingerprint: "0")
        } catch TVError.identityChanged {
            return
        }
        throw TVError.refused("accepted another identity")
    }
}
