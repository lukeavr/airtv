import SwiftUI

/// One visit to a live channel. It has no position, no length and no tracks to choose, and nothing about it is saved.
/// Videos from TorBox have `PlayerSession`.
@MainActor
@Observable
final class LiveSession: Identifiable {
    enum Phase: Equatable {
        case opening, playing, ended
        case failed(String)
    }

    let channel: TwitchChannel
    private(set) var phase = Phase.opening
    private(set) var qualities: [TwitchQuality] = []
    private(set) var quality: TwitchQuality?
    /// Waiting for more of the stream for longer than half a second.
    private(set) var isWaiting = false
    /// The stream stopped and is opened again. Its last picture stays on the screen until the new one is there.
    private(set) var isReopening = false
    /// The TV has taken over.
    private(set) var isOnTV = false
    /// Why it failed, in one word for a paired device.
    @ObservationIgnored private(set) var failureReason = ""
    @ObservationIgnored private(set) var isClosed = false

    @ObservationIgnored private let player = PlayerModel.shared
    @ObservationIgnored private let nowPlaying = NowPlaying()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var openedAt = Date.now
    @ObservationIgnored private var waitingSince: Date?
    /// When the player was last given a link.
    @ObservationIgnored private var loadedAt = Date.now
    /// How much of the stream had not arrived when the wait began.
    @ObservationIgnored private var missedBefore = 0
    @ObservationIgnored private var pausedSince: Date?
    @ObservationIgnored private var reopenedAt: Date?
    @ObservationIgnored private var hasLeft = false
    /// Twitch has been asked for the stream's address and has not answered yet.
    @ObservationIgnored private var isAsking = false

    private static let qualityKey = "twitchQuality"
    /// Without anything new for this long, the stream is opened again. Opening it can take longer.
    private static let stuckAfter: TimeInterval = 10
    private static let opensWithin: TimeInterval = 20
    /// How long to keep asking Twitch for a stream that was playing until now, while the connection is away.
    private static let asksAgainFor: TimeInterval = 30
    /// After a longer pause the stream starts again at the live moment, because its old parts are gone.
    private static let longestPause: TimeInterval = 20

    /// Opens without playing, while the TV gets it.
    @ObservationIgnored private var startsPaused: Bool

    init(_ channel: TwitchChannel, paused: Bool = false) {
        self.channel = channel
        startsPaused = paused
    }

    var isPlaying: Bool { phase == .playing && player.isPlaying }
    var showsPicture: Bool { phase == .playing || isReopening }

    // MARK: Opening and closing

    func begin() {
        UIApplication.shared.isIdleTimerDisabled = true
        open()
        nowPlaying.start(.init(
            play: { [weak self] in if self?.player.state.paused == true { self?.togglePause() } },
            pause: { [weak self] in if self?.player.state.paused == false { self?.togglePause() } },
            skip: { _ in },
            seek: { _ in }
        ))
        player.pictureInPicture.skipped = { _ in }
        player.pictureInPicture.closed = { [weak self] in
            if self?.player.state.paused == false { self?.togglePause() }
        }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                self?.check()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        logResult()
        work?.cancel()
        watcher?.cancel()
        leaving?.cancel()
        nowPlaying.stop()
        player.pictureInPicture.stop()
        player.stop(isLast: true)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Opens the stream at the live moment.
    func open() { open(keepsPicture: false) }

    private func open(keepsPicture: Bool) {
        work?.cancel()
        // Stopping the player would take down the picture.
        if !keepsPicture { player.stop() }
        isReopening = keepsPicture
        isAsking = true
        phase = .opening
        (openedAt, waitingSince, pausedSince) = (.now, .now, nil)
        work = Task {
            do {
                let found = try await findQualities()
                guard !Task.isCancelled else { return }
                qualities = found
                log("address after \(seconds(Date.now.timeIntervalSince(openedAt))), \(found.count) qualities")
                quality = TwitchRule.choose(UserDefaults.standard.string(forKey: Self.qualityKey), from: found)
                guard let quality else { return }
                isAsking = false
                load(quality)
            } catch {
                guard !Task.isCancelled else { return }
                isAsking = false
                let failure = error as? TwitchFailure ?? .noAnswer
                // It was live until now.
                if failure == .offline, reopenedAt != nil { return end() }
                fail(failure.text, reason: failure.reason, code: failure.code)
            }
        }
    }

    /// A new stream shows at once that Twitch did not answer. A stream that was playing gets more time, because the connection may come back.
    private func findQualities() async throws -> [TwitchQuality] {
        while true {
            do {
                return try await TwitchStreams.qualities(of: channel)
            } catch TwitchFailure.noAnswer where isReopening && Date.now.timeIntervalSince(openedAt) < Self.asksAgainFor {
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// The TV did not take it.
    func playHere() {
        startsPaused = false
        open()
    }

    func choose(_ wanted: TwitchQuality) {
        UserDefaults.standard.set(wanted.name, forKey: Self.qualityKey)
        // While Twitch is asked for the address, the choice is only kept: opening uses it.
        guard !isClosed, !isOnTV, !isAsking, wanted != quality, phase == .opening || phase == .playing else { return }
        log("quality \(wanted.name) after \(quality?.name ?? "none")\(player.pictureInPicture.isActive ? ", in the small window" : "")")
        quality = wanted
        phase = .opening
        (openedAt, waitingSince, pausedSince) = (.now, .now, nil)
        // The new one takes the old one's place in the player. Stopping first would take down the picture and build it again.
        load(wanted)
    }

    private func load(_ quality: TwitchQuality) {
        loadedAt = .now
        player.load(PlayerRequest(link: quality.link, position: 0, audioLanguages: "", subtitleLanguages: "", paused: startsPaused, isLive: true))
    }

    // MARK: Controls

    func togglePause() {
        guard phase == .playing else { return }
        if !player.state.paused {
            pausedSince = .now
            player.pause()
        } else if startsPaused {
            playHere()
        } else if let pausedSince, Date.now.timeIntervalSince(pausedSince) > Self.longestPause {
            open()
        } else {
            pausedSince = nil
            player.play()
        }
    }

    func leftApp() {
        hasLeft = true
        let small = player.pictureInPicture!
        guard !small.isActive else { return }
        guard phase == .playing, small.opensOnLeaving else { return pauseAway() }
        leaving = Task {
            // The small window can open a moment after the app has left the screen. When the device was locked, it does not open.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled, !small.isActive { pauseAway() }
        }
    }

    private func pauseAway() {
        guard !player.state.paused else { return }
        pausedSince = .now
        player.pause()
    }

    func returned() {
        leaving?.cancel()
        if hasLeft { player.refresh() }
        hasLeft = false
        player.pictureInPicture.stop()
    }

    func openSmallWindow() { player.pictureInPicture.start() }

    func movedToTV() {
        player.pause()
        isOnTV = true
    }

    // MARK: Watching over the stream

    private func check() {
        let state = player.state
        // Until Twitch has answered, the player still has the stream that stopped.
        if phase == .opening, !isAsking, state.startTime != nil {
            phase = .playing
            isReopening = false
            log("started in \(seconds(Date.now.timeIntervalSince(openedAt))), \(quality?.name ?? ""), steps: \(state.steps.joined(separator: ", "))")
        }
        let waits = phase == .opening || (phase == .playing && state.buffering)
        if !waits {
            if phase == .playing, isWaiting, let waitingSince, !state.paused {
                log("waited \(seconds(Date.now.timeIntervalSince(waitingSince))) for more, \(state.missed - missedBefore) requests failed")
            }
            waitingSince = nil
            missedBefore = state.missed
        } else if waitingSince == nil {
            waitingSince = .now
        }
        let waited = waitingSince.map { Date.now.timeIntervalSince($0) } ?? 0
        if isWaiting != (waited > 0.5) { isWaiting = waited > 0.5 }
        if !isAsking, phase == .opening || phase == .playing {
            let since = Date.now.timeIntervalSince(loadedAt)
            if let failure = state.failure {
                reopen(failure)
            } else if phase == .playing, state.ended {
                reopen("ended")
            } else if min(waited, since) > (phase == .opening ? Self.opensWithin : Self.stuckAfter) {
                reopen("stuck")
            }
        }
        if phase == .playing {
            nowPlaying.update(title: channel.name, place: "Twitch", position: 0, duration: 0, isPlaying: player.isPlaying)
        }
    }

    /// Asks Twitch again once. It then says whether the channel is still live.
    private func reopen(_ cause: String) {
        let state = player.state
        log("opening again, \(cause), \(Int(state.speed)) Mbit/s, \(Int(state.ahead)) s ready, \(state.missed) requests failed, steps: \(state.steps.joined(separator: ", "))")
        if let reopenedAt, Date.now.timeIntervalSince(reopenedAt) < 60 {
            return fail("This stream could not be played.", reason: "format", code: cause)
        }
        reopenedAt = .now
        open(keepsPicture: state.startTime != nil)
    }

    private func end() {
        logResult()
        player.stop()
        isReopening = false
        phase = .ended
    }

    private func fail(_ text: String, reason: String, code: String) {
        player.stop()
        isReopening = false
        failureReason = reason
        phase = .failed(text)
        log("failed, \(code)")
    }

    private func logResult() {
        let state = player.state
        guard state.startTime != nil else { return }
        log("played \(state.height) lines at \(Int(state.rate.rounded())), decoder \(state.decoder), stalled \(seconds(state.stalled)), "
            + "speed \(Int(state.speed)) Mbit/s, \(Int(state.ahead)) s ready, \(state.missed) requests failed")
    }

    private func log(_ text: String) { EventLog.shared.add("Twitch: \(text)") }
}
