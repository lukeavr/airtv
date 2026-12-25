import UIKit

/// The last 500 events, for the problem report. Titles, file names, links, keys and addresses must never be added.
@MainActor
final class EventLog {
    static let shared = EventLog()
    private static let limit = 500

    private var events: [(time: Date, text: String)] = []

    func add(_ text: String) {
        events.append((.now, text))
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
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
        let style = Date.FormatStyle(date: .numeric, time: .standard)
        return (header + events.map { "\($0.time.formatted(style))  \($0.text)" }).joined(separator: "\n")
    }

    enum App {
        static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        static let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    }
}

func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }
