#if os(iOS)
import MetricKit
#endif
import UIKit

/// The last 500 events, for the problem report. Titles, file names, links, keys and addresses must never be added.
///
/// They are also kept in a file, so that the next report shows what happened before AirTV froze or closed.
@MainActor
final class EventLog {
    static let shared = EventLog()
    private static let limit = 500
    private static let earlierLimit = 150

    private var events: [String] = []
    private let earlier: [String]
    private let watch: FreezeWatch
    #if os(iOS)
    private let diagnostics = Diagnostics()
    #endif

    private init() {
        earlier = Array(LogFile.shared.startAgain().suffix(Self.earlierLimit))
        watch = FreezeWatch()
        #if os(iOS)
        diagnostics.start()
        #endif
    }

    /// The last events of the visit before this one.
    var earlierEvents: [String] { earlier }

    func add(_ text: String) {
        let line = LogFile.line(text)
        events.append(line)
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
        LogFile.shared.write(line)
        #if DEBUG
        print("Event: \(text)")
        #endif
    }

    var report: String {
        let device = UIDevice.current
        let header = [
            "AirTV problem report",
            "App \(App.version) (\(App.build)), \(device.model), \(device.systemName) \(device.systemVersion)",
            "",
        ]
        return (header + events + (earlier.isEmpty ? [] : ["", "Before AirTV was last opened"] + earlier)).joined(separator: "\n")
    }

    enum App {
        static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }
}

/// The events of this visit, written as they happen. It works from any thread, also while the main one is stuck.
final class LogFile: Sendable {
    static let shared = LogFile()

    private let queue = DispatchQueue(label: "app.airtv.log", qos: .utility)
    private let url = URL.airTV.appending(path: "events.txt")

    static func line(_ text: String) -> String {
        "\(Date.now.formatted(Date.FormatStyle(date: .numeric, time: .standard)))  \(text)"
    }

    /// Empties the file and returns what the last visit left in it.
    func startAgain() -> [String] {
        queue.sync {
            let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data().write(to: url, options: .completeFileProtectionUntilFirstUserAuthentication)
            return old.split(separator: "\n").map(String.init)
        }
    }

    func write(_ line: String) {
        queue.async { [url] in
            guard let file = try? FileHandle(forWritingTo: url) else { return }
            defer { try? file.close() }
            _ = try? file.seekToEnd()
            try? file.write(contentsOf: Data((line + "\n").utf8))
        }
    }
}

/// Notes when the screen stops responding, even when AirTV has to be closed because of it.
private final class FreezeWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.airtv.freeze", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    /// Only used on the queue.
    private var asked: TimeInterval?
    private var lastTick: TimeInterval = 0
    private var isStuck = false

    private static let every = 1.0
    private static let limit = 3.0

    init() {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: Self.every)
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        // iOS had stopped the whole app for a while.
        if now - lastTick > Self.every * 2 { asked = nil }
        lastTick = now
        if let asked {
            if !isStuck, now - asked > Self.limit {
                isStuck = true
                LogFile.shared.write(LogFile.line("Screen: stopped responding"))
            }
            return
        }
        asked = now
        DispatchQueue.main.async { [weak self] in
            self?.queue.async { self?.answered(now) }
        }
    }

    private func answered(_ time: TimeInterval) {
        let took = ProcessInfo.processInfo.systemUptime - time
        if isStuck { LogFile.shared.write(LogFile.line("Screen: responding again after \(seconds(took))")) }
        (asked, isStuck) = (nil, false)
    }
}

#if os(iOS)
/// What iOS itself recorded about a crash or a freeze. It arrives soon after AirTV opens again.
private final class Diagnostics: NSObject, MXMetricManagerSubscriber {
    private static let frames = 40

    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var lines: [String] = []
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                let kind = [crash.exceptionType, crash.exceptionCode, crash.signal].map { $0?.stringValue ?? "?" }.joined(separator: ", ")
                lines.append("iOS recorded a crash in version \(crash.metaData.applicationBuildVersion) (\(kind)): " + Self.stack(crash.callStackTree))
            }
            for hang in payload.hangDiagnostics ?? [] {
                let length = seconds(hang.hangDuration.converted(to: .seconds).value)
                lines.append("iOS recorded a freeze of \(length) in version \(hang.metaData.applicationBuildVersion): " + Self.stack(hang.callStackTree))
            }
        }
        Task { @MainActor in lines.forEach { EventLog.shared.add($0) } }
    }

    /// The code that was running, as places in AirTV and iOS. It holds nothing from the library.
    private static func stack(_ tree: MXCallStackTree) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: tree.jsonRepresentation()) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]] else { return "no details" }
        let stack = stacks.first { $0["threadAttributed"] as? Bool == true } ?? stacks.first
        var (frame, parts): ([String: Any]?, [String]) = ((stack?["callStackRootFrames"] as? [[String: Any]])?.first, [])
        while let current = frame {
            let offset = (current["offsetIntoBinaryTextSegment"] as? NSNumber)?.intValue ?? 0
            parts.append("\(current["binaryName"] as? String ?? "?")+\(String(offset, radix: 16))")
            frame = (current["subFrames"] as? [[String: Any]])?.first
        }
        // A freeze is listed from the outside in and a crash from the inside out, so both ends are kept.
        if parts.count > frames { parts = parts.prefix(frames / 2) + ["..."] + parts.suffix(frames / 2) }
        return parts.joined(separator: " ")
    }
}
#endif

func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }
