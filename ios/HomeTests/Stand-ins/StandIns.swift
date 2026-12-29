// What Linux does not have, for testing the Apple TV's profiles there. See scripts/test-homes.sh.
import Foundation
import FoundationNetworking

struct Color: Equatable {
    var text = ""
    static let clear = Color(), orange = Color(text: "orange"), black = Color(text: "black")
    init(text: String = "") { self.text = text }
    init(red: Double, green: Double, blue: Double) { text = "\(red) \(green) \(blue)" }
}

struct UIImage { init?(data: Data) {} }

@MainActor
final class UIDevice {
    static let current = UIDevice()
    let name = "Living Room"
}

struct UIBackgroundTaskIdentifier { static let invalid = Self() }

@MainActor
final class UIApplication {
    static let shared = UIApplication()
    func beginBackgroundTask(_ ended: (() -> Void)? = nil) -> UIBackgroundTaskIdentifier { .invalid }
    func endBackgroundTask(_ task: UIBackgroundTaskIdentifier) {}
}

final class NWPathMonitor: @unchecked Sendable {
    enum Status { case satisfied }
    enum Kind { case cellular }
    struct Path {
        var status = Status.satisfied
        func usesInterfaceType(_ kind: Kind) -> Bool { false }
    }
    var pathUpdateHandler: ((Path) -> Void)?
    func start(queue: DispatchQueue) {}
}

@MainActor
final class EventLog {
    static let shared = EventLog()
    func add(_ text: String) {}
}

enum Translator {
    static func language(of name: String) -> String? { nil }
    static func translate(_ name: String, from language: String) async -> (name: String?, isMissing: Bool) { (nil, false) }
}

enum Pictures { static func clear() {} }

func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }

extension URLSession {
    /// The tests ask nothing of the internet.
    func bytes(for request: URLRequest) async throws -> (AsyncStream<UInt8>, URLResponse) { throw URLError(.notConnectedToInternet) }
}

/// Lasts as long as the test.
enum Keychain {
    nonisolated(unsafe) static var all: [String: Data] = [:]
    static func data(_ name: String) -> Data? { all[name] }
    static func text(_ name: String) -> String? { data(name).flatMap { String(data: $0, encoding: .utf8) } }
    static func set(_ text: String?, for name: String) { set(text.map { Data($0.utf8) }, for: name) }
    static func set(_ data: Data?, for name: String) { all[name] = data }
}

struct SHA256 {
    /// Different for different text, which is all that the test needs.
    static func hash(data: Data) -> Data { Data(data.reversed()) }
}

struct SymmetricKey { var data: Data }

enum HMAC<Hash> {
    /// Another one for another text or key. It is not safe, which does not matter to the test.
    static func authenticationCode(for data: Data, using key: SymmetricKey) -> Data {
        var all: [UInt64] = [14_695_981_039_346_656_037, 1_099_511_628_211]
        for byte in key.data + [0] + data { for index in all.indices { all[index] = (all[index] ^ UInt64(byte)) &* 1_099_511_628_211 } }
        return Data(all.flatMap { value in (0..<8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
    }
}

final class NWConnection { func cancel() {} }

/// A connection of which the other end is the test.
@MainActor
final class HubLink {
    var deviceId: String?
    var profile: String?
    var isOver = false
    var busy: String?
    var offset = 0.0
    var sent = 0.0
    var onMessage: (Data) -> Void = { _ in }
    var onClose: () -> Void = {}
    private(set) var isClosed = false
    private(set) var received: [(type: String, body: [String: Any])] = []

    /// The newest one, for the test.
    static var newest: HubLink?

    init(_ connection: NWConnection) { Self.newest = self }
    func open() {}
    func check() {}

    func send(_ data: Data) {
        guard !isClosed, let all = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = all["type"] as? String else { return }
        received.append((type, all["body"] as? [String: Any] ?? [:]))
    }

    func close(afterSending: Bool = false) {
        guard !isClosed else { return }
        isClosed = true
        onClose()
    }

    func all(_ type: String) -> [[String: Any]] { received.filter { $0.type == type }.map(\.body) }
    func clear() { received = [] }
}

@MainActor
final class HubListener {
    static var newest: HubListener?
    var onReady: (Int) -> Void = { _ in }
    var onFailure: (Error) -> Void = { _ in }
    var onConnection: (NWConnection) -> Void = { _ in }
    init(name: String, kind: String) { Self.newest = self }
    func start() { onReady(8766) }
    func stop() {}
    func rename(_ name: String) {}
}

enum Page { case one }
enum People { case who, list }

@MainActor
final class TVNavigation {
    static let shared = TVNavigation()
    var path: [Page] = []
    var people: People?
}

@MainActor
final class PlayerSession {
    let video: Video
    var isPlaying = false
    var position = 0.0
    var duration = 0.0
    init(_ video: Video) { self.video = video }
}

extension Message.State {
    static let idle = Message.State(status: "idle", position: 0, duration: 0, audio: 0, subtitle: "off", tracks: .init())
}

/// Saves the place when it stops, as the player does, in the home that the video was opened for.
@MainActor
final class TVPlayback {
    static let shared = TVPlayback()
    private(set) var state = Message.State.idle
    private(set) var controls: [String] = []
    private var home: Home?

    func open(_ handoff: Message.Handoff) {
        home = Homes.shared.current
        state = .init(status: "playing", file: handoff.file, title: handoff.title, position: handoff.position, duration: handoff.duration, audio: 0, subtitle: "off", tracks: .init())
        TVModel.shared.sendState()
    }

    func control(_ action: String, number: Double?, text: String?) { controls.append(action) }

    func stop() {
        if let home, let file = state.file {
            home.app.merge([PositionRecord(
                file: file, title: "", folder: "", position: state.position + 1, duration: state.duration, watched: false,
                changed: (Date.now.timeIntervalSince1970 * 1000).rounded(), device: "TV"
            )])
            home.tv.sendPositions()
        }
        (state, home) = (.idle, nil)
        TVModel.shared.sendState()
    }
}

extension URL {
    static let cachesDirectory = FileManager.default.temporaryDirectory.appending(path: "homes-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
}
