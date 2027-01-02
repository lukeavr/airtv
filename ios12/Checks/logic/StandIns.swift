import Foundation

// What Linux does not have, for running the app's stores there. Nothing is kept, and there is no TV.

final class EventLog {
    static let shared = EventLog()
    func add(_ text: String) { print("  \(text)") }
}

enum Keychain {
    private static var all: [String: Data] = [:]
    static func data(_ name: String) -> Data? { all[name] }
    static func text(_ name: String) -> String? { all[name].map { String(decoding: $0, as: UTF8.self) } }
    static func set(_ text: String?, for name: String) { all[name] = text.map { Data($0.utf8) } }
    static func set(_ data: Data?, for name: String) { all[name] = data }
}

enum ThisDevice { static let name = "Check" }
extension URL { static let airTV = FileManager.default.temporaryDirectory }

struct SavedFile<Value: Codable> {
    init(_ name: String) {}
    func load() -> Value? { nil }
    func save(_ value: Value) {}
    func isNewer(than age: TimeInterval) -> Bool { false }
    func delete() {}
}

struct NLLanguage: Hashable {
    var rawValue: String
    static let english = NLLanguage(rawValue: "en")
}

final class NLLanguageRecognizer {
    func processString(_ text: String) {}
    func languageHypotheses(withMaximum count: Int) -> [NLLanguage: Double] { [:] }
}

enum LinkError: Error {
    case noAnswer, closed, identityChanged, refused(String)
    var summary: String { "\(self)" }
}

final class TVLink {
    var onText: (Data) -> Void = { _ in }
    var onClose: (String) -> Void = { _ in }
    let fingerprint = ""
    let pings = 0
    init?(host: String, port: Int, path: String, expected: String?) { nil }
    func open(done: @escaping (Result<Void, LinkError>) -> Void) {}
    func send(_ text: Data) {}
    func close() {}
}

enum Wake {
    static func bytes(_ address: String) -> [UInt8]? { nil }
    static func send(_ mac: [UInt8]) -> (sent: Int, tried: Int, error: Int32) { (0, 0, 0) }
    static func answers(_ host: String, port: Int = 0, done: @escaping (Bool) -> Void) { done(false) }
}

final class TVFinder {
    struct Found {
        var name: String
        var host: String
        var port: Int
        var kind: String?
    }
    func start(found: @escaping (Found) -> Void) {}
    func stop() {}
}

extension Old { static func digest(_ text: String) -> String { text.utf8.map { String(format: "%02x", $0) }.joined() } }
enum Background { static func hold(_ expired: @escaping () -> Void) -> () -> Void { {} } }

enum Wallpaper {
    static let isOn = false
    static let original: Data? = nil
    static func use(_ picture: Data, done: @escaping (Bool) -> Void) {}
}

enum Theme { static let accents = [(name: "amber", 0), (name: "teal", 0)] }
