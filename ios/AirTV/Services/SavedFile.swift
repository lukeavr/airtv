import Foundation

/// A value kept in a file on this device.
struct SavedFile<Value: Codable> {
    let url: URL

    init(_ name: String) { url = URL.applicationSupportDirectory.appending(path: "\(name).json") }

    func load() -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    func save(_ value: Value) {
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            Task { @MainActor in EventLog.shared.add("Saving failed: \((error as NSError).code)") }
        }
    }

    func delete() { try? FileManager.default.removeItem(at: url) }
}
