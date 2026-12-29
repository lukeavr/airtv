import UIKit

/// The last events, for the problem report. Titles, file names, links, keys and addresses must never be added. It can be used from any thread.
///
/// They are also kept in a file, so that the next report shows what happened before AirTV closed.
final class EventLog {
    static let shared = EventLog()
    private static let limit = 500
    private static let earlierLimit = 400

    private let queue = DispatchQueue(label: "app.airtv.log", qos: .utility)
    private let file = URL.airTV.adding(path: "events.txt")
    private var events: [String] = []
    private let earlier: [String]
    private let clock: DateFormatter

    private init() {
        clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "dd/MM HH:mm:ss"
        earlier = ((try? String(contentsOf: file, encoding: .utf8)) ?? "").split(separator: "\n").suffix(Self.earlierLimit).map(String.init)
        try? FileManager.default.createDirectory(at: URL.airTV, withIntermediateDirectories: true)
        // The earlier ones stay in the file, because AirTV can be opened more than once before a report is made.
        try? Data(earlier.map { $0 + "\n" }.joined().utf8).write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
    }

    func add(_ text: String) {
        let now = Date()
        queue.async {
            let line = "\(self.clock.string(from: now))  \(text)"
            self.events.append(line)
            if self.events.count > Self.limit { self.events.removeFirst(self.events.count - Self.limit) }
            guard let file = try? FileHandle(forWritingTo: self.file) else { return }
            file.seekToEndOfFile()
            file.write(Data((line + "\n").utf8))
            // Without this, the last lines are lost when the whole iPad restarts.
            file.synchronizeFile()
            file.closeFile()
        }
    }

    var report: String {
        let header = [
            "AirTV for iOS 12 problem report", "App \(Device.version), \(Device.model), iOS \(UIDevice.current.systemVersion), \(ProcessInfo.processInfo.physicalMemory / 1_048_576) MB, "
                + "memory in use \(Device.memory) MB", "",
        ]
        let events = queue.sync { self.events }
        return (header + events + (earlier.isEmpty ? [] : ["", "Before AirTV was last opened"] + earlier)).joined(separator: "\n")
    }
}

enum Device {
    static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }()

    /// Such as iPad4,1.
    static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The memory that iOS counts against this app, in MB.
    static var memory: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }
}

/// Asks iOS for a moment longer when the app is left. Call what it returns when the work has ended.
enum Background {
    static func hold(_ expired: @escaping () -> Void) -> () -> Void {
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask {
            expired()
            end()
        }
        return end
    }
}

func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }

/// What this app tells the screens. They look at the stores again when they hear it.
enum Change: String {
    case library, positions, titles, tv, look, trakt, addons

    var name: Notification.Name { Notification.Name("airtv.\(rawValue)") }
    func post() { NotificationCenter.default.post(name: name, object: nil) }
}

/// Listens for as long as it is kept.
final class Listener {
    private var tokens: [NSObjectProtocol] = []

    init(_ changes: [Change], _ action: @escaping () -> Void) {
        tokens = changes.map { NotificationCenter.default.addObserver(forName: $0.name, object: nil, queue: .main) { _ in action() } }
    }

    deinit { tokens.forEach(NotificationCenter.default.removeObserver) }
}

/// Work that waits for answers or takes long. It runs away from the main thread, and its result comes back there.
enum Work {
    private static let queue = DispatchQueue(label: "app.airtv.work", qos: .userInitiated, attributes: .concurrent)

    static func run<Value>(_ work: @escaping () -> Value, then done: @escaping (Value) -> Void = { _ in }) {
        queue.async {
            let value = work()
            DispatchQueue.main.async { done(value) }
        }
    }

    static func attempt<Value>(_ work: @escaping () throws -> Value, then done: @escaping (Result<Value, Error>) -> Void) {
        run({ Result { try work() } }, then: done)
    }

    /// Runs this on the main thread, from work in the background.
    static func main<Value>(_ work: () throws -> Value) rethrows -> Value {
        try DispatchQueue.main.sync(execute: work)
    }

    /// Starts something on the main thread and waits in the background until it calls back. Nil when that takes too long.
    static func wait<Value>(_ limit: Double, _ start: @escaping (@escaping (Value) -> Void) -> Void) -> Value? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let done = DispatchSemaphore(value: 0)
        let box = Box<Value>()
        DispatchQueue.main.async {
            start { value in
                guard box.value == nil else { return }
                box.value = value
                done.signal()
            }
        }
        return done.wait(timeout: .now() + limit) == .success ? box.value : nil
    }

    private final class Box<Value> { var value: Value? }
}

/// Something that can be called off while it runs in the background.
final class Job {
    private let lock = NSLock()
    private var isOff = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isOff
    }

    func cancel() {
        lock.lock()
        isOff = true
        lock.unlock()
    }

    func check() throws { if isCancelled { throw CancellationError() } }
}

/// Milliseconds since 1970.
var nowInMilliseconds: Double { (Date().timeIntervalSince1970 * 1000).rounded() }
