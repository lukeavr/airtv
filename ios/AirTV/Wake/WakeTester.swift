import SwiftUI

/// Runs early test T3 and keeps the results for the report.
@MainActor
final class WakeTester: ObservableObject {
    static let shared = WakeTester()

    struct Run: Identifiable {
        let id = UUID()
        var style: WakeNotification.Style
        var sent = 0
        var confirmedAfter: Double?
        var leftScreen = false
        var stalled = 0.0

        var summary: String {
            let answer = confirmedAfter.map { "ran after \(seconds($0)), \(sent) sent" } ?? "did not run, \(sent) sent"
            return "\(style.rawValue): \(answer), stayed on screen: \(leftScreen ? "no" : "yes"), stalled \(seconds(stalled))"
        }
    }

    @Published private(set) var runs: [Run] = []
    @Published private(set) var notes: [String] = []
    @Published private(set) var status = ""
    @Published private(set) var isBusy = false
    @Published private(set) var isOpeningShortcuts = false

    private var confirmations = 0
    private var departures = 0
    private var shortcutsStart: (time: Double, stalled: Double)?
    private var task: Task<Void, Never>?

    /// When the notification is sent, in seconds from the start.
    private static let sendTimes = [0.0, 3, 8]

    // MARK: Signals from outside

    func confirm() { confirmations += 1 }
    func leftScreen() { departures += 1 }

    // MARK: Tests

    func cancel() { task?.cancel() }

    func runTenTimes() {
        begin {
            guard await self.preparedForNotifications() else { return }
            let silent = await self.series(.silent)
            guard !Task.isCancelled else { return }
            if silent < 10 { _ = await self.series(.banner) }
            self.status = "Finished. Share the report below."
        }
    }

    func wakeTV(at address: String, style: WakeNotification.Style) {
        begin {
            guard await self.preparedForNotifications() else { return }
            self.status = "Checking the TV"
            if await TVProbe.answers(at: address) {
                self.status = "The TV is already on. Switch it off, wait 2 minutes and try again."
                return
            }
            let result = await self.waitForTV(at: address) { elapsed, sent in
                guard sent < Self.sendTimes.count, elapsed >= Self.sendTimes[sent] else { return false }
                return await WakeNotification.shared.send(style)
            }
            self.note("TV wake, \(style.rawValue.lowercased()): \(result)")
        }
    }

    /// The backup method: opens Shortcuts, which returns to AirTV when the shortcut has run.
    func openShortcut(named name: String, thenWaitFor address: String) {
        var link = URLComponents()
        link.scheme = "shortcuts"
        link.host = "x-callback-url"
        link.path = "/run-shortcut"
        link.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "x-success", value: "airtv://wake/done"),
            URLQueryItem(name: "x-cancel", value: "airtv://wake/cancelled"),
            URLQueryItem(name: "x-error", value: "airtv://wake/failed"),
        ]
        guard let url = link.url else { return }
        begin {
            let wasOn = address.isEmpty ? true : await TVProbe.answers(at: address)
            self.isOpeningShortcuts = true
            self.shortcutsStart = (Self.now, PlayerModel.shared.state.stalled)
            self.status = "Opening Shortcuts"
            guard await UIApplication.shared.open(url) else {
                self.isOpeningShortcuts = false
                self.note("Backup: Shortcuts could not be opened")
                return
            }
            if !wasOn {
                let result = await self.waitForTV(at: address) { _, _ in false }
                self.note("TV wake, backup: \(result)")
            }
        }
    }

    func handleReturn(_ url: URL) {
        guard url.scheme == "airtv", url.host() == "wake" else { return }
        note("Backup: shortcut \(url.lastPathComponent)")
    }

    func returned() {
        guard isOpeningShortcuts, let start = shortcutsStart, Self.now - start.time > 0.5 else { return }
        isOpeningShortcuts = false
        shortcutsStart = nil
        let away = Self.now - start.time
        Task {
            // The player needs a moment to report what happened while AirTV was away.
            try? await Task.sleep(for: .seconds(1))
            let stalled = PlayerModel.shared.state.stalled - start.stalled
            self.note("Backup: back after \(seconds(away)), stalled \(seconds(stalled))")
        }
    }

    // MARK: Steps

    private func begin(_ work: @escaping () async -> Void) {
        guard !isBusy else { return }
        isBusy = true
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            await work()
            if Task.isCancelled { status = "Stopped" }
            isBusy = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func preparedForNotifications() async -> Bool {
        if !PlayerModel.shared.isPlaying {
            status = "Start a video first, so the test can check that it keeps playing."
            return false
        }
        if await !WakeNotification.shared.requestPermission() {
            status = "Allow notifications for AirTV in the Settings app, then try again."
            return false
        }
        return true
    }

    private func series(_ style: WakeNotification.Style) async -> Int {
        var ran = 0
        for number in 1...10 {
            guard !Task.isCancelled else { break }
            status = "\(style.rawValue) test \(number) of 10"
            let run = await attempt(style)
            runs.append(run)
            if run.confirmedAfter != nil { ran += 1 }
            // After repeats, wait longer so a late answer is not counted for the next run.
            try? await Task.sleep(for: .seconds(run.sent > 1 ? 6 : 2))
        }
        return ran
    }

    private func attempt(_ style: WakeNotification.Style) async -> Run {
        var run = Run(style: style)
        let start = Self.now
        let stalled = PlayerModel.shared.state.stalled
        let (confirmationsBefore, departuresBefore) = (confirmations, departures)
        while !Task.isCancelled, Self.now - start < 14 {
            if confirmations > confirmationsBefore {
                run.confirmedAfter = Self.now - start
                break
            }
            if run.sent < Self.sendTimes.count, Self.now - start >= Self.sendTimes[run.sent] {
                run.sent += 1
                _ = await WakeNotification.shared.send(style)
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .seconds(1))
        run.leftScreen = departures > departuresBefore
        run.stalled = PlayerModel.shared.state.stalled - stalled
        return run
    }

    /// Checks for the TV once a second for up to 45 seconds. `signal` returns true when it sent something.
    private func waitForTV(at address: String, signal: (Double, Int) async -> Bool) async -> String {
        let start = Self.now
        let stalled = PlayerModel.shared.state.stalled
        let (confirmationsBefore, departuresBefore) = (confirmations, departures)
        var sent = 0
        var answeredAfter: Double?
        while !Task.isCancelled, answeredAfter == nil, Self.now - start < 45 {
            let roundStart = Self.now
            if await signal(roundStart - start, sent) { sent += 1 }
            status = "Waiting for the TV: \(Int(roundStart - start)) of 45 seconds"
            if await TVProbe.answers(at: address) { answeredAfter = Self.now - start }
            let rest = 1 - (Self.now - roundStart)
            if answeredAfter == nil, rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
        }
        status = answeredAfter == nil ? "The TV did not switch on" : "The TV is on"
        return [
            answeredAfter.map { "TV answered after \(seconds($0))" } ?? "TV did not answer",
            "\(sent) sent",
            "\(confirmations - confirmationsBefore) confirmed",
            "stayed on screen: \(departures > departuresBefore ? "no" : "yes")",
            "stalled \(seconds(PlayerModel.shared.state.stalled - stalled))",
        ].joined(separator: ", ")
    }

    private func note(_ text: String) {
        notes.append("\(Date.now.formatted(date: .omitted, time: .shortened)) \(text)")
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
}

func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }
