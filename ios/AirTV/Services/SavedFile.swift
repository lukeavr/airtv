import UIKit

extension URL {
    /// Where AirTV keeps its files. An Apple TV gives an app no lasting storage: it may delete these when it needs space, so everything in them
    /// can be fetched again from TorBox, Trakt or a paired iPad or iPhone.
    static let airTV: URL = {
        #if os(tvOS)
        .cachesDirectory.appending(path: "AirTV", directoryHint: .isDirectory)
        #else
        .applicationSupportDirectory
        #endif
    }()
}

/// This device in watch positions, so that other devices know who tells Trakt about them.
@MainActor
enum ThisDevice {
    static var name: String {
        #if os(tvOS)
        // The name that paired devices know it by.
        TVModel.shared.name
        #else
        UIDevice.current.name
        #endif
    }
}

/// A value kept in a file on this device.
struct SavedFile<Value: Codable> {
    let url: URL

    init(_ name: String) { url = URL.airTV.appending(path: "\(name).json") }

    func load() -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    func save(_ value: Value) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Task { @MainActor in EventLog.shared.add("Saving failed: \((error as NSError).code)") }
        }
    }

    /// Whether it was saved less than this many seconds ago.
    func isNewer(than age: TimeInterval) -> Bool {
        let saved = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return saved.map { Date.now.timeIntervalSince($0) < age } ?? false
    }

    func delete() { try? FileManager.default.removeItem(at: url) }
}
