import UIKit

/// The text shared after testing. It never holds links, names or network addresses.
@MainActor
enum Report {
    static func text(player: PlayerSnapshot, wake: WakeTester, tv: TVTester) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let device = UIDevice.current
        var lines = [
            "AirTV test report",
            "App \(version) (\(build)), \(device.model), \(device.systemName) \(device.systemVersion)",
            "",
            "Playback",
            "Engine: \(player.engine)",
            "Started: \(player.startTime.map(seconds) ?? "no")",
            "Picture: \(player.height) lines, decoder \(player.decoder.isEmpty ? "none" : player.decoder)",
            "Tracks: \(player.tracks.map { "\($0.kind.rawValue) \($0.codec)\($0.selected ? " (on)" : "")" }.joined(separator: ", "))",
            "Stalled: \(seconds(player.stalled))",
        ]
        if let failure = player.failure { lines.append("Problem: \(failure)") }
        lines += ["", "Wake automation"]
        for style in WakeNotification.Style.allCases {
            let runs = wake.runs.filter { $0.style == style }
            guard !runs.isEmpty else { continue }
            let ran = runs.filter { $0.confirmedAfter != nil }
            let first = ran.filter { $0.sent == 1 }
            lines.append("\(style.rawValue): \(ran.count) of \(runs.count) ran, \(first.count) on the first notification")
        }
        lines += wake.runs.map(\.summary)
        if wake.runs.isEmpty { lines.append("Not tested") }
        lines += ["", "Waking the TV"]
        lines += wake.notes.isEmpty ? ["Not tested"] : wake.notes
        lines += ["", "TV"]
        lines += tv.notes.isEmpty ? ["Not tested"] : tv.notes
        return lines.joined(separator: "\n")
    }
}
